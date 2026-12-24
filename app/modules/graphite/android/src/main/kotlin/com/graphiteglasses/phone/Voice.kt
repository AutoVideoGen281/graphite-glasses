package com.graphiteglasses.phone

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import com.graphiteglasses.app.link.PhoneLink
import java.io.File
import java.util.Locale
import java.util.concurrent.CancellationException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.concurrent.thread

/**
 * One spoken question from the glasses, answered on the phone: speech to text (see [Hearer]), the question to ChatGPT,
 * and the answer back to speech (see [Speaker]). It works while the phone is locked.
 * Nothing but the question's text leaves the phone.
 *
 * The answer is spoken sentence by sentence while ChatGPT is still writing, and the sound goes to the glasses as it
 * is made. Connectors work by voice too: what they prepare waits for a spoken yes (see [Connectors]).
 */
internal class Voice(private val context: Context, private val gpt: ChatGPT, private val connectors: Connectors) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "glasses-voice") }
    private var tts: TextToSpeech? = null
    val models = Models(context)
    private val hearer = Hearer(models)
    val speaker = Speaker(context, models)
    private val saved = context.getSharedPreferences("graphite", Context.MODE_PRIVATE)
    @Volatile private var stop: ChatGPT.Stop? = null
    // Only the worker thread touches these.
    /** The last few questions and answers, so "and tomorrow?" makes sense. Forgotten after a few quiet minutes. */
    private val memory = ArrayDeque<ChatGPT.Message>()
    private var lastTalk = 0L
    /** Something a connector prepared, waiting for "yes". */
    private var waiting: Connectors.Action? = null
    private var waitingSince = 0L

    init {
        models.onReady = { id ->
            if (id == saved.getString(NEXT, null)) use(id)
            // One sentence, so Settings can say if this phone is too slow for it.
            if (id != Models.HEARING) worker.execute { runCatching { speaker.speak(TRY, id) }.onFailure { Log.w(TAG, "The $id voice failed", it) }; models.onChange() }
            main.post(::restLater)
        }
        worker.execute(models::begin)
    }

    /** Answers with this level from now on. One that isn't on the phone yet is downloaded first, and the voice changes when it's here. */
    fun use(level: String) {
        speaker.level = level
        if (speaker.level == level) saved.edit().remove(NEXT).apply()
        else { saved.edit().putString(NEXT, level).apply(); models.get(level) }
        models.onChange()
    }

    /** What the wearer is saying. Its parts become text while they are still talking. */
    private class Question {
        /** Only the main thread touches it. */
        val parts = Parts()
        // Only the worker thread touches these.
        val words = StringBuilder()
        var count = 0
        /** The model isn't on the phone. */
        var deaf = false
        var problem: Throwable? = null
        @Volatile var over = false
    }
    /** Only the main thread touches it. */
    private var question: Question? = null

    /** The wearer started talking: the models load while they speak. Call on the main thread. */
    fun wake() {
        question?.over = true
        question = Question()
        worker.execute { runCatching { hearer.ready(); speaker.ready() }.onFailure { Log.w(TAG, "Loading failed", it) } }
        warm()
        restLater()
    }

    /** ChatGPT's connection opens, and stays open, while they speak. */
    private fun warm() { thread(name = "Graphite warm") { awake(30_000) { gpt.warm() } } }

    /** More of what the wearer is saying, in order. Call on the main thread. */
    fun listen(more: ShortArray) {
        val q = question ?: return
        for (part in q.parts.add(more)) {
            restLater()
            warm()
            worker.execute { if (!q.over) awake(60_000) { runCatching { hear(part, q) }.onFailure { q.problem = it } } }
        }
    }

    /** On the worker thread. */
    private fun hear(sound: ShortArray, q: Question) {
        if (q.deaf || loudness(sound) < QUIET) return
        val start = SystemClock.elapsedRealtime()
        val text = hearer.hear(sound) ?: run { q.deaf = true; return }
        q.count++
        if (text.any { it.isLetterOrDigit() }) q.words.append(' ').append(text)
        Log.i(TAG, "Part ${q.count}: ${sound.size / 16} ms of voice heard in ${SystemClock.elapsedRealtime() - start} ms")
    }

    private fun awake(most: Long, work: () -> Unit) {
        val lock = context.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Graphite:voice")
        lock.acquire(most)
        try { work() } finally { if (lock.isHeld) lock.release() }
    }

    private val rest = Runnable { worker.execute { hearer.release(); speaker.release() } }
    /** Up to 1.6 GB of models shouldn't stay in memory all day. They go after a few quiet minutes. */
    private fun restLater() {
        main.removeCallbacks(rest)
        main.postDelayed(rest, REST_MS)
    }

    /** Gives the sound to the glasses through [reply], on the main thread, as it is made. No sound cancels the turn. */
    fun answer(voice: ShortArray, reply: PhoneLink.Reply) {
        restLater()
        val q = question ?: Question()
        question = null
        val last = voice.copyOfRange(q.parts.used, voice.size)
        worker.execute { awake(180_000) {
            val out = Out(reply)
            runCatching { talk(last, q, out) }.onFailure { Log.w(TAG, "The voice turn failed", it) }
            out.end()
        } }
    }

    /** The glasses canceled the turn. */
    fun cancel() {
        question?.over = true
        question = null
        stop?.stop()
    }

    /** Sound on its way to the glasses: at most what they can take, faded out if it had to be cut. */
    private inner class Out(private val reply: PhoneLink.Reply) {
        var samples = 0
            private set
        private var full = false
        private var ended = false
        /** A minute, or 12 seconds on older glasses. Just under it, so the fade is never lost. */
        private val longest = reply.longest - Sound.RATE / 10
        val short = reply.longest < 30 * Sound.RATE

        fun add(pcm: ShortArray) {
            if (full || ended || pcm.isEmpty()) return
            val room = longest - samples
            val part = if (pcm.size < room) pcm else Sound.fadeOut(pcm.copyOf(room)).also { full = true }
            samples += part.size
            main.post { reply.add(part) }
        }

        fun end() {
            if (ended) return
            ended = true
            main.post { reply.end() }
        }
    }

    /** [last] is the end of the question. The parts before it are already in [q]. */
    private fun talk(last: ShortArray, q: Question, out: Out) {
        val start = SystemClock.elapsedRealtime()
        fun ms() = SystemClock.elapsedRealtime() - start
        hear(last, q)
        q.problem?.let { throw it }
        if (q.deaf) return out.add(say(
            if (models.state(Models.HEARING) == Models.State.LOADING) "I'm still downloading what I need to hear you. Try again in a few minutes."
            else "I need one download before I can hear you. Open Graphite's settings on your phone."))
        val question = q.words.trim().toString()
        val heard = ms()
        if (question.none { it.isLetterOrDigit() }) return out.add(say("I didn't catch that."))

        val now = SystemClock.elapsedRealtime()
        if (now - lastTalk > FORGET_MS) memory.clear()
        lastTalk = now
        // "Should I send it?" was asked last time: a plain yes or no is the answer. Anything else drops it.
        waiting?.let { action ->
            waiting = null
            val said = Connectors.reply(question)
            Log.i(TAG, "Waiting for yes: heard ${said.name.lowercase()}")
            if (now - waitingSince < WAIT_MS) when (said) {
                Connectors.Reply.YES -> return remember(question, action.perform().also { out.add(say(it)) })
                Connectors.Reply.NO -> return remember(question, "OK, I won't send it.".also { out.add(say(it)) })
                Connectors.Reply.OTHER -> Unit
            }
        }

        var drafted: Connectors.Action? = null
        val tools = connectors.tools(emptyList(), aloud = true) { d -> drafted = connectors.Message(d) }
        val stop = ChatGPT.Stop().also { this.stop = it }
        val text = StringBuilder()
        var first = 0L
        var firstText = 0L
        val sentences = Sentences { sentence ->
            if (stop.stopped) return@Sentences
            out.add(say(sentence))
            if (first == 0L) first = ms()
        }
        val problem = try {
            gpt.ask(memory.toList() + ChatGPT.Message("user", "$question\n\n${spoken(out.short)}"), stop, tools, quick = true) { if (firstText == 0L) firstText = ms(); text.append(it); sentences.add(it) }
            null
        } catch (e: ChatGPT.Problem) { e.kind } catch (_: CancellationException) { ChatGPT.Kind.CANCELED } finally { this.stop = null }
        if (problem == ChatGPT.Kind.CANCELED || stop.stopped) return
        sentences.finish()
        val asked = ms()
        var answer = text.toString().trim()
        when {
            problem != null && out.samples == 0 -> answer = trouble(problem).also { out.add(say(it)) }
            answer.isEmpty() && out.samples == 0 -> answer = "Sorry, I have no answer to that.".also { out.add(say(it)) }
        }
        drafted?.let {
            Log.i(TAG, "Prepared ${it.spoken}, waiting for yes")
            waiting = it
            waitingSince = SystemClock.elapsedRealtime()
            if (!answer.contains("send it", ignoreCase = true)) out.add(say("Should I send it?"))
        }
        remember(question, answer)
        Log.i(TAG, "Heard in $heard ms (${q.count} parts), first text at $firstText ms, first sound ready at $first ms, all text and sound at $asked ms, done at ${ms()} ms, ${out.samples / 16} ms of sound")
    }

    private fun remember(question: String, answer: String) {
        memory.addLast(ChatGPT.Message("user", question))
        memory.addLast(ChatGPT.Message("assistant", answer))
        while (memory.size > REMEMBER) memory.removeFirst()
    }

    private fun trouble(kind: ChatGPT.Kind) = when (kind) {
        ChatGPT.Kind.SIGN_IN -> "Sign in to ChatGPT in the Graphite app first."
        ChatGPT.Kind.OFFLINE -> "I can't reach ChatGPT right now."
        ChatGPT.Kind.LIMIT -> "You've reached your ChatGPT limit for now."
        ChatGPT.Kind.PLAN_OFF, ChatGPT.Kind.NOT_ALLOWED -> "Your ChatGPT plan can't answer from the glasses."
        ChatGPT.Kind.BUSY -> "ChatGPT is busy. Try again in a moment."
        else -> "Something went wrong. Try again."
    }

    /** Sound for the glasses: the chosen voice, or the phone's own voice in a build without voices. */
    private fun say(text: String): ShortArray = speaker.speak(text) ?: builtIn(text)

    /** A sample in Settings started or ended by itself. [levels] is how loud it is, 25 times a second, from 0 to 1. Empty when it ended. */
    var onPreview: (which: String, ms: Int, levels: List<Double>) -> Unit = { _, _, _ -> }
    // Only the main thread touches these.
    private var track: AudioTrack? = null
    private var previews = 0

    /**
     * Plays a voice on the phone's speaker, for Settings. It doesn't choose the voice. The samples are inside the app,
     * made by the same models, so a level can be heard before it is downloaded.
     */
    fun preview(which: String, level: String) { main.post {
        silence()
        val sound = runCatching { context.assets.open("speech/samples/$level-$which.wav").use { Sound.readWav(it.readBytes()) } }.onFailure { Log.w(TAG, "No preview", it) }.getOrNull()
        play(which, sound?.samples, ++previews)
    } }

    fun stopPreview() { main.post { previews++; silence() } }

    private fun play(which: String, sound: ShortArray?, mine: Int) {
        if (sound == null || sound.isEmpty()) return onPreview(which, 0, emptyList())
        track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(Sound.RATE).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(sound.size * 2)
            .build().apply { write(sound, 0, sound.size); play() }
        val ms = sound.size / (Sound.RATE / 1000)
        onPreview(which, ms, Sound.levels(sound))
        main.postDelayed({ if (mine == previews) { silence(); onPreview(which, 0, emptyList()) } }, ms + 150L)
    }

    private fun silence() {
        track?.run { runCatching { pause() }; release() }
        track = null
    }

    /** The phone's own voice, as 16 kHz sound. */
    private fun builtIn(text: String): ShortArray {
        val out = File(context.cacheDir, "glasses-answer.wav")
        out.delete()
        val done = CountDownLatch(1)
        var ok = false
        main.post {
            val listener = object : UtteranceProgressListener() {
                override fun onStart(id: String?) {}
                override fun onDone(id: String?) { ok = true; done.countDown() }
                @Deprecated("Deprecated in Java") override fun onError(id: String?) { done.countDown() }
                override fun onError(id: String?, code: Int) { done.countDown() }
            }
            fun speak(t: TextToSpeech) {
                t.setOnUtteranceProgressListener(listener)
                if (t.synthesizeToFile(text, Bundle(), out, "glasses") != TextToSpeech.SUCCESS) done.countDown()
            }
            tts?.let { speak(it); return@post }
            var made: TextToSpeech? = null
            made = TextToSpeech(context) { status ->
                val t = made ?: return@TextToSpeech
                if (status != TextToSpeech.SUCCESS) { t.shutdown(); done.countDown(); return@TextToSpeech }
                t.language = Locale.US
                tts = t
                speak(t)
            }
        }
        if (!done.await(20, TimeUnit.SECONDS) || !ok) return ShortArray(0)
        return Sound.to16k(Sound.readWav(out.readBytes()) ?: return ShortArray(0))
    }

    private fun loudness(pcm: ShortArray): Double {
        if (pcm.isEmpty()) return 0.0
        var sum = 0.0
        for (s in pcm) sum += s.toDouble() * s
        return sqrt(sum / pcm.size)
    }

    private companion object {
        const val TAG = "GraphiteVoice"
        /** Below this the recording is silence. Real speech is in the hundreds or more. */
        const val QUIET = 30.0
        /** Questions and answers kept for the next question, and how long they last without talking. */
        const val REMEMBER = 6
        const val FORGET_MS = 5 * 60_000L
        /** How long the models stay in memory without talking. */
        const val REST_MS = 5 * 60_000L
        /** The level to change to when its download is finished. */
        const val NEXT = "next"
        const val TRY = "This is how your glasses will sound from now on."
        /** How long "Should I send it?" waits for an answer. */
        const val WAIT_MS = 2 * 60_000L
        /** About 2.5 words are said in a second. */
        fun spoken(short: Boolean) = "(Asked out loud through the glasses. The answer will be read aloud: one or two short sentences" +
            (if (short) "" else ". If they ask for more, like an explanation, a story or something to be read out, take the room you need, up to 120 words") +
            ". No lists, links or symbols. Write numbers and units as they are said, in words: \"thirty kilometers per hour\", not \"30 km/h\". Messages you prepare stay as usual.)"
    }
}

