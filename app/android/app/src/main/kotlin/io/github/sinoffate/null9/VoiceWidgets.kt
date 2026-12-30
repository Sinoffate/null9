package io.github.sinoffate.null9

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.appwidget.AppWidgetProviderInfo
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.format.DateFormat
import android.view.View
import android.widget.RemoteViews
import java.security.SecureRandom
import java.util.Date
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** Android's side of the widget with voice channels. [VoiceWidgets] does the work. */
class VoiceWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        VoiceWidgets.draw(context, ids)

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        options: Bundle,
    ) = VoiceWidgets.draw(context, intArrayOf(id))

    override fun onDeleted(context: Context, ids: IntArray) = VoiceWidgets.forget(context, ids)

    override fun onRestored(context: Context, oldIds: IntArray, newIds: IntArray) =
        VoiceWidgets.move(context, oldIds, newIds)

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == VoiceWidgets.LOOK_AGAIN) {
            VoiceWidgets.lookAgain(context, intent.getLongExtra(VoiceWidgets.AS_OF, 0))
        } else {
            super.onReceive(context, intent)
        }
    }
}

/**
 * The widgets with voice channels on the home screen.
 *
 * Which channels each one has is saved. Who is in them is only kept in memory, like the text of
 * a notification. The Dart code says who that is, in `lib/voice_widgets`. From then on this
 * watches how old it gets, because the app may not run any more by then.
 */
object VoiceWidgets {
    class Channel(val id: String, val name: String)

    class Placed(val serverId: String, val server: String, val channels: List<Channel>)

    class Person(val name: String, val colour: Int)

    class InCall(val count: Int, val people: List<Person>)

    const val LOOK_AGAIN = "io.github.sinoffate.null9.LOOK_AGAIN"
    const val AS_OF = "io.github.sinoffate.null9.AS_OF"
    const val MOST_CHANNELS = 4

    private const val JOIN = "io.github.sinoffate.null9.JOIN"
    private const val OPEN_NOTIFICATIONS = "io.github.sinoffate.null9.OPEN_NOTIFICATIONS"
    private const val SERVER = "io.github.sinoffate.null9.SERVER"
    private const val CHANNEL = "io.github.sinoffate.null9.CHANNEL"
    private const val SECRET = "io.github.sinoffate.null9.SECRET"

    private const val FILE = "voice_widgets"
    private const val SIGNED_IN = "signed_in"
    private const val STAYS_CONNECTED = "stays_connected"
    private const val PRESS_SECRET = "press_secret"
    private const val WIDGET = "widget_"

    /** From then on, a widget says how old it is. */
    private const val OLD = 2 * 60_000L

    /** From then on, it doesn't say any more who is there. */
    private const val TOO_OLD = 30 * 60_000L

    private val main = Handler(Looper.getMainLooper())

    /** Who is in each channel. The others are empty. Null if that is not known. */
    private var calls: Map<String, InCall>? = null

    /** When [calls] was right, or the last time that was known. 0 is never. */
    private var asOf = 0L

    private fun file(context: Context) =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    private fun provider(context: Context) =
        ComponentName(context, VoiceWidgetProvider::class.java)

    private fun ids(context: Context): IntArray =
        AppWidgetManager.getInstance(context)?.getAppWidgetIds(provider(context)) ?: IntArray(0)

    // What is on each widget.

    fun placed(context: Context, id: Int): Placed? {
        val saved = file(context).getString(WIDGET + id, null) ?: return null
        return try {
            val json = JSONObject(saved)
            val channels = json.getJSONArray("channels")
            Placed(
                json.getString("serverId"),
                json.getString("server"),
                List(channels.length()) {
                    val channel = channels.getJSONObject(it)
                    Channel(channel.getString("id"), channel.getString("name"))
                },
            )
        } catch (_: JSONException) {
            null
        }
    }

    fun place(context: Context, id: Int, placed: Placed) {
        val channels = JSONArray()
        for (channel in placed.channels) {
            channels.put(JSONObject().put("id", channel.id).put("name", channel.name))
        }
        val json = JSONObject()
            .put("serverId", placed.serverId)
            .put("server", placed.server)
            .put("channels", channels)
        file(context).edit().putString(WIDGET + id, "$json").apply()
    }

