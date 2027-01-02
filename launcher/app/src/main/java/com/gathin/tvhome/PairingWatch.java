package com.gathin.tvhome;

import android.accessibilityservice.AccessibilityService;
import android.content.ComponentName;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.view.accessibility.AccessibilityNodeInfo;

import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Pairs the launcher manager (launcher/manager) with this TV's own Wireless debugging. Android cancels the pairing
 * code as soon as its screen is left, so it cannot be typed into another app: while the manager asks for it, and
 * only then, this reads the code off the Settings screen and hands it to the manager. Nothing else is read or kept.
 */
final class PairingWatch implements Runnable {
    private static final String MANAGER = "com.gathin.tvhome.manager";
    static final long LASTS_MS = 10 * 60 * 1000L;
    private static final Pattern CODE = Pattern.compile("\\d{6}");
    private static final Pattern ADDRESS = Pattern.compile("(\\d{1,3}(?:\\.\\d{1,3}){3}):(\\d{2,5})");

    private final AccessibilityService service;
    private final Handler handler = new Handler(Looper.getMainLooper());
    /** The manager asked for the code until this uptime; 0 when it does not. */
    static long until;
    private String tried = "";
    private boolean stopped;

    PairingWatch(AccessibilityService service) {
        this.service = service;
    }

    void start() {
        handler.post(this);
    }

    void stop() {
        stopped = true;
        handler.removeCallbacks(this);
    }

    @Override
    public void run() {
        if (stopped || SystemClock.elapsedRealtime() > until) return;
        AccessibilityNodeInfo root = service.getRootInActiveWindow();
        if (root != null && isSettings(root.getPackageName())) {
            List<String> texts = new ArrayList<>();
            collect(root, texts, 0);
            String[] found = find(texts);
            if (found != null && !found[0].equals(tried)) {
                tried = found[0];
                pair(found);
                return;   // goes on from there
            }
        }
        handler.postDelayed(this, 500);
    }

    static boolean isSettings(CharSequence pkg) {
        return pkg != null && ("com.android.tv.settings".contentEquals(pkg) || "com.android.settings".contentEquals(pkg));
    }

    private static void collect(AccessibilityNodeInfo node, List<String> texts, int depth) {
        if (node == null || depth > 40) return;
        if (node.getText() != null) texts.add(node.getText().toString().trim());
        for (int i = 0; i < node.getChildCount(); i++) collect(node.getChild(i), texts, depth + 1);
    }

    /** Code, address and port; only a screen with both the code and the address is the pairing screen. */
    static String[] find(List<String> texts) {
        String code = null, host = null, port = null;
        for (String text : texts) {
            Matcher address = ADDRESS.matcher(text);
            if (CODE.matcher(text).matches()) code = text;
            else if (address.find()) {
                host = address.group(1);
                port = address.group(2);
            }
        }
        return code == null || host == null ? null : new String[]{code, host, port};
    }

    private void pair(String[] found) {
        new Thread(() -> {
            boolean paired = false;
            try {
                Bundle in = new Bundle();
                in.putString("host", found[1]);
                in.putInt("port", Integer.parseInt(found[2]));
                Bundle out = service.getContentResolver().call(Uri.parse("content://" + MANAGER + ".pair"), "pair", found[0], in);
                paired = out != null && out.getBoolean("paired");
            } catch (RuntimeException e) {
                Log.w("PairingWatch", "the manager did not take the code: " + e);
            }
            boolean done = paired;
            handler.post(() -> {
                if (stopped) return;
                if (!done) {
                    handler.postDelayed(this, 500);
                    return;
                }
                stop();
                until = 0;
                service.startActivity(new Intent().setComponent(new ComponentName(MANAGER, MANAGER + ".MainActivity"))
                        .putExtra("paired", true).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            });
        }, "pairing").start();
    }
}
