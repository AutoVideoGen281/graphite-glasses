package com.graphiteglasses.phone

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build

private fun Service.show(id: Int, channel: String, name: String, title: String, type: Int) {
    getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(channel, name, NotificationManager.IMPORTANCE_LOW))
    val open = packageManager.getLaunchIntentForPackage(packageName)?.let { PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE) }
    val note = Notification.Builder(this, channel).setSmallIcon(R.drawable.ic_glasses).setContentTitle(title).setContentIntent(open).setOngoing(true).build()
    if (type == 0) startForeground(id, note) else startForeground(id, note, type)
}

/**
 * Keeps the app running while it uses the glasses. Without it, Android pauses the app about a minute
 * after the person leaves it, and the glasses' button does nothing.
 */
class GlassesService : Service() {
    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        show(1, "connection", "Glasses connection", "Graphite is using your glasses", ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        return START_NOT_STICKY
    }

    companion object {
        /** Call while the app is on screen. Android doesn't allow it from the background. */
        fun start(context: Context) { runCatching { context.startForegroundService(Intent(context, GlassesService::class.java)) } }
        fun stop(context: Context) { context.stopService(Intent(context, GlassesService::class.java)) }
    }
}

/** Keeps the app awake while the person signs in with their browser, so the answer can reach it. */
class SignInService : Service() {
    override fun onBind(intent: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        show(2, "signin", "Signing in", "Signing in with ChatGPT",
            if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE else 0)
        return START_NOT_STICKY
    }
    override fun onTimeout(startId: Int) = stopSelf()

    companion object {
        fun start(context: Context) { runCatching { context.startForegroundService(Intent(context, SignInService::class.java)) } }
        fun stop(context: Context) { context.stopService(Intent(context, SignInService::class.java)) }
    }
}
