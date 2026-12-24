package com.graphiteglasses.phone

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * What ChatGPT may do with Telegram: find a chat and prepare a message.
 * Preparing only holds the message for the person. Sending is up to them, so ChatGPT can't send anything on its own:
 * in the chat they tap Send, and on the glasses ([aloud]) they say yes, which the phone checks itself.
 */
class TelegramTools(
    private val account: TelegramAccount,
    /** The photos and videos of the newest question that had any. */
    private val files: List<Attachment>,
    private val aloud: Boolean = false,
    private val onDraft: (Draft) -> Unit,
) : ChatGPT.Tools {
    override val definitions = if (aloud) ALOUD else DEFINITIONS

    override val guide get() =
        "The person's Telegram is connected. To message someone, call find_telegram_chat, then prepare_telegram_message with the chat_id. " +
            "If several chats match and it isn't clear which one they mean, ask them first. " +
            "Write the message the way they asked, in their words, adding nothing. " +
            if (aloud) "They are talking through their glasses. prepare_telegram_message holds the message until they say yes, and the phone asks them. " +
                "So never ask whether to send before calling it: call prepare_telegram_message first. " +
                "Then say who it's for and read the message back, and end with exactly: Should I send it? Never say a message was sent."
            else "prepare_telegram_message only shows the message to the person: it is sent when they tap Send. " +
                "After preparing it, say in one short sentence that it's ready for them to check. Never say a message was sent. " +
                if (files.isEmpty()) "They haven't attached any photos or videos." else "They attached ${count(files)} in this chat."

    override fun run(name: String, arguments: String): String {
        val args = runCatching { JSONObject(arguments) }.getOrDefault(JSONObject())
        return try {
            when (name) {
                "find_telegram_chat" -> {
                    val query = args.optString("query").trim()
                    if (query.isEmpty()) return json("error" to "Say who to look for.")
                    val found = account.find(query)
                    JSONObject()
                        .put("chats", JSONArray(found.take(8).map { c ->
                            JSONObject().put("chat_id", c.id).put("name", c.name).put("kind", c.kind).apply { c.username?.let { put("username", "@$it") } }
                        }))
                        .put("note", if (found.isEmpty()) "Nobody matched. Ask the person for another name, @username or phone number." else "")
                        .toString()
                }
                "prepare_telegram_message" -> {
                    if (!args.has("chat_id")) return json("error" to "chat_id is missing.")
                    val id = args.optLong("chat_id")
                    val text = args.optString("text").trim()
                    val attach = if (args.optBoolean("attach")) files else emptyList()
                    if (text.isEmpty() && attach.isEmpty()) return json("error" to "The message is empty.")
                    val chat = account.chat(id)
                    onDraft(Draft(UUID.randomUUID().toString(), chat, text, attach))
                    json("status" to if (aloud) "waiting for the person to say yes" else "waiting for the person to tap Send", "to" to chat.name, "attached" to if (attach.isEmpty()) "nothing" else count(attach))
                }
                else -> json("error" to "There's no tool called $name.")
            }
        } catch (p: TelegramProblem) {
            json("error" to (p.message ?: "Telegram didn't accept that."))
        } catch (e: Exception) {
            json("error" to "Telegram didn't answer. The phone may be offline.")
        }
    }

    companion object {
        val DEFINITIONS = """
        [
          {"type": "function", "name": "find_telegram_chat", "strict": true,
           "description": "Finds people and groups in the person's Telegram by name, @username or phone number with country code. Returns their chat_id.",
           "parameters": {"type": "object", "additionalProperties": false, "required": ["query"],
             "properties": {"query": {"type": "string", "description": "A name, @username or phone number"}}}},
          {"type": "function", "name": "prepare_telegram_message", "strict": true,
           "description": "Shows a Telegram message on the person's screen with Send and Cancel. It is not sent unless they tap Send.",
           "parameters": {"type": "object", "additionalProperties": false, "required": ["chat_id", "text", "attach"],
             "properties": {
               "chat_id": {"type": "integer", "description": "From find_telegram_chat"},
               "text": {"type": "string", "description": "The message, written the way the person asked. Can be empty when only sending attachments."},
               "attach": {"type": "boolean", "description": "True to include the photos and videos the person attached in this chat"}}}}
        ]
        """.trimIndent()

        /** On the glasses: no attachments, and a spoken yes instead of Send. */
        val ALOUD = """
        [
          {"type": "function", "name": "find_telegram_chat", "strict": true,
           "description": "Finds people and groups in the person's Telegram by name, @username or phone number with country code. Returns their chat_id.",
           "parameters": {"type": "object", "additionalProperties": false, "required": ["query"],
             "properties": {"query": {"type": "string", "description": "A name, @username or phone number"}}}},
          {"type": "function", "name": "prepare_telegram_message", "strict": true,
           "description": "Holds a Telegram message until the person says yes. It is not sent unless they do.",
           "parameters": {"type": "object", "additionalProperties": false, "required": ["chat_id", "text", "attach"],
             "properties": {
               "chat_id": {"type": "integer", "description": "From find_telegram_chat"},
               "text": {"type": "string", "description": "The message, written the way the person asked"},
               "attach": {"type": "boolean", "description": "Always false: there are no attachments on the glasses"}}}}
        ]
        """.trimIndent()

        fun count(files: List<Attachment>): String {
            val photos = files.count { it.kind == Attachment.Kind.PHOTO }
            val videos = files.size - photos
            return listOfNotNull(
                if (photos > 0) "$photos photo${if (photos == 1) "" else "s"}" else null,
                if (videos > 0) "$videos video${if (videos == 1) "" else "s"}" else null,
            ).joinToString(" and ")
        }

        private fun json(vararg pairs: Pair<String, String>) = JSONObject(pairs.toMap()).toString()
    }
}

/** Messages waiting for the person. They live only while the app runs. */
class Drafts {
    private val all = ConcurrentHashMap<String, Draft>()
    fun add(d: Draft) { all[d.id] = d }
    /** Each draft can be sent or canceled once. */
    fun take(id: String): Draft? = all.remove(id)
}
