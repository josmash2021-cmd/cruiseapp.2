package com.cruiseinride.kiosk;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.admin.DevicePolicyManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.os.Bundle;
import android.os.UserManager;
import android.provider.Settings;
import android.util.Log;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.File;
import java.io.FileInputStream;
import java.nio.charset.StandardCharsets;

/**
 * Cruise Kiosk (owner 2026-12-17: a home screen with YouTube that passengers
 * cannot leave, no paid app).
 *
 * The tablet's home app. It shows the Cruise screen (/tablet/?kiosk=1: home
 * screen with YouTube + the ads when idle) in a WebView and, as device owner,
 * keeps the tablet in Android's own lock-task mode: only Cruise and YouTube
 * (and Spotify) may run, no status bar, no Home/Recents, no notifications, screen always on
 * while charging, and it comes back by itself after a reboot.
 *
 * Way out for the owner: long-press the logo on the home screen, type the PIN
 * (files/pin, set with adb; 2580 until set) → lock task stops and Settings opens.
 * Pressing Home afterwards brings the kiosk back and locks again.
 */
public class MainActivity extends Activity {
    static final String TAG = "CruiseKiosk";
    static final String HOST = "cruiseapp2-production.up.railway.app";
    static final String HOME_URL = "https://" + HOST + "/tablet/?kiosk=1";
    static final String YOUTUBE = "com.google.android.youtube";
    static final String SPOTIFY = "com.spotify.music";
    static final String NETFLIX = "com.netflix.mediaclient";
    static final String DISNEY = "com.disney.disneyplus";
    static final String VIDEOLITE = "com.videolite";
    static final String DEFAULT_PIN = "2580";

    private WebView web;
    private DevicePolicyManager dpm;
    private ComponentName admin;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        dpm = (DevicePolicyManager) getSystemService(Context.DEVICE_POLICY_SERVICE);
        admin = new ComponentName(this, KioskAdmin.class);
        if (isOwner()) applyPolicies();

