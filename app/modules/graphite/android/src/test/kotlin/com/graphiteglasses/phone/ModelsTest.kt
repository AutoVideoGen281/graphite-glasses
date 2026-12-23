package com.graphiteglasses.phone

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.net.ServerSocket
import java.nio.file.Files
import java.security.MessageDigest
import kotlin.concurrent.thread
import kotlin.random.Random

class ModelsTest {
    private val data = Random(1).nextBytes(900_000)
    private val part = Models.Part("model.onnx", data.size.toLong(), MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) })
    private val file = File(Files.createTempDirectory("models").toFile(), part.name)
    private val half = File(file.path + ".part")

    /** Answers each request in turn: how many bytes to send before hanging up, and whether it can go on from the middle. Gives back the ranges asked for. */
    private fun serve(vararg answers: Pair<Int, Boolean>, bytes: ByteArray = data, test: (String) -> Unit): List<String?> {
        val asked = mutableListOf<String?>()
        ServerSocket(0).use { server ->
            val t = thread {
                for ((most, ranges) in answers) server.accept().use { s ->
                    val lines = s.getInputStream().bufferedReader().let { r -> generateSequence { r.readLine()?.takeIf(String::isNotEmpty) }.toList() }
                    val range = lines.firstOrNull { it.startsWith("Range:", true) }?.substringAfter("bytes=")
                    asked += range
                    val from = if (ranges) range?.substringBefore("-")?.toInt() ?: 0 else 0
                    s.getOutputStream().run {
                        write("HTTP/1.1 ${if (from > 0) "206 Partial Content" else "200 OK"}\r\nContent-Length: ${bytes.size - from}\r\nConnection: close\r\n\r\n".toByteArray())
                        write(bytes, from, minOf(most, bytes.size - from))
                        flush()
                    }
                }
            }
            test("http://127.0.0.1:${server.localPort}/model.onnx")
            t.join(3_000)
        }
        return asked
    }

    @Test fun `a broken download goes on where it stopped`() {
        val told = mutableListOf<Long>()
        val asked = serve(400_000 to true, 900_000 to true) { url ->
            assertThrows(IOException::class.java) { Models.fetch(url, file, part, { false }, told::add) }
            assertFalse(file.exists())
            assertEquals(400_000, half.length())
            Models.fetch(url, file, part, { false }, told::add)
        }
        assertEquals(listOf(null, "400000-"), asked)
        assertArrayEquals(data, file.readBytes())
        assertFalse(half.exists())
        assertEquals(told.sorted(), told)
        assertEquals(part.bytes, told.last())
    }

    @Test fun `a server that starts over does not mix two copies`() {
        half.writeBytes(ByteArray(1_000))
        serve(900_000 to false) { Models.fetch(it, file, part, { false }) {} }
        assertArrayEquals(data, file.readBytes())
    }

    @Test fun `a damaged file is thrown away`() {
        val bad = data.copyOf().also { it[5] = (it[5] + 1).toByte() }
        serve(900_000 to true, bytes = bad) { url -> assertThrows(Models.Problem::class.java) { Models.fetch(url, file, part, { false }) {} } }
        assertFalse(file.exists() || half.exists())
    }

    @Test fun `stopping keeps what is here`() {
        var got = 0L
        serve(900_000 to true) { url -> assertThrows(IOException::class.java) { Models.fetch(url, file, part, { got > 0 }) { got = it } } }
        assertTrue(half.length() in 1 until part.bytes)
    }
}
