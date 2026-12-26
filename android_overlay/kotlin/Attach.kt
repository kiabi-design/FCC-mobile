package com.fcc.fcc_android

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.speech.RecognizerIntent
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/** File picker and speech input through the system's own screens. */
object Attach {
    private const val PICK = 10
    private const val SPEECH = 11
    private const val LIMIT = 10L * 1024 * 1024
    private var pending: MethodChannel.Result? = null

    fun pick(type: String, result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_GET_CONTENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(type)
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        open(intent, PICK, result)
    }

    fun dictate(result: MethodChannel.Result) {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        open(intent, SPEECH, result)
    }

    private fun open(intent: Intent, code: Int, result: MethodChannel.Result) {
        val activity = MainActivity.current
        if (activity == null) {
            result.error("attach", "Откройте приложение", null)
            return
        }
        pending?.success(null)
        pending = result
        try {
            activity.startActivityForResult(intent, code)
        } catch (e: ActivityNotFoundException) {
            pending = null
            result.error("attach", "На телефоне нет приложения для этого (для голоса нужен Google)", null)
        }
    }

    fun onResult(activity: Activity, code: Int, status: Int, data: Intent?): Boolean {
        if (code != PICK && code != SPEECH) return false
        val result = pending ?: return true
        pending = null
        if (status != Activity.RESULT_OK || data == null) {
            result.success(null)
        } else if (code == SPEECH) {
            result.success(data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull())
        } else {
            val clip = data.clipData
            val uris = if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri }
            else listOfNotNull(data.data)
            val main = Handler(Looper.getMainLooper())
            thread {
                try {
                    val copies = uris.map { copy(activity, it) }
                    main.post { result.success(copies) }
                } catch (e: Exception) {
                    main.post { result.error("attach", e.message, null) }
                }
            }
        }
        return true
    }

    private fun copy(activity: Activity, uri: Uri): Map<String, String> {
        var name = "file"
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) name = it.getString(0) ?: name
        }
        name = name.replace('/', '_')
        val folder = File(activity.cacheDir, "attach/" + System.nanoTime())
        folder.mkdirs()
        val file = File(folder, name)
        activity.contentResolver.openInputStream(uri)!!.use { input ->
            file.outputStream().use { output ->
                val buffer = ByteArray(65536)
                var total = 0L
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    if (total > LIMIT) throw IllegalStateException("Файл больше 10 МБ: $name")
                    output.write(buffer, 0, count)
                }
            }
        }
        return mapOf("name" to name, "path" to file.absolutePath)
    }
}
