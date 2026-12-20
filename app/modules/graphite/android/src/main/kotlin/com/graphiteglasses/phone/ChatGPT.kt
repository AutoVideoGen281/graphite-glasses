package com.graphiteglasses.phone

import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.io.InputStream
import java.math.BigInteger
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.Signature
import java.security.spec.RSAPublicKeySpec
import java.util.Base64
import java.util.UUID
import java.util.concurrent.CancellationException

/**
 * Signing in with ChatGPT and asking questions on the person's own plan.
 * No server of ours, no API key. The rules come from developers.openai.com/siwc, "open-source apps".
 * The iPhone app has the same file in Swift. Everything here waits for the network, so never call it on the main thread.
 */
class ChatGPT(private val store: Store, private val places: Places = Places(), private val note: (String) -> Unit = {}) {
    class Places(
        val auth: String = "https://auth.openai.com/api/accounts",
        val issuer: String = "https://auth.openai.com",
        val keys: String = "https://auth.openai.com/.well-known/jwks.json",
        val api: String = "https://api.openai.com/v1",
    )

    enum class Kind(val text: String) {
        CANCELED("canceled"), DECLINED("declined"), SIGN_IN("signIn"), PLAN_OFF("planOff"), NOT_ALLOWED("notAllowed"),
        LIMIT("limit"), OFFLINE("offline"), BUSY("busy"), OTHER("other")
    }

    /** The kind and text say what the screen should do. They never carry a token. */
    class Problem(val kind: Kind, message: String = "") : Exception(message)

    data class Account(
        val email: String?, val subject: String, val clientId: String, val scopes: List<String> = emptyList(),
        val idToken: String? = null, val accessToken: String? = null, val refreshToken: String? = null, val expires: Long = 0,
    ) {
        val signedIn get() = refreshToken != null
        val planOn get() = signedIn && PLAN in scopes

        fun with(tokens: JSONObject) = copy(
            accessToken = tokens.text("access_token"),
            refreshToken = tokens.text("refresh_token") ?: refreshToken,
            expires = System.currentTimeMillis() + tokens.optLong("expires_in", 3600) * 1000,
            scopes = tokens.text("scope")?.split(" ")?.filter { it.isNotEmpty() } ?: scopes,
        )

        fun json(): String = JSONObject().put("email", email).put("subject", subject).put("clientId", clientId)
            .put("scopes", JSONArray(scopes)).put("idToken", idToken).put("accessToken", accessToken)
            .put("refreshToken", refreshToken).put("expires", expires).toString()

        override fun toString() = "Account"

        companion object {
            fun from(s: String) = JSONObject(s).run {
                val list = getJSONArray("scopes")
                Account(text("email"), getString("subject"), getString("clientId"), List(list.length()) { list.getString(it) },
                    text("idToken"), text("accessToken"), text("refreshToken"), getLong("expires"))
            }
        }
    }

    class Message(val role: String, val text: String)

    interface Store {
        fun read(name: String): String?
        fun write(name: String, value: String?)
    }

    /** Lets another thread stop an answer. */
    class Stop {
        @Volatile var stopped = false
            private set
        @Volatile internal var connection: HttpURLConnection? = null
        fun stop() {
            stopped = true
            connection?.disconnect()
        }
    }

    @Volatile private var account = store.read("account")?.let { runCatching { Account.from(it) }.getOrNull() }
    @Volatile private var model: String? = null
    private val refreshing = Any()

    val current get() = account?.takeIf { it.signedIn }

    // Signing in

    private class Refused(message: String) : Exception(message)

