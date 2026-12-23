package com.graphiteglasses.app.link

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32

/** One 97-byte message. The layout is in protocol/BLUETOOTH.md. */
class Message private constructor(val type: Int, val turn: Int, val k: Int, val n: Int, val body: ByteArray) {

    /** For types 15 and 19 with n = 0, in an open reply: the gaps listed, among the first [sent] pieces. */
    fun missingOpen(sent: Int): List<Int> = when {
        type != REPLY_MISSING && type != REPLY_MISSING_ALT || n != 0 || k >= sent -> emptyList()
        body[0].toInt() and 1 == 0 -> listOf(k)
        else -> (0 until minOf(sent - k, 664)).filter { body[it / 8].toInt() shr (it % 8) and 1 == 1 }.map { k + it }
    }

    /** For types 15 and 19: which reply pieces the glasses are missing. */
    val missing: List<Int>
        get() = when {
            type != REPLY_MISSING && type != REPLY_MISSING_ALT || n !in 1..LONGEST_REPLY || k >= n -> emptyList()
            body[0].toInt() and 1 == 0 -> listOf(k)
            else -> (0 until minOf(n - k, 664)).filter { body[it / 8].toInt() shr (it % 8) and 1 == 1 }.map { k + it }
        }

    companion object {
        const val SIZE = 97
        /** In pieces of 10 ms: 5 minutes of voice, and 60 s of sound for glasses that say they can take it. Others take 12 s. */
        const val LONGEST_VOICE = 30_000
        const val LONGEST_REPLY = 6000
        const val SHORT_REPLY = 1200
        const val SERVICE = "4fee8400-0622-4841-8d74-58a84ad9ed12"
        const val FROM_GLASSES = "4fee8401-0622-4841-8d74-58a84ad9ed12"
        const val TO_GLASSES = "4fee8402-0622-4841-8d74-58a84ad9ed12"

        const val VOICE = 1
        const val PHOTO = 2
        const val REPLY = 3
        const val END = 10
        const val VOICE_MISSING = 11
        const val ACCEPTED = 13
        const val READY = 14
        const val REPLY_MISSING = 15
        const val PLAYED = 17
        const val CANCEL = 18
        const val REPLY_MISSING_ALT = 19
        /** "The open reply has n pieces." */
        const val REPLY_ENDS = 20

        private fun crc(b: ByteArray) = CRC32().apply { update(b, 0, 93) }.value.toInt()

        fun pack(type: Int, turn: Int, k: Int = 0, n: Int = 0, body: ByteArray = ByteArray(0)): ByteArray {
            require(body.size <= 83)
            val b = ByteArray(SIZE)
            ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN)
                .put(4).put(type.toByte()).putInt(turn).putShort(k.toShort()).putShort(n.toShort()).put(body)
                .putInt(93, crc(b))
            return b
        }

        fun parse(b: ByteArray): Message? {
            if (b.size != SIZE || b[0].toInt() != 4) return null
            val r = ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN)
            if (r.getInt(93) != crc(b)) return null
            return Message(b[1].toInt() and 255, r.getInt(2), r.getShort(6).toInt() and 0xffff, r.getShort(8).toInt() and 0xffff, b.copyOfRange(10, 93))
        }

        /** Pieces of an open reply, numbered from [from]: the same sound blocks as a whole reply, with n = 0. */
        fun openReply(pcm: ShortArray, turn: Int, from: Int): List<ByteArray> =
            List((pcm.size + Adpcm.SAMPLES - 1) / Adpcm.SAMPLES) { pack(REPLY, turn, from + it, 0, Adpcm.encode(pcm, it)) }

        fun reply(pcm: ShortArray, turn: Int): List<ByteArray> {
            val count = (pcm.size + Adpcm.SAMPLES - 1) / Adpcm.SAMPLES
            return List(count) { pack(REPLY, turn, it, count, Adpcm.encode(pcm, it)) }
        }
    }
}
