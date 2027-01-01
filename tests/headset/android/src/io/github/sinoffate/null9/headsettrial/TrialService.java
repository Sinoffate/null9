package io.github.sinoffate.null9.headsettrial;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ServiceInfo;
import android.media.AudioAttributes;
import android.media.AudioDeviceInfo;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioRecord;
import android.media.AudioRecordingConfiguration;
import android.media.AudioTrack;
import android.media.MediaRecorder;
import android.media.ToneGenerator;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.view.KeyEvent;

/**
 * Behaves like a call: it holds the microphone, plays silence, and stays with the screen off.
 * It writes down what the headphones send.
 */
public final class TrialService extends Service {
    private static final int RATE = 48000;
    private static final String AS_PHONE = "asPhone";

    /** Only set and used on the main thread. */
    private static TrialService running;

    private final Handler main = new Handler(Looper.getMainLooper());
    private AudioManager audio;
    private MediaSession session;
    private ToneGenerator tones;
    private PowerManager.WakeLock awake;
    private volatile AudioRecord recorder;
    private volatile boolean isOn;
    private boolean asPhone;
    private boolean isOpen = true;

    static void begin(Context context, boolean asPhone) {
        context.startForegroundService(
            new Intent(context, TrialService.class).putExtra(AS_PHONE, asPhone));
    }

    static void end(Context context) {
        context.stopService(new Intent(context, TrialService.class));
    }

