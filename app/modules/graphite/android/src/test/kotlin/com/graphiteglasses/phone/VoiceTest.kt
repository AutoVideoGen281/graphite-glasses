package com.graphiteglasses.phone

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

class VoiceTest {
    @Test fun `16 kHz keeps speech and drops what it cannot hold`() {
        fun loudest(hz: Double) = Sound.to16k(Sound.Wav(ShortArray(22_050) { (10_000 * sin(2 * PI * hz * it / 22_050)).toInt().toShort() }, 22_050))
            .also { assertEquals(16_000, it.size) }.slice(1_000 until 15_000).maxOf { abs(it.toInt()) }
        assertTrue(loudest(1_000.0) in 9_800..10_200)
        assertTrue(loudest(5_000.0) in 9_500..10_300)
        assertTrue("A 10 kHz tone would come back as 6 kHz", loudest(10_000.0) < 200)
    }

    @Test fun `only a plain yes or no answers "Should I send it?"`() {
        for (yes in listOf("Yes.", "Yes, send it.", "Yeah go ahead", "Send it.", "Okay.", "Sure thing")) assertEquals(yes, Connectors.Reply.YES, Connectors.reply(yes))
        for (no in listOf("No.", "Don't send it.", "Never mind.", "Cancel.", "Nope", "No, thanks.")) assertEquals(no, Connectors.Reply.NO, Connectors.reply(no))
        for (other in listOf("Yes but change it to tomorrow", "What's the weather?", "", "No. No. No. No. No. No. No.")) assertEquals(other, Connectors.Reply.OTHER, Connectors.reply(other))
    }

    /** A steady tone with silence at these seconds. */
    private fun tone(seconds: Int, vararg quiet: ClosedFloatingPointRange<Double>) =
        ShortArray(seconds * 16_000) { i -> if (quiet.any { i / 16_000.0 in it }) 0 else (8_000 * sin(i * 0.2)).toInt().toShort() }

    private fun cut(sound: ShortArray, step: Int): Pair<List<ShortArray>, ShortArray> {
        val p = Parts()
        val parts = (sound.indices step step).flatMap { p.add(sound.copyOfRange(it, minOf(it + step, sound.size))) }
        return parts to sound.copyOfRange(p.used, sound.size)
    }

    @Test fun `a long question is cut in the middle of its pauses`() {
        val sound = tone(40, 10.0..10.5, 30.0..30.5)
        val (parts, rest) = cut(sound, 160)
        assertEquals(listOf(1015, 2000), parts.map { it.size / 160 })
        assertArrayEquals(sound, parts.reduce(ShortArray::plus) + rest)
        assertTrue(cut(tone(11, 5.0..6.0), 160).first.isEmpty())
    }

    @Test fun `without a pause no part is longer than 25 seconds`() {
        val sound = tone(100)
        for (step in listOf(160, sound.size)) {
            val (parts, rest) = cut(sound, step)
            assertTrue(parts.size >= 3 && parts.all { it.size / 160 in 800..2500 } && rest.size <= 2500 * 160)
            assertArrayEquals(sound, parts.reduce(ShortArray::plus) + rest)
        }
    }

    @Test fun `sentences are spoken as they stream in, without marks or links`() {
        val spoken = mutableListOf<String>()
        val cut = Sentences { spoken += it }
        "Sure! The tallest mountain is Mount Everest, at about 8,849 m. Dr. Smith measured it in 2020, e.g. with GPS. **It** keeps growing by about 4 mm a year.\nSee https://example.com for more."
            .chunked(3).forEach(cut::add)
        assertEquals(2, spoken.size)
        cut.finish()
        assertEquals(
            listOf(
                // A long first sentence starts at a comma, but not at the one in a number.
                "Sure! The tallest mountain is Mount Everest,",
                "at about 8,849 m. Dr. Smith measured it in 2020, e.g. with GPS.",
                "It keeps growing by about 4 mm a year. See a link for more.",
            ),
            spoken,
        )
    }
}
