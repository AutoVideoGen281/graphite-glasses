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

    private fun press(turn: Int, to: PhoneLink = link, pieces: Int = 3) {
        repeat(pieces) { to.receive(Message.pack(Message.VOICE, turn, it, 0, Adpcm.encode(ShortArray(160), 0))) }
        to.receive(Message.pack(Message.END, turn, pieces))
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

    @Test fun `a slow answer is asked for once and sent when it comes`() {
        var later: ((ShortArray) -> Unit)? = null
        var asked = 0
        val slow = PhoneLink(answer = { _, done -> asked++; later = done }, write = { bytes, confirm -> sent += bytes; confirms += confirm }, report = { events += it })
        slow.connected()
        press(1, slow)
        slow.confirmed()
        repeat(5) { slow.receive(Message.pack(Message.READY, 1)) }
        assertEquals(1, asked)
        assertEquals(1, sent.size)
        later!!(clip)
        assertEquals(PhoneLink.Event.REPLYING, events.last())
        assertEquals(Message.REPLY, last().type)
    }

    @Test fun `no answer cancels the turn`() {
        var later: ((ShortArray) -> Unit)? = null
        val slow = PhoneLink(answer = { _, done -> later = done }, write = { bytes, confirm -> sent += bytes; confirms += confirm }, report = { events += it })
        slow.connected()
        press(1, slow)
        slow.confirmed()
        slow.receive(Message.pack(Message.READY, 1))
        later!!(ShortArray(0))
        assertEquals(PhoneLink.Event.CANCELED, events.last())
        assertEquals(Message.CANCEL, last().type)
        assertEquals(1, last().turn)
    }

    @Test fun `an answer for a canceled turn is dropped`() {
        var later: ((ShortArray) -> Unit)? = null
        val slow = PhoneLink(answer = { _, done -> later = done }, write = { bytes, confirm -> sent += bytes; confirms += confirm }, report = { events += it })
        slow.connected()
        press(1, slow)
        slow.confirmed()
        slow.receive(Message.pack(Message.READY, 1))
        slow.receive(Message.pack(Message.CANCEL, 1))
        val before = sent.size
        later!!(clip)
        assertEquals(before, sent.size)
        assertEquals(PhoneLink.Event.CANCELED, events.last())
    }

    private val openReady = Message.pack(Message.READY, 1, body = byteArrayOf(1))

    @Test fun `open reply pieces have the same sound as a whole reply, with n = 0, then the total`() {
        link.connected()
        press(1)
        link.confirmed()
        link.receive(openReady)
        repeat(170) { link.confirmed() }
        val whole = Message.reply(clip, 1)
        val pieces = sent.map { Message.parse(it)!! }.filter { it.type == Message.REPLY }
        assertEquals(whole.size, pieces.size)
        pieces.forEachIndexed { k, m ->
            assertEquals(k, m.k)
            assertEquals(0, m.n)
            assertArrayEquals(Message.parse(whole[k])!!.body, m.body)
        }
        assertEquals(Message.REPLY_ENDS, last().type)
        assertEquals(166, last().n)
        assertEquals(listOf(0, 20, 40, 60, 80, 100, 120, 140, 160, 167), confirms.indices.filter { confirms[it] })
    }

    @Test fun `open reply pieces go out as the sound is made`() {
        var reply: PhoneLink.Reply? = null
        val streaming = PhoneLink(stream = { _, r -> reply = r }, write = { bytes, confirm -> sent += bytes; confirms += confirm }, report = { events += it })
        streaming.connected()
        press(1, streaming)
        streaming.confirmed()
        streaming.receive(openReady)
        streaming.receive(openReady)
        reply!!.add(clip.copyOfRange(0, 1000))
        repeat(10) { streaming.confirmed() }
        assertEquals(listOf(PhoneLink.Event.REPLYING), events)
        // 1000 samples make 6 whole pieces. The rest waits for more sound.
        assertEquals(7, sent.size)
        reply!!.add(clip.copyOfRange(1000, 1100))
        reply!!.end()
        repeat(10) { streaming.confirmed() }
        assertEquals(9, sent.size)
        assertEquals(Message.REPLY_ENDS, last().type)
        assertEquals(7, last().n)
        // A lull after the end: the glasses ask for piece 3 and the total again.
        streaming.receive(Message.pack(Message.REPLY_MISSING, 1, 3, 0))
        repeat(3) { streaming.confirmed() }
        assertEquals(listOf(3), sent.drop(9).map { Message.parse(it)!! }.filter { it.type == Message.REPLY }.map { it.k })
        assertEquals(Message.REPLY_ENDS, last().type)
    }

    @Test fun `old glasses get the whole reply even when it is made in parts`() {
        var reply: PhoneLink.Reply? = null
        val streaming = PhoneLink(stream = { _, r -> reply = r }, write = { bytes, confirm -> sent += bytes; confirms += confirm }, report = { events += it })
        streaming.connected()
        press(22, streaming)
        streaming.confirmed()
        streaming.receive(Message.pack(Message.READY, 22))
        reply!!.add(clip.copyOfRange(0, 5000))
        assertEquals(1, sent.size)
        reply!!.add(clip.copyOfRange(5000, clip.size))
        reply!!.end()
        repeat(170) { streaming.confirmed() }
        assertArrayEquals(File(root, "protocol/test-frames.bin").readBytes(), sent.drop(1).reduce(ByteArray::plus))
    }
}
