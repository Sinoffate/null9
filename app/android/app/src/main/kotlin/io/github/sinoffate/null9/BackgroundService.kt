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
 * There are four reasons for it, alone or together, each with service types of its own. For
 * notifications, it stays connected. For a call, it keeps the sound and the microphone, which
 * would go silent otherwise once the screen is off or another app is in front. The same goes for
 * the sound of a stream whose picture is closed. For a share, it captures the screen.
 *
 * Android only gives a service the microphone while the app is in front. A single app that is
 * shared comes in front as soon as the person has chosen it. So during a call, the service
 * starts before the question.
 */
class BackgroundService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var network: ConnectivityManager.NetworkCallback? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP_SHARE) AppEngine.share?.onPersonStops()
        if (intent?.action == STOP_LISTENING) AppEngine.background?.stopListening()
        // Even if it is not wanted any more: Android ends an app that was asked to and does not.
        val runs = show()
        answerShare(runs && share != Share.NONE)
        val isWanted = isHeld(this)
        if (!runs || !(isWanted || share != Share.NONE || playsSound)) {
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
        if (share != Share.NONE) {
            if (show(types(withMicrophone = true))) return true
            // The call may not use the microphone, or not from here. The share still can go on.
            if (show(types(withMicrophone = false))) return true
            share = Share.NONE
            answerShare(false)
        }
        if (call != Call.NONE && show(types(withMicrophone = true))) return true
        return show(types(withMicrophone = false))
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

    /** Changes only what the notification says. */
    private fun renew() = getSystemService(NotificationManager::class.java).notify(ID, lasting())

    private fun types(withMicrophone: Boolean): Int {
        var types = 0
        if (Build.VERSION.SDK_INT >= 29 && share == Share.ON) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        }
        if (Build.VERSION.SDK_INT >= 30 && withMicrophone && mayRecord(this)) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        }
        // So that someone who only listens hears on.
        if (Build.VERSION.SDK_INT >= 29 && playsSound) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        }
        // Android has no type for this before 14, and wants none.
        if (Build.VERSION.SDK_INT >= 34 && (isHeld || types == 0)) {
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
        }
        return types
    }

    /** One of the reasons to run is over. */
    private fun onLessWanted() {
        if (isHeld || share != Share.NONE || playsSound) {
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
        val (id, name) = when {
            share != Share.NONE -> SHARE_CHANNEL to R.string.share
            playsSound -> CALL_CHANNEL to R.string.call
            else -> CHANNEL to R.string.connection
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
        if (share == Share.ON) {
            builder.addAction(
                Notification.Action.Builder(
                    null,
                    getString(R.string.share_stop),
                    tellMe(STOP_SHARE),
                ).build(),
            )
        }
        if (isListening) {
            // Beside a call or a share, "Stop" alone could mean those.
            val isAlone = share == Share.NONE && call == Call.NONE
            builder.addAction(
                Notification.Action.Builder(
                    null,
                    getString(if (isAlone) R.string.listening_stop else R.string.listening_stop_sound),
                    tellMe(STOP_LISTENING),
                ).build(),
            )
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        // Only this, and nothing to unmute with: the phone can be locked, in a pocket.
        if (share == Share.NONE && (call == Call.PHONE_BUSY || call == Call.MUTED_BY_PHONE)) {
            builder.addAction(
                Notification.Action.Builder(null, getString(R.string.call_show), open).build(),
            )
        }
        val (title, text) = when (share) {
            // No names, because everyone can read it on the locked phone.
            Share.NONE -> when (call) {
                Call.NONE -> if (isListening) {
                    R.string.listening_title to R.string.listening_text
                } else {
                    R.string.connection_title to R.string.connection_text
                }
                Call.OPEN -> R.string.call_title to R.string.call_open
                Call.MUTED -> R.string.call_title to R.string.call_muted
                Call.PHONE_BUSY -> R.string.call_title to R.string.call_phone_busy
                Call.MUTED_BY_PHONE -> R.string.call_title to R.string.call_muted_by_phone
                Call.VIEWERS -> R.string.viewers_title to R.string.call_open
            }
            Share.ASKING -> R.string.share_asking_title to R.string.share_asking_text
            Share.ON -> R.string.share_title to R.string.share_text
        }
        return builder
            .setSmallIcon(R.drawable.ic_notice)
            // Each change of it would make a sound otherwise, if the person turned that on.
            .setOnlyAlertOnce(true)
            .setContentTitle(getString(title))
            .setContentText(getString(text))
            .setContentIntent(open)
            .build()
    }

    private fun tellMe(what: String): PendingIntent = PendingIntent.getService(
        this,
        0,
        Intent(this, BackgroundService::class.java).setAction(what),
        PendingIntent.FLAG_IMMUTABLE,
    )

    /** Whether the person is in a call, or lets those who watch hear them. */
    enum class Call { NONE, OPEN, MUTED, PHONE_BUSY, MUTED_BY_PHONE, VIEWERS }

    /** How far a share is. That never outlives this run of the app. */
    private enum class Share { NONE, ASKING, ON }

    companion object {
        /** Messages count up from 1, so this one is out of their way. */
        const val ID = -1
        private const val CHANNEL = "connection"
        private const val CALL_CHANNEL = "call"
        private const val SHARE_CHANNEL = "share"
        private const val STOP_SHARE = "io.github.sinoffate.null9.STOP_SHARE"
        private const val STOP_LISTENING = "io.github.sinoffate.null9.STOP_LISTENING"
        private const val FILE = "background"
        private const val WANTED = "notifications"

        private var running: BackgroundService? = null
        val isRunning get() = running != null

        /** Whether the app still wants it for notifications in this run of the app. */
        var isHeld = false
            private set

        private var share = Share.NONE

        private var call = Call.NONE

        /** Whether the person hears a stream without its picture. */
        private var isListening = false
        private val playsSound get() = call != Call.NONE || isListening

        private var waiting = mutableListOf<(Boolean) -> Unit>()
        private var waitingToShare: ((Boolean) -> Unit)? = null

        /**
         * Holds the microphone while Android asks the person what to share, if they use it.
         * Then comes [holdShare] or [releaseShare]. Answers once Null9 may ask.
         */
        fun prepareShare(context: Context, onAnswer: () -> Unit) {
            if (Build.VERSION.SDK_INT < 30 || !mayRecord(context)) return onAnswer()
            share = Share.ASKING
            // The share can still work without it.
            startShare(context) { onAnswer() }
        }

        /**
         * Runs the service for a share until [releaseShare]. Only right after the person
         * agreed to share: Android allows it at no other time.
         */
        fun holdShare(context: Context, onAnswer: (Boolean) -> Unit) {
            val prepared = running.takeIf { share == Share.ASKING }
            share = Share.ON
            if (prepared == null) return startShare(context, onAnswer)
            // Starting it once more from the background could cost it the microphone.
            onAnswer(prepared.show() && share == Share.ON)
        }

        fun releaseShare() {
            if (share == Share.NONE) return
            share = Share.NONE
            running?.onLessWanted()
        }

        /** Runs the service during a call. */
        fun setCall(context: Context, now: Call) {
            val before = call
            if (before == now) return
            call = now
            val service = running
            when {
                now == Call.NONE -> service?.onLessWanted()
                // To begin, the person has Null9 in front. Only a start then gives it the
                // microphone, and another one from the background could cost it that.
                before == Call.NONE -> start(context)
                else -> service?.renew()
            }
        }

        /** Runs the service for the sound of a stream, in a call or not. */
        fun setListening(context: Context, now: Boolean) {
            if (isListening == now) return
            isListening = now
            val service = running
            when {
                !now -> service?.onLessWanted()
                // The person has Null9 in front, where they closed the picture.
                service == null -> start(context)
                else -> service.show()
            }
        }

        private fun mayRecord(context: Context) = call != Call.NONE &&
            context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

        /** Also if it runs already. From the background, it could not use the microphone. */
        private fun startShare(context: Context, onAnswer: (Boolean) -> Unit) {
            waitingToShare = onAnswer
            if (start(context)) return
            share = Share.NONE
            answerShare(false)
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