    /**
     * [open] shows the page in the browser. The answer comes back through [server].
     * OpenAI sometimes refuses a first sign-in (`invalid_grant`) and says to start again with the ID it just gave.
     */
    fun signIn(server: CallbackServer, open: (String) -> Unit): Account {
        val old = mutableSetOf<String>()
        // An ID belongs to one ChatGPT account, so it must never be used for the next person.
        issued = null
        store.write("client", null) // Earlier versions kept it here.
        repeat(2) {
            try {
                return tryOnce(server, open, old)
            } catch (p: Problem) {
                // Maybe someone else is signing in. OpenAI shows them an error page for the old ID, so the next try starts fresh.
                if (account?.planOn != true && p.kind != Kind.OFFLINE && p.kind != Kind.BUSY) save(null)
                throw p
            } catch (e: Refused) {
                note("sign-in try ${it + 1} was refused")
                if (server.stopped) throw Problem(Kind.CANCELED)
                if (it == 1) {
                    if (account?.planOn != true) save(null)
                    throw Problem(Kind.OTHER, "ChatGPT didn't accept this account. Graphite needs ChatGPT Plus or Pro. If you have that, log out at chatgpt.com in your browser and try again. (${e.message})")
                }
            }
        }
        throw unfinished()
    }

    /** The ID OpenAI gave this sign-in, for its second try. */
    private var issued: String? = null

    private fun tryOnce(server: CallbackServer, open: (String) -> Unit, old: MutableSet<String>): Account {
        val redirect = "http://127.0.0.1:${server.port}/auth/callback"
        val state = random()
        val nonce = random()
        val verifier = random(48)
        val known = account
        val saved = known?.clientId ?: issued

        val query = linkedMapOf(
            "client_id" to (saved ?: "dynamic_agent_client"),
            "ext_agent_host_id" to hostId(),
            "response_type" to "code",
            "redirect_uri" to redirect,
            "scope" to SCOPES,
            "resource" to places.api,
            "state" to state,
            "nonce" to nonce,
            "code_challenge_method" to "S256",
            "code_challenge" to base64(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray())),
        )
        if (saved == null) query["agent_name_hint"] = "Graphite"
        if (known != null) {
            known.idToken?.let { query["id_token_hint"] = it }
            known.email?.let { query["login_hint"] = it }
            // Only when they are signed in but haven't let Graphite use the plan yet.
            if (known.signedIn && !known.planOn) query["prompt"] = "consent"
        }
        open(places.auth + "/authorize?" + form(query))
        var reply = server.reply() ?: throw Problem(Kind.CANCELED)
        // The page from the try before this one can load again.
        while (reply["state"] in old) reply = server.reply() ?: throw Problem(Kind.CANCELED)
        old += state

