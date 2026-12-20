package com.graphiteglasses.app

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts

class MainActivity : ComponentActivity() {
    private val model get() = (application as GraphiteApplication).model
    private val askPermission = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { model.refresh() }
    private val askBluetooth = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { model.refresh() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { GraphiteScreen(model, ::allowBluetooth, ::turnOnBluetooth) }
    }

    override fun onStart() {
        super.onStart()
        model.refresh()
    }

    override fun onStop() {
        super.onStop()
        model.stopLooking()
    }

    private fun allowBluetooth() {
        // After two refusals Android stops asking, so send the person to the app's settings.
        val asked = getPreferences(MODE_PRIVATE)
        if (asked.getBoolean("asked", false) && GlassesModel.NEEDED.none(::shouldShowRequestPermissionRationale)) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
        } else {
            asked.edit().putBoolean("asked", true).apply()
            askPermission.launch(GlassesModel.NEEDED + Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    private fun turnOnBluetooth() = askBluetooth.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE))
}
