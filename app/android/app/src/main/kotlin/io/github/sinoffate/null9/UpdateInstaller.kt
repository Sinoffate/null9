package io.github.sinoffate.null9

import android.app.Activity
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/** Hands an update that the app has checked to Android, which asks the person. */
class UpdateInstaller(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/updates")
    private val installer = activity.packageManager.packageInstaller
    private var answer: MethodChannel.Result? = null
    private var session = NO_SESSION
    private var isInFront = false

    /** Android's question, if it came while the app was not in front. */
    private var question: Intent? = null

    init {
        current = this
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "install" -> install(File(call.arguments as String), result)
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        if (current === this) current = null
    }

    fun onResume() {
        isInFront = true
        question?.let(::ask)
    }

    fun onPause() {
        isInFront = false
    }

    private fun install(file: File, result: MethodChannel.Result) {
        if (answer != null) {
            result.error("busy", null, null)
            return
        }
        answer = result
        // Copying a large file would freeze the screen.
        thread {
            try {
                // An earlier try may have ended with the app.
                for (old in installer.mySessions) installer.abandonSession(old.sessionId)
                val id = installer.createSession(params(file.length()))
                try {
                    installer.openSession(id).use { open ->
                        file.inputStream().use { from ->
                            open.openWrite("null9", 0, file.length()).use { to ->
                                from.copyTo(to)
                                open.fsync(to)
                            }
                        }
                        activity.runOnUiThread { session = id }
                        open.commit(statusReceiver(id))
                    }
                } catch (error: Exception) {
                    installer.abandonSession(id)
                    throw error
                }
            } catch (error: Exception) {
                activity.runOnUiThread { fail("failed") }
            }
        }
    }

    private fun params(size: Long) =
        PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            // Android then refuses a file that is another app.
            setAppPackageName(activity.packageName)
            setSize(size)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
            }
        }

    private fun statusReceiver(id: Int) = PendingIntent.getBroadcast(
        activity,
        id,
        Intent(activity, UpdateStatusReceiver::class.java),
        // Android writes the status into it.
        PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0,
    ).intentSender

    private fun onStatus(intent: Intent) {
        // Leftovers of an earlier try say nothing about this one.
        if (intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, NO_SESSION) != session) return
        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE,
        )
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                when {
                    confirm == null -> fail("failed")
                    isInFront -> ask(confirm)
                    else -> question = confirm
                }
            }
            // Android normally closes the app before this arrives.
            PackageInstaller.STATUS_SUCCESS -> finish { it.success(true) }
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish { it.success(false) }
            PackageInstaller.STATUS_FAILURE_STORAGE -> fail("storage")
            PackageInstaller.STATUS_FAILURE_CONFLICT -> fail("conflict")
            else -> fail("failed")
        }
    }

    private fun ask(confirm: Intent) {
        question = null
        try {
            activity.startActivity(confirm)
        } catch (error: ActivityNotFoundException) {
            fail("failed")
        }
    }

    private fun fail(code: String) = finish { it.error(code, null, null) }

    private fun finish(tell: (MethodChannel.Result) -> Unit) {
        answer?.let(tell)
        answer = null
        question = null
        session = NO_SESSION
    }

    /** Not exported, so only Android and this app can send to it. */
    class UpdateStatusReceiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            current?.onStatus(intent)
        }
    }

    private companion object {
        const val NO_SESSION = -1
        var current: UpdateInstaller? = null
    }
}
