package io.github.sinoffate.null9

import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Passes on the links of invites, null9://…, that the person opened. Any app or page can
 * send one, and `lib/invites/invite_links.dart` decides what it may do.
 */
class LinkChannel(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/links")

    fun onIntent(intent: Intent) {
        if (intent.action != Intent.ACTION_VIEW) return
        val link = intent.dataString ?: return
        // No invite is near this long.
        if (link.length <= 1024) channel.invokeMethod("open", link)
    }
}
