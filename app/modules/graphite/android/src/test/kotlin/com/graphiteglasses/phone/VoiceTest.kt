package com.graphiteglasses.phone

import org.junit.Assert.assertEquals
import org.junit.Test

class VoiceTest {
    @Test fun `only a plain yes or no answers "Should I send it?"`() {
        for (yes in listOf("Yes.", "Yes, send it.", "Yeah go ahead", "Send it.", "Okay.", "Sure thing")) assertEquals(yes, Connectors.Reply.YES, Connectors.reply(yes))
        for (no in listOf("No.", "Don't send it.", "Never mind.", "Cancel.", "Nope", "No, thanks.")) assertEquals(no, Connectors.Reply.NO, Connectors.reply(no))
        for (other in listOf("Yes but change it to tomorrow", "What's the weather?", "", "No. No. No. No. No. No. No.")) assertEquals(other, Connectors.Reply.OTHER, Connectors.reply(other))
    }

    @Test fun `sentences are spoken as they stream in, without marks or links`() {
        val spoken = mutableListOf<String>()
        val cut = Sentences { spoken += it }
        "Sure! The tallest mountain is Mount Everest, at about 8,849 m. Dr. Smith measured it in 2020, e.g. with GPS. **It** keeps growing by about 4 mm a year.\nSee https://example.com for more."
            .chunked(3).forEach(cut::add)
        assertEquals(1, spoken.size)
        cut.finish()
        assertEquals(
            listOf(
                "Sure! The tallest mountain is Mount Everest, at about 8,849 m. Dr. Smith measured it in 2020, e.g. with GPS.",
                "It keeps growing by about 4 mm a year. See a link for more.",
            ),
            spoken,
        )
    }
}
