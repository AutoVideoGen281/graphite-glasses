package com.graphiteglasses.phone

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.SecureRandom
import java.util.Locale
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * The person's Telegram account through TDLib, Telegram's official library. It runs on the phone and talks to
 * Telegram directly: no server of ours. Its files are encrypted with a key kept by SafeStore.
 * The app ID and key for Telegram come from the build (see app/.env.example); without them it says "unavailable".
 */
class TDLibTelegram(private val context: Context, private val store: ChatGPT.Store) : TelegramAccount {
    @Volatile override var status: TelegramStatus
        private set
    @Volatile override var onChange: ((TelegramStatus) -> Unit)? = null
    @Volatile private var client: Int? = null
    /** True while the person wants Telegram on: signing in, or signed in. */
    @Volatile private var wanted: Boolean
    private val waiting = ConcurrentHashMap<String, CompletableFuture<JSONObject>>()
    private val sending = ConcurrentHashMap<Long, CompletableFuture<Sent>>()
    /** Answers that came before anyone waited for them. */
    private val early = ConcurrentHashMap<Long, Sent>()
    private val next = AtomicInteger()
    /** Sign-in steps run one after the other, in the order TDLib gives them. */
    private val steps = Executors.newSingleThreadExecutor()
    private val saved = context.getSharedPreferences("graphite", Context.MODE_PRIVATE)
    private val app: Pair<Int, String>?
    private val folder = File(context.filesDir, "telegram")

    private sealed class Sent {
        object Done : Sent()
        object Late : Sent()
        class Failed(val why: String) : Sent()
    }

    init {
        val meta = runCatching {
            context.packageManager.getApplicationInfo(context.packageName, PackageManager.ApplicationInfoFlags.of(PackageManager.GET_META_DATA.toLong())).metaData
        }.getOrNull()
        val id = meta?.getString("graphite.telegram.api_id")?.removePrefix("id:")?.toIntOrNull()
        val hash = meta?.getString("graphite.telegram.api_hash")
        app = if (id != null && id > 0 && !hash.isNullOrEmpty()) id to hash else null
        wanted = saved.getBoolean(ON, false)
        status = TelegramStatus(if (app == null) "unavailable" else if (wanted) "starting" else "off")
        // Connected last time: pick it up again, so it works while the phone is locked.
        if (app != null && wanted) start()
    }

    private fun set(s: TelegramStatus) {
        if (s == status) return
        status = s
        onChange?.invoke(s)
    }

    override fun connect() {
        if (app == null) return
        wanted = true
        if (client == null) { set(TelegramStatus("starting")); start(); return }
        // Already running, for example after a sign-in was canceled: ask where it stands.
        steps.execute { step(call(JSONObject().put("@type", "getAuthorizationState"))) }
    }

    // TDLib

    private fun start() {
        val id = tdlib.createClientId()
        client = id
        Receiver.add(id, this)
        // Only errors. By default TDLib writes everything it does, chats included, to the app's output.
        tdlib.send(id, JSONObject().put("@type", "setLogVerbosityLevel").put("new_verbosity_level", 1).toString())
        // Any request wakes the client up. Its first update asks for the settings below.
        tdlib.send(id, JSONObject().put("@type", "getOption").put("name", "version").toString())
    }

    /** One thread reads everything TDLib says, for every client. */
    private object Receiver {
        private val clients = ConcurrentHashMap<Int, TDLibTelegram>()
        @Volatile private var thread: Thread? = null

        @Synchronized fun add(id: Int, t: TDLibTelegram) {
            clients[id] = t
            if (thread != null) return
            thread = Thread({
                while (true) {
                    val raw = tdlib.receive(10.0) ?: continue
                    val o = runCatching { JSONObject(raw) }.getOrNull() ?: continue
                    val client = o.optInt("@client_id", -1)
                    clients[client]?.heard(o)
                    if (o.optString("@type") == "updateAuthorizationState" &&
                        o.optJSONObject("authorization_state")?.optString("@type") == "authorizationStateClosed") clients.remove(client)
                }
            }, "Telegram").apply { isDaemon = true; start() }
        }
    }

    /** Sends a request and waits for its answer. TDLib answers every request, with an error if it must. */
    private fun call(request: JSONObject, seconds: Long = 60): JSONObject {
        val id = client ?: return error("Telegram isn't running")
        val extra = "r${next.incrementAndGet()}"
        val answer = CompletableFuture<JSONObject>()
        waiting[extra] = answer
        tdlib.send(id, request.put("@extra", extra).toString())
        return try { answer.get(seconds, TimeUnit.SECONDS) } catch (e: Exception) { waiting.remove(extra); error("Telegram didn't answer") }
    }

