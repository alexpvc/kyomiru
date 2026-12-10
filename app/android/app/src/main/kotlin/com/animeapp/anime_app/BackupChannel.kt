package com.animeapp.anime_app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/**
 * What lib/data/backup_native.dart asks of Android: save a backup file where
 * you choose, open one you pick, and start the app again after a restore.
 */
class BackupChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    /** Waiting for you to pick where to save, or which file to open. */
    private var saving: MethodChannel.Result? = null
    private var savingText = ""
    private var opening: MethodChannel.Result? = null

    fun onActivityResult(request: Int, data: Intent?): Boolean {
        when (request) {
            SAVE -> {
                val result = saving ?: return true
                saving = null
                val uri = data?.data ?: return true.also { result.success(null) }
                val text = savingText
                savingText = ""
                thread {
                    val ok = runCatching { write(uri, text) }.isSuccess
                    activity.runOnUiThread { result.success(ok) }
                }
            }
            OPEN -> {
                val result = opening ?: return true
                opening = null
                val uri = data?.data ?: return true.also { result.success(null) }
                thread {
                    val text = runCatching { read(uri) }.getOrNull()
                    activity.runOnUiThread {
                        if (text == null) {
                            result.error("unreadable", "That file could not be read", null)
                        } else {
                            result.success(text)
                        }
                    }
                }
            }
            else -> return false
        }
        return true
    }

    private fun write(uri: Uri, text: String) {
        activity.contentResolver.openOutputStream(uri, "wt")!!.use {
            it.write(text.toByteArray(Charsets.UTF_8))
        }
    }

    /** Backups are small; anything over 50 MB is not one of ours. */
    private fun read(uri: Uri): String {
        activity.contentResolver.openInputStream(uri)!!.use { input ->
            val bytes = input.readBytes()
            require(bytes.size < 50 * 1024 * 1024)
            return String(bytes, Charsets.UTF_8)
        }
    }

    companion object {
        private const val SAVE = 4201
        private const val OPEN = 4202
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "save" -> {
                saving?.success(null)
                saving = result
                savingText = call.argument<String>("text") ?: ""
                val pick = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("application/json")
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: "backup.json")
                runCatching { activity.startActivityForResult(pick, SAVE) }.onFailure {
                    saving = null
                    result.success(null)
                }
            }
            "open" -> {
                opening?.success(null)
                opening = result
                // Files apps often don't know .json, so allow any file.
                val pick = Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("*/*")
                runCatching { activity.startActivityForResult(pick, OPEN) }.onFailure {
                    opening = null
                    result.success(null)
                }
            }
            // Starts the app fresh, so everything restored is read again.
            "restart" -> {
                val start = activity.packageManager
                    .getLaunchIntentForPackage(activity.packageName)!!
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                activity.startActivity(start)
                result.success(null)
                Runtime.getRuntime().exit(0)
            }
            else -> result.notImplemented()
        }
    }
}
