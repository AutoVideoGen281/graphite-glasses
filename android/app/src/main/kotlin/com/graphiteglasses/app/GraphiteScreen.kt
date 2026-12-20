package com.graphiteglasses.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun GraphiteScreen(app: GlassesModel, allowBluetooth: () -> Unit, turnOnBluetooth: () -> Unit) {
    val dark = isSystemInDarkTheme()
    val ink = if (dark) Color.White else Color.Black
    val paper = if (dark) Color.Black else Color.White
    val soft = ink.copy(alpha = .65f)

    val title = when (app.step) {
        Step.PERMISSION -> "Allow Bluetooth"
        Step.BLUETOOTH_OFF -> "Bluetooth is off"
        Step.CHOOSING -> if (app.found.isEmpty()) "Looking for your glasses" else "Choose your glasses"
        Step.READY -> "Ready to connect"
        Step.CONNECTING -> "Connecting"
        Step.CONNECTED -> "Connected"
    }
    val detail = app.problem ?: app.note.ifEmpty {
        when (app.step) {
            Step.PERMISSION -> "Graphite uses it to find and talk to your glasses"
            Step.BLUETOOTH_OFF -> "Turn it on to find your glasses"
            Step.CHOOSING -> "Keep them on and close to your phone"
            else -> app.chosen?.name.orEmpty()
        }
    }

    MaterialTheme(if (dark) darkColorScheme() else lightColorScheme()) {
        Column(Modifier.fillMaxSize().background(paper).safeDrawingPadding().padding(24.dp)) {
            Text("Graphite", color = ink, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.weight(1f))
            Text(
                title, Modifier.semantics { heading() },
                color = ink, fontSize = 34.sp, lineHeight = 40.sp, letterSpacing = (-.8).sp, fontWeight = FontWeight.Medium,
            )
            Text(detail, Modifier.padding(top = 12.dp), color = soft, fontSize = 17.sp, lineHeight = 24.sp)
            if (app.step == Step.CHOOSING) {
                Column(Modifier.padding(top = 28.dp), Arrangement.spacedBy(8.dp)) {
                    app.found.forEach { glasses ->
                        Box(
                            Modifier.fillMaxWidth().heightIn(min = 60.dp).clip(RoundedCornerShape(22.dp))
                                .background(ink.copy(alpha = .08f)).clickable(role = Role.Button) { app.choose(glasses) }
                                .padding(horizontal = 20.dp),
                            Alignment.CenterStart,
                        ) { Text(glasses.name, color = ink, fontSize = 17.sp, fontWeight = FontWeight.Medium) }
                    }
                }
            }
            if (app.step == Step.CONNECTED) {
                Text(
                    if (app.replies == 1) "1 reply played" else "${app.replies} replies played",
                    Modifier.padding(top = 28.dp), color = ink, fontSize = 17.sp, fontWeight = FontWeight.Medium,
                )
            }
            Spacer(Modifier.weight(1f))
            when (app.step) {
                Step.PERMISSION -> MainButton("Allow Bluetooth", ink, paper, allowBluetooth)
                Step.BLUETOOTH_OFF -> MainButton("Turn on Bluetooth", ink, paper, turnOnBluetooth)
                Step.CHOOSING -> Unit
                Step.READY -> MainButton("Connect", ink, paper, app::connect)
                Step.CONNECTING -> Box(Modifier.fillMaxWidth().heightIn(min = 60.dp), Alignment.Center) {
                    CircularProgressIndicator(Modifier.size(28.dp), color = ink, strokeWidth = 3.dp)
                }
                Step.CONNECTED -> MainButton("Disconnect", ink, paper, app::disconnect)
            }
            if (app.step == Step.READY || app.step == Step.CONNECTING || app.step == Step.CONNECTED) {
                Box(
                    Modifier.padding(top = 8.dp).fillMaxWidth().heightIn(min = 48.dp).clip(CircleShape)
                        .clickable(role = Role.Button, onClick = app::chooseAgain),
                    Alignment.Center,
                ) { Text("Choose other glasses", color = soft, fontSize = 17.sp) }
            }
        }
    }
}

@Composable
private fun MainButton(text: String, ink: Color, paper: Color, onClick: () -> Unit) {
    Box(
        Modifier.fillMaxWidth().heightIn(min = 60.dp).clip(CircleShape).background(ink).clickable(role = Role.Button, onClick = onClick),
        Alignment.Center,
    ) { Text(text, color = paper, fontSize = 17.sp, fontWeight = FontWeight.SemiBold) }
}
