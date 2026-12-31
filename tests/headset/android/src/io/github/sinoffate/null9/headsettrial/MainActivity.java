package io.github.sinoffate.null9.headsettrial;

import android.Manifest;
import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

/** Buttons to begin and end, and the list of what came in. */
public final class MainActivity extends Activity {
    private TextView list;
    private ScrollView scroll;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setFitsSystemWindows(true);
        page.setPadding(32, 32, 32, 32);
        TextView help = new TextView(this);
        help.setText("Connect the headphones, begin with one of the two ways, turn the screen "
            + "off and press their buttons. One beep: closed. Two beeps: open. "
            + "The sound of the microphone is thrown away.");
        page.addView(help);
        page.addView(button("As a player", () -> begin(false)));
        page.addView(button("As a phone call", () -> begin(true)));
        page.addView(button("End", () -> TrialService.end(this)));
        page.addView(button("Copy the list", this::copy));
        list = new TextView(this);
        list.setTextIsSelectable(true);
        scroll = new ScrollView(this);
        scroll.addView(list);
        page.addView(scroll);
        setContentView(page);
        Report.onChange = this::show;
        show();
        ask();
    }

    @Override
    protected void onDestroy() {
        Report.onChange = null;
        super.onDestroy();
    }

    private Button button(String text, Runnable action) {
        Button button = new Button(this);
        button.setText(text);
        button.setAllCaps(false);
        button.setOnClickListener((View view) -> action.run());
        return button;
    }

    private void show() {
        list.setText(Report.text());
        scroll.post(() -> scroll.fullScroll(View.FOCUS_DOWN));
    }

    private void copy() {
        getSystemService(ClipboardManager.class)
            .setPrimaryClip(ClipData.newPlainText("Headset trial", Report.text()));
    }

    private void begin(boolean asPhone) {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO)
            == PackageManager.PERMISSION_GRANTED) {
            TrialService.begin(this, asPhone);
        } else {
            ask();
        }
    }

    private void ask() {
        List<String> missing = new ArrayList<>();
        missing.add(Manifest.permission.RECORD_AUDIO);
        if (Build.VERSION.SDK_INT >= 31) missing.add(Manifest.permission.BLUETOOTH_CONNECT);
        if (Build.VERSION.SDK_INT >= 33) missing.add(Manifest.permission.POST_NOTIFICATIONS);
        missing.removeIf(
            (it) -> checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED);
        if (!missing.isEmpty()) requestPermissions(missing.toArray(new String[0]), 1);
    }
}
