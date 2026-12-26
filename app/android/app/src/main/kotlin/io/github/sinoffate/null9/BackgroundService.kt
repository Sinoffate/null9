package io.github.sinoffate.null9

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * Keeps the app running without a screen, so that it stays connected and can show
 * notifications. Android shows a lasting notification meanwhile.
 *
 * It only does this for notifications so far. Calls will be another reason to hold it, with
 * their own service type.
 */
class BackgroundService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var network: ConnectivityManager.NetworkCallback? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Even if it is not wanted any more: Android ends an app that was asked to and does not.
        val runs = try {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(ID, lasting(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(ID, lasting())
            }
            true
        } catch (_: IllegalStateException) {
            // Android does not allow it from the background now.
            false
        } catch (_: SecurityException) {
            false
        }
        if (!runs || !isHeld(this)) {
            answer(runs)
            stopSelf()
            return START_NOT_STICKY
        }
        isRunning = true
        AppEngine.run(this)
        watchNetwork()
        answer(true)
        return START_STICKY
    }

    override fun onDestroy() {
        network?.let(getSystemService(ConnectivityManager::class.java)::unregisterNetworkCallback)
        network = null
        isRunning = false
        if (isHeld) AppEngine.background?.stopped()
        super.onDestroy()
    }

    /** A connection does not move to another network by itself. */
    private fun watchNetwork() {
        if (network != null) return
        val networks = getSystemService(ConnectivityManager::class.java)
        var known: Network? = networks.activeNetwork
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                main.post {
                    if (network != known) AppEngine.background?.wake(isNewNetwork = true)
                    known = network
                }
            }

            override fun onLost(network: Network) {
                main.post { if (network == known) known = null }
            }
        }
        networks.registerDefaultNetworkCallback(callback)
        network = callback
    }

    private fun lasting(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(
                    CHANNEL,
                    getString(R.string.connection),
                    NotificationManager.IMPORTANCE_LOW,
                ).apply { setShowBadge(false) },
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        return builder
            .setSmallIcon(R.drawable.ic_notice)
            .setContentTitle(getString(R.string.connection_title))
            .setContentText(getString(R.string.connection_text))
            .setContentIntent(
                PendingIntent.getActivity(
                    this,
                    0,
                    Intent(this, MainActivity::class.java),
                    PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .build()
    }

    companion object {
        /** Messages count up from 1, so this one is out of their way. */
        const val ID = -1
        private const val CHANNEL = "connection"
        private const val FILE = "background"
        private const val WANTED = "notifications"

        var isRunning = false
            private set

        /** Whether the app still wants the service in this run of the app. */
        var isHeld = false
            private set

        private var waiting = mutableListOf<(Boolean) -> Unit>()

        /** Runs the service until [release], also after the phone restarts. */
        fun hold(context: Context, onAnswer: (Boolean) -> Unit) {
            want(context, true)
            if (isRunning) return onAnswer(true)
            waiting.add(onAnswer)
            if (!start(context)) answer(false)
        }

        fun release(context: Context) {
            want(context, false)
            // One that is still starting stops by itself. Android would end the app otherwise.
            if (isRunning) context.stopService(Intent(context, BackgroundService::class.java))
        }

        /** For when Android starts the app: the Dart code has not asked for anything yet. */
        fun startIfWanted(context: Context) {
            if (isHeld(context)) start(context)
        }

        private fun start(context: Context): Boolean = try {
            val intent = Intent(context, BackgroundService::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
            true
        } catch (_: IllegalStateException) {
            false
        }

        private fun answer(runs: Boolean) {
            val answered = waiting
            waiting = mutableListOf()
            answered.forEach { it(runs) }
        }

        private fun want(context: Context, wanted: Boolean) {
            isHeld = wanted
            context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
                .putBoolean(WANTED, wanted).apply()
        }

        private fun isHeld(context: Context): Boolean {
            isHeld = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
                .getBoolean(WANTED, false)
            return isHeld
        }
    }
}
