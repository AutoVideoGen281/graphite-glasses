package com.graphiteglasses.phone

// The person's own Telegram account. TDLib.kt is the real one; FakeTelegram is for tests.
// The iPhone app has the same files in Swift. Everything here may wait for the network: never call it on the main thread.

/** A photo or video the person attached in the chat, kept in the app's own folder. */
data class Attachment(val path: String, val kind: Kind, val width: Int = 0, val height: Int = 0, val duration: Int = 0) {
    enum class Kind(val text: String) { PHOTO("photo"), VIDEO("video") }
}

/** [kind] is "person" or "group". */
data class TelegramChat(val id: Long, val name: String, val kind: String, val username: String? = null)

/** A message waiting for the person to tap Send. ChatGPT can make one but never send it. */
class Draft(val id: String, val chat: TelegramChat, val text: String, val files: List<Attachment>)

/**
 * What the Telegram screen shows. [state] is one of: unavailable, off, starting, phone, code, password,
 * email, emailCode, noAccount, connected, leaving. [hint] is the cloud password's hint, or where a code was sent.
 */
data class TelegramStatus(val state: String, val name: String? = null, val phone: String? = null, val hint: String? = null) {
    fun map() = mapOf("state" to state, "name" to name, "phone" to phone, "hint" to hint)
}

/** Said to the person as it is. */
class TelegramProblem(message: String) : Exception(message)

interface TelegramAccount {
    val status: TelegramStatus
    var onChange: ((TelegramStatus) -> Unit)?
    /** Starts signing in, or picks up the account from last time. */
    fun connect()
    /** Answers the step the status asks for: phone, code, password, email or emailCode. Returns a problem to show. */
    fun enter(step: String, value: String): String?
    /** Signs out and forgets everything Telegram kept on this phone. */
    fun disconnect()
    /** People and groups that match a name, @username or phone number. Channels are left out. */
    fun find(query: String): List<TelegramChat>
    fun chat(id: Long): TelegramChat
    /**
     * True once Telegram's servers have the message. False when it is still on its way after a while,
     * for example without a connection: Telegram keeps trying.
     */
    fun send(draft: Draft): Boolean
}

/** Pretends to be Telegram. The code is 12345. Numbers with 999 in them also ask for the password "secret". */
class FakeTelegram : TelegramAccount {
    @Volatile override var status = TelegramStatus("off")
        private set
    @Volatile override var onChange: ((TelegramStatus) -> Unit)? = null
    val sent = java.util.concurrent.CopyOnWriteArrayList<Draft>()
    private val newNumber = TelegramChat(104, "New Number", "person")
    private val chats = listOf(
        TelegramChat(101, "Sara Haddad", "person", "sarah"),
        TelegramChat(102, "Sara Khoury", "person"),
        TelegramChat(-103, "Family", "group"),
    )

    private fun set(s: TelegramStatus) { status = s; onChange?.invoke(s) }

    override fun connect() { if (status.state == "off") set(TelegramStatus("phone")) }

    override fun enter(step: String, value: String): String? {
        Thread.sleep(300)
        val s = status
        if (step != s.state) return "That step is over."
        when (step) {
            "phone" -> {
                if (value.count { it.isDigit() } < 8) return "That number doesn’t look right. Start with + and the country code."
                set(TelegramStatus("code", phone = value, hint = "app"))
            }
            "code" -> {
                if (value != "12345") return "That code isn’t right."
                set(if (s.phone?.contains("999") == true) TelegramStatus("password", phone = s.phone, hint = "pet’s name")
                    else TelegramStatus("connected", "Test Person", s.phone))
            }
            "password" -> {
                if (value != "secret") return "That password isn’t right."
                set(TelegramStatus("connected", "Test Person", s.phone))
            }
            else -> return "That step is over."
        }
        return null
    }

    override fun disconnect() = set(TelegramStatus("off"))

    override fun find(query: String): List<TelegramChat> {
        if (status.state != "connected") throw TelegramProblem("Telegram isn’t connected.")
        val q = query.lowercase().trim('@', ' ')
        if (q.startsWith("+") || q.count { it.isDigit() } >= 8) return listOf(newNumber)
        return chats.filter { it.name.lowercase().contains(q) || it.username == q }
    }

    override fun chat(id: Long) = (chats + newNumber).firstOrNull { it.id == id } ?: throw TelegramProblem("There’s no chat with that ID.")

    override fun send(draft: Draft): Boolean {
        Thread.sleep(600)
        if ("fail" in draft.text) throw TelegramProblem("Telegram didn’t accept it.")
        sent += draft
        return "slow" !in draft.text
    }
}
