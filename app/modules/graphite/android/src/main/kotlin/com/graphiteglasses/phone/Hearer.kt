package com.graphiteglasses.phone

import android.util.Log
import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.OfflineModelConfig
import com.k2fsa.sherpa.onnx.OfflineRecognizer
import com.k2fsa.sherpa.onnx.OfflineRecognizerConfig
import com.k2fsa.sherpa.onnx.OfflineTransducerModelConfig

/** Speech to text on the phone: NVIDIA's Parakeet v2 (English), run by sherpa-onnx. Call it from one background thread at a time. */
internal class Hearer(private val models: Models) {
    private var parakeet: OfflineRecognizer? = null

    /** Loads the model, about a second and a half. False when it isn't on the phone yet. */
    fun ready(): Boolean {
        if (parakeet != null) return true
        val at = models.folder(Models.HEARING)?.path ?: return false
        parakeet = runCatching {
            OfflineRecognizer(config = OfflineRecognizerConfig(
                featConfig = FeatureConfig(sampleRate = Sound.RATE, featureDim = 80),
                modelConfig = OfflineModelConfig(
                    transducer = OfflineTransducerModelConfig(encoder = "$at/encoder.int8.onnx", decoder = "$at/decoder.int8.onnx", joiner = "$at/joiner.int8.onnx"),
                    tokens = "$at/tokens.txt",
                    modelType = "nemo_transducer",
                    numThreads = 2,
                ),
            ))
        }.onFailure { Log.w("GraphiteVoice", "Parakeet didn't load", it) }.getOrNull()
        return parakeet != null
    }

    /** What was said in 16 kHz sound, or null when the model isn't on the phone. */
    fun hear(voice: ShortArray): String? {
        if (!ready()) return null
        val model = parakeet ?: return null
        val stream = model.createStream()
        try {
            stream.acceptWaveform(FloatArray(voice.size) { voice[it] / 32768f }, Sound.RATE)
            model.decode(stream)
            return model.getResult(stream).text.trim()
        } finally { stream.release() }
    }

    fun release() {
        parakeet?.release()
        parakeet = null
    }
}