/** Sound helpers for the glasses: 16 kHz, one channel. */
internal object Sound {
    const val RATE = 16_000

    class Wav(val samples: ShortArray, val rate: Int)

    /** Reads 16-bit PCM WAV, mixing channels down to one. */
    fun readWav(b: ByteArray): Wav? {
        fun u16(i: Int) = (b[i].toInt() and 255) or ((b[i + 1].toInt() and 255) shl 8)
        fun u32(i: Int) = u16(i) or (u16(i + 2) shl 16)
        var rate = 0; var channels = 1; var bits = 16
        var i = 12
        while (i + 8 <= b.size) {
            val id = String(b, i, 4, Charsets.US_ASCII)
            val size = u32(i + 4)
            if (id == "fmt ") { channels = u16(i + 10); rate = u32(i + 12); bits = u16(i + 22) }
            if (id == "data") {
                if (bits != 16 || rate <= 0 || channels <= 0) return null
                val end = minOf(b.size, i + 8 + (if (size <= 0) b.size else size))
                val frames = (end - i - 8) / (2 * channels)
                val out = ShortArray(frames) { f ->
                    var s = 0
                    for (c in 0 until channels) s += u16(i + 8 + 2 * (f * channels + c)).toShort().toInt()
                    (s / channels).toShort()
                }
                return Wav(out, rate)
            }
            i += 8 + size + (size and 1)
        }
        return null
    }

