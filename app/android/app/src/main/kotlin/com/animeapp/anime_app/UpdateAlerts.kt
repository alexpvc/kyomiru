package com.animeapp.anime_app

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Tells you when a new Kyomiru is out. About once a day Android runs
 * [UpdateAlertJob], which asks GitHub for the newest release (one small
 * request, nothing is downloaded) and shows one notification per version.
 * Tapping it opens the app's own update pop-up.
 *
 * Works on its own, also with episode alerts off. Test builds never check.
 */
object UpdateAlerts {
    private const val PREFS = "update_alerts"
    private const val JOB = 4302
    private const val CHANNEL = "updates"
    private const val ALERT = 9998
    private const val CRIMSON = 0xFFA8545B.toInt()
    private const val LATEST = "https://api.github.com/repos/alexpvc/kyomiru/releases/latest"
    private const val HOUR = 60 * 60 * 1000L

    /** The switch in Settings, on until the app says otherwise. */
    private const val ON = "on"

    /** The newest version you were told about, by an alert or the pop-up. */
    private const val TOLD = "told"

    /** The release the alert on screen is about: its version and GitHub's text. */
    private const val SHOWN = "shown"
    private const val RELEASE = "release"
    private const val SAMPLE = "sample"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun testBuild(c: Context) = c.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    private fun installed(c: Context): String? = runCatching {
        c.packageManager.getPackageInfo(c.packageName, 0).versionName
    }.getOrNull()

    /** The app started, or the switch changed. */
    fun watch(c: Context, on: Boolean) {
        prefs(c).edit().putBoolean(ON, on).apply()
        refresh(c)
    }

