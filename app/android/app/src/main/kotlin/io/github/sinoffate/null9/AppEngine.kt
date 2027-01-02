package io.github.sinoffate.null9

import android.content.Context
import android.content.pm.PackageManager
import android.view.WindowManager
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

    var youtube: YoutubeWindow? = null
        private set

    var screen: MainActivity? = null

    /** Whether the screen stays on, for a stream on a TV. */
    private var keepsScreenOn = false

    /** The engine, for a screen. The screen starts the Dart code. */
    fun get(context: Context): FlutterEngine = engine ?: create(context.applicationContext)

    /** Starts the app without a screen, unless it runs already. */
    fun run(context: Context) {
        val dart = get(context).dartExecutor
        if (!dart.isExecutingDart) dart.executeDartEntrypoint(DartEntrypoint.createDefault())
    }

    /** Tells a screen whether to stay on. One that was made again forgets it. */
    fun followScreenOn() {
        val window = screen?.window ?: return
        if (keepsScreenOn) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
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
        val powerSaving = PowerSaving(context, messenger)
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
        CallNetwork(messenger)
        SecurityKeyChannel(context, messenger)
        SmartCardChannel(context, messenger)
        ToneChannel(messenger)
        VoiceChannel(messenger)
        youtube = YoutubeWindow(messenger)
        MethodChannel(messenger, "null9/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "isTv" -> result.success(
                    context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK),
                )
                "keepScreenOn" -> {
                    keepsScreenOn = call.arguments as Boolean
                    followScreenOn()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        made.addEngineLifecycleListener(
            object : FlutterEngine.EngineLifecycleListener {
                override fun onPreEngineRestart() {}

                override fun onEngineWillDestroy() {
                    madeNotices.close()
                    screenOffTime.close()
                    powerSaving.close()
                    madeShare.close()
                    headset.close()
                    phone.close()
                    speech.close()
                    places.close()
                    madeWidgets.close()
                    engine = null
                    keepsScreenOn = false
                    notices = null
                    background = null
                    share = null
                    links = null
                    widgets = null
                    starts = null
                    youtube = null
                }
            },
        )
        return made
    }
}