    /**
     * Changes the rate to 16 kHz. Everything above what 16 kHz can hold is filtered out first (a windowed sinc):
     * without that it folds back as a metallic edge.
     */
    fun to16k(wav: Wav): ShortArray {
        if (wav.rate == RATE || wav.samples.isEmpty()) return wav.samples
        val step = wav.rate.toDouble() / RATE
        val cut = minOf(1.0, 0.95 / step)
        val reach = 16
        return ShortArray((wav.samples.size / step).toInt()) { n ->
            val at = n * step
            val middle = at.toInt()
            var sum = 0.0
            var weights = 0.0
            for (i in maxOf(0, middle - reach + 1)..minOf(wav.samples.size - 1, middle + reach)) {
                val x = i - at
                val sinc = if (abs(x) < 1e-9) 1.0 else sin(PI * x * cut) / (PI * x * cut)
                val weight = sinc * (0.5 + 0.5 * cos(PI * x / (reach + 1)))
                sum += wav.samples[i] * weight
                weights += weight
            }
            (sum / weights).roundToInt().coerceIn(-32768, 32767).toShort()
        }
    }

    /** How loud the sound is, 25 times a second, from 0 to 1. */
    fun levels(pcm: ShortArray): List<Double> {
        val size = RATE / 25
        val loud = (0 until pcm.size / size).map { f ->
            var sum = 0.0
            for (i in f * size until (f + 1) * size) sum += pcm[i].toDouble() * pcm[i]
            sqrt(sum / size)
        }
        val most = (loud.maxOrNull() ?: 0.0).coerceAtLeast(1.0)
        return loud.map { sqrt(it / most) }
    }

