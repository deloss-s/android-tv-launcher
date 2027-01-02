package com.gathin.tvhome.manager;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.Dialog;
import android.content.ActivityNotFoundException;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageInfo;
import android.content.pm.PackageInstaller;
import android.content.res.ColorStateList;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.net.ConnectivityManager;
import android.net.NetworkCapabilities;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.io.IOException;
import java.io.InputStream;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Two sections in the launcher's look: Control (install, remove) and Themes. Nothing happens until asked. */
public class MainActivity extends Activity {
    private static final String TAG = "LauncherManager";
    private static final String INSTALLED = "com.gathin.tvhome.manager.INSTALLED";
    private static final String REMOVED = "com.gathin.tvhome.manager.REMOVED";
    /** A signature permission: nobody else can send a result, which may carry a screen to open. */
    private static final String RESULTS = "com.gathin.tvhome.manager.RESULTS";
    /** The first launcher whose ThemeProvider lets this app in. */
    private static final int THEMES_SINCE = 13;

    /** What to go on with when the user comes back from a settings screen. */
    private enum Wait { NONE, SOURCES, HELPER, STOCK, PAIR }

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private Launcher launcher;
    private List<Theme> themes;
    private Theme chosen;
    private String themeOnTv;
    private Palette palette;
    private float density;
    private Typeface light, medium;

    private FrameLayout root;
    private LinearLayout content;
    private TextView controlTab, themesTab;
    private boolean showingThemes;
    private Wait wait = Wait.NONE;
    private String busy;
    private Dialog dialog;
    private boolean started;
    private Object lastFocus;
    private boolean focusAway;
    /** work() is running and ends by itself, unlike an install that waits for the TV's answer. */
    private volatile boolean working;
    /** The launcher has just paired this app and brought it back. */
    private boolean paired;