    private fun error(m: String) = JSONObject().put("@type", "error").put("message", m)
    private fun JSONObject.failed() = optString("@type") == "error"

    private fun heard(o: JSONObject) {
        o.optString("@extra").takeIf { it.isNotEmpty() }?.let { waiting.remove(it)?.complete(o)?.let { return } }
        when (o.optString("@type")) {
            "updateAuthorizationState" -> o.optJSONObject("authorization_state")?.let { s -> steps.execute { step(s) } }
            "updateMessageSendSucceeded" -> finish(o.optLong("old_message_id"), Sent.Done)
            "updateMessageSendFailed" -> finish(o.optLong("old_message_id"), Sent.Failed(why(o.optJSONObject("error")?.optString("message") ?: "")))
        }
    }

    private fun step(s: JSONObject) {
        val phone = status.phone
        when (s.optString("@type")) {
            "authorizationStateWaitTdlibParameters" -> {
                val (id, hash) = app ?: return
                folder.mkdirs()
                val r = call(JSONObject()
                    .put("@type", "setTdlibParameters")
                    .put("use_test_dc", false)
                    .put("database_directory", folder.path)
                    .put("files_directory", File(folder, "files").path)
                    .put("database_encryption_key", Base64.encodeToString(databaseKey(), Base64.NO_WRAP))
                    .put("use_file_database", true)
                    .put("use_chat_info_database", true)
                    .put("use_message_database", false)
                    .put("use_secret_chats", false)
                    .put("api_id", id)
                    .put("api_hash", hash)
                    .put("system_language_code", Locale.getDefault().language.ifEmpty { "en" })
                    .put("device_model", "Graphite glasses")
                    .put("system_version", "Android ${Build.VERSION.RELEASE}")
                    .put("application_version", runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull() ?: "0.1"))
                if (r.failed()) set(TelegramStatus("off"))
            }
            "authorizationStateWaitPhoneNumber" -> set(TelegramStatus(if (wanted) "phone" else "off"))
            "authorizationStateWaitCode" -> {
                val info = s.optJSONObject("code_info")
                val kind = info?.optJSONObject("type")?.optString("@type") ?: ""
                val by = when {
                    "TelegramMessage" in kind -> "app"
                    "Sms" in kind || "Firebase" in kind -> "sms"
                    "Call" in kind -> "call"
                    "Fragment" in kind -> "fragment"
                    else -> "app"
                }
                set(TelegramStatus("code", phone = info?.optString("phone_number")?.ifEmpty { null } ?: phone, hint = by))
            }
            "authorizationStateWaitEmailAddress" -> set(TelegramStatus("email", phone = phone))
            "authorizationStateWaitEmailCode" -> set(TelegramStatus("emailCode", phone = phone, hint = "email"))
            "authorizationStateWaitPassword" -> set(TelegramStatus("password", phone = phone, hint = s.optString("password_hint").ifEmpty { null }))
            "authorizationStateWaitRegistration" -> set(TelegramStatus("noAccount", phone = phone))
            "authorizationStateReady" -> {
                saved.edit().putBoolean(ON, true).apply()
                val me = call(JSONObject().put("@type", "getMe"))
                val name = listOf(me.optString("first_name"), me.optString("last_name")).filter { it.isNotEmpty() }.joinToString(" ")
                set(TelegramStatus("connected", name.ifEmpty { null }, me.optString("phone_number").ifEmpty { null }?.let { "+$it" }))
                // So people and groups can be found by name.
                call(JSONObject().put("@type", "loadChats").put("chat_list", JSONObject().put("@type", "chatListMain")).put("limit", 200))
            }
            "authorizationStateLoggingOut", "authorizationStateClosing" -> set(TelegramStatus("leaving"))
            "authorizationStateClosed" -> {
                client = null
                waiting.values.forEach { it.complete(error("Telegram closed")) }
                waiting.clear()
                sending.values.forEach { it.complete(Sent.Failed("Telegram closed before it was sent.")) }
                sending.clear()
                early.clear()
                if (wanted) { set(TelegramStatus("starting")); start() } else set(TelegramStatus("off"))
            }
        }
    }

