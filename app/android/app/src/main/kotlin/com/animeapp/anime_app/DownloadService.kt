package com.animeapp.anime_app

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.IBinder
import android.os.PowerManager
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps downloads going while the app is in the background, with a
 * notification that shows how far they are. The downloading itself happens in
 * lib/engine/downloader_native.dart; it ends when the app is swiped away and
 * continues the next time the app opens.
 */
class DownloadService : Service() {
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = build(
            this,
            intent?.getStringExtra("title") ?: "Downloading",
            intent?.getStringExtra("text") ?: "",
            intent?.getIntExtra("progress", 0) ?: 0,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(ID, notification)
        }
        if (wake == null) {
            // Android would sleep in the middle with the screen off.
            wake = (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "animeapp:downloads")
                .apply { acquire(6 * 60 * 60 * 1000L) }
        }
        running = true
        return START_NOT_STICKY
    }

    // Android 15 allows this kind of service six hours a day.
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    override fun onTaskRemoved(rootIntent: Intent?) = stopSelf()

    override fun onDestroy() {
        running = false
        wake?.let { if (it.isHeld) it.release() }
        wake = null
        super.onDestroy()
    }

    companion object {
        private const val ID = 41
        private const val CHANNEL = "downloads"

        @Volatile
        var running = false

        fun build(context: Context, title: String, text: String, progress: Int): Notification {
            val manager = context.getSystemService(NotificationManager::class.java)
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL, "Downloads", NotificationManager.IMPORTANCE_LOW,
                    ),
                )
                Notification.Builder(context, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)
            return builder
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(title)
                .setContentText(text)
                .setProgress(100, progress, false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(
                    open?.let {
                        PendingIntent.getActivity(
                            context, 0, it,
                            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                        )
                    },
                )
                .build()
        }

        fun show(context: Context, title: String, text: String, progress: Int) {
            if (running) {
                context.getSystemService(NotificationManager::class.java)
                    .notify(ID, build(context, title, text, progress))
                return
            }
            val intent = Intent(context, DownloadService::class.java)
                .putExtra("title", title)
                .putExtra("text", text)
                .putExtra("progress", progress)
            // Refused when the app is in the background; the download then
            // goes on for as long as Android lets the app run.
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, DownloadService::class.java))
        }
    }
}

/** What lib/engine/downloader_native.dart asks of Android. */
class DownloadChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    /** Waiting for you to pick a folder or allow access. */
    private var folder: MethodChannel.Result? = null
    private var access: MethodChannel.Result? = null

    private fun allFiles() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        Environment.isExternalStorageManager()
    } else {
        activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
    }

    fun onActivityResult(request: Int, data: Intent?): Boolean {
        when (request) {
            PICK -> {
                folder?.success(data?.data?.let { pathOf(it) ?: "" })
                folder = null
            }
            ACCESS -> {
                access?.success(allFiles())
                access = null
            }
            else -> return false
        }
        return true
    }

    /** The plain path of a picked folder: phone storage or an SD card. */
    private fun pathOf(tree: Uri): String? {
        if (tree.authority != "com.android.externalstorage.documents") return null
        val id = DocumentsContract.getTreeDocumentId(tree)
        val volume = id.substringBefore(':')
        val rest = id.substringAfter(':', "")
        val base = if (volume == "primary") {
            Environment.getExternalStorageDirectory().path
        } else {
            "/storage/$volume"
        }
        return if (rest.isEmpty()) base else "$base/$rest"
    }

    companion object {
        private const val PICK = 4101
        private const val ACCESS = 4102
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "metered" -> result.success(
                (activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager)
                    .isActiveNetworkMetered,
            )
            "freeSpace" -> result.success(StatFs(call.arguments as String).availableBytes)
            "status" -> {
                DownloadService.show(
                    activity.applicationContext,
                    call.argument<String>("title") ?: "",
                    call.argument<String>("text") ?: "",
                    call.argument<Int>("progress") ?: 0,
                )
                result.success(null)
            }
            "stop" -> {
                DownloadService.stop(activity.applicationContext)
                result.success(null)
            }
            "allFiles" -> result.success(allFiles())
            "askAllFiles" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    access?.success(false)
                    access = result
                    val page = Intent(
                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:${activity.packageName}"),
                    )
                    runCatching { activity.startActivityForResult(page, ACCESS) }.onFailure {
                        access = null
                        result.success(false)
                    }
                } else {
                    activity.requestPermissions(
                        arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 42,
                    )
                    result.success(allFiles())
                }
            }
            "pickFolder" -> {
                folder?.success(null)
                folder = result
                runCatching {
                    activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), PICK)
                }.onFailure {
                    folder = null
                    result.success(null)
                }
            }
            // The notification is optional: downloads work without it.
            "askNotifications" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                    PackageManager.PERMISSION_GRANTED
                ) {
                    activity.requestPermissions(
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS), 41,
                    )
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
