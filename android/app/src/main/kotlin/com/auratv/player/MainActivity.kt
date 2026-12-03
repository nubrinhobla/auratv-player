package com.auratv.player

import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        Media3BridgePlugin.register(this, flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "auratv/dvr_service")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startForeground" -> {
                        val intent = Intent(this, DvrForegroundService::class.java).apply {
                            putExtra("title", call.argument<String>("title"))
                            putExtra("text", call.argument<String>("text"))
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(null)
                    }
                    "stopForeground" -> {
                        stopService(Intent(this, DvrForegroundService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "auratv/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listVolumes" -> {
                        val dirs = getExternalFilesDirs(null).filterNotNull()
                        val volumes = dirs.mapIndexed { idx, dir ->
                            val target = File(dir, "AuraTV_Recordings").apply { mkdirs() }
                            val stat = StatFs(target.absolutePath)
                            mapOf(
                                "label" to if (idx == 0) "Armazenamento Interno TV" else "USB / HD Externo #$idx",
                                "path" to target.absolutePath,
                                "freeBytes" to stat.availableBytes,
                                "totalBytes" to stat.totalBytes,
                                "isExternal" to (idx > 0)
                            )
                        }
                        result.success(volumes)
                    }
                    "getFreeBytes" -> {
                        val path = call.argument<String>("path")
                        if (path != null) {
                            val dir = File(path).apply { mkdirs() }
                            result.success(StatFs(dir.absolutePath).availableBytes)
                        } else {
                            result.success(0L)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
