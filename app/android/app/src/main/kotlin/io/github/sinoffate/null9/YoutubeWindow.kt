package io.github.sinoffate.null9

import android.annotation.SuppressLint
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Shows the page with YouTube's player over a part of the app's picture. Only YouTube's player
 * opens in it, and it keeps nothing afterwards. The other half is
 * `lib/watch_together/youtube_window.dart`.
 */
class YoutubeWindow(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "null9/youtube")
    private var view: WebView? = null
    private var number = 0

    init {
        channel.setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "open" -> {
                number = call.argument<Int>("number")!!
                result.success(open(call.argument<String>("page")!!))
                return
            }
            "close" -> close()
            "show" -> view?.let {
                it.layoutParams = FrameLayout.LayoutParams(
                    call.argument<Int>("width")!!,
                    call.argument<Int>("height")!!,
                ).apply {
                    leftMargin = call.argument<Int>("x")!!
                    topMargin = call.argument<Int>("y")!!
                }
                it.visibility = View.VISIBLE
            }
            "hide" -> view?.visibility = View.INVISIBLE
            "say" -> {
                val command = call.arguments as String
                // Only what an order can hold, so that it never ends the text it stands in.
                if (order.matches(command)) view?.evaluateJavascript("command('$command')", null)
            }
            else -> {
                result.notImplemented()
                return
            }
        }
        result.success(null)
    }

    /** False without a screen, or where the web view is missing or being updated. */
    @SuppressLint("SetJavaScriptEnabled")
    private fun open(page: String): Boolean {
        close()
        val screen = AppEngine.screen ?: return false
        val made = try {
            WebView(screen)
        } catch (_: RuntimeException) {
            return false
        }
        made.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            // Otherwise a video starts only after a press inside the page, and the press is
            // beside it, or someone else's.
            mediaPlaybackRequiresUserGesture = false
            allowFileAccess = false
            allowContentAccess = false
            setGeolocationEnabled(false)
            setSupportMultipleWindows(true)
        }
        made.setBackgroundColor(Color.BLACK)
        made.visibility = View.INVISIBLE
        // Every frame can call this, so the Dart code takes only what the page says.
        made.addJavascriptInterface(Bridge(number), "null9Android")
        made.webViewClient = Pages()
        made.webChromeClient = Asks()
        // The app's own picture fills this from its corner.
        screen.addContentView(made, FrameLayout.LayoutParams(1, 1))
        view = made
        // The address is what YouTube gets as the app's id. Nothing is loaded from there.
        made.loadDataWithBaseURL(ORIGIN, page, "text/html", "utf-8", null)
        return true
    }

    /** The screen goes, and takes what lies in it along. */
    fun onScreenGone() {
        if (view == null) return
        close()
        tell("gone", "")
    }

    private fun close() {
        val old = view ?: return
        view = null
        (old.parent as? ViewGroup)?.removeView(old)
        old.destroy()
        // The app has no other web view.
        CookieManager.getInstance().removeAllCookies(null)
        WebStorage.getInstance().deleteAllData()
    }

    private fun tell(method: String, text: String, from: Int = number) {
        channel.invokeMethod(method, mapOf("number" to from, "text" to text))
    }

    private inner class Bridge(private val number: Int) {
        @JavascriptInterface
        fun tell(text: String?) {
            if (text == null || text.length > LONGEST) return
            AppEngine.screen?.runOnUiThread { tell("said", text, number) }
        }
    }

    private inner class Pages : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val address = request.url
            return request.isForMainFrame || address.scheme != "https" || address.host !in hosts
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            if (view === this@YoutubeWindow.view) onScreenGone()
            return true
        }
    }

    private inner class Asks : WebChromeClient() {
        override fun onPermissionRequest(request: PermissionRequest) = request.deny()

        /** A link says where it leads only to a web view, so a short-lived one asks. */
        override fun onCreateWindow(
            view: WebView,
            isDialog: Boolean,
            isUserGesture: Boolean,
            result: Message,
        ): Boolean {
            if (!isUserGesture) return false
            val asks = WebView(view.context)
            // Without an address, nothing else would end it. It lies on no screen, so its own
            // queue never runs.
            val main = Handler(Looper.getMainLooper())
            val end = Runnable { asks.destroy() }
            main.postDelayed(end, LINK_WAIT_MS)
            asks.webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(
                    from: WebView,
                    request: WebResourceRequest,
                ): Boolean {
                    tell("link", request.url.toString())
                    main.removeCallbacks(end)
                    main.post(end)
                    return true
                }
            }
            (result.obj as WebView.WebViewTransport).webView = asks
            result.sendToTarget()
            return true
        }
    }

    private companion object {
        const val ORIGIN = "https://io.github.sinoffate.null9/"
        const val LONGEST = 60
        const val LINK_WAIT_MS = 10_000L
        val hosts = setOf("www.youtube.com", "www.youtube-nocookie.com")
        val order = Regex("[A-Za-z0-9 ._-]+")
    }
}
