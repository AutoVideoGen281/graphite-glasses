package com.graphiteglasses.app

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import com.graphiteglasses.app.link.Message
import com.graphiteglasses.app.link.PhoneLink
import java.util.UUID

data class FoundGlasses(val address: String, val name: String)

/**
 * Finds the glasses and keeps one Bluetooth connection to them. Everything runs on the main thread.
 * GlassesService keeps it alive while the app is in the background or the phone is locked.
 * The screen asks for the Bluetooth permissions before it calls anything here.
 */
@SuppressLint("MissingPermission")
class GlassesConnection(
    private val context: Context,
    /** Gets the wearer's voice and gives the sound to play, on the main thread, as it is made. */
    stream: (ShortArray, PhoneLink.Reply) -> Unit,
    private val listener: Listener,
) {
    companion object {
        /** [answer] gets the wearer's voice and later, on the main thread, gives the whole sound to play. */
        operator fun invoke(context: Context, answer: (ShortArray, (ShortArray) -> Unit) -> Unit, listener: Listener) =
            GlassesConnection(context, stream = { voice: ShortArray, reply: PhoneLink.Reply -> answer(voice) { reply.add(it); reply.end() } }, listener = listener)
    }

    interface Listener {
        fun onFound(glasses: FoundGlasses)
        fun onConnected()
        /** [problem] is null when the person asked to disconnect. */
        fun onDisconnected(problem: String?)
        fun onTurn(event: PhoneLink.Event)
    }

    private val main = Handler(Looper.getMainLooper())
    private val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter
    private var gatt: BluetoothGatt? = null
    private var toGlasses: BluetoothGattCharacteristic? = null
    private var closing = false
    private var problem: String? = null
    private var scanning = false

    private val link = PhoneLink(stream = stream, write = ::write, report = ::onTurn)

    /** The wearer started talking, on the main thread. */
    var onTalking by link::onTalking
    var onVoice by link::onVoice

    private val setupTimeout = Runnable { end("Couldn't connect. Are the glasses on and nearby?") }
    private val writeTimeout = Runnable { end("The glasses stopped answering") }
    private val turnTimeout = Runnable { end("That took too long") }
    private val closeNow = Runnable { closed() }

    val bluetoothOn get() = adapter?.isEnabled == true

    private val scanResults = object : ScanCallback() {
        override fun onScanResult(type: Int, result: ScanResult) =
            listener.onFound(FoundGlasses(result.device.address, result.scanRecord?.deviceName ?: result.device.name ?: "Glasses"))

        override fun onScanFailed(code: Int) {
            scanning = false
            listener.onDisconnected("Couldn't search for glasses")
        }
    }

    fun startScan() {
        val scanner = adapter?.bluetoothLeScanner ?: return
        if (scanning) return
        scanning = true
        val filter = ScanFilter.Builder().setServiceUuid(ParcelUuid.fromString(Message.SERVICE)).build()
        scanner.startScan(listOf(filter), ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), scanResults)
    }

    fun stopScan() {
        if (scanning && bluetoothOn) adapter?.bluetoothLeScanner?.stopScan(scanResults)
        scanning = false
    }

    fun connect(glasses: FoundGlasses) {
        if (gatt != null) {
            // The last connection is still closing. Finish that now.
            main.removeCallbacksAndMessages(null)
            link.disconnected()
            toGlasses = null
            gatt?.close()
            gatt = null
        }
        val device = adapter?.takeIf { it.isEnabled }?.getRemoteDevice(glasses.address)
        if (device == null) {
            listener.onDisconnected("Turn on Bluetooth")
            return
        }
        stopScan()
        problem = null
        closing = false
        main.postDelayed(setupTimeout, 15_000)
        gatt = device.connectGatt(context, false, callbacks, BluetoothDevice.TRANSPORT_LE, BluetoothDevice.PHY_LE_1M_MASK, main)
        if (gatt == null) end("Couldn't connect. Try again")
    }

    fun disconnect() = end(null)

    private fun end(why: String?) {
        if (closing) return
        closing = true
        problem = why
        link.disconnected()
        toGlasses = null
        main.removeCallbacksAndMessages(null)
        gatt?.disconnect()
        // Android doesn't always say when it has disconnected.
        main.postDelayed(closeNow, if (gatt == null) 0 else 2_000)
    }

    /** close() also stops any late callbacks, so nothing old can reach a new connection. */
    private fun closed() {
        main.removeCallbacksAndMessages(null)
        link.disconnected()
        toGlasses = null
        gatt?.close()
        gatt = null
        closing = false
        listener.onDisconnected(problem)
    }

    private fun write(bytes: ByteArray, confirm: Boolean) {
        val target = toGlasses ?: return
        val canSkip = target.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0
        val type = if (confirm || !canSkip) BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT else BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
        main.postDelayed(writeTimeout, 3_000)
        val status = gatt?.writeCharacteristic(target, bytes, type)
        if (status != BluetoothStatusCodes.SUCCESS) end("The connection was lost")
    }

    private fun onTurn(event: PhoneLink.Event) {
        main.removeCallbacks(turnTimeout)
        // A minute of sound, on a phone that makes it slowly.
        if (event == PhoneLink.Event.REPLYING) main.postDelayed(turnTimeout, 180_000)
        listener.onTurn(event)
    }

    private val callbacks = object : BluetoothGattCallback() {
        private fun live(g: BluetoothGatt) = g === gatt && !closing

        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) {
            if (g !== gatt) return
            if (state == BluetoothProfile.STATE_DISCONNECTED) {
                if (!closing) problem = "The connection was lost"
                closed()
            } else if (state == BluetoothProfile.STATE_CONNECTED && !closing) {
                g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH)
                if (!g.requestMtu(247)) end("Couldn't connect. Try again")
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
            if (!live(g) || link.online || toGlasses != null) return
            if (mtu - 3 < Message.SIZE) end("This Bluetooth connection can't carry the messages")
            else if (!g.discoverServices()) end("Couldn't connect. Try again")
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            if (!live(g) || toGlasses != null) return
            val service = g.getService(UUID.fromString(Message.SERVICE))
            val from = service?.getCharacteristic(UUID.fromString(Message.FROM_GLASSES))
            val to = service?.getCharacteristic(UUID.fromString(Message.TO_GLASSES))
            val notifications = from?.getDescriptor(UUID.fromString("00002902-0000-1000-8000-00805f9b34fb"))
            if (from == null || to == null || notifications == null) return end("These glasses don't support this test")
            toGlasses = to
            g.setCharacteristicNotification(from, true)
            val sent = g.writeDescriptor(notifications, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
            if (sent != BluetoothStatusCodes.SUCCESS) end("Couldn't connect. Try again")
        }

        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
            if (!live(g) || link.online) return
            if (status != BluetoothGatt.GATT_SUCCESS) return end("Couldn't connect. Try again")
            main.removeCallbacks(setupTimeout)
            link.connected()
            listener.onConnected()
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            if (live(g)) link.receive(value)
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            if (!live(g) || !link.waiting) return
            main.removeCallbacks(writeTimeout)
            if (status == BluetoothGatt.GATT_SUCCESS) link.confirmed() else end("The connection was lost")
        }

        override fun onServiceChanged(g: BluetoothGatt) {
            if (live(g) && link.online) end("The connection was lost")
        }
    }
}
