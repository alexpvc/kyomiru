package com.animeapp.anime_app

import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.app.Notification
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * New-episode alerts. The app hands over the AniList ids of the shows you
 * watch; about twice a day Android runs [EpisodeAlertJob], which asks AniList
 * what aired since the last check and shows one notification per show.
 * Uses Android's own job scheduler: nothing extra to install, and it only
 * runs with a network connection.
 */
object EpisodeAlerts {
    private const val PREFS = "episode_alerts"
    private const val JOB = 4301
    private const val CHANNEL = "episodes"

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** On or off, and which shows (AniList id to title). */
    fun watch(c: Context, on: Boolean, shows: Map<Int, String>) {
        val ids = JSONObject()
        shows.forEach { (id, title) -> ids.put(id.toString(), title) }
        prefs(c).edit().putString("shows", ids.toString()).apply()
        val jobs = c.getSystemService(JobScheduler::class.java)
        if (!on || shows.isEmpty()) {
            jobs.cancel(JOB)
            prefs(c).edit().remove("last").apply()
            return
        }
        if (jobs.getPendingJob(JOB) != null) return
        // Start counting from now, so turning alerts on doesn't bring a
        // flood of old episodes.
        if (!prefs(c).contains("last")) {
            prefs(c).edit().putLong("last", System.currentTimeMillis() / 1000).apply()
        }
        val job = JobInfo.Builder(JOB, ComponentName(c, EpisodeAlertJob::class.java))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPeriodic(12 * 60 * 60 * 1000L, 2 * 60 * 60 * 1000L)
            .setPersisted(true)
            .build()
        jobs.schedule(job)
    }

    /** Asks AniList and notifies. Runs off the main thread. */
    fun check(c: Context) {
        val p = prefs(c)
        val shows = JSONObject(p.getString("shows", "{}") ?: "{}")
        if (shows.length() == 0) return
        val now = System.currentTimeMillis() / 1000
        val from = p.getLong("last", now)
        if (from >= now) return
        val ids = JSONArray()
        shows.keys().forEach { ids.put(it.toInt()) }
        val query = """
            query(${'$'}ids: [Int], ${'$'}from: Int, ${'$'}to: Int) {
              Page(perPage: 50) {
                airingSchedules(mediaId_in: ${'$'}ids, airingAt_greater: ${'$'}from,
                    airingAt_lesser: ${'$'}to, sort: TIME) {
                  episode mediaId
                }
              }
            }
        """.trimIndent()
        val body = JSONObject()
            .put("query", query)
            .put("variables", JSONObject().put("ids", ids).put("from", from).put("to", now))
        val conn = URL("https://graphql.anilist.co").openConnection() as HttpURLConnection
        val text = try {
            conn.requestMethod = "POST"
            conn.connectTimeout = 15000
            conn.readTimeout = 15000
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setRequestProperty("Accept", "application/json")
            conn.outputStream.use { it.write(body.toString().toByteArray()) }
            if (conn.responseCode != 200) return
            conn.inputStream.bufferedReader().use { it.readText() }
        } finally {
            conn.disconnect()
        }
        val list = JSONObject(text).getJSONObject("data").getJSONObject("Page")
            .getJSONArray("airingSchedules")
        // The newest episode per show.
        val newest = linkedMapOf<Int, Int>()
        for (i in 0 until list.length()) {
            val a = list.getJSONObject(i)
            newest[a.getInt("mediaId")] = a.getInt("episode")
        }
        newest.forEach { (id, episode) ->
            notify(c, id, shows.optString(id.toString(), "A show you watch"), episode)
        }
        p.edit().putLong("last", now).apply()
    }

    private fun notify(c: Context, id: Int, title: String, episode: Int) {
        val manager = c.getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL, "New episodes", NotificationManager.IMPORTANCE_DEFAULT,
                ),
            )
            Notification.Builder(c, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(c)
        }
        val open = c.packageManager.getLaunchIntentForPackage(c.packageName)
        val n = builder
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(title)
            .setContentText("Episode $episode is out")
            .setAutoCancel(true)
            .setContentIntent(
                open?.let {
                    PendingIntent.getActivity(
                        c, id, it,
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                    )
                },
            )
            .build()
        runCatching { manager.notify(10000 + id, n) }
    }
}

class EpisodeAlertJob : JobService() {
    override fun onStartJob(params: JobParameters?): Boolean {
        thread {
            val ok = runCatching { EpisodeAlerts.check(applicationContext) }.isSuccess
            jobFinished(params, !ok)
        }
        return true
    }

    override fun onStopJob(params: JobParameters?) = true
}

/** What lib/data/episode_alerts.dart asks of Android. */
class AlertChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "watch" -> {
                val on = call.argument<Boolean>("on") ?: false
                val raw = call.argument<Map<String, String>>("shows") ?: emptyMap()
                val shows = raw.mapNotNull { (k, v) -> k.toIntOrNull()?.let { it to v } }.toMap()
                runCatching { EpisodeAlerts.watch(activity.applicationContext, on, shows) }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
