package com.graphiteglasses.phone

import com.graphiteglasses.phone.ChatGPT.Kind
import org.junit.AfterClass
import org.junit.Assert.*
import org.junit.Before
import org.junit.BeforeClass
import org.junit.Test
import java.net.HttpURLConnection
import java.net.ServerSocket
import java.net.URL
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/** The same checks as tests/main.swift, for Android. They use the fake OpenAI in tests/fake_openai.py. */
class ChatGPTTest {
    private class Memory : ChatGPT.Store {
        val all = java.util.concurrent.ConcurrentHashMap<String, String>()
        override fun read(name: String) = all[name]
        override fun write(name: String, value: String?) { if (value == null) all.remove(name) else all[name] = value }
    }

    private val store = Memory()
    private val places = ChatGPT.Places("$base/auth", base, "$base/jwks", "$base/v1")
    private val notes = java.util.concurrent.CopyOnWriteArrayList<String>()
    private val gpt = ChatGPT(store, places) { notes.add(it) }

    @Before fun normal() = mode()
    private fun mode(m: String = "") { URL("$base/mode?$m").readText() }
    private fun signIn(g: ChatGPT = gpt): ChatGPT.Account {
        val server = CallbackServer()
        try {
            return g.signIn(server) { url -> thread { if ((URL(url).openConnection() as HttpURLConnection).responseCode != 200) server.stop() } }
        } finally { server.stop() }
    }
    private fun ask(text: String = "Hi", g: ChatGPT = gpt) = StringBuffer().also { out -> g.ask(listOf(ChatGPT.Message("user", text))) { out.append(it) } }.toString()
    private fun fails(kind: Kind, what: String = "", work: () -> Unit) {
        try { work() } catch (p: ChatGPT.Problem) { return assertEquals(what, kind, p.kind) }
        fail("$what: nothing failed")
    }

    @Test fun badSignInsAreRefused() {
        fails(Kind.SIGN_IN) { ask() }
        mode("deny=1"); fails(Kind.DECLINED) { signIn() }
        for (m in listOf("state=old", "badsig=1", "iss=x", "nonce=x", "exp=-500")) { mode(m); fails(Kind.OTHER, m) { signIn() } }
        store.all.clear(); mode("swap=first"); assertTrue("starts again with the ID it was given", signIn().planOn)
        assertEquals(2, URL("$base/log").readText().split("/auth/oauth/token").size - 1)
        store.all.clear(); val fresh = ChatGPT(store, places) { notes.add(it) }
        mode("swap=no")
        try { signIn(fresh); fail("a refused code signed in") } catch (p: ChatGPT.Problem) {
            assertEquals(Kind.OTHER, p.kind); assertTrue(p.message!!.contains("invalid_grant"))
        }
        assertTrue(notes.any { "invalid_grant" in it }); assertFalse(notes.any { "test@example.com" in it || "c d+" in it })
        assertNull(fresh.current); assertNull(store.read("client"))
        val server = CallbackServer()
        fails(Kind.CANCELED) { fresh.signIn(server) { server.stop() } }
    }

    @Test fun planCanBeTurnedOnLater() {
        mode("noplan=1")
        assertFalse(signIn().planOn)
        fails(Kind.PLAN_OFF) { ask() }
        mode("prompt=consent")
        assertTrue(signIn().planOn)
    }

    @Test fun questionsAndAnswers() {
        assertEquals("test@example.com", signIn().email)
        assertEquals("You said: café & +1 ✓ (1) ", ask("café & +1"))
        assertTrue(ask(g = ChatGPT(store, places)).startsWith("You said"))
        mode("expire=1"); assertTrue(ask().startsWith("You said"))
    }

    @Test fun oneRefreshForManyQuestions() {
        mode("expires=1"); signIn(); mode()
        val pool = Executors.newFixedThreadPool(3)
        (1..3).map { pool.submit<String> { ask("$it") } }.forEach { assertTrue(it.get(10, TimeUnit.SECONDS).startsWith("You said")) }
        assertEquals(1, URL("$base/log").readText().split("/auth/oauth/token").size - 1)
    }

    @Test fun problemsAreNamed() {
        signIn()
        for ((m, k) in listOf("status=429&code=subscription_sharing_usage_limit_exceeded" to Kind.LIMIT, "status=403" to Kind.NOT_ALLOWED,
            "status=503" to Kind.BUSY, "failed=subscription_sharing_usage_limit_exceeded" to Kind.LIMIT, "cut=1" to Kind.OFFLINE)) {
            mode(m); fails(k, m) { ask() }
        }
    }

    private fun asked(path: String = "/v1/responses") = org.json.JSONArray(URL("$base/log").readText()).let { a -> (0 until a.length()).count { a.getString(it) == path } }

    @Test fun aLostConnectionIsTriedAgainOnce() {
        signIn()
        mode("mute=1"); assertTrue(ask().startsWith("You said")); assertEquals(2, asked())
        mode("mute=9"); fails(Kind.OFFLINE) { ask() }; assertEquals(2, asked())
        mode("cut=1"); fails(Kind.OFFLINE) { ask() }; assertEquals("it had already said something", 1, asked())
        mode("mute=9")
        val stop = ChatGPT.Stop()
        thread { Thread.sleep(500); stop.stop() }
        try { gpt.ask(listOf(ChatGPT.Message("user", "Hi")), stop) {}; fail("it went on") } catch (e: CancellationException) { }
        assertEquals(1, asked())
    }

