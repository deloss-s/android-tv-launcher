package com.gathin.tvhome.manager;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.ContentProviderClient;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageInstaller;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import android.provider.Settings;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.UUID;

/**
 * The launcher on this TV: what state it is in, installing and removing it, and its theme.
 *
 * An app cannot switch the TV's own home screen off, and on Google TV that one outranks any other. So it stays on,
 * and the launcher's Home button helper (an accessibility service the user turns on once) sends it to the launcher.
 * Removing the launcher then simply leaves the TV's own home screen. On a TV where setup.sh switched that one off,
 * it has to be on again before the launcher goes, or the TV would be left with no home screen at all.
 */
final class Launcher {
    static final String PACKAGE = "com.gathin.tvhome";
    private static final String HELPER = PACKAGE + ".HomeKeyService";
    private static final Uri THEME = Uri.parse("content://" + PACKAGE + ".theme");
    private static final String[] KNOWN_HOMES = {"com.google.android.apps.tv.launcherx",
            "com.google.android.tvlauncher", "com.google.android.leanbacklauncher", "com.mitv.tvhome"};
    /** They answer Home too, but are no home screen to live with: Settings' empty fallback and the setup wizard. */
    private static final String[] NOT_HOMES = {"android", "com.android.tv.settings", "com.android.settings",
            "com.google.android.tungsten.setupwraith", "com.android.managedprovisioning", "com.google.android.setupwizard", "com.android.provision"};

    private final Context ctx;
    private final PackageManager pm;

    Launcher(Context ctx) {
        this.ctx = ctx;
        pm = ctx.getPackageManager();
    }

    // ---- state

    /** The installed version, or null. */
    PackageInfo installed() {
        try { return pm.getPackageInfo(PACKAGE, 0); }
        catch (PackageManager.NameNotFoundException absent) { return null; }
    }

    /** Android itself opens the launcher on Home. */
    boolean ownsHome() {
        return PACKAGE.equals(homePackage());
    }

    private String homePackage() {
        ResolveInfo home = pm.resolveActivity(homeIntent(), PackageManager.MATCH_DEFAULT_ONLY);
        return home == null ? null : home.activityInfo.packageName;
    }

