package com.example.raksha

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.example.raksha/shield_service",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val audioEnabled =
                        call.argument<Boolean>("audioEnabled") ?: false
                    val locationEnabled =
                        call.argument<Boolean>("locationEnabled") ?: false
                    if (!audioEnabled && !locationEnabled) {
                        stopService(Intent(this, ShieldForegroundService::class.java))
                        result.success(null)
                    } else {
                        val intent = Intent(this, ShieldForegroundService::class.java).apply {
                            action = ShieldForegroundService.ACTION_UPDATE
                            putExtra(ShieldForegroundService.EXTRA_AUDIO, audioEnabled)
                            putExtra(ShieldForegroundService.EXTRA_LOCATION, locationEnabled)
                        }
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                            result.success(null)
                        } catch (error: Exception) {
                            result.error(
                                "shield_service_start_failed",
                                "Could not start the Shield background service.",
                                error.message,
                            )
                        }
                    }
                }
                "stop" -> {
                    stopService(Intent(this, ShieldForegroundService::class.java))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
