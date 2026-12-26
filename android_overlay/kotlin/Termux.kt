package com.fcc.fcc_android

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

/** Runs bash in Termux through its RUN_COMMAND service. */
object Termux {
    private const val PERMISSION = "com.termux.permission.RUN_COMMAND"

    fun run(app: Context, arguments: List<*>): String {
        try {
            app.packageManager.getPackageInfo("com.termux", 0)
        } catch (e: PackageManager.NameNotFoundException) {
            return "missing"
        }
        if (Build.VERSION.SDK_INT >= 23 &&
            app.checkSelfPermission(PERMISSION) != PackageManager.PERMISSION_GRANTED
        ) {
            MainActivity.current?.requestPermissions(arrayOf(PERMISSION), 2)
            return "permission"
        }
        val intent = Intent("com.termux.RUN_COMMAND")
            .setClassName("com.termux", "com.termux.app.RunCommandService")
            .putExtra("com.termux.RUN_COMMAND_PATH", "/data/data/com.termux/files/usr/bin/bash")
            .putExtra("com.termux.RUN_COMMAND_ARGUMENTS", arguments.map { it as String }.toTypedArray())
            .putExtra("com.termux.RUN_COMMAND_BACKGROUND", true)
        if (Build.VERSION.SDK_INT >= 26) app.startForegroundService(intent)
        else app.startService(intent)
        return "started"
    }
}
