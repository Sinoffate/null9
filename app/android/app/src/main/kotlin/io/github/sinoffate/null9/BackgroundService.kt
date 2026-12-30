package io.github.sinoffate.null9

import android.Manifest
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
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper

/**
 * Keeps the app running without a screen. Android shows a lasting notification meanwhile.
 *
 * There are two reasons for it, alone or together, each with service types of its own. For
 * notifications, it stays connected. For a share, it captures the screen while the person
 * uses other apps, and keeps the microphone of the call, which would go silent otherwise.
 */
class BackgroundService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var network: ConnectivityManager.NetworkCallback? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP_SHARE) AppEngine.share?.onPersonStops()
        // Even if it is not wanted any more: Android ends an app that was asked to and does not.
        val runs = show()
        answerShare(runs && isSharing)
        val isWanted = isHeld(this)
        if (!runs || !(isWanted || isSharing)) {
            answer(runs)
            stopSelf()
            return START_NOT_STICKY
        }
        running = this
        if (isWanted) {
            AppEngine.run(this)
            watchNetwork()
        }
        answer(true)
        return START_STICKY
    }

    /** Shows the notification, with the service types for what it runs for now. */
    private fun show(): Boolean {
        val types = types()
        if (isSharing) {
            if (show(types)) return true
            // The call may not use the microphone, or not from here. The share still can go on.
            if (show(types and MICROPHONE.inv())) return true
            isSharing = false
            answerShare(false)
        }
        return show(types())
    }

    private fun show(types: Int): Boolean = try {
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(ID, lasting(), types)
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

    private fun types(): Int {
        var types = 0
        // Android has no type for this before 14, and wants none.
        if (Build.VERSION.SDK_INT >= 34 && (isHeld || !isSharing)) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
        }
        if (Build.VERSION.SDK_INT >= 29 && isSharing) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            val mayRecord = checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED
            if (Build.VERSION.SDK_INT >= 30 && mayRecord) types = types or MICROPHONE
        }
        return types
    }

    /** One of the reasons to run is over. */
    private fun onLessWanted() {
        if (isHeld || isSharing) {
            show()
        } else {
            stopSelf()
        }
        if (!isHeld) stopWatchingNetwork()
    }

    override fun onDestroy() {
        stopWatchingNetwork()
        running = null
        if (isHeld) AppEngine.background?.stopped()
        super.onDestroy()
    }

    private fun stopWatchingNetwork() {
        network?.let(getSystemService(ConnectivityManager::class.java)::unregisterNetworkCallback)
        network = null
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
        // People can hide the one for the connection, and should still see that they share.
        val (id, name) = if (isSharing) {
            SHARE_CHANNEL to R.string.share
        } else {
            CHANNEL to R.string.connection
        }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(id, getString(name), NotificationManager.IMPORTANCE_LOW)
                    .apply { setShowBadge(false) },
            )
            Notification.Builder(this, id)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        if (isSharing) {
            builder.addAction(
                Notification.Action.Builder(
                    null,
                    getString(R.string.share_stop),
                    PendingIntent.getService(
                        this,
                        0,
                        Intent(this, BackgroundService::class.java).setAction(STOP_SHARE),
                        PendingIntent.FLAG_IMMUTABLE,
                    ),
                ).build(),
            )
        }
        val title = if (isSharing) R.string.share_title else R.string.connection_title
        val text = if (isSharing) R.string.share_text else R.string.connection_text
        return builder
            .setSmallIcon(R.drawable.ic_notice)
            .setContentTitle(getString(title))
            .setContentText(getString(text))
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
        private const val SHARE_CHANNEL = "share"
        private const val STOP_SHARE = "io.github.sinoffate.null9.STOP_SHARE"
        private const val MICROPHONE = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        private const val FILE = "background"
        private const val WANTED = "notifications"

        private var running: BackgroundService? = null
        val isRunning get() = running != null

        /** Whether the app still wants it for notifications in this run of the app. */
        var isHeld = false
            private set

        /** Whether it runs for a share. That never outlives this run of the app. */
        private var isSharing = false

        private var waiting = mutableListOf<(Boolean) -> Unit>()
        private var waitingToShare: ((Boolean) -> Unit)? = null

        /**
         * Runs the service for a share until [releaseShare]. Only right after the person
         * agreed to share: Android allows it at no other time.
         */
        fun holdShare(context: Context, onAnswer: (Boolean) -> Unit) {
            isSharing = true
            waitingToShare = onAnswer
            // Also if it runs already. From the background, it could not use the microphone.
            if (!start(context)) {
                isSharing = false
                answerShare(false)
            }
        }

        fun releaseShare() {
            if (!isSharing) return
            isSharing = false
            running?.onLessWanted()
        }

        /** Runs the service until [release], also after the phone restarts. */
        fun hold(context: Context, onAnswer: (Boolean) -> Unit) {
            val wasHeld = isHeld
            want(context, true)
            if (isRunning && wasHeld) return onAnswer(true)
            waiting.add(onAnswer)
            if (!start(context)) answer(false)
        }

        fun release(context: Context) {
            want(context, false)
            // One that is still starting stops by itself. Android would end the app otherwise.
            running?.onLessWanted()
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

        private fun answerShare(runs: Boolean) {
            val answered = waitingToShare
            waitingToShare = null
            answered?.invoke(runs)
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