    /**
     * Starts or stops the daily check, and takes away an alert for a version
     * you have by now. Also runs right after Kyomiru itself was updated.
     */
    fun refresh(c: Context) {
        val p = prefs(c)
        val shown = p.getString(SHOWN, null)
        val mine = installed(c)
        if (shown != null && mine != null && !p.getBoolean(SAMPLE, false) &&
            !UpdateVersions.isNewer(shown, mine)
        ) {
            clear(c)
        }
        val jobs = c.getSystemService(JobScheduler::class.java)
        if (testBuild(c) || !p.getBoolean(ON, true)) {
            jobs.cancel(JOB)
            return
        }
        createChannel(c)
        // Scheduling it again would start its day over, so someone who opens
        // the app often would never get a check.
        if (jobs.getPendingJob(JOB) != null) return
        jobs.schedule(
            JobInfo.Builder(JOB, ComponentName(c, UpdateAlertJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(24 * HOUR, 6 * HOUR)
                .setPersisted(true) // also after the phone restarts
                .build(),
        )
    }

    /** Asks GitHub and notifies. Runs off the main thread. */
    @Synchronized
    fun check(c: Context) {
        val p = prefs(c)
        if (testBuild(c) || !p.getBoolean(ON, true)) return
        // Not allowed to notify: asking GitHub would be for nothing, and the
        // version must not count as told.
        if (!allowed(c)) return
        val mine = installed(c) ?: return
        val conn = URL(LATEST).openConnection() as HttpURLConnection
        val text = try {
            conn.connectTimeout = 15000
            conn.readTimeout = 15000
            conn.setRequestProperty("Accept", "application/vnd.github+json")
            conn.setRequestProperty("User-Agent", "Kyomiru")
            if (conn.responseCode != 200) return
            conn.inputStream.bufferedReader().use { it.readText() }
        } finally {
            conn.disconnect()
        }
        val release = JSONObject(text)
        if (release.optBoolean("draft") || release.optBoolean("prerelease")) return
        val tag = release.optString("tag_name")
        if (!UpdateVersions.shouldTell(tag, mine, p.getString(TOLD, null))) return
        if (show(c, tag, text, sample = false)) told(c, tag)
    }

    /** Also before the first alert, so Android's settings already list it. */
    private fun createChannel(c: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        c.getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(
                CHANNEL, "App updates", NotificationManager.IMPORTANCE_DEFAULT,
            ),
        )
    }

    private fun allowed(c: Context): Boolean {
        val manager = c.getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        val channel = manager.getNotificationChannel(CHANNEL) ?: return true
        return channel.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun told(c: Context, version: String) {
        val before = prefs(c).getString(TOLD, null)
        if (before == null || UpdateVersions.isNewer(version, before)) {
            prefs(c).edit().putString(TOLD, version).commit()
        }
    }

    /** Shows the alert for [tag]; [release] is what GitHub sent about it. */
    fun show(c: Context, tag: String, release: String, sample: Boolean): Boolean {
        val manager = c.getSystemService(NotificationManager::class.java)
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            createChannel(c)
            Notification.Builder(c, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(c)
        }
        // First, so a quick tap finds it.
        prefs(c).edit()
            .putString(SHOWN, tag)
            .putString(RELEASE, release)
            .putBoolean(SAMPLE, sample)
            .commit()
        val n = b.setSmallIcon(R.drawable.ic_stat_kyomiru)
            .setColor(CRIMSON)
            .setContentTitle("Kyomiru ${UpdateVersions.plain(tag)} is out")
            .setContentText("Tap to see what's new and update.")
            .setContentIntent(UpdateOpen.intent(c))
            .setAutoCancel(true)
            .build()
        return runCatching { manager.notify(ALERT, n) }.isSuccess
    }

    /** What the tapped alert was about, for the pop-up. */
    fun opened(c: Context): Map<String, Any?> = mapOf(
        "release" to prefs(c).getString(RELEASE, null),
        "sample" to prefs(c).getBoolean(SAMPLE, false),
    )

    /** The pop-up for [version] opened, from the alert or not. */
    fun seen(c: Context, version: String, sample: Boolean) {
        if (!sample) told(c, version)
        val shown = prefs(c).getString(SHOWN, null) ?: return
        // An alert about something newer still has news.
        if (!UpdateVersions.isNewer(shown, version)) clear(c)
    }

    private fun clear(c: Context) {
        runCatching { c.getSystemService(NotificationManager::class.java).cancel(ALERT) }
        prefs(c).edit().remove(SHOWN).remove(RELEASE).remove(SAMPLE).apply()
    }
}

/**
 * Comparing versions, the same way as Updates in lib/data/updates.dart. Free
 * of Android, so UpdateVersionsTest can check it.
 */
object UpdateVersions {
    private val plainVersion = Regex("""\d+(\.\d+)*""")

    /** "v0.1.3" -> "0.1.3". */
    fun plain(tag: String): String = tag.trim().replaceFirst(Regex("^[vV]"), "")

    /** Null for anything but a plain version, like test builds' tags. */
    fun parse(version: String): List<Int>? {
        val v = plain(version)
        if (!plainVersion.matches(v)) return null
        return v.split(".").map { it.toIntOrNull() ?: return null }
    }

    /** Whether [latest] is a higher version than [current]. */
    fun isNewer(latest: String, current: String): Boolean {
        val a = parse(latest) ?: return false
        val b = parse(current) ?: return false
        for (i in 0 until maxOf(a.size, b.size)) {
            val x = a.getOrElse(i) { 0 }
            val y = b.getOrElse(i) { 0 }
            if (x != y) return x > y
        }
        return false
    }

    /**
     * Whether [latest] deserves an alert: newer than the app, and newer than
     * the last version you were [told] about, so each one alerts only once.
     */
    fun shouldTell(latest: String, installed: String, told: String?): Boolean =
        isNewer(latest, installed) && (told == null || isNewer(latest, told))
}

/** Tapping the update alert. [MainActivity] picks it up. */
object UpdateOpen {
    private const val UPDATE = "openUpdate"

    fun intent(c: Context): PendingIntent = PendingIntent.getActivity(
        c, 0,
        Intent(c, MainActivity::class.java)
            .setAction("${c.packageName}.APP_UPDATE")
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
            .putExtra(UPDATE, true),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** Whether [i] is a fresh tap, not the app opened again from Recents. */
    fun read(i: Intent?): Boolean = i != null && i.getBooleanExtra(UPDATE, false) &&
        i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0
}

class UpdateAlertJob : JobService() {
    override fun onStartJob(params: JobParameters?): Boolean {
        thread {
            // No connection, GitHub errors, too many requests: silent, and
            // tomorrow's check tries again.
            runCatching { UpdateAlerts.check(applicationContext) }
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters?) = false
}

/** Kyomiru was just updated: the check goes on without opening the app. */
class AppUpdated : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        runCatching { UpdateAlerts.refresh(context.applicationContext) }
    }
}

/** What lib/data/update_alerts.dart asks of Android. */
class UpdateChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    /** A tapped alert that the app hasn't opened yet. */
    var pending: Map<String, Any?>? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val c = activity.applicationContext
        when (call.method) {
            "watch" -> {
                runCatching { UpdateAlerts.watch(c, call.arguments == true) }
                result.success(null)
            }
            // Handed over once, so turning the phone doesn't open it again.
            "takeOpen" -> {
                result.success(pending)
                pending = null
            }
            "seen" -> {
                val version = call.argument<String>("version") ?: ""
                val sample = call.argument<Boolean>("sample") ?: false
                runCatching { UpdateAlerts.seen(c, version, sample) }
                result.success(null)
            }
            // Test builds only: the alert, for a made-up release.
            "sample" -> {
                val tag = call.argument<String>("tag")
                val release = call.argument<String>("release")
                if (UpdateAlerts.testBuild(c) && tag != null && release != null) {
                    runCatching { UpdateAlerts.show(c, tag, release, sample = true) }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
