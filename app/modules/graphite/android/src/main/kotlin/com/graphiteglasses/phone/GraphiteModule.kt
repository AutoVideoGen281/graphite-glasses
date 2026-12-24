package com.graphiteglasses.phone

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.browser.customtabs.CustomTabsIntent
import expo.modules.kotlin.Promise
import expo.modules.kotlin.modules.Module
import expo.modules.kotlin.modules.ModuleDefinition
import expo.modules.kotlin.records.Field
import expo.modules.kotlin.records.Record
import java.util.concurrent.CancellationException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/** Lives as long as the app, not the screen. The glasses must keep working when the screen is gone. */
internal class Phone(context: Context) {
    val gpt = ChatGPT(SafeStore(context), places(context), note = { Log.i("Graphite", it) })
    val saved = context.getSharedPreferences("graphite", Context.MODE_PRIVATE)!!
    // A stand-in for testing the screens (the code is 12345): only in builds for testing, and only after
    // adb shell run-as com.graphiteglasses.graphite touch files/fake-telegram
    val telegram: TelegramAccount =
        if ((context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0 && java.io.File(context.filesDir, "fake-telegram").exists()) FakeTelegram()
        else TDLibTelegram(context, SafeStore(context))
    val drafts = Drafts()
    val connectors = Connectors(telegram)
    val voice = Voice(context, gpt, connectors)
    val glasses = Glasses(context, voice)
    val attachments = Attachments(context)

    companion object {
        @Volatile private var one: Phone? = null
        fun get(c: Context) = one ?: synchronized(this) { one ?: Phone(c.applicationContext).also { one = it } }

        /** For testing the screens with tests/fake_openai.py: only in builds for testing, and only after
         * adb shell "run-as com.graphiteglasses.graphite sh -c 'echo http://10.0.2.2:18456 > files/fake-openai'" */
        private fun places(context: Context): ChatGPT.Places {
            if ((context.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) == 0) return ChatGPT.Places()
            val base = runCatching { java.io.File(context.filesDir, "fake-openai").readText().trim() }.getOrNull()
            if (base.isNullOrEmpty()) return ChatGPT.Places()
            return ChatGPT.Places("$base/auth", base, "$base/jwks", "$base/v1")
        }
    }
}

/** A line of the open chat, as the screens send it. */
class Line : Record {
    @Field val role: String = "user"
    @Field val text: String = ""
    @Field val files: List<ChatFile> = emptyList()
}
class ChatFile : Record {
    @Field val uri: String = ""
    @Field val kind: String = "photo"
    @Field val width: Int = 0
    @Field val height: Int = 0
    @Field val duration: Double = 0.0

    /** Only files in the app's attachments folder, found by name. */
    fun attachment(kept: Attachments): Attachment? = kept.here(uri)?.let {
        Attachment(it.path, if (kind == "video") Attachment.Kind.VIDEO else Attachment.Kind.PHOTO, width, height, Math.round(duration).toInt())
    }
}

class GraphiteModule : Module() {
    private val context get() = requireNotNull(appContext.reactContext) { "The app is closing" }
    private val phone get() = Phone.get(context)
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newCachedThreadPool()
    private val answers = ConcurrentHashMap<String, ChatGPT.Stop>()
    @Volatile private var signIn: CallbackServer? = null
    /** Counts the pages shown in the browser, and which of them brought an answer. */
    @Volatile private var pages = 0
    @Volatile private var answered = 0