    /** 32 random bytes, made once and kept encrypted by SafeStore. TDLib encrypts its files with it. */
    private fun databaseKey(): ByteArray {
        store.read("telegram-key")?.let { Base64.decode(it, Base64.NO_WRAP) }?.takeIf { it.size == 32 }?.let { return it }
        val k = ByteArray(32).also { SecureRandom().nextBytes(it) }
        store.write("telegram-key", Base64.encodeToString(k, Base64.NO_WRAP))
        return k
    }

    // Signing in

    override fun enter(step: String, value: String): String? {
        val v = value.trim()
        if (status.state != step) return "That step is over."
        val r = when (step) {
            "phone" -> {
                set(TelegramStatus("phone", phone = v))
                call(JSONObject().put("@type", "setAuthenticationPhoneNumber").put("phone_number", v))
            }
            "code" -> call(JSONObject().put("@type", "checkAuthenticationCode").put("code", v))
            "password" -> call(JSONObject().put("@type", "checkAuthenticationPassword").put("password", value))
            "email" -> call(JSONObject().put("@type", "setAuthenticationEmailAddress").put("email_address", v))
            "emailCode" -> call(JSONObject().put("@type", "checkAuthenticationEmailCode")
                .put("code", JSONObject().put("@type", "emailAddressAuthenticationCode").put("code", v)))
            else -> return "That step is over."
        }
        return if (r.failed()) why(r.optString("message")) else null
    }

    override fun disconnect() {
        wanted = false
        saved.edit().putBoolean(ON, false).apply()
        if (client == null) return set(TelegramStatus(if (app == null) "unavailable" else "off"))
        set(TelegramStatus("leaving"))
        // Signs out at Telegram and deletes what TDLib kept here. It then closes, which sets "off".
        if (call(JSONObject().put("@type", "logOut")).failed()) call(JSONObject().put("@type", "destroy"))
    }

    // Finding and sending

    override fun find(query: String): List<TelegramChat> {
        if (status.state != "connected") throw TelegramProblem("Telegram isn’t connected.")
        val ids = LinkedHashSet<Long>()
        fun add(r: JSONObject) { r.optJSONArray("chat_ids")?.let { a -> for (i in 0 until a.length()) ids += a.getLong(i) } }
        fun person(user: Long) = call(JSONObject().put("@type", "createPrivateChat").put("user_id", user).put("force", false))
            .takeIf { !it.failed() }?.optLong("id")?.let { ids += it }
        val q = query.trim()
        val digits = q.filter { it.isDigit() }
        val numberish = q.filterNot { it.isWhitespace() || it in "-()" }
        when {
            q.startsWith("+") || digits.length >= 7 && digits.length == numberish.length -> {
                val u = call(JSONObject().put("@type", "searchUserByPhoneNumber").put("phone_number", digits).put("only_local", false))
                if (!u.failed()) person(u.optLong("id"))
            }
            q.startsWith("@") -> {
                val c = call(JSONObject().put("@type", "searchPublicChat").put("username", q.drop(1)))
                if (!c.failed()) ids += c.optLong("id")
            }
            else -> {
                call(JSONObject().put("@type", "searchContacts").put("query", q).put("limit", 5)).optJSONArray("user_ids")?.let { a ->
                    for (i in 0 until a.length()) person(a.getLong(i))
                }
                add(call(JSONObject().put("@type", "searchChats").put("query", q).put("limit", 5)))
                if (ids.isEmpty()) add(call(JSONObject().put("@type", "searchChatsOnServer").put("query", q).put("limit", 5)))
            }
        }
        return ids.take(8).mapNotNull { runCatching { chat(it) }.getOrNull() }
    }

    override fun chat(id: Long): TelegramChat {
        val c = call(JSONObject().put("@type", "getChat").put("chat_id", id))
        if (c.optString("@type") != "chat") throw TelegramProblem("There’s no Telegram chat with that ID.")
        val type = c.optJSONObject("type") ?: JSONObject()
        return when (type.optString("@type")) {
            "chatTypePrivate", "chatTypeSecret" -> {
                val u = call(JSONObject().put("@type", "getUser").put("user_id", type.optLong("user_id")))
                val username = u.optJSONObject("usernames")?.optJSONArray("active_usernames")?.optString(0)?.ifEmpty { null }
                TelegramChat(id, c.optString("title"), "person", username)
            }
            "chatTypeSupergroup" -> if (type.optBoolean("is_channel")) throw TelegramProblem("That’s a channel. Graphite only sends to people and groups.")
                else TelegramChat(id, c.optString("title"), "group")
            else -> TelegramChat(id, c.optString("title"), "group")
        }
    }

