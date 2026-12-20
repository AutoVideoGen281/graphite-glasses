package com.graphiteglasses.app.link

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

private val root = File(System.getProperty("graphite.root")!!)
private val clipBytes = File(root, "lukas-kit/Sources/ptt_test_reply_16k.pcm").readBytes()
internal val clip = ShortArray(clipBytes.size / 2).also { ByteBuffer.wrap(clipBytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(it) }

class LinkTest {
    private val sent = mutableListOf<ByteArray>()
    private val confirms = mutableListOf<Boolean>()
    private val events = mutableListOf<PhoneLink.Event>()
    private val link = PhoneLink({ clip }, { bytes, confirm -> sent += bytes; confirms += confirm }, { events += it })

    private fun press(turn: Int, pieces: Int = 3) {
        repeat(pieces) { link.receive(Message.pack(Message.VOICE, turn, it, 0, Adpcm.encode(ShortArray(160), 0))) }
        link.receive(Message.pack(Message.END, turn, pieces))
    }
    private fun last() = Message.parse(sent.last())!!

    @Test fun `messages are byte for byte the same as the iPhone code`() {
        val expected = File(root, "protocol/test-frames.bin").readBytes()
        assertArrayEquals(expected, Message.reply(clip, 22).reduce(ByteArray::plus))
    }

    @Test fun `the app carries the same test clip as the kit`() =
        assertArrayEquals(clipBytes, File(root, "android/app/src/main/res/raw/ptt_test_reply_16k.pcm").readBytes())

    @Test fun `damaged messages are ignored`() {
        val m = Message.pack(Message.ACCEPTED, 5, 1)
        assertTrue(Message.parse(m) != null)
        m[20] = 1
        assertEquals(null, Message.parse(m))
    }

    @Test fun `only one message waits at a time`() {
        link.connected()
        press(1)
        link.receive(Message.pack(Message.READY, 1))
        assertEquals(1, sent.size)
        link.confirmed()
        assertEquals(2, sent.size)
    }

    @Test fun `the first message, every 20th piece and the last one are confirmed`() {
        link.connected()
        press(1)
        link.confirmed()
        link.receive(Message.pack(Message.READY, 1))
        repeat(170) { link.confirmed() }
        assertEquals(167, sent.size)
        assertEquals(listOf(0, 20, 40, 60, 80, 100, 120, 140, 160, 166), confirms.indices.filter { confirms[it] })
    }

    @Test fun `a missing voice piece is asked for again`() {
        link.connected()
        link.receive(Message.pack(Message.END, 1, 2))
        assertEquals(Message.VOICE_MISSING, last().type)
    }

    @Test fun `an old turn never comes back after reconnecting`() {
        link.connected()
        press(1)
        link.confirmed()
        link.receive(Message.pack(Message.READY, 1))
        repeat(20) { link.confirmed() }
        link.disconnected()
        val before = sent.size
        link.confirmed()
        link.connected()
        link.confirmed()
        link.receive(Message.pack(Message.READY, 1))
        assertEquals(before, sent.size)
        press(2)
        assertEquals(Message.ACCEPTED, last().type)
        assertEquals(2, last().turn)
    }

    @Test fun `a canceled turn keeps its place until the last message is confirmed`() {
        link.connected()
        press(1)
        link.receive(Message.pack(Message.CANCEL, 1))
        press(1)
        press(2)
        assertEquals(1, sent.size)
        link.confirmed()
        assertEquals(2, last().turn)
        assertEquals(listOf(PhoneLink.Event.CANCELED), events)
    }

    @Test fun `turn numbers wrap around`() {
        link.connected()
        press(-1)
        link.receive(Message.pack(Message.CANCEL, -1))
        link.confirmed()
        press(1)
        assertEquals(1, last().turn)
    }
}
