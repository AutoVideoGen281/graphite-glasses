package com.graphiteglasses.phone

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.util.Log
import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsVitsModelConfig
import java.io.File

/**
 * The glasses' voice: a Piper voice run by sherpa-onnx on the phone, female or male as chosen in Settings.
 * Call it from one background thread at a time.
 */
internal class Speaker(private val context: Context) {
    private var tts: OfflineTts? = null
    private var loaded: String? = null

    /** female or male. */
    var choice: String
        get() = saved.getString("voice", FEMALE) ?: FEMALE
        set(v) { saved.edit().putString("voice", if (v == MALE) MALE else FEMALE).apply() }

    private val saved get() = context.getSharedPreferences("graphite", Context.MODE_PRIVATE)

    /** 16 kHz sound for the glasses, or null when this build has no voices. */
    fun speak(text: String): ShortArray? {
        val engine = engine() ?: return null
        val audio = engine.generate(text, sid = 0, speed = 1.0f)
        val samples = ShortArray(audio.samples.size) { (audio.samples[it].coerceIn(-1f, 1f) * 32767).toInt().toShort() }
        return Sound.to16k(Sound.Wav(samples, audio.sampleRate))
    }

    /** Plays a short sample on the phone's own speaker, for Settings. */
    fun preview(which: String) {
        val before = choice
        choice = which
        val sound = speak("Hi, I'm the voice of your Graphite glasses.") ?: return
        if (which != before) Log.i(TAG, "Voice changed to $which")
        val track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(Sound.RATE).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(sound.size * 2)
            .build()
        track.write(sound, 0, sound.size)
        track.play()
        Thread.sleep(sound.size / 16L + 200)
        track.release()
    }

    private fun engine(): OfflineTts? {
        val want = choice
        if (loaded == want) return tts
        tts?.release()
        tts = null
        loaded = null
        val data = pronunciation() ?: return null
        return runCatching {
            OfflineTts(
                assetManager = context.assets,
                config = OfflineTtsConfig(
                    model = OfflineTtsModelConfig(
                        vits = OfflineTtsVitsModelConfig(model = "piper/$want/model.onnx", tokens = "piper/$want/tokens.txt", dataDir = data.path),
                        numThreads = 2,
                        provider = "cpu",
                    ),
                ),
            )
        }.onSuccess { tts = it; loaded = want }.onFailure { Log.w(TAG, "No Piper voice in this build", it) }.getOrNull()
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
        private const val TAG = "GraphiteVoice"
    }
}
