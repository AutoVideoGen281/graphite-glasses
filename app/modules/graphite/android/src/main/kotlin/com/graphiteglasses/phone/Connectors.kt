package com.graphiteglasses.phone

import org.json.JSONArray

/**
 * Every connector ChatGPT can use, in the chat and from the glasses. A new connector adds its tools in [tools].
 *
 * A connector never acts on its own. What it prepares is an [Action] that happens only when the person says so:
 * a tap on Send in the chat, or a spoken "yes" on the glasses, checked on the phone (see [Reply]).
 */
internal class Connectors(private val telegram: TelegramAccount) {
    /**
     * The tools of every connected connector, or null when none is connected.
     * [aloud] is true on the glasses: tools then ask for a spoken yes instead of showing Send and Cancel.
     */
    fun tools(files: List<Attachment>, aloud: Boolean, onDraft: (Draft) -> Unit): ChatGPT.Tools? {
        val parts = buildList {
            if (telegram.status.state == "connected") add(TelegramTools(telegram, files, aloud, onDraft))
        }
        return if (parts.isEmpty()) null else Joined(parts)
    }

    /** Something a connector prepared, waiting for the person's OK. */
    interface Action {
        /** What it does, read aloud with the question "Should I send it?". */
        val spoken: String
        /** Does it, and says how it went. Called only after the person said yes. */
        fun perform(): String
    }

    /** A Telegram message as an [Action]. */
    inner class Message(private val draft: Draft) : Action {
        override val spoken = "a Telegram message to ${draft.chat.name}"
        override fun perform(): String = try {
            if (telegram.send(draft)) "Sent to ${draft.chat.name}." else "It will send when the phone is back online."
        } catch (e: Exception) {
            (e as? TelegramProblem)?.message ?: "Telegram didn't send it. Try again."
        }
    }

    /** Several connectors' tools as one: ChatGPT sees them all, and each call goes to the one that has the tool. */
    private class Joined(private val parts: List<ChatGPT.Tools>) : ChatGPT.Tools {
        private val owner = parts.flatMap { p -> names(p).map { it to p } }.toMap()
        override val definitions = JSONArray().apply { parts.forEach { p -> JSONArray(p.definitions).let { a -> for (i in 0 until a.length()) put(a.get(i)) } } }.toString()
        override val guide get() = parts.joinToString("\n\n") { it.guide }
        override fun run(name: String, arguments: String) =
            owner[name]?.run(name, arguments) ?: org.json.JSONObject().put("error", "There's no tool called $name.").toString()

        private fun names(p: ChatGPT.Tools) = JSONArray(p.definitions).let { a -> (0 until a.length()).map { a.getJSONObject(it).getString("name") } }
    }

    /** How the person answered "Should I send it?". */
    enum class Reply { YES, NO, OTHER }

    companion object {
        private val YES = setOf("yes", "yeah", "yep", "yup", "sure", "ok", "okay", "send", "go", "do", "correct", "right", "please", "it", "now", "ahead", "that", "thats", "fine", "thing")
        private val NO = setOf("no", "nope", "nah", "cancel", "dont", "stop", "never", "mind", "not", "forget", "it", "send", "that", "please", "thanks")
        private val STARTS_YES = setOf("yes", "yeah", "yep", "yup", "sure", "ok", "okay", "send", "go", "do", "correct")
        private val STARTS_NO = setOf("no", "nope", "nah", "cancel", "dont", "stop", "never", "forget")

        /** Only a short, plain yes or no counts. Anything else is a new question, and the action is dropped. */
        fun reply(heard: String): Reply {
            val words = heard.lowercase().replace("'", "").split(Regex("[^a-z]+")).filter { it.isNotEmpty() }
            if (words.isEmpty() || words.size > 6) return Reply.OTHER
            if (words.first() in STARTS_NO && words.all { it in NO }) return Reply.NO
            if (words.first() in STARTS_YES && words.all { it in YES }) return Reply.YES
            return Reply.OTHER
        }
    }
}