    override fun send(draft: Draft): Boolean {
        if (status.state != "connected") throw TelegramProblem("Telegram isn’t connected.")
        fun words(t: String) = JSONObject().put("@type", "formattedText").put("text", t)
        val contents = draft.files.mapIndexed { i, f ->
            val file = JSONObject().put("@type", "inputFileLocal").put("path", f.path)
            val caption = words(if (i == 0) draft.text else "")
            if (f.kind == Attachment.Kind.PHOTO) {
                JSONObject().put("@type", "inputMessagePhoto").put("photo", file).put("width", f.width).put("height", f.height).put("caption", caption)
            } else {
                JSONObject().put("@type", "inputMessageVideo").put("video", file).put("duration", f.duration).put("width", f.width)
                    .put("height", f.height).put("supports_streaming", true).put("caption", caption)
            }
        }
        val r = when (contents.size) {
            0 -> call(JSONObject().put("@type", "sendMessage").put("chat_id", draft.chat.id)
                .put("input_message_content", JSONObject().put("@type", "inputMessageText").put("text", words(draft.text))))
            1 -> call(JSONObject().put("@type", "sendMessage").put("chat_id", draft.chat.id).put("input_message_content", contents[0]))
            else -> call(JSONObject().put("@type", "sendMessageAlbum").put("chat_id", draft.chat.id).put("input_message_contents", JSONArray(contents)))
        }
        if (r.failed()) throw TelegramProblem(why(r.optString("message")))
        val ids = if (r.optString("@type") == "messages") {
            val a = r.optJSONArray("messages") ?: JSONArray()
            (0 until a.length()).map { a.getJSONObject(it).optLong("id") }
        } else listOf(r.optLong("id"))
        // Each message is on its way. It counts as sent once Telegram's servers have it.
        // Without a connection TDLib keeps trying, so after a while the person is told it is still on its way.
        val wait = when {
            draft.files.any { it.kind == Attachment.Kind.VIDEO } -> 600L
            draft.files.isEmpty() -> 30L
            else -> 180L
        }
        var all = true
        for (id in ids) {
            val f = CompletableFuture<Sent>()
            sending[id] = f
            // It may have come before anyone waited for it.
            early.remove(id)?.let { sending.remove(id); f.complete(it) }
            val sent = runCatching { f.get(wait, TimeUnit.SECONDS) }.getOrElse { sending.remove(id); Sent.Late }
            when (sent) {
                is Sent.Failed -> throw TelegramProblem(sent.why)
                Sent.Late -> all = false
                Sent.Done -> {}
            }
        }
        return all
    }

    private fun finish(id: Long, s: Sent) {
        sending.remove(id)?.complete(s) ?: run { early[id] = s }
    }

    companion object {
        private const val ON = "telegram.on"
        private val tdlib by lazy { TDJson() }

        /** Telegram's error names, in words for the person. */
        fun why(m: String): String = when {
            "PHONE_NUMBER_INVALID" in m -> "That number doesn’t look right. Start with + and the country code."
            "PHONE_NUMBER_BANNED" in m -> "Telegram has blocked this number."
            "CODE_INVALID" in m -> "That code isn’t right."
            "CODE_EXPIRED" in m -> "That code has expired. Start again with your number."
            "PASSWORD_HASH_INVALID" in m -> "That password isn’t right."
            "EMAIL_INVALID" in m -> "That email address doesn’t look right."
            "Too Many Requests" in m || "FLOOD_WAIT" in m -> {
                val seconds = m.substringAfterLast(' ').toIntOrNull() ?: 0
                if (seconds > 0) "Telegram asks you to wait ${maxOf(1, seconds / 60)} min before trying again." else "Telegram asks you to wait a bit before trying again."
            }
            "CHAT_WRITE_FORBIDDEN" in m || "Have no write access" in m -> "You can’t send messages in that chat."
            "USER_IS_BLOCKED" in m || "YOU_BLOCKED_USER" in m -> "One of you has blocked the other."
            "PEER_FLOOD" in m -> "Telegram limits how many new people you can message right now."
            "PREMIUM" in m -> "That person only takes messages from Telegram Premium users or contacts."
            "Network" in m || "Connection" in m -> "Telegram couldn’t be reached. Check your connection."
            m.isEmpty() -> "Telegram didn’t accept that."
            else -> "Telegram said: $m"
        }
    }
}
