package com.auratv.player

import android.content.Intent
import android.app.UiModeManager
import android.content.res.Configuration
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.util.Log
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        val prevHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            try {
                val logFile = File(getExternalFilesDir(null), "nexotv_crash.txt")
                logFile.writeText("Crash on ${thread.name}:\n${Log.getStackTraceString(throwable)}")
            } catch (_: Exception) {}
            prevHandler?.uncaughtException(thread, throwable)
        }
        super.onCreate(savedInstanceState)
        try {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } catch (e: Exception) {
            Log.w("Nexo TV", "Keep screen on flag skipped: ${e.message}")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexotv/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "isAndroidTv") {
                    val uiModeManager = getSystemService(UI_MODE_SERVICE) as? UiModeManager
                    val isTelevision =
                        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
                            (uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION)
                    result.success(isTelevision)
                } else {
                    result.notImplemented()
                }
            }
        try {
            Media3BridgePlugin.register(this, flutterEngine)
        } catch (e: Exception) {
            Log.e("Nexo TV", "Media3BridgePlugin register error", e)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "auratv/dvr_service")
            .setMethodCallHandler { call, result ->
                try {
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
                } catch (e: Exception) {
                    result.error("DVR_SERVICE_ERR", e.message, null)
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "auratv/storage")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "listVolumes" -> {
                            val dirs = getExternalFilesDirs(null).filterNotNull()
                            val volumes = dirs.mapIndexed { idx, dir ->
                                val target = File(dir, "Nexo TV_Recordings").apply { mkdirs() }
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
                } catch (e: Exception) {
                    result.error("STORAGE_ERR", e.message, null)
                }
            }
    }
}
