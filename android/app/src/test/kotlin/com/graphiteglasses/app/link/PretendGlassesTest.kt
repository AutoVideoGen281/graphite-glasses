package com.graphiteglasses.app.link

import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.TimeUnit

/** Runs this app's phone code against the real Mac program, through text instead of Bluetooth. */
class PretendGlassesTest {
    private val program = File(System.getProperty("graphite.root")!!, "simulator/build/Pretend glasses.app/Contents/MacOS/PretendGlasses")

    @Test(timeout = 30_000) fun `two presses play the clip twice, even when a piece is lost`() {
        assumeTrue("Run simulator/build.sh first", program.canExecute())
        val glasses = ProcessBuilder(program.path, "--stdio").redirectError(ProcessBuilder.Redirect.INHERIT).start()
        val out = glasses.outputStream.bufferedWriter()
        fun say(line: String) { out.write(line + "\n"); out.flush() }

        val toSend = ArrayDeque<ByteArray>()
        var played = 0
        var written = 0
        val link = PhoneLink({ clip }, { bytes, _ -> toSend += bytes }, { if (it == PhoneLink.Event.PLAYED) played++ })
        val sounds = mutableListOf<String>()
        link.connected()
        say("PRESS"); say("RELEASE")
        for (line in glasses.inputStream.bufferedReader().lineSequence()) {
            if (line.startsWith("PLAY")) sounds += line
            else link.receive(line.chunked(2).map { it.toInt(16).toByte() }.toByteArray())
            while (toSend.isNotEmpty()) {
                val bytes = toSend.removeFirst()
                if (++written != 50) say(bytes.joinToString("") { "%02x".format(it) })
                link.confirmed()
            }
            if (played == 1 && sounds.size == 1 && written < 200) { say("PRESS"); say("RELEASE"); written = 200 }
            if (played == 2) break
        }
        out.close()
        glasses.waitFor(5, TimeUnit.SECONDS)
        assertEquals(listOf("PLAY ${clip.size}", "PLAY ${clip.size}"), sounds)
    }
}
