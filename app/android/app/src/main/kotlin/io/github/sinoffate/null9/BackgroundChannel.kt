package io.github.sinoffate.null9

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** What the Dart code asks of Android to keep working in the background, and hears from it. */
class BackgroundChannel(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/background")
    private val main = Handler(Looper.getMainLooper())
    private val power = context.getSystemService(PowerManager::class.java)
    private val alarms = context.getSystemService(AlarmManager::class.java)

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hold" -> BackgroundService.hold(context) { result.success(it) }
            "release" -> {
                BackgroundService.release(context)
                result.success(null)
                // Not now: this call still runs in the engine that may go.
                main.post { AppEngine.release() }
            }
            "state" -> result.success(
                mapOf(
                    "mayNotify" to
                        context.getSystemService(NotificationManager::class.java)
                            .areNotificationsEnabled(),
                    "mayUseBattery" to power.isIgnoringBatteryOptimizations(context.packageName),
                ),
            )
            "askToNotify" -> {
                val screen = AppEngine.screen
                if (Build.VERSION.SDK_INT < 33 || screen == null) {
                    result.success(null)
                } else {
                    screen.askFor(Manifest.permission.POST_NOTIFICATIONS) { result.success(null) }
                }
            }
            "openNotificationSettings" -> {
                val page = if (Build.VERSION.SDK_INT >= 26) {
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                } else {
                    appPage()
                }
                result.success(open(page))
            }
            // The list of apps, not a direct question: Google's store has rules for that.
            "openBatterySettings" ->
                result.success(open(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)))
            "stayAwake" -> {
                stayAwake(call.arguments<Int>()!!.toLong())
                result.success(null)
            }
            "wakeIn" -> {
                wakeIn(call.arguments<Int>())
                result.success(null)
            }
            "call" -> {
                BackgroundService.setCall(
                    context,
                    BackgroundService.Call.valueOf(call.arguments as String),
                )
                result.success(null)
            }
            "listening" -> {
                BackgroundService.setListening(context, call.arguments as Boolean)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun open(page: Intent): Boolean {
        val screen = AppEngine.screen ?: return false
        for (intent in listOf(page, appPage())) {
            try {
                screen.startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
                // Some phones leave out a page.
            }
        }
        return false
    }

    private fun appPage() =
        Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", context.packageName, null),
        )

    /** Keeps the processor on, at most for [millis]. */
    private fun stayAwake(millis: Long): PowerManager.WakeLock =
        power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "null9:connection").apply {
            acquire(millis)
        }

    /** Wakes the phone once after [millis], in place of the time set before. Null: never. */
    @SuppressLint("MissingPermission")
    private fun wakeIn(millis: Int?) {
        val intent = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, StartReceiver::class.java).setAction(StartReceiver.WAKE),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        if (millis == null) return alarms.cancel(intent)
        // Not exact, which needs no permission. It also fires while the phone dozes.
        alarms.setAndAllowWhileIdle(
            AlarmManager.ELAPSED_REALTIME_WAKEUP,
            SystemClock.elapsedRealtime() + millis,
            intent,
        )
    }

    /** Something may have cut the connection. Keeps the phone awake until Dart has looked. */
    fun wake(isNewNetwork: Boolean) {
        val lock = stayAwake(LONGEST_LOOK)
        channel.invokeMethod(
            "wake",
            isNewNetwork,
            object : MethodChannel.Result {
                override fun success(result: Any?) = done()

                override fun error(code: String, message: String?, details: Any?) = done()

                override fun notImplemented() = done()

                private fun done() {
                    if (lock.isHeld) lock.release()
                }
            },
        )
    }

    /** The person pressed "Stop" in the notification about the sound of a share. */
    fun stopListening() = channel.invokeMethod("stopListening", null)

    /** Android ended the service while it was still wanted. */
    fun stopped() = channel.invokeMethod("stopped", null)

    private companion object {
        const val LONGEST_LOOK = 30_000L
    }
}
