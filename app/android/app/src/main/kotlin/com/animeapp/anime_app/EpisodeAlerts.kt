package com.animeapp.anime_app

import android.app.Activity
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
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.app.Notification
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.service.notification.StatusBarNotification
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * New-episode alerts. The app hands over the shows you watch; about twice a
 * day Android runs [EpisodeAlertJob], which asks AniList what aired since the
 * last check and shows one notification per show (grouped when several).
 * Uses Android's own job scheduler: nothing extra to install, and it only
 * runs with a network connection.
 *
 * Tapping an alert only opens a page (see [AlertOpen]). Nothing here marks
 * anything as watched.
 */
object EpisodeAlerts {
    private const val PREFS = "episode_alerts"
    private const val JOB = 4301
    private const val CHANNEL = "episodes"
    private const val GROUP = "new_episodes"
    private const val SUMMARY = 9999
    private const val FIRST = 10000
    private const val LINE = "line"
    private const val MAX_COVER = 2_000_000
    private const val CRIMSON = 0xFFA8545B.toInt()

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** A show to check. [watched] and [cover] are null when not known. */
    class Show(val id: Int, val title: String, val watched: Int?, val cover: String?) {
        fun toJson(): JSONObject = JSONObject().put("title", title).apply {
            if (watched != null) put("watched", watched)
            if (cover != null) put("cover", cover)
        }
    }

    /** Versions up to 0.1.1 saved only the title. */
    private fun showFrom(id: Int, saved: Any?): Show = if (saved is JSONObject) {
        Show(
            id,
            saved.optString("title").ifEmpty { "A show you watch" },
            saved.optInt("watched", 0).takeIf { it > 0 },
            saved.optString("cover").ifEmpty { null },
        )
    } else {
        Show(id, (saved as? String) ?: "A show you watch", null, null)
    }

    /** On or off, and which shows. */
    fun watch(c: Context, on: Boolean, shows: List<Show>) {
        val saved = JSONObject()
        shows.forEach { saved.put(it.id.toString(), it.toJson()) }
        prefs(c).edit().putString("shows", saved.toString()).apply()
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
        show(c, newest.map { (id, episode) -> showFrom(id, shows.opt(id.toString())) to episode })
        p.edit().putLong("last", now).apply()
    }

