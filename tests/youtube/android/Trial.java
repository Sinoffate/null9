package io.github.sinoffate.null9.youtubetrial;

import android.app.Activity;
import android.net.Uri;
import android.os.Bundle;
import android.os.Message;
import android.util.Log;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.PermissionRequest;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebStorage;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/** Shows YouTube's own player with the system's web view. See README.md. */
public class Trial extends Activity {
    private static final String ORIGIN = "https://io.github.sinoffate.null9/";

    private WebView view;
    private TextView lines;
    private ScrollView scroll;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        LinearLayout column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setFitsSystemWindows(true);
        view = new WebView(this);
        column.addView(view, new LinearLayout.LayoutParams(-1, 0, 2));
        LinearLayout row = new LinearLayout(this);
        String[][] buttons = {{"Play", "play"}, {"Pause", "pause"}, {"Skip 30 s", "skip"}, {"Test", "test"}};
        for (String[] one : buttons) {
            Button button = new Button(this);
            button.setText(one[0]);
            button.setOnClickListener((View pressed) -> view.evaluateJavascript("command('" + one[1] + "')", null));
            row.addView(button, new LinearLayout.LayoutParams(0, -2, 1));
        }
        column.addView(row);
        lines = new TextView(this);
        lines.setTextIsSelectable(true);
        scroll = new ScrollView(this);
        scroll.addView(lines);
        column.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        setContentView(column);

        WebSettings settings = view.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setMediaPlaybackRequiresUserGesture(false);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setSupportMultipleWindows(true);
        // Any frame can call this, so it takes nothing but a line of text.
        view.addJavascriptInterface(new Bridge(), "null9Android");
        view.setWebViewClient(new Pages());
        view.setWebChromeClient(new Asks());
        show("web view " + WebView.getCurrentWebViewPackage().versionName);
        try {
            // The base is what YouTube gets as the Referer, and so the app's id.
            view.loadDataWithBaseURL(ORIGIN, page(), "text/html", "utf-8", null);
        } catch (IOException error) {
            show("FAIL " + error);
        }
    }

    @Override
    protected void onPause() {
        // The player may only play while it can be seen.
        view.evaluateJavascript("command('pause')", null);
        view.onPause();
        super.onPause();
    }

    @Override
    protected void onResume() {
        super.onResume();
        view.onResume();
    }

    @Override
    protected void onDestroy() {
        view.destroy();
        CookieManager.getInstance().removeAllCookies(null);
        WebStorage.getInstance().deleteAllData();
        super.onDestroy();
    }

    private String page() throws IOException {
        try (InputStream in = getAssets().open("page.html")) {
            ByteArrayOutputStream all = new ByteArrayOutputStream();
            byte[] part = new byte[8192];
            for (int size; (size = in.read(part)) > 0; ) all.write(part, 0, size);
            return new String(all.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private void show(String line) {
        Log.i("null9-youtube-trial", line);
        lines.append(line + "\n");
        scroll.post(() -> scroll.fullScroll(View.FOCUS_DOWN));
    }

    private class Bridge {
        @JavascriptInterface
        public void tell(String line) {
            String shown = line == null || line.length() > 1000 ? "dropped a message" : line;
            runOnUiThread(() -> show(shown));
        }
    }

    private class Pages extends WebViewClient {
        @Override
        public boolean shouldOverrideUrlLoading(WebView from, WebResourceRequest request) {
            Uri uri = request.getUrl();
            String host = uri.getHost();
            boolean isPlayer = !request.isForMainFrame() && "https".equals(uri.getScheme())
                    && ("www.youtube.com".equals(host) || "www.youtube-nocookie.com".equals(host));
            show((isPlayer ? "opens: " : "refused to open: ") + uri);
            return !isPlayer;
        }

        @Override
        public boolean onRenderProcessGone(WebView from, RenderProcessGoneDetail detail) {
            Log.e("null9-youtube-trial", "FAIL the page's program ended");
            finish();
            return true;
        }
    }

    private class Asks extends WebChromeClient {
        @Override
        public void onPermissionRequest(PermissionRequest request) {
            show("denied: " + String.join(" ", request.getResources()));
            request.deny();
        }

        @Override
        public boolean onCreateWindow(WebView from, boolean isDialog, boolean isUserGesture, Message result) {
            show("a link would open in the browser");
            return false;
        }
    }
}