    private fun glasses() = mapOf("state" to phone.glasses.state, "problem" to phone.glasses.problem)
    private fun speech() = phone.voice.run {
        mapOf("level" to speaker.level) + models.packs.values.associate {
            it.id to mapOf("state" to models.state(it.id).name.lowercase(), "done" to models.done(it.id).toDouble() / it.bytes, "mb" to (it.bytes / 1e6).roundToInt(),
                "problem" to models.problem(it.id), "slow" to speaker.slow(it.id))
        }
    }
    /** Shows the icon setIcon asked for, if it isn't showing yet. Only while the app is out of sight. */
    private fun switchIcon() {
        val look = phone.saved.getString("icon", null) ?: return
        val pm = context.packageManager
        // Samsung's app list always draws the app's main icon, so switching changes nothing there
        // and would still close the app in the background.
        if (android.os.Build.MANUFACTURER.equals("samsung", ignoreCase = true)) return
        val on = ComponentName(context, "com.graphiteglasses.graphite.Icon" + (if (look == "light") "Light" else "Dark"))
        val off = ComponentName(context, "com.graphiteglasses.graphite.Icon" + (if (look == "light") "Dark" else "Light"))
        if (pm.getComponentEnabledSetting(on) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) return
        pm.setComponentEnabledSetting(on, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
        pm.setComponentEnabledSetting(off, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
    }

    private fun account() = phone.gpt.current.let { mapOf("signedIn" to (it != null), "planOn" to (it?.planOn == true), "email" to it?.email) }

    override fun definition() = ModuleDefinition {
        Name("Graphite")
        Events("glasses", "answer", "telegram", "draft", "voice", "speech")

        OnCreate {
            main.post { phone.glasses.onChange = { sendEvent("glasses", glasses()) } }
            phone.telegram.onChange = { sendEvent("telegram", it.map()) }
            phone.voice.models.onChange = { sendEvent("speech", speech()) }
            main.post { phone.voice.onPreview = { which, ms, levels -> sendEvent("voice", mapOf("voice" to which, "ms" to ms, "levels" to levels)) } }
        }
        // Android doesn't say when the person closes the browser page. If they are back here without an answer, they did.
        OnActivityEntersForeground {
            work.execute { phone.voice.models.resume() }
            val server = signIn
            val page = pages
            if (server != null) main.postDelayed({ if (signIn === server && pages == page && answered < page) server.stop() }, 900)
        }
        OnDestroy {
            signIn?.stop()
            answers.values.forEach { it.stop() }
        }

        Function("glasses") { glasses() }
        Function("startGlasses") { main.post { phone.glasses.start() }; Unit }
        Function("stopGlasses") { main.post { phone.glasses.stop() }; Unit }

        AsyncFunction("account") { promise: Promise -> work.execute { promise.resolve(account()) } }
        Function("isSetUp") { phone.saved.getBoolean("setUp", false) }
        Function("setSetUp") { done: Boolean -> phone.saved.edit().putBoolean("setUp", done).apply() }

        Function("look") { phone.saved.getString("look", "system") }
        Function("setLook") { look: String -> phone.saved.edit().putString("look", look).apply() }
        // The glasses' voice: female or male.
        Function("voice") { phone.voice.speaker.choice }
        Function("setVoice") { which: String -> phone.voice.speaker.choice = which }
        Function("previewVoice") { which: String, level: String -> phone.voice.preview(which, level) }
        // How good the voice is: low, medium or high. The last two, and what hears the wearer, are downloads.
        Function("speech") { speech() }
        Function("setLevel") { level: String -> work.execute { phone.voice.use(level) } }
        Function("getSpeech") { id: String -> work.execute { phone.voice.models.get(id) } }
        Function("stopSpeech") { id: String -> work.execute { phone.voice.models.stop(id) } }
        Function("stopPreview") { phone.voice.stopPreview() }
        // Saved chats stay on this phone, in the app's own private folder.
        Function("chats") { java.io.File(context.filesDir, "chats.json").takeIf { it.exists() }?.readText() ?: "[]" }
        Function("saveChats") { json: String ->
            val tmp = java.io.File(context.filesDir, "chats.json.tmp")
            tmp.writeText(json)
            tmp.renameTo(java.io.File(context.filesDir, "chats.json"))
        }
        // The icon on the home screen: black for dark, white for light. Each is its own entry for the launcher.
        // Turning off the entry the app was opened from makes Android close the app, so the switch waits until
        // the person leaves the app.
        Function("setIcon") { look: String -> phone.saved.edit().putString("icon", look).apply() }
        OnActivityEntersBackground { switchIcon() }

        AsyncFunction("signIn") { promise: Promise ->
            signIn?.stop()
            val activity = appContext.currentActivity
            SignInService.start(context)
            work.execute {
                var server: CallbackServer? = null
                try {
                    server = CallbackServer(onAnswer = { answered = pages; main.post { comeBack() } })
                    signIn = server
                    phone.gpt.signIn(server) { url ->
                        pages++
                        main.post {
                            try {
                                CustomTabsIntent.Builder().setShowTitle(true).build().launchUrl(requireNotNull(activity), Uri.parse(url))
                            } catch (e: Exception) { server.stop() }
                        }
                    }
                    promise.resolve(account())
                } catch (p: ChatGPT.Problem) {
                    promise.reject(p.kind.text, p.message, null)
                } catch (e: Exception) {
                    Log.i("Graphite", "sign-in stopped: ${e.javaClass.simpleName}")
                    promise.reject("other", "Graphite couldn't finish the sign-in. Try again.", null)
                } finally {
                    server?.stop()
                    if (signIn === server) {
                        signIn = null
                        runCatching { SignInService.stop(context) }
                    }
                }
            }
        }
        Function("cancelSignIn") { signIn?.stop(); Unit }
        AsyncFunction("signOut") { promise: Promise -> work.execute { promise.resolve(phone.gpt.signOut()) } }

        Function("ask") { id: String, chat: List<Line> ->
            val stop = ChatGPT.Stop()
            answers[id] = stop
            val lines = chat.map { Attachments.Line(it.role, it.text, it.files.mapNotNull { f -> f.attachment(phone.attachments) }) }
            work.execute {
                fun tell(vararg more: Pair<String, Any?>) = sendEvent("answer", mapOf("id" to id, *more))
                try {
                    val messages = phone.attachments.messages(lines)
                    // The attachments ChatGPT may send: those of the newest question that has any.
                    val files = lines.lastOrNull { it.files.isNotEmpty() }?.files ?: emptyList()
                    val tools = phone.connectors.tools(files, aloud = false) { d ->
                        phone.drafts.add(d)
                        sendEvent("draft", draft(d, id))
                    }
                    phone.gpt.ask(messages, stop, tools) { tell("text" to it) }
                    tell("done" to true)
                } catch (e: CancellationException) {
                    tell("done" to true)
                } catch (p: ChatGPT.Problem) {
                    tell("problem" to p.kind.text, "message" to p.message)
                } catch (e: Exception) {
                    tell("problem" to "other", "message" to "Something went wrong. Try again.")
                } finally {
                    answers.remove(id)
                }
            }
        }
        Function("stopAnswer") { id: String -> answers[id]?.let { work.execute(it::stop) }; Unit }

        // Telegram
        Function("telegram") { phone.telegram.status.map() }
        Function("connectTelegram") { work.execute { phone.telegram.connect() } }
        AsyncFunction("telegramEnter") { step: String, value: String, promise: Promise -> work.execute { promise.resolve(phone.telegram.enter(step, value)) } }
        AsyncFunction("disconnectTelegram") { promise: Promise -> work.execute { phone.telegram.disconnect(); promise.resolve(null) } }
        // Only the person sends: this is what the Send button calls.
        Function("sendDraft") { id: String ->
            work.execute {
                val d = phone.drafts.take(id)
                    ?: return@execute sendEvent("draft", mapOf("id" to id, "state" to "failed", "message" to "This message expired. Ask again to send it."))
                sendEvent("draft", mapOf("id" to id, "state" to "sending"))
                try {
                    sendEvent("draft", mapOf("id" to id, "state" to if (phone.telegram.send(d)) "sent" else "queued"))
                } catch (e: Exception) {
                    // It can be tried again.
                    phone.drafts.add(d)
                    sendEvent("draft", mapOf("id" to id, "state" to "failed", "message" to ((e as? TelegramProblem)?.message ?: "Telegram didn’t send it. Try again.")))
                }
            }
        }
        Function("cancelDraft") { id: String ->
            phone.drafts.take(id)
            sendEvent("draft", mapOf("id" to id, "state" to "canceled"))
        }

        // Photos and videos attached in the chat are copied into the app's own folder, so they stay with the chat.
        AsyncFunction("keepFile") { uri: String, promise: Promise -> work.execute { promise.resolve(phone.attachments.keep(uri)?.toString()) } }
        Function("forgetFiles") { keep: List<String> -> work.execute { phone.attachments.forget(keep) } }
        Function("attachmentsFolder") { Uri.fromFile(phone.attachments.folder).toString() + "/" }
    }

    private fun draft(d: Draft, turn: String) = mapOf(
        "id" to d.id, "turn" to turn, "state" to "waiting", "to" to d.chat.name, "kind" to d.chat.kind, "text" to d.text,
        "files" to d.files.map { mapOf("uri" to Uri.fromFile(java.io.File(it.path)).toString(), "kind" to it.kind.text) },
    )

    /** Puts Graphite in front again and closes the browser page on top of it. */
    private fun comeBack() {
        val c = appContext.currentActivity ?: appContext.reactContext ?: return
        val open = c.packageManager.getLaunchIntentForPackage(c.packageName)?.component ?: return
        runCatching { c.startActivity(Intent().setComponent(open).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)) }
    }
}
