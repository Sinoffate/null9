package io.github.sinoffate.null9.headsettrial;

import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/** What happened, for the screen and for adb. It stays in memory. */
final class Report {
    private static final StringBuilder all = new StringBuilder();
    private static final Handler main = new Handler(Looper.getMainLooper());

    /** Called on the main thread after each line. */
    static Runnable onChange;

    private Report() {}

    static void add(String line) {
        Log.i("HeadsetTrial", line);
        main.post(() -> {
            all.append(new SimpleDateFormat("HH:mm:ss.SSS", Locale.ROOT).format(new Date()))
                .append(' ').append(line).append('\n');
            if (onChange != null) onChange.run();
        });
    }

    static String text() {
        return all.toString();
    }
}
