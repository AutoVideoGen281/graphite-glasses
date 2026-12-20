package com.graphiteglasses.app.link

import kotlin.math.abs

/** Sound pieces: 160 samples in 83 bytes. Same results as lukas-kit's Swift code. */
object Adpcm {
    const val SAMPLES = 160
    const val BYTES = 83

    private val steps = intArrayOf(
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107,
        118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963,
        1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894,
        6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
    )
    private val offsets = intArrayOf(-1, -1, -1, -1, 2, 4, 6, 8)

    /** Encodes piece [k] of [pcm]. Missing samples at the end are silence. */
    fun encode(pcm: ShortArray, k: Int): ByteArray {
        fun sample(j: Int) = pcm.getOrElse(SAMPLES * k + j) { 0 }.toInt()
        var p = sample(0)
        var index = 0
        while (index < 88 && steps[index] < abs(sample(1) - p)) index++
        val out = ByteArray(BYTES)
        out[0] = p.toByte()
        out[1] = (p shr 8).toByte()
        out[2] = index.toByte()
        for (j in 1 until SAMPLES) {
            val delta = sample(j) - p
            var code = if (delta < 0) 8 else 0
            var rest = abs(delta)
            var step = steps[index]
            var change = step shr 3
            for (bit in intArrayOf(4, 2, 1)) {
                if (rest >= step) {
                    rest -= step
                    code = code or bit
                    change += step
                }
                step = step shr 1
            }
            p = (p + if (code < 8) change else -change).coerceIn(-32768, 32767)
            index = (index + offsets[code and 7]).coerceIn(0, 88)
            val at = 3 + (j - 1) / 2
            out[at] = (out[at].toInt() or (code shl if (j % 2 == 1) 0 else 4)).toByte()
        }
        return out
    }

    /** Null when the piece is damaged. */
    fun decode(piece: ByteArray): ShortArray? {
        if (piece.size != BYTES) return null
        var index = piece[2].toInt() and 255
        if (index > 88 || piece[82].toInt() and 0xf0 != 0) return null
        var p = (piece[0].toInt() and 255) or (piece[1].toInt() shl 8)
        val out = ShortArray(SAMPLES)
        out[0] = p.toShort()
        for (n in 1 until SAMPLES) {
            val v = piece[3 + (n - 1) / 2].toInt() and 255
            val code = if (n % 2 == 1) v and 15 else v shr 4
            val step = steps[index]
            var d = step shr 3
            if (code and 4 != 0) d += step
            if (code and 2 != 0) d += step shr 1
            if (code and 1 != 0) d += step shr 2
            p = (p + if (code < 8) d else -d).coerceIn(-32768, 32767)
            index = (index + offsets[code and 7]).coerceIn(0, 88)
            out[n] = p.toShort()
        }
        return out
    }
}
