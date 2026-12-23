package com.graphiteglasses.phone

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.PowerManager
import android.util.Log
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

/**
 * The speech models that are too big to ship inside the app: what hears the wearer, and the medium and high voices.
 * ios/Assets/speech/models.json lists their files, with a fixed version and checksum for each, for both phones.
 * A download goes on where it stopped, and a model is ready only once every file has been checked.
 */
internal class Models(private val context: Context) {
    class Part(val name: String, val bytes: Long, val sha256: String)
    class Pack(val id: String, val from: String, val parts: List<Part>) { val bytes = parts.sumOf { it.bytes } }
    enum class State { NONE, WIFI, LOADING, FAILED, READY }

    /** A model's state changed, or its download moved on. Called from any thread. */
    var onChange: () -> Unit = {}
    /** A model was just downloaded. Called from its download thread. */
    var onReady: (id: String) -> Unit = {}

    val packs: Map<String, Pack> = runCatching {
        val all = JSONObject(context.assets.open("speech/models.json").use { it.readBytes().decodeToString() })
        all.keys().asSequence().associateWith { id ->
            val p = all.getJSONObject(id)
            val files = p.getJSONArray("files")
            Pack(id, p.getString("from"), (0 until files.length()).map { files.getJSONObject(it).run { Part(getString("name"), getLong("bytes"), getString("sha256")) } })
        }
    }.getOrElse { Log.w(TAG, "No list of speech models", it); emptyMap() }

    private class Job { @Volatile var stopped = false; @Volatile var done = 0L }
    private val jobs = ConcurrentHashMap<String, Job>()
    private val problems = ConcurrentHashMap<String, String>()
    private val work = Executors.newCachedThreadPool { Thread(it, "speech-download") }
    private val saved = context.getSharedPreferences("graphite", Context.MODE_PRIVATE)
    private val root = File(context.noBackupFilesDir, "speech")

    /** The folder with the model's files, or null when it isn't all there. */
    fun folder(id: String): File? = File(root, id).takeIf { version(id) != null && File(it, DONE).let { f -> f.exists() && f.readText() == version(id) } }
    private fun version(id: String) = packs[id]?.parts?.joinToString("") { it.sha256.take(8) }

    fun state(id: String) = when {
        folder(id) != null -> State.READY
        jobs.containsKey(id) -> State.LOADING
        problems.containsKey(id) -> State.FAILED
        id == HEARING && wanted(id) != false && !freeNetwork() -> State.WIFI
        else -> State.NONE
    }
    fun problem(id: String) = problems[id]
    fun done(id: String) = jobs[id]?.done ?: packs[id]?.let(::have) ?: 0
    private fun have(p: Pack) = p.parts.sumOf { part -> File(root, "${p.id}/${part.name}").let { if (it.exists()) part.bytes else File(it.path + PART).length() } }

    // What the person asked for is remembered, so a download goes on after the app was closed. Null: never asked.
    private fun wanted(id: String): Boolean? = if (saved.contains("get.$id")) saved.getBoolean("get.$id", false) else null
    private val network = context.getSystemService(ConnectivityManager::class.java)
    private fun freeNetwork() = network.activeNetwork != null && !network.isActiveNetworkMetered

