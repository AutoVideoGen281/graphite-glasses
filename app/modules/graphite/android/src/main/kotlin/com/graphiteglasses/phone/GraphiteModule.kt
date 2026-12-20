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
import java.util.concurrent.CancellationException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/** Lives as long as the app, not the screen. The glasses must keep working when the screen is gone. */
internal class Phone(context: Context) {
    val gpt = ChatGPT(SafeStore(context), note = { Log.i("Graphite", it) })
    val glasses = Glasses(context)
    val saved = context.getSharedPreferences("graphite", Context.MODE_PRIVATE)!!

    companion object {
        @Volatile private var one: Phone? = null
        fun get(c: Context) = one ?: synchronized(this) { one ?: Phone(c.applicationContext).also { one = it } }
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
    private fun account() = phone.gpt.current.let { mapOf("signedIn" to (it != null), "planOn" to (it?.planOn == true), "email" to it?.email) }

    override fun definition() = ModuleDefinition {
        Name("Graphite")
        Events("glasses", "answer")

        OnCreate { main.post { phone.glasses.onChange = { sendEvent("glasses", glasses()) } } }
        // Android doesn't say when the person closes the browser page. If they are back here without an answer, they did.
        OnActivityEntersForeground {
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
        // Saved chats stay on this phone, in the app's own private folder.
        Function("chats") { java.io.File(context.filesDir, "chats.json").takeIf { it.exists() }?.readText() ?: "[]" }
        Function("saveChats") { json: String ->
            val tmp = java.io.File(context.filesDir, "chats.json.tmp")
            tmp.writeText(json)
            tmp.renameTo(java.io.File(context.filesDir, "chats.json"))
        }
        // The icon on the home screen: black for dark, white for light. Each is its own entry for the launcher.
        Function("setIcon") { look: String ->
            val pm = context.packageManager
            val on = ComponentName(context, "com.graphiteglasses.graphite.Icon" + (if (look == "light") "Light" else "Dark"))
            val off = ComponentName(context, "com.graphiteglasses.graphite.Icon" + (if (look == "light") "Dark" else "Light"))
            if (pm.getComponentEnabledSetting(on) != PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                pm.setComponentEnabledSetting(on, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
                pm.setComponentEnabledSetting(off, PackageManager.COMPONENT_ENABLED_STATE_DISABLED, PackageManager.DONT_KILL_APP)
            }
        }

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

        Function("ask") { id: String, chat: List<Map<String, String>> ->
            val stop = ChatGPT.Stop()
            answers[id] = stop
            work.execute {
                fun tell(vararg more: Pair<String, Any?>) = sendEvent("answer", mapOf("id" to id, *more))
                try {
                    phone.gpt.ask(chat.map { ChatGPT.Message(it.getValue("role"), it.getValue("text")) }, stop) { tell("text" to it) }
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
    }

    /** Puts Graphite in front again and closes the browser page on top of it. */
    private fun comeBack() {
        val c = appContext.currentActivity ?: appContext.reactContext ?: return
        val open = c.packageManager.getLaunchIntentForPackage(c.packageName)?.component ?: return
        runCatching { c.startActivity(Intent().setComponent(open).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)) }
    }
}
