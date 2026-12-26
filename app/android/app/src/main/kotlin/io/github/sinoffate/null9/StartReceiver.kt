package io.github.sinoffate.null9

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Starts the background service with the phone and after an update, and hears its alarm. */
class StartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED, WAKE -> {
                if (BackgroundService.isRunning) {
                    AppEngine.background?.wake(isNewNetwork = false)
                } else {
                    BackgroundService.startIfWanted(context)
                }
            }
        }
    }

    companion object {
        const val WAKE = "io.github.sinoffate.null9.WAKE"
    }
}
