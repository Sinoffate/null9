package io.github.sinoffate.null9

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.PersistableBundle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Copies codes that nobody else should see on the screen. */
class ClipboardChannel(context: Context, messenger: BinaryMessenger) {
    init {
        MethodChannel(messenger, "null9/clipboard").setMethodCallHandler { call, result ->
            val text = call.arguments as? String
            if (call.method != "copySecret" || text == null) {
                result.notImplemented()
            } else {
                val clip = ClipData.newPlainText("", text)
                // ClipDescription.EXTRA_IS_SENSITIVE, which older versions ignore.
                clip.description.extras = PersistableBundle().apply {
                    putBoolean("android.content.extra.IS_SENSITIVE", true)
                }
                context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
                result.success(null)
            }
        }
    }
}
