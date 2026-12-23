package com.graphiteglasses.phone

import android.content.Context
import android.icu.text.MessageFormat
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import com.k2fsa.sherpa.onnx.GenerationConfig
import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsKokoroModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsSupertonicModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsVitsModelConfig
import java.io.File
import java.util.Locale

/**
 * The glasses' voice, made on the phone by sherpa-onnx: female or male, in one of three levels, as chosen in Settings.
 * Low is Piper and is inside the app. Medium is Supertonic 3 and high is Kokoro, which are downloaded first (see [Models]).
 * Call it from one background thread at a time.
 */
internal class Speaker(private val context: Context, private val models: Models) {
    private var tts: OfflineTts? = null
    private var loaded: String? = null
    private val power = context.getSystemService(PowerManager::class.java)
    private val saved = context.getSharedPreferences("graphite", Context.MODE_PRIVATE)

    /** female or male. */
    var choice: String
        get() = saved.getString("voice", FEMALE) ?: FEMALE
        set(v) { saved.edit().putString("voice", if (v == MALE) MALE else FEMALE).apply() }

    /** low, medium or high. Only one that is on the phone. */
    var level: String
        get() = saved.getString("level", LOW)?.takeIf { it == LOW || models.folder(it) != null } ?: LOW
        set(v) { if (v == LOW || models.folder(v) != null) saved.edit().putString("level", v).apply() }

    /** Making the sound takes nearly as long as saying it, or longer: this level would stop between sentences on this phone. */
    fun slow(level: String) = saved.getFloat("pace.$level", 0f) > 0.85f

    /** 16 kHz sound for the glasses, or null when this build has no voices. */
    fun speak(text: String, level: String = this.level): ShortArray? {
        // A model that doesn't load must not leave the glasses silent.
        val engine = engine(level) ?: return if (level == LOW) null else speak(text, LOW)
        val start = SystemClock.elapsedRealtime()
        // With the screen off, Android keeps apps on its slower cores. On an S25, 8 steps then take 0.75 times as long as they speak,
        // too close to a pause, and 5 steps take 0.5. More threads don't help.
        val steps = if (power.isInteractive) 8 else 5
        val audio = engine.generateWithConfig(if (level == MEDIUM) spelled(text) else text, when (level) {
            HIGH -> GenerationConfig(sid = if (choice == MALE) MICHAEL else HEART)
            MEDIUM -> GenerationConfig(sid = if (choice == MALE) MALE_1 else FEMALE_1, speed = 1.05f, numSteps = steps, extra = mapOf("lang" to "en"))
            else -> GenerationConfig()
        })
        val took = SystemClock.elapsedRealtime() - start
        val seconds = audio.samples.size / audio.sampleRate.toFloat()
        Log.i(TAG, "Spoke ${(seconds * 1000).toInt()} ms in $took ms")
        if (seconds > 1) saved.edit().putFloat("pace.$level", took / 1000f / seconds).apply()
        // Supertonic is quieter than the other two.
        val gain = if (level == MEDIUM) 1.35f else 1f
        val samples = ShortArray(audio.samples.size) { ((audio.samples[it] * gain).coerceIn(-1f, 1f) * 32767).toInt().toShort() }
        return Sound.to16k(Sound.Wav(samples, audio.sampleRate))
    }

    /** Supertonic stumbles over numbers like 8,849, so they become words. Years have no comma, and it says those well. */
    private fun spelled(text: String) = Regex("\\d{1,3}(,\\d{3})+(?!\\d)").replace(text) { words.format(arrayOf(it.value.replace(",", "").toLongOrNull() ?: return@replace it.value)) }
    private val words by lazy { MessageFormat("{0,spellout}", Locale.US) }

    /**
     * Loads the chosen voice, so the first answer doesn't wait for it. With the screen off, Android keeps apps on its slower cores.
     * Kokoro then needs four: on an S25 it takes 1.05 instead of 1.75 times as long as it speaks. With the screen on, and for the
     * other voices, four are slower than two. This is decided here and not during an answer, because loading again is a pause.
     */
    fun ready() {
        cores = if (power.isInteractive) 2 else 4
        engine(level)
    }
    private var cores = 2

    fun release() {
        tts?.release()
        tts = null
        loaded = null
    }

    private fun engine(level: String): OfflineTts? {
        // Piper has a model for each voice. The others have all their voices in one.
        val want = when (level) { LOW -> "$LOW-$choice"; HIGH -> "$HIGH-$cores"; else -> level }
        if (loaded == want) return tts
        release()
        val data = pronunciation() ?: return null
        return runCatching {
            val at = models.folder(level)?.path
            val model = when (level) {
                HIGH -> OfflineTtsModelConfig(kokoro = OfflineTtsKokoroModelConfig(model = "$at/model.onnx", voices = "$at/voices.bin", tokens = "$at/tokens.txt", lexicon = "$at/lexicon-us-en.txt", dataDir = data.path))
                MEDIUM -> OfflineTtsModelConfig(supertonic = OfflineTtsSupertonicModelConfig(
                    durationPredictor = "$at/duration_predictor.int8.onnx", textEncoder = "$at/text_encoder.int8.onnx", vectorEstimator = "$at/vector_estimator.int8.onnx",
                    vocoder = "$at/vocoder.int8.onnx", ttsJson = "$at/tts.json", unicodeIndexer = "$at/unicode_indexer.bin", voiceStyle = "$at/voice.bin"))
                else -> OfflineTtsModelConfig(vits = OfflineTtsVitsModelConfig(model = "piper/$choice/model.onnx", tokens = "piper/$choice/tokens.txt", dataDir = data.path))
            }
            OfflineTts(assetManager = if (level == LOW) context.assets else null, config = OfflineTtsConfig(model = model.apply { numThreads = if (level == HIGH) cores else 2 }))
        }.onSuccess { tts = it; loaded = want }.onFailure { Log.w(TAG, "The $want voice didn't load", it) }.getOrNull()
    }

    /** espeak-ng's English data, copied out of the app once: sherpa-onnx reads it from a folder. */
    private fun pronunciation(): File? {
        val out = File(context.noBackupFilesDir, "piper/espeak-ng-data")
        val done = File(out, ".copied")
        if (done.exists()) return out
        return runCatching {
            out.deleteRecursively()
            copy("piper/espeak-ng-data", out)
            done.createNewFile()
            out
        }.getOrElse { Log.w(TAG, "No Piper data in this build", it); null }
    }

    private fun copy(asset: String, to: File) {
        val inside = context.assets.list(asset).orEmpty()
        if (inside.isEmpty()) {
            to.parentFile?.mkdirs()
            context.assets.open(asset).use { input -> to.outputStream().use { input.copyTo(it) } }
        } else inside.forEach { copy("$asset/$it", File(to, it)) }
    }

    companion object {
        const val FEMALE = "female"
        const val MALE = "male"
        const val LOW = "low"
        const val MEDIUM = "medium"
        const val HIGH = "high"
        // Kokoro's voices "af_heart" and "am_michael", and the first of Supertonic's five female and five male voices.
        private const val HEART = 3
        private const val MICHAEL = 16
        private const val FEMALE_1 = 0
        private const val MALE_1 = 5
        private const val TAG = "GraphiteVoice"
    }
}