    /** Those with a channel, for the Dart code. */
    fun all(context: Context): List<Map<String, Any>> = ids(context).toList().mapNotNull { id ->
        val placed = placed(context, id)?.takeIf { it.channels.isNotEmpty() }
        placed?.let {
            mapOf("id" to id, "server" to it.serverId, "channels" to it.channels.map { c -> c.id })
        }
    }

    fun forget(context: Context, ids: IntArray) {
        val changes = file(context).edit()
        for (id in ids) changes.remove(WIDGET + id)
        changes.apply()
        AppEngine.widgets?.placed()
    }

    /** After the phone's home screen was restored, the widgets have other numbers. */
    fun move(context: Context, oldIds: IntArray, newIds: IntArray) {
        val saved = oldIds.map { file(context).getString(WIDGET + it, null) }
        val changes = file(context).edit()
        for (id in oldIds) changes.remove(WIDGET + id)
        for ((id, placed) in newIds.zip(saved)) changes.putString(WIDGET + id, placed)
        changes.apply()
        AppEngine.widgets?.placed()
    }

    /** Whether Android has the widget in its list. Without it, those in use go away too. */
    fun offer(context: Context, isOffered: Boolean) {
        val apps = context.packageManager
        // The manifest has it turned off.
        val isOn = apps.getComponentEnabledSetting(provider(context)) ==
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        if (isOn == isOffered) return
        apps.setComponentEnabledSetting(
            provider(context),
            if (isOffered) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            },
            PackageManager.DONT_KILL_APP,
        )
        if (!isOffered) {
            calls = null
            file(context).edit().clear().apply()
        }
    }

    // What the Dart code says.

    fun show(context: Context, picture: Map<*, *>) {
        (picture["calls"] as? Map<*, *>)?.let { news ->
            calls = news.entries.associate { (channel, call) ->
                call as Map<*, *>
                val people = (call["people"] as List<*>).map { person ->
                    person as Map<*, *>
                    Person(person["name"] as String, (person["colour"] as Number).toInt())
                }
                channel as String to InCall((call["count"] as Number).toInt(), people)
            }
            asOf = System.currentTimeMillis()
            waitForAge(context)
        }
        (picture["isSignedIn"] as? Boolean)?.let { signedIn ->
            // Under another account, others may be there.
            if (!signedIn) calls = null
            file(context).edit()
                .putBoolean(SIGNED_IN, signedIn)
                .putBoolean(STAYS_CONNECTED, picture["staysConnected"] as Boolean)
                .apply()
        }
        if (picture["showsNumbers"] == true) {
            calls = calls?.mapValues { InCall(it.value.count, emptyList()) }
        }
        for (widget in picture["widgets"] as? List<*> ?: emptyList<Any>()) {
            widget as Map<*, *>
            val id = (widget["id"] as Number).toInt()
            val before = placed(context, id) ?: continue
            val channels = (widget["channels"] as List<*>).map { channel ->
                channel as Map<*, *>
                Channel(channel["id"] as String, channel["name"] as String)
            }
            place(context, id, Placed(before.serverId, widget["server"] as? String ?: before.server, channels))
        }
        draw(context)
    }

    // How old it is.

    private val redraw = Runnable { redrawIn?.let { lookAgain(it, asOf) } }
    private var redrawIn: Context? = null

    /** Looks again once the news is old, also if Android has ended the app by then. */
    private fun waitForAge(context: Context) {
        redrawIn = context.applicationContext
        main.removeCallbacks(redraw)
        val age = System.currentTimeMillis() - asOf
        val left = when {
            asOf == 0L || age >= TOO_OLD || age < 0 -> return
            age >= OLD -> TOO_OLD - age
            else -> OLD - age
        }
        main.postDelayed(redraw, left)
        // Neither exact nor waking the phone: nobody sees a widget while it sleeps.
        context.getSystemService(AlarmManager::class.java).set(
            AlarmManager.ELAPSED_REALTIME,
            SystemClock.elapsedRealtime() + left,
            PendingIntent.getBroadcast(
                context,
                0,
                Intent(context, VoiceWidgetProvider::class.java)
                    .setAction(LOOK_AGAIN)
                    .putExtra(AS_OF, asOf),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            ),
        )
    }

    /** [knownAsOf] is for an app that was ended, and has forgotten when that was. */
    fun lookAgain(context: Context, knownAsOf: Long) {
        if (asOf == 0L) asOf = knownAsOf
        draw(context)
        waitForAge(context)
    }

    // What it looks like.

    fun draw(context: Context, only: IntArray = ids(context)) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        for (id in only) {
            val options = manager.getAppWidgetOptions(id)
            fun size(width: String, height: String) =
                picture(context, id, options.getInt(width), options.getInt(height), options)
            // Android gives the smallest and the largest size, for a phone held upright and on
            // its side.
            manager.updateAppWidget(
                id,
                RemoteViews(
                    size(
                        AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH,
                        AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT,
                    ),
                    size(
                        AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH,
                        AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT,
                    ),
                ),
            )
        }
    }

    private fun picture(
        context: Context,
        id: Int,
        width: Int,
        height: Int,
        options: Bundle,
    ): RemoteViews {
        val file = file(context)
        val views = RemoteViews(context.packageName, R.layout.voice_widget)
        val placed = placed(context, id)
        views.setTextViewText(R.id.server, placed?.server ?: context.getString(R.string.app_name))
        views.setOnClickPendingIntent(R.id.widget, open(context, id * PRESSES, null) {})
        views.removeAllViews(R.id.rows)

        val age = System.currentTimeMillis() - asOf
        val isOld = calls == null || age !in 0 until OLD
        val problem = when {
            !file.getBoolean(SIGNED_IN, true) -> R.string.widget_sign_in
            placed == null || placed.channels.isEmpty() -> R.string.widget_choose
            isOld && !file.getBoolean(STAYS_CONNECTED, true) -> R.string.widget_connect
            else -> 0
        }
        views.setViewVisibility(R.id.problem, if (problem == 0) View.GONE else View.VISIBLE)
        views.setViewVisibility(R.id.age, View.GONE)
        if (problem != 0) {
            views.setTextViewText(R.id.problem_text, context.getString(problem))
            val press = when (problem) {
                R.string.widget_choose -> choose(context, id)
                R.string.widget_connect ->
                    open(context, id * PRESSES + 1, OPEN_NOTIFICATIONS) {}
                else -> open(context, id * PRESSES, null) {}
            }
            views.setOnClickPendingIntent(R.id.problem, press)
            return views
        }

        val known = calls?.takeIf { age in 0 until TOO_OLD }
        if (isOld && asOf != 0L) {
            val time = DateFormat.getTimeFormat(context).format(Date(asOf))
            val label = if (known == null) R.string.widget_since else R.string.widget_as_of
            views.setTextViewText(R.id.age, context.getString(label, time))
            views.setViewVisibility(R.id.age, View.VISIBLE)
        }
        // Not asked for, but some phones show widgets on the lock screen all the same.
        val isOnLock = options.getInt(AppWidgetManager.OPTION_APPWIDGET_HOST_CATEGORY) ==
            AppWidgetProviderInfo.WIDGET_CATEGORY_KEYGUARD
        val scale = context.resources.configuration.fontScale
        val rowHeight = maxOf(48f, 12 + 36 * scale) + 8
        val room = ((height - 28 - 18 * scale) / rowHeight).toInt()
        for ((place, channel) in placed!!.channels.take(maxOf(1, room)).withIndex()) {
            val row = RemoteViews(context.packageName, R.layout.voice_widget_row)
            val call = known?.get(channel.id)
            val people = if (isOnLock) emptyList() else call?.people ?: emptyList()
            val who = when {
                known == null -> context.getString(R.string.widget_unknown)
                call == null -> context.getString(R.string.widget_nobody)
                people.isEmpty() -> count(context, call.count)
                else -> names(context, people, call.count)
            }
            row.setTextViewText(R.id.channel, channel.name)
            row.setTextViewText(R.id.who, who)
            row.setTextColor(
                R.id.channel,
                context.getColor(if (isOld) R.color.widget_muted else R.color.widget_text),
            )
            // How many more there are matters more than the faces.
            val showsFaces = width >= if (call != null && call.count > people.size) 320 else 220
            for ((index, face) in FACES.withIndex()) {
                val person = people.getOrNull(index).takeIf { showsFaces }
                row.setViewVisibility(face[0], if (person == null) View.GONE else View.VISIBLE)
                if (person == null) continue
                row.setInt(face[1], "setColorFilter", person.colour)
                row.setInt(face[1], "setImageAlpha", if (isOld) 140 else 255)
                row.setTextViewText(face[2], initial(person.name))
            }
            val spoken = if (people.isEmpty()) who else "${count(context, call!!.count)}, $who"
            row.setContentDescription(
                R.id.row,
                context.getString(R.string.widget_join, channel.name, spoken),
            )
            row.setOnClickPendingIntent(
                R.id.row,
                open(context, id * PRESSES + 2 + place, JOIN) {
                    putExtra(SERVER, placed.serverId)
                    putExtra(CHANNEL, channel.id)
                },
            )
            views.addView(R.id.rows, row)
        }
        return views
    }

    private fun count(context: Context, count: Int) =
        context.resources.getQuantityString(R.plurals.widget_people, count, count)

    private fun names(context: Context, people: List<Person>, count: Int): String {
        val names = people.joinToString(", ") { it.name }
        val more = count - people.size
        return if (more > 0) context.getString(R.string.widget_more, names, more) else names
    }

    /** One character as people see it, which can be several to a computer. */
    private fun initial(name: String): String {
        val ends = java.text.BreakIterator.getCharacterInstance().apply { setText(name) }
        val end = ends.next()
        return if (end == java.text.BreakIterator.DONE) "?" else name.substring(0, end).uppercase()
    }

    /** The numbers of what can be pressed on one widget: the rest, a problem and 4 channels. */
    private const val PRESSES = 6

    private val FACES = listOf(
        intArrayOf(R.id.face1, R.id.face1_back, R.id.face1_text),
        intArrayOf(R.id.face2, R.id.face2_back, R.id.face2_text),
        intArrayOf(R.id.face3, R.id.face3_back, R.id.face3_text),
    )

    // What a press does.

    private fun open(
        context: Context,
        number: Int,
        action: String?,
        fill: Intent.() -> Unit,
    ): PendingIntent {
        // SINGLE_TOP keeps a screen that is open.
        val intent = Intent(context, MainActivity::class.java)
            .setAction(action ?: Intent.ACTION_MAIN)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (action == JOIN) intent.putExtra(SECRET, secret(context))
        intent.fill()
        return PendingIntent.getActivity(
            context,
            number,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private fun choose(context: Context, id: Int): PendingIntent = PendingIntent.getActivity(
        context,
        id,
        Intent(context, ChooseChannelsActivity::class.java)
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    /** Any app can open Null9's screen, but only a widget knows this. */
    private fun secret(context: Context): String {
        file(context).getString(PRESS_SECRET, null)?.let { return it }
        val bytes = ByteArray(16).also(SecureRandom()::nextBytes)
        val made = bytes.joinToString("") { "%02x".format(it) }
        file(context).edit().putString(PRESS_SECRET, made).apply()
        return made
    }

    /** Tells the Dart code what the person pressed, if this came from a widget. */
    fun onIntent(context: Context, intent: Intent) {
        when (intent.action) {
            JOIN -> {
                val secret = file(context).getString(PRESS_SECRET, null) ?: return
                if (intent.getStringExtra(SECRET) != secret) return
                val server = intent.getStringExtra(SERVER) ?: return
                val channel = intent.getStringExtra(CHANNEL) ?: return
                AppEngine.widgets?.tell("join", listOf(server, channel))
            }
            OPEN_NOTIFICATIONS -> AppEngine.widgets?.tell("openNotifications", null)
        }
    }
}
