package com.graphiteglasses.phone

/** Speech to text on the phone with whisper.cpp. Not thread safe: one model, one caller at a time. */
internal class Whisper private constructor(private var handle: Long) : AutoCloseable {
    /** 16 kHz mono 16-bit sound. Null if it failed. */
    fun transcribe(pcm: ShortArray, threads: Int = 4, margin: Float = 1f, fallback: Boolean = true): String? =
        transcribe(handle, FloatArray(pcm.size) { pcm[it] / 32768f }, threads, margin, fallback)?.trim()

    override fun close() { free(handle); handle = 0 }

    companion object {
        init { System.loadLibrary("graphite_whisper") }
        fun open(model: java.io.File): Whisper? = load(model.path).takeIf { it != 0L }?.let { Whisper(it) }
        @JvmStatic private external fun load(path: String): Long
        @JvmStatic private external fun free(handle: Long)
        @JvmStatic private external fun transcribe(handle: Long, samples: FloatArray, threads: Int, margin: Float, fallback: Boolean): String?
    }
}
