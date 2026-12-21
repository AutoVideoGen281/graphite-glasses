package com.graphiteglasses.app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.graphiteglasses.app.link.PhoneLink
import java.nio.ByteBuffer
import java.nio.ByteOrder

enum class Step { PERMISSION, BLUETOOTH_OFF, CHOOSING, READY, CONNECTING, CONNECTED }

/**
 * The first hardware test: press the glasses' button, hear one recorded reply.
 * It belongs to the app, not to the screen, so closing the screen doesn't end the connection.
 */
class GlassesModel(private val context: Context) : GlassesConnection.Listener {
    var step by mutableStateOf(Step.PERMISSION)
        private set
    val found = mutableStateListOf<FoundGlasses>()
    var chosen by mutableStateOf<FoundGlasses?>(null)
        private set
    var note by mutableStateOf("")
        private set
    var problem by mutableStateOf<String?>(null)
        private set
    var replies by mutableStateOf(0)
        private set

    // This test app always answers with Lukas's test sound.
    private val clip = testClip()
    private val connection = GlassesConnection(context, answer = { _, done -> done(clip) }, listener = this)

    private fun allowed() = NEEDED.all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    fun refresh() {
        if (step == Step.CONNECTING || step == Step.CONNECTED) return
        step = when {
            !allowed() -> Step.PERMISSION
            !connection.bluetoothOn -> Step.BLUETOOTH_OFF
            chosen != null -> Step.READY
            else -> Step.CHOOSING
        }
        if (step == Step.CHOOSING) connection.startScan()
    }

    fun stopLooking() {
        if (allowed()) connection.stopScan()
    }
    fun choose(glasses: FoundGlasses) {
        connection.stopScan()
        chosen = glasses
        replies = 0
        connect()
    }

    fun connect() {
        val glasses = chosen ?: return
        problem = null
        note = ""
        step = Step.CONNECTING
        GlassesService.start(context)
        connection.connect(glasses)
    }

    fun disconnect() = connection.disconnect()

    fun chooseAgain() {
        if (step == Step.CONNECTING || step == Step.CONNECTED) connection.disconnect()
        chosen = null
        found.clear()
        problem = null
        note = ""
        step = Step.CHOOSING
        refresh()
    }

    override fun onFound(glasses: FoundGlasses) {
        val i = found.indexOfFirst { it.address == glasses.address }
        if (i < 0) found.add(glasses) else if (found[i] != glasses) found[i] = glasses
    }

    override fun onConnected() {
        step = Step.CONNECTED
        note = "Hold the button on the glasses, then let go"
    }

    override fun onDisconnected(problem: String?) {
        note = ""
        if (chosen != null || problem != null) this.problem = problem
        step = if (chosen == null) Step.CHOOSING else Step.READY
        if (step != Step.CONNECTING) GlassesService.stop(context)
        refresh()
    }

    override fun onTurn(event: PhoneLink.Event) {
        note = when (event) {
            PhoneLink.Event.REPLYING -> "Sending the reply"
            PhoneLink.Event.PLAYED -> "Played. Press again to repeat".also { replies++ }
            PhoneLink.Event.CANCELED -> "The glasses canceled that one"
        }
    }

    private fun testClip(): ShortArray {
        val bytes = context.resources.openRawResource(R.raw.ptt_test_reply_16k).use { it.readBytes() }
        return ShortArray(bytes.size / 2).also { ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(it) }
    }

    companion object {
        val NEEDED = arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
    }
}
