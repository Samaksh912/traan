package com.example.raksha

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

class ShieldForegroundService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopForeground(true)
            stopSelf(startId)
            return START_NOT_STICKY
        }

        val audioEnabled = intent?.getBooleanExtra(EXTRA_AUDIO, false) ?: false
        val locationEnabled = intent?.getBooleanExtra(EXTRA_LOCATION, false) ?: false
        if (!audioEnabled && !locationEnabled) {
            stopForeground(true)
            stopSelf(startId)
            return START_NOT_STICKY
        }

        createNotificationChannel()
        val notification = buildNotification(audioEnabled, locationEnabled)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                serviceTypes(audioEnabled, locationEnabled),
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_NOT_STICKY
    }

    private fun serviceTypes(audioEnabled: Boolean, locationEnabled: Boolean): Int {
        var types = 0
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && audioEnabled) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        }
        if (locationEnabled) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
        }
        return types
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Shield Mode",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Visible status while Shield Mode uses the microphone or location"
        }
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(channel)
    }

    private fun buildNotification(audioEnabled: Boolean, locationEnabled: Boolean): Notification {
        val activeFeatures = buildList {
            if (audioEnabled) add("audio recording")
            if (locationEnabled) add("location updates")
        }.joinToString(" and ")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("Shield Mode is active")
            .setContentText("Using $activeFeatures")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setOngoing(true)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }

    companion object {
        const val ACTION_UPDATE = "com.example.raksha.SHIELD_UPDATE"
        const val ACTION_STOP = "com.example.raksha.SHIELD_STOP"
        const val EXTRA_AUDIO = "audioEnabled"
        const val EXTRA_LOCATION = "locationEnabled"

        private const val CHANNEL_ID = "shield_mode"
        private const val NOTIFICATION_ID = 4211
    }
}
