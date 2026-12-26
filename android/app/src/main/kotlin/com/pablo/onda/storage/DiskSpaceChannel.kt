package com.pablo.onda.storage

import android.content.Context
import android.os.StatFs
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class DiskSpaceChannel(
    private val context: Context,
) : MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDiskSpace" -> {
                try {
                    val path = context.filesDir.absolutePath
                    val stat = StatFs(path)
                    result.success(
                        mapOf(
                            "freeBytes" to stat.availableBytes,
                            "totalBytes" to stat.totalBytes,
                        ),
                    )
                } catch (e: Exception) {
                    result.error(
                        "STATFS_ERROR",
                        e.message ?: "No se pudo consultar el espacio en disco.",
                        null,
                    )
                }
            }

            else -> result.notImplemented()
        }
    }
}
