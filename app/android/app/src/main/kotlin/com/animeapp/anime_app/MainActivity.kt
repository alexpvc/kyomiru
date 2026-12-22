package com.animeapp.anime_app

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/** What the video player needs from Android. See lib/player/window.dart. */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var receiver: BroadcastReceiver? = null
    private var downloads: DownloadChannel? = null
    private var backup: BackupChannel? = null
    private var alerts: MethodChannel? = null
    private val alertCalls = AlertChannel(this)
    private var updates: MethodChannel? = null
    private val updateCalls = UpdateChannel(this)

    private val toggleAction get() = "$packageName.PIP_TOGGLE"
    private val audio get() = getSystemService(AUDIO_SERVICE) as AudioManager

    override fun onCreate(savedInstanceState: Bundle?) {
        // Restored by Android after it closed the app: the tap is old news.
        if (savedInstanceState == null) {
            openFromAlert(intent)
            openFromUpdate(intent)
        }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (openFromAlert(intent)) alerts?.invokeMethod("open", null)
        if (openFromUpdate(intent)) updates?.invokeMethod("open", null)
    }

    /** Keeps what a tapped alert wants to open until the app asks for it. */
    private fun openFromAlert(intent: Intent?): Boolean {
        val open = AlertOpen.read(intent) ?: return false
        alertCalls.pending = open
        EpisodeAlerts.dismiss(applicationContext, open["id"] as Int)
        return true
    }

    /** The same for a tapped "Kyomiru is out" alert. */
    private fun openFromUpdate(intent: Intent?): Boolean {
        if (!UpdateOpen.read(intent)) return false
        updateCalls.pending = UpdateAlerts.opened(applicationContext)
        return true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "animeapp/window")
            .also { it.setMethodCallHandler(::onCall) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "animeapp/downloads")
            .setMethodCallHandler(DownloadChannel(this).also { downloads = it })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "animeapp/reader")
            .setMethodCallHandler(PageCutter())
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "animeapp/backup")
            .setMethodCallHandler(BackupChannel(this).also { backup = it })
        alerts = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "animeapp/alerts")
            .also { it.setMethodCallHandler(alertCalls) }
        updates = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "animeapp/updates")
            .also { it.setMethodCallHandler(updateCalls) }
    }

    @Deprecated("Still how FlutterActivity gets results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (downloads?.onActivityResult(requestCode, data) == true) return
        if (backup?.onActivityResult(requestCode, data) == true) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        receiver?.let { unregisterReceiver(it) }
        receiver = null
        super.onDestroy()
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // Keeps the screen on while a video plays; only while the app is
            // in front, no permission needed.
            "keepScreenOn" -> {
                val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                result.success(null)
            }
            // 0 to 1, for this app's window only; -1 gives it back to Android.
            "setBrightness" -> {
                val v = (call.arguments as Double).toFloat()
                window.attributes = window.attributes.apply { screenBrightness = v }
                result.success(null)
            }
            "getBrightness" -> result.success(brightness())
            "setVolume" -> {
                val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val v = ((call.arguments as Double) * max).roundToInt().coerceIn(0, max)
                audio.setStreamVolume(AudioManager.STREAM_MUSIC, v, 0)
                result.success(null)
            }
            "getVolume" -> {
                val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                result.success(audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max)
            }
            "pipSupported" -> result.success(pipSupported())
            // Keeps the floating window's shape and play button current, and
            // lets it open by itself when you leave the app during playback.
            "setPip" -> {
                if (pipSupported()) setPictureInPictureParams(pipParams(call))
                result.success(null)
            }
            "enterPip" -> {
                val ok = pipSupported() && runCatching {
                    enterPictureInPictureMode(pipParams(call))
                }.getOrDefault(false)
                result.success(ok)
            }
            else -> result.notImplemented()
        }
    }

    private fun brightness(): Double {
        val own = window.attributes.screenBrightness
        if (own >= 0) return own.toDouble()
        return runCatching {
            Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255.0
        }.getOrDefault(0.5).coerceIn(0.0, 1.0)
    }

    private fun pipSupported() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun pipParams(call: MethodCall): PictureInPictureParams {
        val playing = call.argument<Boolean>("playing") ?: false
        val auto = call.argument<Boolean>("auto") ?: false
        val w = call.argument<Int>("width") ?: 16
        val h = call.argument<Int>("height") ?: 9
        listenForToggle()
        val button = RemoteAction(
            Icon.createWithResource(
                this,
                if (playing) android.R.drawable.ic_media_pause
                else android.R.drawable.ic_media_play,
            ),
            if (playing) "Pause" else "Play",
            if (playing) "Pause" else "Play",
            PendingIntent.getBroadcast(
                this,
                0,
                Intent(toggleAction).setPackage(packageName),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            ),
        )
        // Android only accepts shapes between about 1:2.39 and 2.39:1.
        val ratio = if (w <= 0 || h <= 0) Rational(16, 9)
        else if (w.toDouble() / h > 2.35) Rational(235, 100)
        else if (w.toDouble() / h < 0.43) Rational(43, 100)
        else Rational(w, h)
        return PictureInPictureParams.Builder()
            .setAspectRatio(ratio)
            .setActions(listOf(button))
            .apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setAutoEnterEnabled(auto)
            }
            .build()
    }

    /** The floating window's play button arrives as a broadcast to ourselves. */
    private fun listenForToggle() {
        if (receiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                channel?.invokeMethod("pipToggle", null)
            }
        }
        val filter = IntentFilter(toggleAction)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(r, filter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(r, filter)
        }
        receiver = r
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("pip", isInPictureInPictureMode)
    }
}
