package io.github.sinoffate.null9

import android.content.Context
import android.content.pm.PackageManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import io.flutter.plugin.common.MethodChannel

/**
 * The one Flutter engine of the app. The screen and [BackgroundService] share it, so that
 * the app goes on without a screen for as long as the service needs it.
 */
object AppEngine {
    private var engine: FlutterEngine? = null
    var notices: PhoneNotices? = null
        private set
    var background: BackgroundChannel? = null
        private set

    var share: ScreenShare? = null
        private set

    var links: LinkChannel? = null
        private set

    var widgets: WidgetChannel? = null
        private set

    var starts: StartChannel? = null
        private set

    var screen: MainActivity? = null

    /** The engine, for a screen. The screen starts the Dart code. */
    fun get(context: Context): FlutterEngine = engine ?: create(context.applicationContext)

    /** Starts the app without a screen, unless it runs already. */
    fun run(context: Context) {
        val dart = get(context).dartExecutor
        if (!dart.isExecutingDart) dart.executeDartEntrypoint(DartEntrypoint.createDefault())
    }

    /** Ends the app if nobody needs it any more. */
    fun release() {
        if (screen == null && !BackgroundService.isHeld) engine?.destroy()
    }

    private fun create(context: Context): FlutterEngine {
        val made = FlutterEngine(context)
        val messenger = made.dartExecutor.binaryMessenger
        val madeNotices = PhoneNotices(context, messenger)
        val screenOffTime = ScreenOffTime(context, messenger)
        val madeShare = ScreenShare(context, messenger)
        val headset = HeadsetButtons(context, messenger)
        val phone = PhoneWatch(context, messenger)
        val speech = SpeechChannel(context, messenger)
        val places = PlacedVoices(context, messenger)
        val madeWidgets = WidgetChannel(context, messenger)
        engine = made
        notices = madeNotices
        share = madeShare
        background = BackgroundChannel(context, messenger)
        links = LinkChannel(messenger)
        widgets = madeWidgets
        ClipboardChannel(context, messenger)
        InstalledByChannel(context, messenger)
        starts = StartChannel(messenger)
        MicrophoneChannel(context, messenger)
        SecurityKeyChannel(context, messenger)
        SmartCardChannel(context, messenger)
        ToneChannel(messenger)
        VoiceChannel(messenger)
        MethodChannel(messenger, "null9/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "isTv" -> result.success(
                    context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK),
                )
                else -> result.notImplemented()
            }
        }
        made.addEngineLifecycleListener(
            object : FlutterEngine.EngineLifecycleListener {
                override fun onPreEngineRestart() {}

                override fun onEngineWillDestroy() {
                    madeNotices.close()
                    screenOffTime.close()
                    madeShare.close()
                    headset.close()
                    phone.close()
                    speech.close()
                    places.close()
                    madeWidgets.close()
                    engine = null
                    notices = null
                    background = null
                    share = null
                    links = null
                    widgets = null
                    starts = null
                }
            },
        )
        return made
    }
}