        web = new WebView(this);
        web.setBackgroundColor(0xFF07070A);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setSupportZoom(false);
        s.setBuiltInZoomControls(false);
        s.setDisplayZoomControls(false);
        web.setLongClickable(false);
        web.setHapticFeedbackEnabled(false);
        web.setOverScrollMode(View.OVER_SCROLL_NEVER);
        web.setOnLongClickListener(new View.OnLongClickListener() {
            @Override public boolean onLongClick(View v) { return true; }
        });
        web.addJavascriptInterface(new Bridge(), "CruiseKiosk");
        web.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                // Nothing leaves the Cruise page: links to other sites do nothing.
                return !HOST.equals(r.getUrl().getHost());
            }

            @Override
            public boolean onRenderProcessGone(WebView v, RenderProcessGoneDetail d) {
                Log.w(TAG, "WebView renderer gone, restarting");
                recreate();
                return true;
            }
        });
        setContentView(web);
        web.loadUrl(HOME_URL);
    }

    private boolean isOwner() {
        return dpm != null && dpm.isDeviceOwnerApp(getPackageName());
    }

    /** Device-owner settings: what may run and what the passenger can touch. */
    private void applyPolicies() {
        try {
            dpm.setLockTaskPackages(admin, new String[] {getPackageName(), YOUTUBE, SPOTIFY, NETFLIX, DISNEY, VIDEOLITE});
            if (Build.VERSION.SDK_INT >= 28) {
                // No system bar at all (owner 2026-12-17: "quita la barra de abajo"). The
                // tablet uses gesture navigation, so inside YouTube/Netflix the back swipe
                // from the side edge walks back out to Cruise.
                dpm.setLockTaskFeatures(admin, DevicePolicyManager.LOCK_TASK_FEATURE_NONE);
            }
            dpm.setStatusBarDisabled(admin, true);
            dpm.setKeyguardDisabled(admin, true);
            dpm.addUserRestriction(admin, UserManager.DISALLOW_SAFE_BOOT);
            dpm.addUserRestriction(admin, UserManager.DISALLOW_ADD_USER);
            dpm.setGlobalSetting(admin, Settings.Global.STAY_ON_WHILE_PLUGGED_IN, "7");
            IntentFilter home = new IntentFilter(Intent.ACTION_MAIN);
            home.addCategory(Intent.CATEGORY_HOME);
            home.addCategory(Intent.CATEGORY_DEFAULT);
            dpm.addPersistentPreferredActivity(admin, home, new ComponentName(this, MainActivity.class));
        } catch (Exception e) {
            Log.w(TAG, "could not apply kiosk policies", e);
        }
    }

    private void immersive() {
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController c = getWindow().getInsetsController();
            if (c != null) {
                c.hide(WindowInsets.Type.systemBars());
                c.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
            }
        } else {
            getWindow().getDecorView().setSystemUiVisibility(
                    View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_FULLSCREEN
                            | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                            | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        }
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) immersive();
    }

    @Override
    protected void onResume() {
        super.onResume();
        immersive();
        if (web != null) web.onResume();
        if (isOwner()) {
            try {
                dpm.setStatusBarDisabled(admin, true);
                ActivityManager am = (ActivityManager) getSystemService(ACTIVITY_SERVICE);
                if (am.getLockTaskModeState() == ActivityManager.LOCK_TASK_MODE_NONE) startLockTask();
            } catch (Exception e) {
                Log.w(TAG, "could not start lock task", e);
            }
        }
    }

    @Override
    protected void onPause() {
        if (web != null) web.onPause();
        super.onPause();
    }

    @Override
    public void onBackPressed() {
        // The kiosk has nowhere to go back to.
    }

    private String pin() {
        try {
            File f = new File(getFilesDir(), "pin");
            if (f.exists()) {
                byte[] b = new byte[32];
                int n;
                try (FileInputStream in = new FileInputStream(f)) { n = in.read(b); }
                String p = new String(b, 0, Math.max(0, n), StandardCharsets.UTF_8).trim();
                if (p.length() >= 4) return p;
            }
        } catch (Exception e) {
            Log.w(TAG, "could not read the PIN", e);
        }
        return DEFAULT_PIN;
    }

    /** What the Cruise page may ask the tablet to do. */
    public class Bridge {
        @JavascriptInterface
        public boolean isKiosk() { return true; }

        @JavascriptInterface
        public void openYouTube() { open(YOUTUBE); }

        /** "youtube", "spotify", "netflix", "disney" or "videolite": the only apps the page may open. */
        @JavascriptInterface
        public boolean openApp(String which) {
            String pkg = "spotify".equals(which) ? SPOTIFY : "youtube".equals(which) ? YOUTUBE
                : "netflix".equals(which) ? NETFLIX : "disney".equals(which) ? DISNEY
                : "videolite".equals(which) ? VIDEOLITE : null;
            if (pkg == null || getPackageManager().getLaunchIntentForPackage(pkg) == null) return false;
            open(pkg);
            return true;
        }

        private void open(final String pkg) {
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    Intent i = getPackageManager().getLaunchIntentForPackage(pkg);
                    if (i == null) return;
                    i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    try { startActivity(i); } catch (Exception e) { Log.w(TAG, pkg + " did not open", e); }
                }
            });
        }

        @JavascriptInterface
        public boolean unlock(String typed) {
            if (typed == null || !pin().equals(typed.trim())) return false;
            runOnUiThread(new Runnable() {
                @Override public void run() {
                    try { stopLockTask(); } catch (Exception e) { Log.w(TAG, "stopLockTask", e); }
                    if (isOwner()) {
                        try { dpm.setStatusBarDisabled(admin, false); } catch (Exception e) { Log.w(TAG, "status bar", e); }
                    }
                    Intent i = new Intent(Settings.ACTION_SETTINGS);
                    i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    try { startActivity(i); } catch (Exception e) { Log.w(TAG, "Settings did not open", e); }
                }
            });
            return true;
        }
    }
}
