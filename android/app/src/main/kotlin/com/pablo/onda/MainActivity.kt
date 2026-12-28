package com.pablo.onda

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import com.pablo.onda.export.ExportChannel
import com.pablo.onda.extractor.NewPipeExtractorChannel
import com.pablo.onda.storage.DiskSpaceChannel
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var extractorHandler: NewPipeExtractorChannel? = null
    private var exportHandler: ExportChannel? = null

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

        val exportChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.pablo.onda/export",
        )
        val exporter = ExportChannel(this)
        exportHandler = exporter
        exportChannel.setMethodCallHandler(exporter)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (exportHandler?.handleActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        extractorHandler?.dispose()
        extractorHandler = null
        exportHandler?.dispose()
        exportHandler = null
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