    /** One alert per show and its episode. Needs a background thread: covers. */
    @Synchronized
    fun show(c: Context, episodes: List<Pair<Show, Int>>) {
        if (episodes.isEmpty()) return
        val manager = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL, "New episodes", NotificationManager.IMPORTANCE_DEFAULT,
                ),
            )
        }
        // Alerts from an earlier check that you haven't touched count too.
        val fresh = episodes.map { FIRST + it.first.id }.toSet()
        val earlier = alertsShown(manager).filter { it.id !in fresh }
        val all = earlier.associate { it.id to lineOf(it) } +
            episodes.associate { (show, episode) -> FIRST + show.id to line(show, episode) }
        val several = all.size > 1
        if (several) earlier.forEach { regroup(c, manager, it, GROUP) }
        for ((show, episode) in episodes) notify(c, manager, show, episode, several)
        if (several) summary(c, manager, all.values.toList(), quiet = false)
    }

    /** One show in the group's list: "Black Clover Season 2 · ep 12". */
    private fun line(show: Show, episode: Int) = "${show.title} · ep $episode"

    private fun lineOf(n: StatusBarNotification) = n.notification.extras.getString(LINE) ?: ""

    /** The alerts on screen now, without the group's own. */
    private fun alertsShown(manager: NotificationManager): List<StatusBarNotification> =
        runCatching {
            manager.activeNotifications.filter { it.notification.extras.containsKey(LINE) }
        }.getOrDefault(emptyList())

    /**
     * Moves an alert on screen to another [group], without a sound: in a
     * group where only the group's own alert may sound, it stays quiet.
     */
    private fun regroup(
        c: Context, manager: NotificationManager, n: StatusBarNotification, group: String,
    ) {
        if (n.notification.group == group) return
        runCatching {
            val b = Notification.Builder.recoverBuilder(c, n.notification)
                .setGroup(group).setOnlyAlertOnce(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                b.setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
            }
            manager.notify(n.id, b.build())
        }
    }

    /** Takes away the alert you used. Android doesn't do that for buttons. */
    fun dismiss(c: Context, id: Int) {
        val manager = c.getSystemService(NotificationManager::class.java)
        runCatching { manager.cancel(FIRST + id) }
        thread { recount(c, id) }
    }

    /** Alert [gone] was used or swiped away: the group follows, silently. */
    @Synchronized
    fun recount(c: Context, gone: Int) {
        val manager = c.getSystemService(NotificationManager::class.java)
        fun left() = alertsShown(manager).filter { it.id != FIRST + gone }
        val now = left()
        val grouped = runCatching {
            manager.activeNotifications.any { it.id == SUMMARY }
        }.getOrDefault(false)
        if (!grouped) return
        if (now.size > 1) {
            summary(c, manager, now.map(::lineOf), quiet = true)
            return
        }
        // One alert needs no group. Removing the group's own alert takes
        // everything in it along, so the last one has to be out first.
        now.forEach { regroup(c, manager, it, "$GROUP.${it.id}") }
        var tries = 0
        while (left().any { it.notification.group == GROUP }) {
            if (++tries > 20) return
            Thread.sleep(100)
        }
        runCatching { manager.cancel(SUMMARY) }
    }

    private fun builder(c: Context, several: Boolean): Notification.Builder {
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(c, CHANNEL).apply {
                // Several at once make one sound, not one each.
                if (several) setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
            }
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(c)
        }
        return b.setSmallIcon(R.drawable.ic_stat_kyomiru)
            .setColor(CRIMSON)
            .setGroup(if (several) GROUP else null)
            .setAutoCancel(true)
    }

    private fun summary(
        c: Context, manager: NotificationManager, lines: List<String>, quiet: Boolean,
    ) {
        val title = "${lines.size} new episodes"
        val list = Notification.InboxStyle().setBigContentTitle(title)
        lines.forEach { list.addLine(it) }
        val n = builder(c, true)
            .setContentTitle(title)
            .setContentText(lines.joinToString(", "))
            .setStyle(list)
            .setGroupSummary(true)
            .setOnlyAlertOnce(quiet)
            .setContentIntent(
                c.packageManager.getLaunchIntentForPackage(c.packageName)?.let {
                    PendingIntent.getActivity(
                        c, 0, it,
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                    )
                },
            )
            .build()
        runCatching { manager.notify(SUMMARY, n) }
    }

    private fun notify(
        c: Context, manager: NotificationManager, show: Show, episode: Int, several: Boolean,
    ) {
        val text = "Episode $episode is out." +
            (show.watched?.takeIf { it < episode }?.let { " You're on episode $it." } ?: "")
        val open = AlertOpen.intent(c, show, null)
        val n = builder(c, several)
            .setContentTitle(show.title)
            .addExtras(Bundle().apply { putString(LINE, line(show, episode)) })
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setDeleteIntent(AlertSwiped.intent(c, show.id))
            .addAction(action("Watch episode $episode", AlertOpen.intent(c, show, episode)))
            .addAction(action("Open show", open))
            .apply { cover(show.cover)?.let { setLargeIcon(it) } }
            .build()
        runCatching { manager.notify(FIRST + show.id, n) }
    }

    private fun action(label: String, intent: PendingIntent) =
        Notification.Action.Builder(null as Icon?, label, intent).build()

    /** The cover as a small square, or null when it can't be had. */
    private fun cover(url: String?): Bitmap? {
        if (url == null) return null
        return runCatching {
            // AniList keeps a smaller copy next to the large one.
            val small = url.replace("/cover/large/", "/cover/medium/")
            val conn = URL(small).openConnection() as HttpURLConnection
            val bytes = try {
                conn.connectTimeout = 8000
                conn.readTimeout = 8000
                if (conn.responseCode != 200 || conn.contentLength > MAX_COVER) return null
                conn.inputStream.use { it.readBytes() }
            } finally {
                conn.disconnect()
            }
            val full = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
            val side = minOf(full.width, full.height)
            val square = Bitmap.createBitmap(
                full, (full.width - side) / 2, (full.height - side) / 4, side, side,
            )
            Bitmap.createScaledBitmap(square, 256, 256, true)
        }.getOrNull()
    }
}

