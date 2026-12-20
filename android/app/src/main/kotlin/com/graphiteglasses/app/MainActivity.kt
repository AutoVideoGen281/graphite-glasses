package com.graphiteglasses.app

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.net.Uri
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.graphiteglasses.app.link.PhoneLink
import java.nio.ByteBuffer
import java.nio.ByteOrder

enum class Step { PERMISSION, BLUETOOTH_OFF, CHOOSING, READY, CONNECTING, CONNECTED }

/** The first hardware test: press the glasses' button, hear one recorded reply. */
class MainActivity : ComponentActivity(), GlassesConnection.Listener {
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

    private lateinit var connection: GlassesConnection
    private val needed = arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
    private val askPermission = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { refresh() }
    private val askBluetooth = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { refresh() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        connection = GlassesConnection(applicationContext, testClip(), this)
        setContent { GraphiteScreen(this) }
    }

    override fun onStart() {
        super.onStart()
        refresh()
    }

    override fun onStop() {
        super.onStop()
        if (allowed()) connection.stopScan()
    }

    override fun onDestroy() {
        if (allowed()) {
            connection.stopScan()
            connection.disconnect()
        }
        super.onDestroy()
    }

    private fun allowed() = needed.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    private fun refresh() {
        if (step == Step.CONNECTING || step == Step.CONNECTED) return
        step = when {
            !allowed() -> Step.PERMISSION
            !connection.bluetoothOn -> Step.BLUETOOTH_OFF
            chosen != null -> Step.READY
            else -> Step.CHOOSING
        }
        if (step == Step.CHOOSING) connection.startScan()
    }

    fun allowBluetooth() {
        // After two refusals Android stops asking, so send the person to the app's settings.
        val asked = getPreferences(MODE_PRIVATE)
        if (asked.getBoolean("asked", false) && needed.none(::shouldShowRequestPermissionRationale)) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
        } else {
            asked.edit().putBoolean("asked", true).apply()
            askPermission.launch(needed)
        }
    }

    fun turnOnBluetooth() = askBluetooth.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE))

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
        val bytes = resources.openRawResource(R.raw.ptt_test_reply_16k).use { it.readBytes() }
        return ShortArray(bytes.size / 2).also { ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(it) }
    }
}