    @Test fun theConnectionOpensEarly() {
        gpt.warm(); assertEquals("signed out", 0, asked("/v1/models"))
        signIn(); mode()
        val early = ChatGPT(store, places)
        early.warm(); early.warm(); assertEquals("once while the wearer talks", 1, asked("/v1/models"))
        assertTrue(ask(g = early).startsWith("You said")); assertEquals("the question goes straight out", 1, asked("/v1/models"))
    }

    @Test fun answersCanBeStopped() {
        signIn(); mode("slow=0.3")
        val stop = ChatGPT.Stop()
        val began = System.nanoTime()
        thread { Thread.sleep(500); stop.stop() }
        try { gpt.ask(listOf(ChatGPT.Message("user", "one two three four five six")), stop) {}; fail("it went on") } catch (e: CancellationException) { }
        assertTrue((System.nanoTime() - began) / 1e9 < 1.5)
    }

    @Test fun endedSessions() {
        mode("expires=1"); signIn()
        mode("refresh=down"); fails(Kind.BUSY) { ask() }; assertNotNull(gpt.current)
        mode("refresh=over"); fails(Kind.SIGN_IN) { ask() }; assertNull(gpt.current)
    }

    @Test fun signingOutAndSwitching() {
        signIn(); assertTrue(gpt.signOut()); assertNull(gpt.current)
        mode("sub=user-2&other=1"); assertEquals("after signing out, anyone can sign in", "user-2", signIn().subject)
        gpt.signOut(); store.write("client", "oaiapp_1")
        assertEquals("an ID left by an earlier version isn't used", "user-2", signIn().subject)
        mode("sub=user-2&expires=1"); signIn(); mode("refresh=over"); fails(Kind.SIGN_IN) { ask() }
        mode("sub=user-3&other=1"); fails(Kind.CANCELED, "someone else after a session ended") { signIn() }
        assertEquals("user-3", signIn().subject)
        mode("swap=no"); signIn2Refused(); mode("sub=user-4&other=1"); assertEquals("after two refusals", "user-4", signIn(ChatGPT(store, places)).subject)
    }

    private fun signIn2Refused() { gpt.signOut(); fails(Kind.OTHER) { signIn() } }

    @Test fun photosAndTelegram() {
        signIn()
        val seen = StringBuffer()
        gpt.ask(listOf(ChatGPT.Message("user", "what is this", listOf("data:image/jpeg;base64,AAAA")))) { seen.append(it) }
        assertTrue(seen.toString(), seen.contains("what is this +1 image"))

        val telegram = FakeTelegram()
        telegram.connect(); telegram.enter("phone", "+961 3 123456"); telegram.enter("code", "12345")
        assertEquals("connected", telegram.status.state)
        val drafts = java.util.concurrent.CopyOnWriteArrayList<Draft>()
        val video = Attachment("/tmp/v.mp4", Attachment.Kind.VIDEO, 720, 1280, 4)
        val tools = TelegramTools(telegram, listOf(video)) { drafts += it }
        val told = StringBuffer()
        gpt.ask(listOf(ChatGPT.Message("user", "tell Sara saying I'm running late")), tools = tools) { told.append(it) }
        assertEquals("Sara Haddad", drafts.single().chat.name)
        assertEquals("I'm running late", drafts.single().text)
        assertTrue("nothing attached unless asked", drafts.single().files.isEmpty())
        assertTrue("ChatGPT sends nothing", telegram.sent.isEmpty())
        assertTrue(told.toString(), told.startsWith("Looking.\n\nDone:") && "waiting for the person to tap Send" in told)

        gpt.ask(listOf(ChatGPT.Message("user", "send it to Family saying look", listOf("data:image/jpeg;base64,AAAA"))), tools = tools) {}
        assertEquals("group", drafts[1].chat.kind)
        assertEquals(listOf(video), drafts[1].files)
        val nobody = StringBuffer()
        gpt.ask(listOf(ChatGPT.Message("user", "send it to Zed saying hi")), tools = tools) { nobody.append(it) }
        assertTrue(drafts.size == 2 && "Nobody matched" in nobody)
        mode("loop=1"); fails(Kind.OTHER, "a tool loop that never ends") { gpt.ask(listOf(ChatGPT.Message("user", "x")), tools = tools) {} }

        val waiting = Drafts(); waiting.add(drafts[0])
        assertNotNull(waiting.take(drafts[0].id)); assertNull("only once", waiting.take(drafts[0].id))
        assertTrue(telegram.send(drafts[0])); assertEquals(1, telegram.sent.size)
        assertEquals("That step is over.", telegram.enter("phone", "1"))
        telegram.disconnect(); assertEquals("off", telegram.status.state)
        val off = tools.run("find_telegram_chat", """{"query":"Sara"}""")
        assertEquals("Telegram isn’t connected.", org.json.JSONObject(off).getString("error"))
    }

    companion object {
        private lateinit var base: String
        private lateinit var server: Process
        @BeforeClass @JvmStatic fun start() {
            val port = ServerSocket(0).use { it.localPort }
            base = "http://127.0.0.1:$port"
            server = ProcessBuilder("python3", System.getProperty("graphite.tests") + "/fake_openai.py", "$port").inheritIO().start()
            repeat(100) { if (runCatching { URL("$base/log").readText() }.isSuccess) return; Thread.sleep(100) }
        }
        @AfterClass @JvmStatic fun stop() { server.destroy() }
    }
}
