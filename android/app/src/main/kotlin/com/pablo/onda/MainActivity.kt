package com.pablo.onda

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import com.pablo.onda.extractor.NewPipeExtractorChannel
import com.pablo.onda.storage.DiskSpaceChannel
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var extractorHandler: NewPipeExtractorChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ensureAudioNotificationChannel()
        requestNotificationPermissionOnce()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val extractorChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.pablo.onda/extractor",
        )
        val extractor = NewPipeExtractorChannel(extractorChannel)
        extractorHandler = extractor
        extractorChannel.setMethodCallHandler(extractor)

        val storageChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.pablo.onda/storage",
        )
        storageChannel.setMethodCallHandler(DiskSpaceChannel(applicationContext))
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        extractorHandler?.dispose()
        extractorHandler = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun ensureAudioNotificationChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = "com.pablo.onda.channel.audio"
        if (manager.getNotificationChannel(channelId) == null) {
            val channel = NotificationChannel(
                channelId,
                "Reproducción de Onda",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Controles de reproducción de Onda"
                setShowBadge(false)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun requestNotificationPermissionOnce() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val prefs = getSharedPreferences("onda_prefs", Context.MODE_PRIVATE)
        if (!prefs.getBoolean("notif_perm_requested", false)) {
            prefs.edit().putBoolean("notif_perm_requested", true).apply()
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1001)
        }
    }
}