        note("sign-in answer has ${reply.keys.sorted()}${reply["error"]?.let { ", error ${safe(it)}: ${safe(reply["error_description"])}" } ?: ""}")
        if (reply["state"] != state) throw Problem(Kind.OTHER, "That sign-in page was an old one. Try again.")
        reply["error"]?.let {
            throw if (it == "access_denied") Problem(Kind.DECLINED) else Problem(Kind.OTHER, "ChatGPT couldn't sign you in. Try again.")
        }
        val code = reply["code"]
        val client = saved ?: reply["client_id"]
        if (code == null || client == null || client == "dynamic_agent_client" || (reply["client_id"] ?: client) != client) throw unfinished()
        if (known == null) issued = client
        val tokens = token(mapOf(
            "grant_type" to "authorization_code", "client_id" to client, "code" to code,
            "code_verifier" to verifier, "redirect_uri" to redirect, "resource" to places.api,
        ))
        val idToken = tokens.text("id_token") ?: throw unfinished()
        val claims = checked(idToken, client, nonce)
        val subject = claims.text("sub") ?: throw unfinished()
        if (known != null && known.subject != subject) {
            save(null)
            throw Problem(Kind.OTHER, "That's a different ChatGPT account. Continue again to use it.")
        }
        val new = Account(claims.text("email"), subject, client, idToken = idToken).with(tokens)
        if (new.accessToken == null) throw unfinished()
        save(new)
        model = null
        return new
    }

    private fun unfinished() = Problem(Kind.OTHER, "ChatGPT didn't finish the sign-in. Try again.")

    /** Ends the session at OpenAI, then removes the tokens from this phone. False when OpenAI didn't confirm. */
    fun signOut(): Boolean {
        val a = account ?: return true
        val refresh = a.refreshToken ?: return true
        save(null)
        model = null
        for (wait in longArrayOf(0, 1000, 3000)) {
            Thread.sleep(wait)
            val status = runCatching {
                post(places.auth + "/oauth/revoke", mapOf("token" to refresh, "token_type_hint" to "refresh_token", "client_id" to a.clientId)).first
            }.getOrDefault(0)
            if (status == 200) return true
            if (status in 400..499) return false
        }
        return false
    }

    private fun save(a: Account?) {
        account = a
        store.write("account", a?.json())
    }

    /** Stays the same for this phone. It says nothing about the person. */
    private fun hostId() = store.read("host") ?: "urn:uuid:${UUID.randomUUID()}".also { store.write("host", it) }

    // Tokens

    /** A token that still works for a few minutes. Two questions at once share one refresh. */
    private fun accessToken(rejected: String? = null): String = synchronized(refreshing) {
        val a = account
        val refresh = a?.refreshToken ?: throw Problem(Kind.SIGN_IN)
        if (!a.planOn) throw Problem(Kind.PLAN_OFF)
        if (a.accessToken != null && a.accessToken != rejected && a.expires - System.currentTimeMillis() > 300_000) return a.accessToken
        val tokens = try {
            token(mapOf("grant_type" to "refresh_token", "client_id" to a.clientId, "refresh_token" to refresh, "resource" to places.api))
        } catch (p: Problem) {
            if (p.kind == Kind.SIGN_IN && account?.refreshToken == refresh) save(a.copy(accessToken = null, refreshToken = null, expires = 0))
            throw p
        }
        // They signed out or in again while this was on its way.
        if (account?.refreshToken != refresh) throw Problem(Kind.SIGN_IN)
        val new = a.with(tokens)
        val t = new.accessToken ?: throw Problem(Kind.BUSY)
        save(new)
        t
    }

    private fun token(fields: Map<String, String>): JSONObject {
        val (status, body) = post(places.auth + "/oauth/token", fields)
        if (status == 200) return body
        val code = body.optJSONObject("error")?.text("code") ?: body.text("error")
        note("token ${fields["grant_type"]}: $status ${why(body)}")
        // A refused refresh means the session ended. A refused code means this sign-in has to start again.
        if (code in OVER) throw if (fields["grant_type"] == "refresh_token") Problem(Kind.SIGN_IN) else Refused(safe(code))
        throw if (status >= 500) Problem(Kind.BUSY) else Problem(Kind.OTHER, "ChatGPT couldn't sign you in. Try again. (${safe(code ?: "$status")})")
    }

    private fun checked(idToken: String, client: String, nonce: String): JSONObject {
        val claims = claims(idToken, get(places.keys).second.optJSONArray("keys") ?: JSONArray())
        val audience = claims?.opt("aud").let { a -> if (a is JSONArray) List(a.length()) { a.opt(it) } else listOf(a) }
        if (claims == null || claims.text("iss") != places.issuer || client !in audience ||
            claims.optLong("exp") * 1000 < System.currentTimeMillis() - 60_000 || claims.text("nonce") != nonce
        ) {
            note("ID token refused: signed ${claims != null}, issuer ${claims?.text("iss") == places.issuer}, audience ${client in audience}, nonce ${claims?.text("nonce") == nonce}")
            throw Problem(Kind.OTHER, "Graphite couldn't confirm that sign-in. Try again.")
        }
        return claims
    }

    /** What an ID token says, or null when OpenAI's keys didn't sign it. */
    private fun claims(token: String, keys: JSONArray): JSONObject? = runCatching {
        val parts = token.split(".")
        if (parts.size != 3) return null
        val unpack = { part: String -> Base64.getUrlDecoder().decode(part) }
        val header = JSONObject(String(unpack(parts[0])))
        if (header.text("alg") != "RS256") return null
        val jwk = (0 until keys.length()).map { keys.getJSONObject(it) }.first { it.text("kid") == header.text("kid") && it.text("kty") == "RSA" }
        val key = KeyFactory.getInstance("RSA").generatePublic(RSAPublicKeySpec(BigInteger(1, unpack(jwk.getString("n"))), BigInteger(1, unpack(jwk.getString("e")))))
        val good = Signature.getInstance("SHA256withRSA").run { initVerify(key); update("${parts[0]}.${parts[1]}".toByteArray()); verify(unpack(parts[2])) }
        if (good) JSONObject(String(unpack(parts[1]))) else null
    }.getOrNull()

    // Asking

    /** Sends the chat and reports the answer piece by piece. Returns when ChatGPT says it is complete. */
    fun ask(chat: List<Message>, stop: Stop = Stop(), piece: (String) -> Unit) {
        try {
            val token = accessToken()
            if (!answer(chat, token, stop, piece, last = false)) answer(chat, accessToken(rejected = token), stop, piece, last = true)
        } catch (e: IOException) {
            throw if (stop.stopped) CancellationException() else Problem(Kind.OFFLINE)
        } catch (p: Problem) {
            throw if (stop.stopped) CancellationException() else p
        } finally {
            stop.connection?.disconnect()
        }
    }

    /** False when the token was rejected and it is worth trying a new one. */
    private fun answer(chat: List<Message>, token: String, stop: Stop, piece: (String) -> Unit, last: Boolean): Boolean {
        val body = JSONObject().put("model", chosenModel(token) ?: if (last) throw Problem(Kind.SIGN_IN) else return false)
            .put("instructions", INSTRUCTIONS)
            .put("input", JSONArray(chat.map { JSONObject().put("role", it.role).put("content", it.text) }))
            .put("store", false).put("stream", true)
        val c = connect(places.api + "/responses")
        stop.connection = c
        if (stop.stopped) throw CancellationException()
        c.requestMethod = "POST"
        c.doOutput = true
        c.setRequestProperty("Authorization", "Bearer $token")
        c.setRequestProperty("Content-Type", "application/json")
        c.setRequestProperty("Accept", "text/event-stream")
        c.outputStream.use { it.write(body.toString().toByteArray()) }
        val status = c.responseCode
        if (status == 401 && !last) return false
        if (status != 200) {
            model = null
            val error = json(c.errorStream)
            note("answer: $status ${why(error)}")
            throw problem(status, error.optJSONObject("error")?.text("code"))
        }
        c.inputStream.bufferedReader().useLines { lines ->
            for (line in lines) {
                if (!line.startsWith("data:")) continue
                val e = runCatching { JSONObject(line.substring(5)) }.getOrNull() ?: continue
                when (e.text("type")) {
                    "response.output_text.delta", "response.refusal.delta" -> e.text("delta")?.takeIf { it.isNotEmpty() && !stop.stopped }?.let(piece)
                    "response.completed" -> return true
                    "response.incomplete" -> throw Problem(Kind.OTHER, "ChatGPT stopped before the end.")
                    "response.failed" -> throw problem(0, e.optJSONObject("response")?.optJSONObject("error")?.text("code"))
                    "error" -> throw problem(0, e.text("code") ?: e.optJSONObject("error")?.text("code"))
                }
            }
        }
        throw Problem(Kind.OFFLINE)
    }

    /** OpenAI lists the models this account can use, best choice first. Null when the token was rejected. */
    private fun chosenModel(token: String): String? {
        model?.let { return it }
        val (status, body) = get(places.api + "/models", token)
        if (status == 401) return null
        if (status != 200) {
            note("models: $status ${why(body)}")
            throw problem(status, body.optJSONObject("error")?.text("code"))
        }
        val all = body.optJSONArray("models") ?: JSONArray()
        val slug = (0 until all.length()).map { all.getJSONObject(it) }.firstOrNull { it.text("visibility") == "list" }?.text("slug")
            ?: throw Problem(Kind.NOT_ALLOWED, "Your ChatGPT plan has no model that Graphite can use.")
        model = slug
        return slug
    }

    private fun problem(status: Int, code: String?) = when (code) {
        "subscription_sharing_usage_limit_exceeded" -> Problem(Kind.LIMIT)
        "subscription_sharing_user_not_eligible" -> Problem(Kind.NOT_ALLOWED, "ChatGPT doesn't allow this account to be used in Graphite.")
        "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable" -> Problem(Kind.BUSY)
        "subscription_sharing_invalid_user" -> Problem(Kind.SIGN_IN)
        else -> when {
            status == 401 -> Problem(Kind.SIGN_IN)
            status == 403 -> Problem(Kind.NOT_ALLOWED, "ChatGPT didn't allow this. It may not be available in your country or on your plan.")
            status == 429 -> Problem(Kind.LIMIT)
            status >= 500 -> Problem(Kind.BUSY)
            else -> Problem(Kind.OTHER, "ChatGPT couldn't answer that. (${code ?: status})")
        }
    }

    // Small parts

    /** OpenAI's reason, for the phone's log. */
    private fun why(body: JSONObject) = body.optJSONObject("error").let { e ->
        safe(listOfNotNull(e?.text("code") ?: body.text("error"), body.text("error_reason"), e?.text("message") ?: body.text("error_description") ?: body.text("detail")).joinToString(": "))
    }

    /** Leaves out anything that could be a key, a code or an email address. */
    private fun safe(s: String?) = (s ?: "").replace(Regex("\\S+@\\S+"), "…").replace(Regex("(?=\\S*\\d)\\S{12,}"), "…").take(300)

    private fun connect(url: String) = (URL(url).openConnection() as HttpURLConnection).apply {
        connectTimeout = 20_000
        readTimeout = 60_000
        useCaches = false
        instanceFollowRedirects = false
    }

    private fun post(url: String, fields: Map<String, String>) = exchange(connect(url).apply {
        requestMethod = "POST"
        doOutput = true
        setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
    }, form(fields))

    private fun get(url: String, token: String? = null) =
        exchange(connect(url).apply { token?.let { setRequestProperty("Authorization", "Bearer $it") } }, null)

    private fun exchange(c: HttpURLConnection, body: String?): Pair<Int, JSONObject> = try {
        body?.let { b -> c.outputStream.use { it.write(b.toByteArray()) } }
        val status = c.responseCode
        status to json(if (status < 400) c.inputStream else c.errorStream)
    } catch (e: IOException) {
        note("no connection: ${e.javaClass.simpleName}")
        throw Problem(Kind.OFFLINE)
    } finally {
        c.disconnect()
    }

    private fun json(s: InputStream?) = runCatching { JSONObject(s!!.use { String(it.readBytes()) }) }.getOrDefault(JSONObject())

    companion object {
        const val PLAN = "chatgpt.tokens.use.direct"
        const val SCOPES = "openid profile email offline_access resource.invoke $PLAN"
        const val INSTRUCTIONS = "You are the assistant in Graphite, the phone app for a pair of smart glasses. " +
            "Answer in plain text without Markdown. Keep answers short unless the person asks for more. " +
            "In this chat you only get text: you can't see photos, search the web, use other apps or remember earlier chats."
        private val OVER = setOf("invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused")

        private fun base64(b: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(b)
        private fun random(bytes: Int = 32) = base64(ByteArray(bytes).also { SecureRandom().nextBytes(it) })
        private fun form(f: Map<String, String>) = f.entries.joinToString("&") { "${it.key}=${URLEncoder.encode(it.value, "UTF-8")}" }
    }
}

private fun JSONObject.text(name: String): String? = opt(name) as? String