    /** The Home button helper is on in the accessibility settings. */
    boolean helperOn() {
        if (Settings.Secure.getInt(ctx.getContentResolver(), Settings.Secure.ACCESSIBILITY_ENABLED, 0) != 1) return false;
        String on = Settings.Secure.getString(ctx.getContentResolver(), Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
        if (on == null) return false;
        ComponentName helper = new ComponentName(PACKAGE, HELPER);
        for (String service : on.split(":")) if (helper.equals(ComponentName.unflattenFromString(service))) return true;
        return false;
    }

    private static Intent homeIntent() {
        return new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
    }

    private static boolean in(String[] list, String pkg) {
        for (String s : list) if (s.equals(pkg)) return true;
        return false;
    }

    /** The TV's own home screen: one that answers Home now, else one that is switched off; null when there is none. */
    String stockHome() {
        String current = homePackage();
        if (usable(current)) return current;
        for (ResolveInfo ri : pm.queryIntentActivities(homeIntent(), PackageManager.MATCH_DEFAULT_ONLY)) {
            if (usable(ri.activityInfo.packageName)) return ri.activityInfo.packageName;
        }
        for (String known : KNOWN_HOMES) if (exists(known)) return known;
        // Only whole apps that are off: an app that is on with its Home part off (Android's work profile setup has
        // one) is no home screen, and taking it for one would let the launcher go with nothing to replace it.
        for (ResolveInfo ri : pm.queryIntentActivities(homeIntent(), PackageManager.MATCH_DISABLED_COMPONENTS)) {
            String pkg = ri.activityInfo.packageName;
            if (usable(pkg) && !ri.activityInfo.applicationInfo.enabled) return pkg;
        }
        return null;
    }

    private static boolean usable(String pkg) {
        return pkg != null && !pkg.equals(PACKAGE) && !in(NOT_HOMES, pkg);
    }

    /** It answers Home right now, so the TV has a home screen without the launcher. */
    boolean isOn(String pkg) {
        for (ResolveInfo ri : pm.queryIntentActivities(homeIntent(), PackageManager.MATCH_DEFAULT_ONLY)) {
            if (ri.activityInfo.packageName.equals(pkg)) return true;
        }
        return false;
    }

    private boolean exists(String pkg) {
        try { return (pm.getApplicationInfo(pkg, 0).flags & ApplicationInfo.FLAG_INSTALLED) != 0; }
        catch (PackageManager.NameNotFoundException absent) { return false; }
    }

    String label(String pkg) {
        try { return String.valueOf(pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0))); }
        catch (PackageManager.NameNotFoundException absent) { return pkg; }
    }

    // ---- install and remove; the results come as broadcasts to `action`

    void install(String action) throws IOException {
        PackageInstaller installer = pm.getPackageInstaller();
        // Left by a run that was cut off.
        for (PackageInstaller.SessionInfo old : installer.getMySessions()) {
            try { installer.abandonSession(old.getSessionId()); } catch (RuntimeException gone) { /* already ended */ }
        }
        PackageInstaller.SessionParams params =
                new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
        params.setAppPackageName(PACKAGE);
        params.setInstallReason(PackageManager.INSTALL_REASON_USER);
        // Not "a downloaded file": Android 13+ keeps accessibility services of those behind a restricted setting.
        if (Build.VERSION.SDK_INT >= 33) params.setPackageSource(PackageInstaller.PACKAGE_SOURCE_OTHER);
        int id = installer.createSession(params);
        try (PackageInstaller.Session session = installer.openSession(id)) {
            try (InputStream in = ctx.getAssets().open("launcher.apk");
                 OutputStream out = session.openWrite("launcher", 0, -1)) {
                copy(in, out);
                session.fsync(out);
            }
            session.commit(result(action).getIntentSender());
        } catch (IOException | RuntimeException e) {
            try { installer.abandonSession(id); } catch (RuntimeException gone) { /* already ended */ }
            throw e;
        }
    }

    void uninstall(String action) {
        pm.getPackageInstaller().uninstall(PACKAGE, result(action).getIntentSender());
    }

    private PendingIntent result(String action) {
        // Mutable: the installer adds the status to it. Explicit to this app, so nobody else gets it.
        int flags = PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0);
        return PendingIntent.getBroadcast(ctx, 0, new Intent(action).setPackage(ctx.getPackageName()), flags);
    }

    void open(Activity from) {
        from.startActivity(new Intent().setClassName(PACKAGE, PACKAGE + ".MainActivity")
                .addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }

    // ---- themes

    List<Theme> themes() {
        List<Theme> themes = new ArrayList<>();
        try {
            for (String id : ctx.getAssets().list("themes")) {
                try (InputStream in = ctx.getAssets().open("themes/" + id + "/config.json")) {
                    themes.add(new Theme(id, new JSONObject(text(in))));
                }
            }
        } catch (IOException | JSONException broken) {
            throw new IllegalStateException("themes in the APK", broken);   // a broken build, never a broken TV
        }
        return themes;
    }

    /** The theme config on the TV; null when the launcher has none. */
    JSONObject currentConfig() {
        try (ContentProviderClient client = client();
             ParcelFileDescriptor fd = client.openFile(Uri.withAppendedPath(THEME, "config.json"), "r");
             InputStream in = new FileInputStream(fd.getFileDescriptor())) {
            return new JSONObject(text(in));
        } catch (IOException | RemoteException | JSONException | RuntimeException none) {
            return null;
        }
    }

    /** Writes the theme and has the launcher read it. */
    void apply(Theme theme) throws IOException {
        try {
            JSONObject config = Theme.forTv(theme.config, currentConfig(), theme.id);
            if (!exists(config.optString("live_tv_package"))) config.remove("live_tv_package");
            redirect(config);
            try (ContentProviderClient client = client()) {
                try (InputStream in = ctx.getAssets().open("themes/" + theme.id + "/wallpaper.jpg")) {
                    write(client, "wallpaper.jpg", in);
                }
                writeConfig(client, config);
            }
        } catch (JSONException | RemoteException | RuntimeException e) {
            throw new IOException(e);
        }
    }

    /** After an update: the theme stays as it is, only the way to Home is brought in line with this TV. */
    void refreshHome() throws IOException {
        JSONObject config = currentConfig();
        if (config == null) return;
        try {
            String before = config.optString(Theme.STOCK_HOME);
            redirect(config);
            if (before.equals(config.optString(Theme.STOCK_HOME))) return;
            try (ContentProviderClient client = client()) { writeConfig(client, config); }
        } catch (JSONException | RemoteException | RuntimeException e) {
            throw new IOException(e);
        }
    }

    /** Names the TV's own home screen in the config while it is on, for the launcher's helper to send back. */
    private void redirect(JSONObject config) throws JSONException {
        String stock = stockHome();
        if (!ownsHome() && stock != null && isOn(stock)) config.put(Theme.STOCK_HOME, stock);
        else config.remove(Theme.STOCK_HOME);
    }

    private void writeConfig(ContentProviderClient client, JSONObject config) throws IOException, RemoteException, JSONException {
        write(client, "config.json", stream(config.toString(2)));
        write(client, "theme_revision", stream(UUID.randomUUID().toString().replace("-", "")));
        client.call("reload", null, null);
    }

    /** Has the launcher's helper read the pairing code from Settings, or stop. False: this launcher cannot. */
    boolean watchPairing(boolean on) {
        try (ContentProviderClient client = client()) {
            return client.call("pairing", on ? "on" : "off", null) != null;
        } catch (IOException | RemoteException | RuntimeException e) {
            return false;
        }
    }

    private static InputStream stream(String text) {
        return new java.io.ByteArrayInputStream(text.getBytes(StandardCharsets.UTF_8));
    }

    /** Unstable: a stable client is ended together with the provider's process, which an update ends. */
    private ContentProviderClient client() throws IOException {
        ContentProviderClient client = ctx.getContentResolver().acquireUnstableContentProviderClient(THEME);
        if (client == null) throw new IOException("the launcher does not answer");
        return client;
    }

    private static void write(ContentProviderClient client, String name, InputStream in) throws IOException, RemoteException {
        try (ParcelFileDescriptor fd = client.openFile(Uri.withAppendedPath(THEME, name), "wt");
             OutputStream out = new FileOutputStream(fd.getFileDescriptor())) {
            copy(in, out);
        }
    }

    private static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buffer = new byte[64 * 1024];
        for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
    }

    private static String text(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        copy(in, out);
        return new String(out.toByteArray(), StandardCharsets.UTF_8);
    }
}