    private final BroadcastReceiver results = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            onResult(intent);
        }
    };

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        density = getResources().getDisplayMetrics().density;
        light = getResources().getFont(R.font.outfit_light);
        medium = getResources().getFont(R.font.outfit_medium);
        launcher = new Launcher(this);
        themes = launcher.themes();
        chosen = themes.get(0);
        palette = new Palette(Color.parseColor(chosen.config.optString("seed_color", "#6750A4")));
        if (state != null) {
            showingThemes = state.getBoolean("themes");
            wait = Wait.valueOf(state.getString("wait", Wait.NONE.name()));
        }
        IntentFilter filter = new IntentFilter(INSTALLED);
        filter.addAction(REMOVED);
        listen(filter);
        buildFrame();
        paired = state == null && getIntent().getBooleanExtra("paired", false);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        paired = intent.getBooleanExtra("paired", false);
    }

    @SuppressLint("UnspecifiedRegisterReceiverFlag")   // the flag is from Android 13; the permission guards every version
    private void listen(IntentFilter filter) {
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(results, filter, RESULTS, null, Context.RECEIVER_NOT_EXPORTED);
        else registerReceiver(results, filter, RESULTS, null);
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putBoolean("themes", showingThemes);
        out.putString("wait", wait.name());
    }

    @Override
    protected void onResume() {
        super.onResume();
        Wait back = wait;
        wait = Wait.NONE;
        // The confirmation closed without a result broadcast on some firmware: show what is really there.
        if (busy != null && started && !working) busy = null;
        started = true;
        refresh();
        if (back == Wait.SOURCES && getPackageManager().canRequestPackageInstalls()) install();
        if (back == Wait.STOCK) {
            String stock = launcher.stockHome();
            if (stock != null && launcher.isOn(stock)) removeByHand(stock);
        }
        if (back == Wait.HELPER && launcher.helperOn()) finishSetup();
        if (paired) {
            paired = false;
            String stock = launcher.stockHome();
            if (getPreferences(MODE_PRIVATE).getBoolean("removing", false) && stock != null) remove(stock);
            else finishSetup();
        } else if (back == Wait.PAIR) {
            worker.execute(() -> launcher.watchPairing(false));
        }
    }

    @Override
    protected void onDestroy() {
        unregisterReceiver(results);
        if (dialog != null) dialog.dismiss();
        worker.shutdown();
        super.onDestroy();
    }

    /** As setup.sh leaves it: Home is the launcher's alone, the TV's own home screen does not show at all. */
    private boolean ready() {
        return launcher.installed() != null && launcher.ownsHome();
    }

    private boolean outdated() {
        PackageInfo installed = launcher.installed();
        return installed == null || installed.versionCode < BuildConfig.VERSION_CODE;
    }

    // ---- the last step: ADB to this TV, then everything setup.sh does

    private void finishSetup() {
        if (outdated()) { install(); return; }
        Set<String> offer = new LinkedHashSet<>();
        boolean[] connected = new boolean[1];
        work(R.string.connecting, () -> {
            connected[0] = adb().connectSelf();
            if (connected[0]) offer.addAll(new Setup(this, adb(), launcher).offer());
        }, () -> {
            if (!connected[0]) askPairing(null);
            else if (offer.isEmpty()) runSetup(false);
            else ask(R.string.extras_title, getString(R.string.extras_text, offer.size(), String.join(", ", offer)),
                        R.string.extras_off, () -> runSetup(true), R.string.extras_keep, () -> runSetup(false));
        });
    }

    private Adb adb() throws IOException {
        try { return Adb.get(this); }
        catch (java.security.GeneralSecurityException e) { throw new IOException(e); }
    }

    /** What is still missing for ADB to this TV, one thing at a time. `without` is the way that needs no ADB, if any. */
    private void askPairing(Runnable without) {
        int other = without == null ? R.string.cancel : R.string.without;
        getPreferences(MODE_PRIVATE).edit().putBoolean("removing", without != null).apply();
        if (Settings.Global.getInt(getContentResolver(), Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) != 1) {
            ask(R.string.developer_title, getString(R.string.developer_text), R.string.next,
                    () -> openSettings(Wait.NONE, new Intent(Settings.ACTION_DEVICE_INFO_SETTINGS), null), other, without);
            return;
        }
        if (Build.VERSION.SDK_INT < 30) {
            ask(R.string.old_title, getString(R.string.old_text), R.string.next,
                    () -> openSettings(Wait.NONE, new Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS), null), other, without);
            return;
        }
        ConnectivityManager cm = getSystemService(ConnectivityManager.class);
        NetworkCapabilities net = cm.getNetworkCapabilities(cm.getActiveNetwork());
        if (net == null || !net.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
            ask(R.string.wifi_title, getString(R.string.wifi_text), R.string.next,
                    () -> openSettings(Wait.NONE, new Intent(Settings.ACTION_WIFI_SETTINGS), null), other, without);
            return;
        }
        if (!launcher.helperOn()) { askHelper(); return; }   // it reads the pairing code
        ask(R.string.pair_title, getString(R.string.pair_text), R.string.next, () -> {
            worker.execute(() -> launcher.watchPairing(true));
            openSettings(Wait.PAIR, new Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS), null);
        }, other, without);
    }

    private void runSetup(boolean extrasOff) {
        work(R.string.doing_check, () -> {
            try { new Setup(this, adb(), launcher).run(extrasOff, chosen, this::progress); }
            finally { adb().shut(); }
        }, () -> ask(R.string.done_title, getString(R.string.done_text), R.string.open, () -> launcher.open(this), R.string.ok, null));
    }

    /** Back from the TV's "Allow debugging?": a yes connects at once. */
    @Override
    public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused);
        if (!working) return;
        content.removeCallbacks(refused);
        if (focused && questioned) content.postDelayed(refused, 4000);
        questioned = !focused;
    }

    private final Runnable refused = () -> {
        try { adb().giveUp(); } catch (IOException ignored) { /* nothing to give up */ }
    };
    private boolean questioned;

    private void progress(int text) {
        runOnUiThread(() -> {
            if (isDestroyed() || !working) return;
            busy = getString(text);
            refresh();
        });
    }

    // ---- actions

    private void install() {
        if (!getPackageManager().canRequestPackageInstalls()) {
            ask(R.string.sources_title, getString(R.string.sources_text, getString(R.string.app_name)), R.string.next,
                    () -> openSettings(Wait.SOURCES, new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:" + getPackageName())), new Intent(Settings.ACTION_SECURITY_SETTINGS)));
            return;
        }
        work(R.string.working, () -> launcher.install(INSTALLED), null);
    }

    private void askHelper() {
        ask(R.string.helper_title, getString(R.string.helper_text, helperName()), R.string.next,
                () -> openSettings(Wait.HELPER, new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS), null));
    }

    /** The helper's name as the settings list it: in the launcher's words, which follow the TV's language. */
    private String helperName() {
        try {
            return getPackageManager().getServiceInfo(new android.content.ComponentName(Launcher.PACKAGE,
                    Launcher.PACKAGE + ".HomeKeyService"), 0).loadLabel(getPackageManager()).toString();
        } catch (android.content.pm.PackageManager.NameNotFoundException absent) {
            return launcher.label(Launcher.PACKAGE);
        }
    }

    private void askRemove() {
        String stock = launcher.stockHome();
        if (stock == null) {
            ask(R.string.no_stock_title, getString(R.string.no_stock_text), R.string.ok, null);
        } else if (known() || launcher.ownsHome() && launcher.helperOn() && !outdated()) {
            ask(R.string.remove_title, getString(R.string.remove_all, launcher.label(stock)), R.string.remove, () -> remove(stock));
        } else {
            removeByHand(stock);
        }
    }

    /** Over ADB, as it was set up: by this app or by setup.sh. */
    private void remove(String stock) {
        boolean[] connected = new boolean[1];
        work(R.string.removing, () -> {
            connected[0] = adb().connectSelf();
            if (!connected[0]) return;
            try { new Setup(this, adb(), launcher).undo(stock); }
            finally { adb().shut(); }
        }, () -> {
            if (connected[0]) return;
            if (launcher.helperOn() && !outdated()) askPairing(() -> removeByHand(stock));
            else removeByHand(stock);
        });
    }

    private boolean known() {
        try { return adb().known(); }
        catch (IOException e) { return false; }
    }

    /** Without ADB: the user switches the TV's own home screen on, and the TV asks about removing the launcher. */
    private void removeByHand(String stock) {
        if (!launcher.isOn(stock)) {
            ask(R.string.stock_title, getString(R.string.stock_text, launcher.label(stock)), R.string.next,
                    () -> openSettings(Wait.STOCK, new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:" + stock)), new Intent(Settings.ACTION_MANAGE_APPLICATIONS_SETTINGS)));
        } else {
            ask(R.string.remove_title, getString(R.string.remove_question, launcher.label(stock)), R.string.remove,
                    () -> work(R.string.removing, () -> launcher.uninstall(REMOVED), null));
        }
    }

    private void onResult(Intent intent) {
        int status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE);
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            Intent confirm = intent.getParcelableExtra(Intent.EXTRA_INTENT);
            if (confirm != null) {
                started = false;   // the pause for the TV's question is not the end of the work
                startActivity(confirm);
            }
            return;
        }
        busy = null;
        boolean installed = INSTALLED.equals(intent.getAction());
        if (status == PackageInstaller.STATUS_SUCCESS && installed) {
            work(R.string.applying, () -> {
                if (launcher.currentConfig() == null) launcher.apply(chosen);
                else launcher.refreshHome();
            }, () -> { if (!ready()) finishSetup(); });
            return;
        }
        refresh();
        if (status == PackageInstaller.STATUS_SUCCESS || status == PackageInstaller.STATUS_FAILURE_ABORTED) return;
        Log.w(TAG, "status " + status + ": " + intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE));
        String why = status == PackageInstaller.STATUS_FAILURE_CONFLICT ? getString(R.string.failed_conflict)
                : status == PackageInstaller.STATUS_FAILURE_STORAGE ? getString(R.string.failed_storage)
                : status == PackageInstaller.STATUS_FAILURE_BLOCKED ? getString(R.string.failed_blocked)
                : String.valueOf(intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE));
        ask(R.string.failed_title, why, R.string.ok, null);
    }

    private void applyTheme(Theme theme) {
        PackageInfo installed = launcher.installed();
        if (installed == null) {
            chosen = theme;
            refresh();
        } else if (installed.versionCode < THEMES_SINCE) {
            ask(R.string.tab_themes, getString(R.string.theme_update_first), R.string.ok, null);
        } else {
            work(R.string.applying, () -> launcher.apply(theme),
                    () -> Toast.makeText(this, R.string.theme_done, Toast.LENGTH_SHORT).show());
        }
    }

    private interface Work { void run() throws IOException; }

    /** Runs it off the main thread. An install or a removal ends with a broadcast instead: done is null. */
    private void work(int label, Work work, Runnable done) {
        busy = getString(label);
        working = done != null;
        refresh();
        worker.execute(() -> {
            Exception failure = null;
            try { work.run(); }
            catch (IOException | RuntimeException e) { failure = e; }
            Exception failed = failure;
            runOnUiThread(() -> {
                if (isDestroyed() || failed == null && done == null) return;
                busy = null;
                working = false;
                refresh();
                if (failed == null) done.run();
                else if (failed instanceof Setup.Problem) {
                    Setup.Problem p = (Setup.Problem) failed;
                    Log.w(TAG, failed);
                    ask(R.string.failed_title, getString(p.text, p.detail), R.string.ok, null);
                }
                else {
                    Log.w(TAG, failed);
                    ask(R.string.failed_title, String.valueOf(failed.getMessage()), R.string.ok, null);
                }
            });
        });
    }

    private void openSettings(Wait next, Intent page, Intent fallback) {
        for (Intent i : new Intent[]{page, fallback, new Intent(Settings.ACTION_SETTINGS)}) {
            if (i == null) continue;
            try {
                startActivity(i);
                wait = next;
                if (i != page) Toast.makeText(this, R.string.settings_missing, Toast.LENGTH_LONG).show();
                return;
            } catch (ActivityNotFoundException | SecurityException unavailable) {
                Log.w(TAG, "no " + i.getAction());
            }
        }
    }

    // ---- screen

    private int dp(float v) { return Math.round(v * density); }

    private TextView text(String value, float size, int color, Typeface font) {
        TextView t = new TextView(this);
        t.setText(value);
        t.setTextSize(size);
        t.setTextColor(color);
        t.setTypeface(font);
        t.setIncludeFontPadding(false);
        return t;
    }

    private Bitmap wallpaper(Theme theme, int sample) {
        BitmapFactory.Options o = new BitmapFactory.Options();
        o.inSampleSize = sample;
        try (InputStream in = getAssets().open("themes/" + theme.id + "/wallpaper.jpg")) {
            return BitmapFactory.decodeStream(in, null, o);
        } catch (IOException e) {
            throw new IllegalStateException(e);
        }
    }

    private void buildFrame() {
        root = new FrameLayout(this);
        root.setBackground(new BitmapDrawable(getResources(), wallpaper(chosen, 1)));
        LinearLayout page = new LinearLayout(this);
        page.setOrientation(LinearLayout.VERTICAL);
        page.setPadding(dp(62), dp(30), dp(56), dp(28));
        page.setClipChildren(false);
        page.setClipToPadding(false);

        LinearLayout top = new LinearLayout(this);
        top.setGravity(Gravity.CENTER_VERTICAL);
        TextView name = text(getString(R.string.app_name).toUpperCase(Locale.getDefault()), 12, palette.tertiary, medium);
        name.setLetterSpacing(0.16f);
        top.addView(name, new LinearLayout.LayoutParams(0, -2, 1));
        controlTab = tab(R.string.tab_control, R.drawable.ic_control, false);
        themesTab = tab(R.string.tab_themes, R.drawable.ic_themes, true);
        controlTab.setNextFocusLeftId(controlTab.getId());
        themesTab.setNextFocusRightId(themesTab.getId());
        top.addView(controlTab);
        top.addView(themesTab);
        page.addView(top, new LinearLayout.LayoutParams(-1, dp(72)));

        content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setClipChildren(false);
        content.setClipToPadding(false);
        page.addView(content, new LinearLayout.LayoutParams(-1, 0, 1));
        root.addView(page, new FrameLayout.LayoutParams(-1, -1));
        setContentView(root);
    }

    private TextView tab(int label, int icon, boolean isThemes) {
        TextView t = pill(getString(label), icon);
        t.setId(View.generateViewId());
        t.setOnClickListener(v -> show(isThemes));
        t.setOnFocusChangeListener((v, focused) -> { if (focused) show(isThemes); });
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, dp(42));
        lp.setMarginStart(dp(10));
        t.setLayoutParams(lp);
        return t;
    }

    /** The launcher's top-bar button: tonal at rest, filled with the primary colour on focus. */
    private TextView pill(String label, int icon) {
        ColorStateList ink = new ColorStateList(new int[][]{{android.R.attr.state_focused}, {}},
                new int[]{palette.onPrimary, palette.onSurface});
        TextView t = text(label, 15, 0, medium);
        t.setTextColor(ink);
        t.setGravity(Gravity.CENTER);
        t.setPadding(dp(icon != 0 ? 16 : 24), 0, dp(icon != 0 ? 20 : 24), 0);
        if (icon != 0) {
            Drawable d = getDrawable(icon).mutate();
            d.setBounds(0, 0, dp(20), dp(20));
            d.setTintList(ink);
            t.setCompoundDrawablesRelative(d, null, null, null);
            t.setCompoundDrawablePadding(dp(9));
        }
        StateListDrawable bg = new StateListDrawable();
        bg.addState(new int[]{android.R.attr.state_focused}, Palette.round(palette.primary, dp(21)));
        GradientDrawable here = Palette.round(palette.containerHigh, dp(21));
        here.setStroke(dp(2), palette.primary);
        bg.addState(new int[]{android.R.attr.state_selected}, here);
        bg.addState(new int[0], Palette.round(Palette.alpha(palette.containerHigh, 0xD9), dp(21)));
        t.setBackground(bg);
        t.setFocusable(true);
        t.setClickable(true);
        return t;
    }

    private void show(boolean themesSection) {
        if (showingThemes == themesSection) return;
        showingThemes = themesSection;
        refresh();
    }

    /** Draws the section again from what is on the TV now. */
    private void refresh() {
        if (content == null) return;
        View focused = content.findFocus();
        if (focused != null) lastFocus = focused.getTag();
        // While something runs there is no card to stand on: the focus waits on the tab and then comes back.
        boolean inContent = focused != null || getCurrentFocus() == null || focusAway && busy == null;
        focusAway = busy != null && (focusAway || focused != null);
        controlTab.setSelected(!showingThemes);
        themesTab.setSelected(showingThemes);
        // Onto this section's tab first: Android would pass the focus to the first tab, which opens its section.
        TextView tab = showingThemes ? themesTab : controlTab;
        if (focused != null) tab.requestFocus();
        content.removeAllViews();
        controlTab.setNextFocusDownId(View.NO_ID);
        themesTab.setNextFocusDownId(View.NO_ID);
        if (showingThemes) buildThemes();
        else buildControl();
        if (!inContent) return;
        View again = lastFocus == null ? null : content.findViewWithTag(lastFocus);
        if (again == null || !again.requestFocus()) {
            if (!content.requestFocus()) tab.requestFocus();
        }
    }

    private void heading(String title, String text, String note) {
        content.addView(text(title, 44, palette.onSurface, light), margins(-2, -2, 0, 54));
        TextView body = text(text, 16, palette.onSurfaceVariant, medium);
        body.setLineSpacing(0, 1.2f);
        content.addView(body, margins(dp(620), -2, 0, 14));
        if (note != null) content.addView(text(note, 13, palette.tertiary, medium), margins(-2, -2, 0, 10));
    }

    private LinearLayout.LayoutParams margins(int w, int h, int start, int top) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(w, h);
        lp.setMarginStart(dp(start));
        lp.topMargin = dp(top);
        return lp;
    }

    private LinearLayout row() {
        LinearLayout row = new LinearLayout(this);
        row.setClipChildren(false);
        row.setClipToPadding(false);
        return row;
    }

    private void buildControl() {
        PackageInfo installed = launcher.installed();
        boolean older = installed != null && installed.versionCode < BuildConfig.VERSION_CODE;
        boolean ready = ready();
        String version = installed == null ? getString(R.string.state_version, BuildConfig.VERSION_NAME)
                : older ? getString(R.string.state_update, installed.versionName, BuildConfig.VERSION_NAME)
                : getString(R.string.state_version, installed.versionName);
        if (busy != null) {
            heading(busy, "", version);
            return;
        }
        heading(getString(installed == null ? R.string.state_absent : ready ? R.string.state_ready : R.string.state_step),
                getString(installed == null ? R.string.state_absent_text : ready ? R.string.state_ready_text : R.string.state_step_text),
                version);
        LinearLayout row = row();
        if (installed == null) {
            row.addView(action(R.drawable.ic_install, R.string.install, getString(R.string.install_text), this::install));
        } else {
            if (ready) row.addView(action(R.drawable.ic_open, R.string.open, getString(R.string.open_text), () -> launcher.open(this)));
            else row.addView(action(R.drawable.ic_home, R.string.finish, getString(R.string.finish_text), this::finishSetup));
            row.addView(older
                    ? action(R.drawable.ic_install, R.string.update, getString(R.string.update_text, BuildConfig.VERSION_NAME), this::install)
                    : action(R.drawable.ic_install, R.string.reinstall, getString(R.string.reinstall_text), this::install));
            row.addView(action(R.drawable.ic_remove, R.string.remove, getString(R.string.remove_text), this::askRemove));
        }
        content.addView(row, margins(-1, -2, -7, 32));
    }

    private View action(int icon, int title, String text, Runnable run) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(20), dp(18), dp(16), dp(16));
        ImageView image = new ImageView(this);
        image.setImageResource(icon);
        image.setImageTintList(ColorStateList.valueOf(palette.primary));
        card.addView(image, new LinearLayout.LayoutParams(dp(30), dp(30)));
        card.addView(text(getString(title), 19, palette.onSurface, medium), margins(-2, -2, 0, 20));
        card.addView(text(text, 13, palette.onSurfaceVariant, medium), margins(-2, -2, 0, 7));
        View tile = tile(card, 246, 134, run);
        tile.setTag(title);
        return tile;
    }

    /** A card with the launcher's focus ring around it. */
    private View tile(View card, int width, int height, Runnable run) {
        FrameLayout frame = new FrameLayout(this);
        frame.setPadding(dp(7), dp(7), dp(7), dp(7));
        card.setBackground(Palette.round(Palette.alpha(palette.containerHigh, 0xD9), dp(24)));
        card.setClipToOutline(true);
        frame.addView(card, new FrameLayout.LayoutParams(dp(width), dp(height)));
        GradientDrawable on = new GradientDrawable();
        on.setCornerRadius(dp(31));
        on.setStroke(dp(3), palette.primary);
        StateListDrawable ring = new StateListDrawable();
        ring.addState(new int[]{android.R.attr.state_focused}, on);
        ring.addState(new int[0], new ColorDrawable(Color.TRANSPARENT));
        frame.setForeground(ring);
        frame.setFocusable(true);
        frame.setDefaultFocusHighlightEnabled(false);
        frame.setOnClickListener(v -> run.run());
        // Up is always this section's tab, and Down from it the first card, not whatever is nearest.
        TextView tab = showingThemes ? themesTab : controlTab;
        frame.setId(View.generateViewId());
        frame.setNextFocusUpId(tab.getId());
        if (tab.getNextFocusDownId() == View.NO_ID) tab.setNextFocusDownId(frame.getId());
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.setMarginEnd(dp(8));
        frame.setLayoutParams(lp);
        return frame;
    }

    private void buildThemes() {
        content.addView(text(getString(R.string.tab_themes), 44, palette.onSurface, light), margins(-2, -2, 0, 22));
        content.addView(text(busy != null ? busy : getString(R.string.themes_text), 16, palette.onSurfaceVariant, medium),
                margins(-2, -2, 0, 12));
        boolean installed = launcher.installed() != null;
        if (installed && busy == null) themeOnTv = Theme.idOf(launcher.currentConfig(), themes);
        LinearLayout row = row();
        for (Theme theme : themes) {
            boolean here = theme.id.equals(installed ? themeOnTv : chosen.id);
            LinearLayout column = new LinearLayout(this);
            column.setOrientation(LinearLayout.VERTICAL);
            View tile = tile(new ThemePreview(this, wallpaper(theme, 2),
                    new Palette(Color.parseColor(theme.config.optString("seed_color", "#6750A4"))),
                    theme.config.optInt("columns", 5)), 352, 198, () -> { if (busy == null) applyTheme(theme); });
            tile.setTag(theme.id);
            tile.setContentDescription(theme.name(Locale.getDefault().getLanguage()));
            column.addView(tile);
            column.addView(text(theme.name(Locale.getDefault().getLanguage()), 19, palette.onSurface, medium), margins(-2, -2, 12, 8));
            column.addView(text(getString(!here ? R.string.theme_apply : installed ? R.string.theme_applied : R.string.theme_chosen),
                    13, here ? palette.primary : palette.onSurfaceVariant, medium), margins(-2, -2, 12, 6));
            row.addView(column);
        }
        HorizontalScrollView scroll = new HorizontalScrollView(this);
        scroll.setHorizontalScrollBarEnabled(false);
        scroll.setFocusable(false);
        scroll.addView(row, new ViewGroup.LayoutParams(-2, -2));
        content.addView(scroll, margins(-1, -2, -7, 22));
    }

    /** A question with a button to go on, and Cancel unless there is nothing to go on with. */
    private void ask(int title, String text, int yes, Runnable run) {
        ask(title, text, yes, run, R.string.cancel, null);
    }

    private void ask(int title, String text, int yes, Runnable run, int other, Runnable runOther) {
        if (dialog != null) dialog.dismiss();
        Dialog d = new Dialog(this);
        d.requestWindowFeature(Window.FEATURE_NO_TITLE);
        LinearLayout panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setPadding(dp(32), dp(28), dp(32), dp(26));
        panel.setBackground(Palette.round(palette.container, dp(28)));
        panel.addView(text(getString(title), 25, palette.onSurface, medium));
        TextView body = text(text, 15, palette.onSurfaceVariant, medium);
        body.setLineSpacing(0, 1.25f);
        panel.addView(body, margins(-1, -2, 0, 16));
        LinearLayout buttons = row();
        TextView go = pill(getString(yes), 0);
        go.setOnClickListener(v -> {
            d.dismiss();
            if (run != null) run.run();
        });
        buttons.addView(go, new LinearLayout.LayoutParams(-2, dp(42)));
        if (run != null) {
            TextView no = pill(getString(other), 0);
            no.setOnClickListener(v -> {
                d.dismiss();
                if (runOther != null) runOther.run();
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, dp(42));
            lp.setMarginStart(dp(10));
            buttons.addView(no, lp);
        }
        panel.addView(buttons, margins(-2, -2, 0, 24));
        d.setContentView(panel);
        d.getWindow().setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
        d.getWindow().setLayout(dp(580), ViewGroup.LayoutParams.WRAP_CONTENT);
        d.getWindow().setDimAmount(0.6f);
        d.show();
        go.requestFocus();
        dialog = d;
    }
}
