package com.graphiteglasses.phone

import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.concurrent.ArrayBlockingQueue
import kotlin.concurrent.thread

/** A tiny web server that only this phone can reach. The browser brings the sign-in answer here. */
class CallbackServer(private val page: String = PAGE, private val onAnswer: () -> Unit = {}) {
    private val socket = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
    private val answer = ArrayBlockingQueue<Map<String, String>>(1)
    val port get() = socket.localPort
    @Volatile var stopped = false
        private set

    init {
        thread(name = "callback", isDaemon = true) {
            while (!socket.isClosed) runCatching { socket.accept() }.getOrNull()?.let { s -> thread(isDaemon = true) { s.use { runCatching { serve(it) } } } }
        }
    }

    /** Waits for the answer. Null when [stop] was called first. */
    fun reply(): Map<String, String>? = answer.take().ifEmpty { null }

    fun stop() {
        stopped = true
        answer.offer(emptyMap())
        // Let the last page finish loading.
        thread(isDaemon = true) { Thread.sleep(500); socket.close() }
    }

    private fun serve(s: Socket) {
        s.soTimeout = 10_000
        val input = s.getInputStream().bufferedReader()
        val words = input.readLine()?.split(" ") ?: return
        while (!input.readLine().isNullOrEmpty()) Unit
        val target = words.getOrNull(1) ?: return
        val good = words[0] == "GET" && target.substringBefore("?") == "/auth/callback"
        val body = (if (good) page else "").toByteArray()
        val head = "HTTP/1.1 ${if (good) "200 OK" else "404 Not Found"}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: ${body.size}\r\n" +
            "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
        s.getOutputStream().run { write(head.toByteArray()); write(body); flush() }
        if (!good) return
        val got = target.substringAfter("?", "").split("&").filter { "=" in it }
            .associate { URLDecoder.decode(it.substringBefore("="), "UTF-8") to URLDecoder.decode(it.substringAfter("="), "UTF-8") }
        if (got.isNotEmpty() && answer.offer(got)) onAnswer()
    }

    companion object {
        const val PAGE = "<!doctype html><html lang=\"en\"><meta name=\"viewport\" content=\"width=device-width\"><title>Graphite</title>" +
            "<style>:root{color-scheme:light dark}body{font:500 22px/1.3 sans-serif;margin:0;height:80vh;display:grid;place-items:center}</style>" +
            "<p>Done. You can go back to Graphite</p></html>"
    }
}