/**
 * What an alert asks the app to open: a show, and maybe an episode to play.
 * [MainActivity] picks it up and lib/screens/alert_opener.dart opens it.
 */
object AlertOpen {
    private const val ID = "alertShow"
    private const val TITLE = "alertTitle"
    private const val COVER = "alertCover"
    private const val EPISODE = "alertEpisode"

    /**
     * Android treats two of these as the same when only the extras differ, so
     * the show and the button are part of the action: every show, and each of
     * its two targets, gets its own.
     */
    fun intent(c: Context, show: EpisodeAlerts.Show, episode: Int?): PendingIntent {
        val what = if (episode == null) "SHOW" else "WATCH"
        val i = Intent(c, MainActivity::class.java)
            .setAction("${c.packageName}.ALERT_$what.${show.id}")
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
            .putExtra(ID, show.id)
            .putExtra(TITLE, show.title)
            .putExtra(COVER, show.cover)
        if (episode != null) i.putExtra(EPISODE, episode)
        return PendingIntent.getActivity(
            c, show.id, i,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    /** What [i] asks for, or null when it isn't from an alert. */
    fun read(i: Intent?): Map<String, Any?>? {
        val id = i?.getIntExtra(ID, 0) ?: 0
        if (i == null || id == 0) return null
        // Opened again from Recents: that's an old tap, not a new one.
        if (i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        return mapOf(
            "id" to id,
            "title" to i.getStringExtra(TITLE),
            "cover" to i.getStringExtra(COVER),
            "episode" to i.getIntExtra(EPISODE, 0).takeIf { it > 0 },
        )
    }
}

/** You swiped an alert away. */
class AlertSwiped : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val done = goAsync()
        thread {
            runCatching {
                EpisodeAlerts.recount(context.applicationContext, intent.getIntExtra(ID, 0))
            }
            done.finish()
        }
    }

    companion object {
        private const val ID = "id"

        fun intent(c: Context, id: Int): PendingIntent = PendingIntent.getBroadcast(
            c, id, Intent(c, AlertSwiped::class.java).putExtra(ID, id),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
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
    /** An alert you tapped that the app hasn't opened yet. */
    var pending: Map<String, Any?>? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val c = activity.applicationContext
        when (call.method) {
            "watch" -> {
                val on = call.argument<Boolean>("on") ?: false
                val shows = call.argument<List<Map<String, Any?>>>("shows").orEmpty()
                runCatching { EpisodeAlerts.watch(c, on, shows.mapNotNull(::show)) }
                result.success(null)
            }
            // Handed over once, so turning the phone doesn't open it again.
            "takeOpen" -> {
                result.success(pending)
                pending = null
            }
            // Test builds only: real-looking alerts without waiting for one.
            "sample" -> {
                if (c.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
                    val shows = call.argument<List<Map<String, Any?>>>("shows").orEmpty()
                    val list = shows.mapNotNull { m ->
                        show(m)?.let { it to ((m["episode"] as? Int) ?: 1) }
                    }
                    thread { runCatching { EpisodeAlerts.show(c, list) } }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun show(m: Map<String, Any?>): EpisodeAlerts.Show? {
        val id = m["id"] as? Int ?: return null
        return EpisodeAlerts.Show(
            id, m["title"] as? String ?: return null, m["watched"] as? Int, m["cover"] as? String,
        )
    }
}
