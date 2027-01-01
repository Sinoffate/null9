package io.github.sinoffate.null9

import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Notifications about messages. Their text is only kept in memory, and never logged.
 *
 * Android lets an app hide text from the lock screen only if the person chose that in the
 * phone's own settings. So while the phone is locked, this shows notifications without
 * names or text, and puts those back when it is unlocked.
 */
class PhoneNotices(private val context: Context, messenger: BinaryMessenger) {
    private class Shown(
        val title: String,
        val text: String,
        val isPrivate: Boolean,
        val lockedTitle: String?,
        val lockedText: String,
        val isSilent: Boolean,
        /** The id and the words of each button. */
        val actions: List<Pair<String, String>>,
    )

    private val channel = MethodChannel(messenger, "null9/notices")
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val keyguard = context.getSystemService(KeyguardManager::class.java)
    private val shown = mutableMapOf<Int, Shown>()
    private var hidesWhenLocked = true
    private var isLocked = keyguard.isKeyguardLocked

    private val onScreen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            // The lock can come a little after the screen goes dark.
            val locked =
                intent.action == Intent.ACTION_SCREEN_OFF || keyguard.isKeyguardLocked
            if (locked == isLocked) return
            isLocked = locked
            showAgain()
        }
    }

    init {
        channel.setMethodCallHandler(::onCall)
        // Only Android itself can send these.
        context.registerReceiver(
            onScreen,
            IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            },
        )
    }

    fun close() = context.unregisterReceiver(onScreen)

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "show" -> {
                val id = call.argument<Int>("id")!!
                val text = call.argument<String>("body")!!
                shown[id] = Shown(
                    call.argument("title")!!,
                    text,
                    call.argument("isPrivate")!!,
                    call.argument("lockedTitle"),
                    call.argument("lockedBody") ?: text,
                    call.argument("isSilent")!!,
                    call.argument<List<String>>("actionIds")!!
                        .zip(call.argument<List<String>>("actionLabels")!!),
                )
                post(id, alerts = call.argument("alerts")!!)
            }
            "clear" -> {
                val id = call.arguments<Int>()!!
                shown.remove(id)
                manager.cancel(id)
            }
            "clearAll" -> clearAll()
            "hideWhenLocked" -> {
                hidesWhenLocked = call.arguments<Boolean>()!!
                showAgain()
            }
            else -> return result.notImplemented()
        }
        // Null9 may have lost the permission since. The app then says so.
        result.success(manager.areNotificationsEnabled())
    }

    /** Also what an earlier run left behind, but not the service's own notification. */
    private fun clearAll() {
        shown.clear()
        for (active in manager.activeNotifications) {
            if (active.id != BackgroundService.ID) manager.cancel(active.id)
        }
    }

    /** Leaves alone what the person swiped away. */
    private fun showAgain() {
        val visible = manager.activeNotifications.map { it.id }.toSet()
        for (id in shown.keys) if (id in visible) post(id, alerts = false)
    }

    private fun post(id: Int, alerts: Boolean) {
        val notice = shown[id]!!
        val hidden = builder(alerts, notice.isSilent)
            .setContentTitle(notice.lockedTitle ?: context.getString(R.string.new_message))
        // Android may not have said yet that the phone was locked. Only [onScreen] may change
        // [isLocked], because it then also hides the notifications from before.
        val locked = isLocked || keyguard.isKeyguardLocked
        val hides = hidesWhenLocked && notice.isPrivate
        if (locked && hides) return manager.notify(id, finish(hidden, id))
        val text = if (locked) notice.lockedText else notice.text
        val builder = builder(alerts, notice.isSilent)
            .setContentTitle(notice.title)
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(text))
        if (hides) {
            builder.setVisibility(Notification.VISIBILITY_PRIVATE).setPublicVersion(hidden.build())
        } else {
            builder.setVisibility(Notification.VISIBILITY_PUBLIC)
        }
        notice.actions.forEachIndexed { at, (action, label) ->
            val button = Notification.Action.Builder(null, label, pressed(id, at, action))
            // Whoever holds a locked phone may not answer for its owner.
            if (Build.VERSION.SDK_INT >= 31) button.setAuthenticationRequired(notice.isPrivate)
            builder.addAction(button.build())
        }
        manager.notify(id, finish(builder, id))
    }

    /** Only this app can send it. */
    private fun pressed(id: Int, at: Int, action: String): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            // One for each button of each notice, or the last one made would replace it.
            id * MOST_ACTIONS + at,
            Intent(context, StartReceiver::class.java)
                .setAction(StartReceiver.NOTICE_ACTION)
                .putExtra(NOTICE, id)
                .putExtra(ACTION, action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    private fun builder(alerts: Boolean, isSilent: Boolean): Notification.Builder {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            // Android decides by the channel whether anything makes a sound.
            val channel = if (isSilent) {
                NotificationChannel(
                    SILENT_CHANNEL,
                    context.getString(R.string.sleep_timer),
                    NotificationManager.IMPORTANCE_LOW,
                )
            } else {
                NotificationChannel(
                    CHANNEL,
                    context.getString(R.string.messages),
                    NotificationManager.IMPORTANCE_HIGH,
                )
            }
            manager.createNotificationChannel(channel)
            Notification.Builder(context, channel.id)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(
                    if (isSilent) Notification.PRIORITY_LOW else Notification.PRIORITY_HIGH,
                )
                .setDefaults(if (alerts && !isSilent) Notification.DEFAULT_ALL else 0)
        }
        return builder
            .setSmallIcon(R.drawable.ic_notice)
            .setCategory(
                if (isSilent) Notification.CATEGORY_STATUS else Notification.CATEGORY_MESSAGE,
            )
            .setOnlyAlertOnce(!alerts)
    }

    private fun finish(builder: Notification.Builder, id: Int): Notification = builder
        .setAutoCancel(true)
        .setContentIntent(
            PendingIntent.getActivity(
                context,
                id,
                // SINGLE_TOP keeps a screen that is open.
                Intent(context, MainActivity::class.java)
                    .putExtra(OPENED, id)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            ),
        )
        .build()

    /** Tells the Dart code if the person opened the app from a notification. */
    fun onIntent(intent: Intent) {
        val id = intent.getIntExtra(OPENED, 0)
        if (id != 0) channel.invokeMethod("opened", id)
    }

    /** Tells the Dart code which button of a notification the person pressed. */
    fun onAction(intent: Intent) {
        val action = intent.getStringExtra(ACTION) ?: return
        channel.invokeMethod("action", listOf(intent.getIntExtra(NOTICE, 0), action))
    }

    private companion object {
        const val CHANNEL = "messages"
        const val SILENT_CHANNEL = "sleep_timer"
        const val MOST_ACTIONS = 3
        const val NOTICE = "io.github.sinoffate.null9.NOTICE"
        const val ACTION = "io.github.sinoffate.null9.ACTION"
        const val OPENED = "io.github.sinoffate.null9.OPENED"
    }
}