    /** Goes on with what was asked for, now and each time Wi-Fi comes back. */
    fun begin() {
        resume()
        network.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            private var free: Boolean? = null
            override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) {
                val now = c.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) && c.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                if (now == free) return
                free = now
                work.execute { resume() }
            }
            override fun onLost(n: Network) { free = null; onChange() }
        })
    }

    /** Goes on with what was asked for. Hearing starts by itself, but only on Wi-Fi. */
    fun resume() {
        for (id in packs.keys) if (wanted(id) == true || (id == HEARING && wanted(id) == null && freeNetwork())) start(id)
        onChange()
    }

    /** The person asked for it, so it may use mobile data. */
    fun get(id: String) { saved.edit().putBoolean("get.$id", true).apply(); start(id) }

    /** Stops the download. What is already here stays, so asking again goes on from there. */
    fun stop(id: String) {
        saved.edit().putBoolean("get.$id", false).apply()
        problems.remove(id)
        jobs.remove(id)?.stopped = true
        onChange()
    }

    private fun start(id: String) {
        val pack = packs[id] ?: return
        val job = Job()
        if (folder(id) != null || jobs.putIfAbsent(id, job) != null) return
        problems.remove(id)
        job.done = have(pack)
        onChange()
        work.execute {
            val awake = context.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "Graphite:download")
            awake.acquire(60 * 60_000L)
            // One that started by itself never moves to mobile data.
            fun allowed() = wanted(id) == true || freeNetwork()
            val why = try { load(pack, job, ::allowed); null } catch (e: Exception) {
                Log.w(TAG, "The $id download stopped", e)
                (e as? Problem)?.message ?: "The download stopped. Check your connection and try again."
            }
            if (awake.isHeld) awake.release()
            // Stopped by the person: that already told the screen.
            if (job.stopped) return@execute
            if (why != null && allowed()) problems[id] = why
            jobs.remove(id, job)
            if (why == null) onReady(id)
            onChange()
        }
    }

    private fun load(pack: Pack, job: Job, allowed: () -> Boolean) {
        val out = File(root, pack.id).apply { mkdirs() }
        if (out.usableSpace < pack.bytes - have(pack) + SPARE) throw Problem("There isn’t enough free space. It needs ${pack.bytes / 1_000_000} MB.")
        var before = 0L
        var told = 0L
        for (part in pack.parts) {
            val file = File(out, part.name)
            if (!file.exists()) {
                var tries = 0
                while (true) try {
                    fetch(pack.from + part.name, file, part, { job.stopped }) { now ->
                        job.done = before + now
                        if (job.done - told > pack.bytes / 200) { told = job.done; onChange() }
                    }
                    break
                } catch (e: IOException) {
                    // A short break in the connection isn't worth telling the person about.
                    if (job.stopped || e is Problem || ++tries > 4) throw e
                    Thread.sleep(1500L * tries)
                    if (!allowed()) throw e
                }
            }
            before += part.bytes
            job.done = before
        }
        File(out, DONE).writeText(version(pack.id)!!)
    }

    class Problem(message: String) : IOException(message)

    companion object {
        const val HEARING = "hearing"
        private const val TAG = "GraphiteVoice"
        private const val DONE = ".ready"
        private const val PART = ".part"
        private const val SPARE = 300_000_000L

        /** Downloads one file and checks it. What came before a break is kept in a .part file, and the next try asks for the rest. */
        fun fetch(url: String, file: File, part: Part, stopped: () -> Boolean, tell: (Long) -> Unit) {
            val half = File(file.path + PART)
            if (half.length() > part.bytes) half.delete()
            if (half.length() < part.bytes) {
                val c = URL(url).openConnection() as HttpURLConnection
                try {
                    c.connectTimeout = 15_000
                    c.readTimeout = 30_000
                    if (half.length() > 0) c.setRequestProperty("Range", "bytes=${half.length()}-")
                    if (c.responseCode !in 200..299) throw IOException("HTTP ${c.responseCode}")
                    // 200 means the whole file is coming again.
                    val more = c.responseCode == 206
                    var at = if (more) half.length() else 0
                    FileOutputStream(half, more).use { out ->
                        c.inputStream.use { input ->
                            val buffer = ByteArray(1 shl 18)
                            while (true) {
                                if (stopped()) throw IOException("Stopped")
                                val n = input.read(buffer)
                                if (n < 0) break
                                out.write(buffer, 0, n)
                                at += n
                                if (at > part.bytes) break
                                tell(at)
                            }
                        }
                    }
                } finally { c.disconnect() }
                if (half.length() < part.bytes) throw IOException("The connection ended early")
            }
            val sum = MessageDigest.getInstance("SHA-256")
            half.inputStream().use { input ->
                val buffer = ByteArray(1 shl 20)
                while (true) { val n = input.read(buffer); if (n < 0) break; sum.update(buffer, 0, n) }
            }
            if (sum.digest().joinToString("") { "%02x".format(it) } != part.sha256) {
                half.delete()
                throw Problem("The download was damaged. Try again.")
            }
            if (!half.renameTo(file)) throw IOException("Couldn't keep ${file.name}")
        }
    }
}
