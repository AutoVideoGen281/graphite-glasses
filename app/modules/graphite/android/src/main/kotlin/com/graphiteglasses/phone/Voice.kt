package com.graphiteglasses.phone

import android.content.Context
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
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.sqrt

/**
 * One spoken question from the glasses, answered on the phone: speech to text with whisper.cpp, the question to
 * ChatGPT, and the answer back to speech with a Piper voice. It works while the phone is locked.
 * Nothing but the question's text leaves the phone.
 *
 * The answer is spoken sentence by sentence while ChatGPT is still writing, and the sound goes to the glasses as it
 * is made. Connectors work by voice too: what they prepare waits for a spoken yes (see [Connectors]).
 */
internal class Voice(private val context: Context, private val gpt: ChatGPT, private val connectors: Connectors) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "glasses-voice") }
    private var whisper: Whisper? = null
    private var tts: TextToSpeech? = null
    val speaker = Speaker(context)
    @Volatile private var stop: ChatGPT.Stop? = null
    // Only the worker thread touches these.
    /** The last few questions and answers, so "and tomorrow?" makes sense. Forgotten after a few quiet minutes. */
    private val memory = ArrayDeque<ChatGPT.Message>()
    private var lastTalk = 0L
    /** Something a connector prepared, waiting for "yes". */
    private var waiting: Connectors.Action? = null
    private var waitingSince = 0L

    /** Gives the sound to the glasses through [reply], on the main thread, as it is made. No sound cancels the turn. */
    fun answer(voice: ShortArray, reply: PhoneLink.Reply) {
        worker.execute {
            val awake = context.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Graphite:voice")
            awake.acquire(60_000)
            val out = Out(reply)
            runCatching { talk(voice, out) }.onFailure { Log.w(TAG, "The voice turn failed", it) }
            out.end()
            if (awake.isHeld) awake.release()
        }
    }

    /** The glasses canceled the turn. */
    fun cancel() { stop?.stop() }

    /** Sound on its way to the glasses: at most 12 seconds, faded out if it had to be cut. */
    private inner class Out(private val reply: PhoneLink.Reply) {
        var samples = 0
            private set
        private var full = false
        private var ended = false

        fun add(pcm: ShortArray) {
            if (full || ended || pcm.isEmpty()) return
            val room = Sound.LONGEST - samples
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

    private fun talk(voice: ShortArray, out: Out) {
        val start = SystemClock.elapsedRealtime()
        fun ms() = SystemClock.elapsedRealtime() - start
        if (loudness(voice) < QUIET) return out.add(say("I didn't catch that."))
        val model = whisper ?: model()?.let { Whisper.open(it) }?.also { whisper = it }
            ?: return out.add(say("Speech isn't set up in this version of Graphite."))
        val question = tidy(model.transcribe(voice, threads = 4, margin = 2f).orEmpty())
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
            gpt.ask(memory.toList() + ChatGPT.Message("user", "$question\n\n$SPOKEN"), stop, tools, quick = true) { if (firstText == 0L) firstText = ms(); text.append(it); sentences.add(it) }
            null
        } catch (e: ChatGPT.Problem) { e.kind } finally { this.stop = null }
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
        Log.i(TAG, "Heard in $heard ms, first text at $firstText ms, first sound ready at $first ms, all text and sound at $asked ms, done at ${ms()} ms, ${out.samples / 16} ms of sound")
    }

    /** Drops sounds Whisper writes in brackets, like [BLANK_AUDIO], and a sentence it repeated: short clips can loop. */
    private fun tidy(heard: String): String {
        val sentences = heard.replace(Regex("\\[[^]]*]|\\([^)]*\\)"), "").trim().split(Regex("(?<=[.!?])\\s+"))
        return sentences.filterIndexed { i, s -> i == 0 || !s.equals(sentences[i - 1], ignoreCase = true) }.joinToString(" ").trim()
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

    /** The bundled model, copied out of the app once so whisper.cpp can open it. */
    private fun model(): File? {
        val out = File(context.noBackupFilesDir, MODEL)
        val size = runCatching { context.assets.openFd("whisper/$MODEL").use { it.length } }.getOrNull()
        if (out.exists() && (size == null || out.length() == size)) return out
        return runCatching {
            val part = File(out.path + ".part")
            context.assets.open("whisper/$MODEL").use { input -> part.outputStream().use { input.copyTo(it, 1 shl 20) } }
            part.renameTo(out)
            out
        }.getOrElse { Log.w(TAG, "No speech model in this build", it); null }
    }

    /** Sound for the glasses: the chosen Piper voice, or the phone's own voice in a build without Piper. */
    private fun say(text: String): ShortArray = speaker.speak(text) ?: builtIn(text)

    /** Plays a voice on the phone's speaker, for Settings. */
    fun preview(which: String) = worker.execute { runCatching { speaker.preview(which) }.onFailure { Log.w(TAG, "No preview", it) } }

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
        return Sound.to16k(Sound.readWav(out) ?: return ShortArray(0))
    }

    private fun loudness(pcm: ShortArray): Double {
        if (pcm.isEmpty()) return 0.0
        var sum = 0.0
        for (s in pcm) sum += s.toDouble() * s
        return sqrt(sum / pcm.size)
    }

    private companion object {
        const val TAG = "GraphiteVoice"
        const val MODEL = "ggml-base.en-q5_1.bin"
        /** Below this the recording is silence. Real speech is in the hundreds or more. */
        const val QUIET = 30.0
        /** Questions and answers kept for the next question, and how long they last without talking. */
        const val REMEMBER = 6
        const val FORGET_MS = 5 * 60_000L
        /** How long "Should I send it?" waits for an answer. */
        const val WAIT_MS = 2 * 60_000L
        const val SPOKEN = "(Asked out loud through the glasses. The answer will be read aloud: one or two short sentences, " +
            "no lists, links or symbols.)"
    }
}

/** Sound helpers for the glasses: 16 kHz, one channel, at most 12 seconds (the glasses hold 1,200 pieces of 10 ms). */
internal object Sound {
    const val RATE = 16_000
    const val LONGEST = RATE * 119 / 10

    class Wav(val samples: ShortArray, val rate: Int)

    /** Reads 16-bit PCM WAV, mixing channels down to one. */
    fun readWav(file: File): Wav? {
        val b = runCatching { file.readBytes() }.getOrNull() ?: return null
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

    /** Changes the rate to 16 kHz. */
    fun to16k(wav: Wav): ShortArray {
        if (wav.rate == RATE || wav.samples.isEmpty()) return wav.samples
        val step = wav.rate.toDouble() / RATE
        return ShortArray((wav.samples.size / step).toInt()) { n ->
            val at = n * step
            val i = at.toInt()
            val next = if (i + 1 < wav.samples.size) wav.samples[i + 1] else wav.samples[i]
            (wav.samples[i] + (next - wav.samples[i]) * (at - i)).toInt().toShort()
        }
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

    /** Where the next whole sentence ends, if one has: after . ! ? or a line break, followed by a space. */
    private fun end(): Int? {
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
        /** Drops what can't be said: markdown marks and links. */
        fun clean(s: String) = s.replace(Regex("https?://\\S+"), "a link").replace(Regex("[*_#`>|]+"), "").replace(Regex("\\s+"), " ").trim()
    }
}
