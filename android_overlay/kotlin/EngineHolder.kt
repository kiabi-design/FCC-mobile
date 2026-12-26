package com.fcc.fcc_android

import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

object EngineHolder {
    private var engine: FlutterEngine? = null
    var channel: MethodChannel? = null
        private set

    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        val created = FlutterEngine(app)
        val methods = MethodChannel(created.dartExecutor.binaryMessenger, "fcc/android")
        methods.setMethodCallHandler { call, result ->
            val prefs = app.getSharedPreferences("fcc", Context.MODE_PRIVATE)
            try {
                when (call.method) {
                    "load" -> result.success(prefs.getString("config", null))
                    "save" -> {
                        prefs.edit().putString("config", call.arguments as String).apply()
                        result.success(null)
                    }
                    "startService" -> {
                        val intent = Intent(app, ProxyService::class.java)
                            .putExtra("port", call.arguments as Int)
                        if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(intent)
                        else app.startService(intent)
                        result.success(null)
                    }
                    "stopService" -> {
                        app.stopService(Intent(app, ProxyService::class.java))
                        result.success(null)
                    }
                    "batterySettings" -> {
                        app.startActivity(
                            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("android", e.message, null)
            }
        }
        created.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        channel = methods
        engine = created
        return created
    }
}
