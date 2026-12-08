package com.example.lettuceguard

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build

/** Also creates channels when FCM starts a closed app's process. */
class LettuceGuardApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
        for ((id, name, resource) in listOf(
            Triple("lettuceguard_warning_alerts_v2", "Hydroponics warnings", R.raw.lg_warning),
            Triple("lettuceguard_critical_alerts_v2", "Critical hydroponics alerts", R.raw.lg_critical),
            Triple("lettuceguard_emergency_alerts_v2", "Emergency hydroponics alerts", R.raw.lg_emergency)
        )) {
            val channel = NotificationChannel(id, name, NotificationManager.IMPORTANCE_HIGH)
            channel.enableVibration(true)
            channel.setSound(Uri.parse("android.resource://$packageName/raw/${resources.getResourceEntryName(resource)}"), attributes)
            manager.createNotificationChannel(channel)
        }
        val foreground = NotificationChannel("lettuceguard_foreground_alerts_v1",
            "Foreground alert updates", NotificationManager.IMPORTANCE_LOW)
        foreground.setSound(null, null)
        foreground.enableVibration(false)
        manager.createNotificationChannel(foreground)
    }
}