    /** What Null9 would do for a press. */
    static void press(String from) {
        if (running != null) running.onPress(from);
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int id) {
        NotificationChannel channel = new NotificationChannel(
            "trial", "Trial", NotificationManager.IMPORTANCE_LOW);
        getSystemService(NotificationManager.class).createNotificationChannel(channel);
        Notification notice = new Notification.Builder(this, "trial")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle("The headset trial uses the microphone").build();
        if (Build.VERSION.SDK_INT >= 30) {
            startForeground(1, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE);
        } else {
            startForeground(1, notice);
        }
        if (isOn) return START_NOT_STICKY;
        isOn = true;
        running = this;
        asPhone = intent.getBooleanExtra(AS_PHONE, false);
        audio = getSystemService(AudioManager.class);
        awake = getSystemService(PowerManager.class)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "null9:headset-trial");
        awake.acquire(30 * 60 * 1000L);
        Report.add("sound mode before: " + audio.getMode());
        Report.add("began " + (asPhone ? "as a phone call" : "as a player") + ", Android "
            + Build.VERSION.RELEASE + ", " + Build.MANUFACTURER + " " + Build.MODEL);
        if (asPhone) {
            PhoneWay.begin(this);
        } else {
            audio.setMode(AudioManager.MODE_IN_COMMUNICATION);
        }
        useHeadset();
        tones = new ToneGenerator(AudioManager.STREAM_VOICE_CALL, 80);
        new Thread(this::record).start();
        new Thread(this::playSilence).start();
        listen();
        if (Build.VERSION.SDK_INT >= 31) {
            audio.addOnModeChangedListener(getMainExecutor(), onMode);
        } else {
            look.run();
        }
        registerReceiver(onWholePhone, new IntentFilter(AudioManager.ACTION_MICROPHONE_MUTE_CHANGED));
        return START_NOT_STICKY;
    }

    private final AudioManager.OnModeChangedListener onMode =
        Build.VERSION.SDK_INT >= 31 ? (mode) -> Report.add("sound mode " + mode) : null;

    /** Before Android 12, only asking tells how the phone plays sound. Null9 asks as often. */
    private final Runnable look = new Runnable() {
        private int last = -1;

        @Override
        public void run() {
            int mode = audio.getMode();
            if (mode != last) Report.add("sound mode " + mode);
            last = mode;
            main.postDelayed(this, 100);
        }
    };

    /**
     * Opens the way to Bluetooth headphones as WebRTC's older part does, which every version
     * of Android has. Only the kinds of devices are written down, because people give their
     * headphones their own names.
     */
    @SuppressWarnings("deprecation")
    private void useHeadset() {
        StringBuilder kinds = new StringBuilder();
        for (AudioDeviceInfo device : audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
            kinds.append(' ').append(device.getType());
        }
        Report.add("kinds of devices:" + kinds);
        registerReceiver(onBluetooth, new IntentFilter(AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED));
        // With a phone call, Android does this.
        if (!asPhone) {
            audio.startBluetoothSco();
            audio.setBluetoothScoOn(true);
        }
    }

    private final BroadcastReceiver onBluetooth = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            int state = intent.getIntExtra(AudioManager.EXTRA_SCO_AUDIO_STATE, -1);
            Report.add("sound over Bluetooth: " + switch (state) {
                case AudioManager.SCO_AUDIO_STATE_CONNECTED -> "on";
                case AudioManager.SCO_AUDIO_STATE_CONNECTING -> "begins";
                case AudioManager.SCO_AUDIO_STATE_DISCONNECTED -> "off";
                default -> "unknown";
            });
        }
    };

    private final BroadcastReceiver onWholePhone = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            Report.add("microphone of the whole phone: "
                + (audio.isMicrophoneMute() ? "muted" : "not muted"));
        }
    };

    private void listen() {
        session = new MediaSession(this, "headset-trial");
        session.setCallback(new MediaSession.Callback() {
            @Override
            public boolean onMediaButtonEvent(Intent intent) {
                KeyEvent key = intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT);
                if (key == null) return false;
                boolean isDown = key.getAction() == KeyEvent.ACTION_DOWN;
                Report.add("player: " + KeyEvent.keyCodeToString(key.getKeyCode())
                    + (isDown ? " down" : " up") + ", repeat " + key.getRepeatCount());
                if (isDown && key.getRepeatCount() == 0) onPress("player");
                return true;
            }
        });
        session.setPlaybackToLocal(new AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION).build());
        session.setPlaybackState(new PlaybackState.Builder()
            .setActions(PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE
                | PlaybackState.ACTION_PLAY_PAUSE | PlaybackState.ACTION_STOP)
            .setState(PlaybackState.STATE_PLAYING, 0, 1).build());
        session.setActive(true);
    }

    static boolean isPhoneBusy(AudioManager audio) {
        int mode = audio.getMode();
        return mode == AudioManager.MODE_RINGTONE
            || mode == AudioManager.MODE_IN_CALL
            || mode == AudioManager.MODE_CALL_SCREENING;
    }

    private void onPress(String from) {
        if (isPhoneBusy(audio)) {
            Report.add("left alone, because the phone is busy (" + from + ")");
            return;
        }
        isOpen = !isOpen;
        tones.startTone(isOpen ? ToneGenerator.TONE_PROP_BEEP2 : ToneGenerator.TONE_PROP_BEEP);
        boolean isScreenOn = getSystemService(PowerManager.class).isInteractive();
        Report.add("NOW " + (isOpen ? "OPEN" : "CLOSED") + " by " + from + ", screen "
            + (isScreenOn ? "on" : "off") + ", microphone " + (isSilenced() ? "silenced" : "works"));
    }

    /** Android silences apps that it doesn't let record in the background. */
    private boolean isSilenced() {
        AudioRecord recorder = this.recorder;
        if (Build.VERSION.SDK_INT < 29) return false;
        AudioRecordingConfiguration now =
            recorder == null ? null : recorder.getActiveRecordingConfiguration();
        return now == null || now.isClientSilenced();
    }

    @SuppressWarnings("MissingPermission")
    private void record() {
        int size = Math.max(RATE / 5, AudioRecord.getMinBufferSize(
            RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT));
        AudioRecord recorder;
        try {
            recorder = new AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, RATE,
                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size);
            recorder.startRecording();
        } catch (RuntimeException error) {
            Report.add("no microphone, " + error);
            return;
        }
        this.recorder = recorder;
        // Read over and over into the same place, and never looked at.
        byte[] sound = new byte[RATE / 50 * 2];
        while (isOn && recorder.read(sound, 0, sound.length) > 0) {}
        this.recorder = null;
        recorder.release();
    }

    private void playSilence() {
        AudioTrack track = new AudioTrack.Builder()
            .setAudioAttributes(new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            .setAudioFormat(new AudioFormat.Builder().setSampleRate(RATE)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
            .build();
        track.play();
        byte[] silence = new byte[RATE / 50 * 2];
        while (isOn && track.write(silence, 0, silence.length) > 0) {}
        track.release();
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onDestroy() {
        if (isOn) {
            isOn = false;
            running = null;
            main.removeCallbacks(look);
            if (Build.VERSION.SDK_INT >= 31) {
                audio.removeOnModeChangedListener(onMode);
            }
            unregisterReceiver(onBluetooth);
            unregisterReceiver(onWholePhone);
            if (!asPhone) {
                audio.setBluetoothScoOn(false);
                audio.stopBluetoothSco();
            }
            session.release();
            if (asPhone) PhoneWay.end();
            else audio.setMode(AudioManager.MODE_NORMAL);
            tones.release();
            if (awake.isHeld()) awake.release();
            Report.add("ended");
        }
        super.onDestroy();
    }
}