    /** Fades out the last quarter second. */
    fun fadeOut(pcm: ShortArray): ShortArray {
        val fade = minOf(RATE / 4, pcm.size)
        for (k in 0 until fade) pcm[pcm.size - fade + k] = (pcm[pcm.size - fade + k] * (fade - k) / fade).toShort()
        return pcm
    }
}

/**
 * Cuts ChatGPT's text into sentences as it streams in, so each can be spoken while the rest is still being written.
 * The first goes once it has 30 characters, about a second of speech. Later ones are joined up to a comfortable length, which sounds smoother.
 */
internal class Sentences(private val speak: (String) -> Unit) {
    private val text = StringBuilder()
    private var spoken = 0

    fun add(piece: String) {
        text.append(piece)
        while (true) {
            val end = end() ?: return
            val sentence = clean(text.substring(0, end))
            text.delete(0, end)
            if (sentence.any { it.isLetterOrDigit() }) { spoken++; speak(sentence) }
        }
    }

    fun finish() {
        val rest = clean(text.toString())
        text.clear()
        if (rest.any { it.isLetterOrDigit() }) speak(rest)
    }

    /** Where the next piece to speak ends, if it has. A long first sentence starts at a comma, so the wearer doesn't wait for all of it. */
    private fun end(): Int? {
        val whole = sentence()
        if (spoken > 0 || (whole ?: text.length) <= LONG) return whole
        return (30 until LONG).lastOrNull { (text[it] == ',' || text[it] == ';') && text[it + 1].isWhitespace() }?.plus(1) ?: whole
    }

    /** Where the next whole sentence ends: after . ! ? or a line break, followed by a space. */
    private fun sentence(): Int? {
        val least = if (spoken == 0) 30 else 60
        for (i in 0 until text.length - 1) {
            val c = text[i]
            val ends = c == '\n' || ((c == '.' || c == '!' || c == '?') && text[i + 1].isWhitespace() && !abbreviation(i))
            if (ends && i + 1 >= least) return i + 1
        }
        return null
    }

    /** "Mr." and "e.g." don't end a sentence. */
    private fun abbreviation(dot: Int): Boolean {
        if (text[dot] != '.') return false
        val word = text.substring(0, dot).takeLastWhile { it.isLetter() || it == '.' }.lowercase()
        return word in setOf("mr", "mrs", "ms", "dr", "st", "vs", "e.g", "i.e", "etc", "approx") || (word.length == 1 && word[0].isLetter())
    }

    companion object {
        private const val LONG = 80
        /** Drops what can't be said: markdown marks and links. */
        fun clean(s: String) = s.replace(Regex("https?://\\S+"), "a link").replace(Regex("[*_#`>|]+"), "").replace(Regex("\\s+"), " ").trim()
    }
}
