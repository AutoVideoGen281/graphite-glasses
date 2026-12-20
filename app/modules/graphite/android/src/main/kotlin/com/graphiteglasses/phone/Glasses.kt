package com.graphiteglasses.phone

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import com.graphiteglasses.app.FoundGlasses
import com.graphiteglasses.app.GlassesConnection
import com.graphiteglasses.app.link.PhoneLink
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Finds the glasses, connects, and connects again when the link is lost. Call it on the main thread. */
class Glasses(private val context: Context) : GlassesConnection.Listener {
    var state = "off"
        private set
    var problem: String? = null
        private set
    var onChange: (() -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())
    private val connection by lazy { GlassesConnection(context, testClip(), this) }
    private var wanted = false
    private val again = Runnable { look() }

    private val bluetooth = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            if (!wanted) return
            when (i.getIntExtra(BluetoothAdapter.EXTRA_STATE, 0)) {
                BluetoothAdapter.STATE_ON -> look()
                BluetoothAdapter.STATE_OFF -> set("off", "Turn on Bluetooth")
            }
        }
    }

    fun start() {
        if (wanted && state != "off") return
        if (NEEDED.any { context.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }) return set("blocked", "Allow Graphite to find nearby devices")
        if (!wanted) context.registerReceiver(bluetooth, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED))
        wanted = true
        GlassesService.start(context)
        look()
    }

    fun stop() {
        if (!wanted) return
        wanted = false
        main.removeCallbacks(again)
        context.unregisterReceiver(bluetooth)
        connection.stopScan()
        connection.disconnect()
        GlassesService.stop(context)
        set("off", null)
    }

    private fun look() {
        main.removeCallbacks(again)
        if (!wanted || state == "connecting" || state == "connected") return
        if (!connection.bluetoothOn) return set("off", "Turn on Bluetooth")
        set("looking", null)
        connection.startScan()
    }

    private fun set(s: String, why: String?) {
        if (s == state && why == problem) return
        state = s
        problem = why
        onChange?.invoke()
    }

    override fun onFound(glasses: FoundGlasses) {
        if (!wanted || state != "looking") return
        set("connecting", null)
        connection.connect(glasses)
    }

    override fun onConnected() = set("connected", null)

    override fun onDisconnected(problem: String?) {
        if (!wanted) return
        if (!connection.bluetoothOn) return set("off", "Turn on Bluetooth")
        set("looking", problem)
        // Android blocks an app that starts looking more than five times in half a minute.
        main.postDelayed(again, 7_000.takeIf { problem == "Couldn't search for glasses" }?.toLong() ?: 1_500)
    }

    override fun onTurn(event: PhoneLink.Event) = Unit

    /** Until speech works, the glasses' button still plays Lukas's test sound. */
    private fun testClip(): ShortArray {
        val bytes = context.resources.openRawResource(R.raw.ptt_test_reply_16k).use { it.readBytes() }
        return ShortArray(bytes.size / 2).also { ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(it) }
    }

    companion object {
        val NEEDED = arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
    }
}
