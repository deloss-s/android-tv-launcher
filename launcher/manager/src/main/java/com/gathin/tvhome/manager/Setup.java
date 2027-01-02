package com.gathin.tvhome.manager;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.util.Log;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * What setup.sh and launcher/build-and-install.sh do over ADB from the Mac, done from the TV itself: the same
 * commands in the same order. A change there belongs here too. Apps are switched off for the user, never removed.
 */
final class Setup {
    interface Progress { void at(int text); }

    /** Something the user can read and act on. */
    static final class Problem extends IOException {
        final int text;
        final String detail;
        Problem(int text, String detail) {
            super(detail);
            this.text = text;
            this.detail = detail;
        }
    }

    private static final String PKG = Launcher.PACKAGE;
    private static final String HOME = PKG + "/.MainActivity";
    private static final String HELPER = PKG + "/.HomeKeyService";
    private static final String WIZARD = "com.google.android.tungsten.setupwraith";
    private static final List<String> KNOWN_HOMES = Arrays.asList("com.google.android.tvlauncher",
            "com.google.android.apps.tv.launcherx", "com.google.android.leanbacklauncher", "com.mitv.tvhome");
    private static final String HOME_QUERY =
            "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME";

    private final Context ctx;
    private final Adb adb;
    private final Launcher launcher;
    private final SharedPreferences record;

    Setup(Context ctx, Adb adb, Launcher launcher) {
        this.ctx = ctx;
        this.adb = adb;
        this.launcher = launcher;
        record = ctx.getSharedPreferences("setup", Context.MODE_PRIVATE);
    }

    // ---- lists

    /** The TV setup.sh has its full list for. */
    private static String profile() {
        return "G17".equals(Build.DEVICE) ? "tcl" : "generic";
    }

    /** Package to what it is, from a list of setup.sh. */
    static Map<String, String> parse(Collection<String> lines) {
        Map<String, String> list = new LinkedHashMap<>();
        for (String line : lines) {
            String trimmed = line.trim();
            if (trimmed.isEmpty() || trimmed.startsWith("#")) continue;
            String[] parts = trimmed.split("\\s+#\\s*", 2);
            if (parts[0].matches("[A-Za-z_]\\w*(\\.\\w+)+")) list.put(parts[0], parts.length > 1 ? parts[1] : parts[0]);
        }
        return list;
    }

    private Map<String, String> list(String name) throws IOException {
        List<String> lines = new ArrayList<>();
        try (BufferedReader in = new BufferedReader(new InputStreamReader(
                ctx.getAssets().open("off/" + profile() + "/" + name), StandardCharsets.UTF_8))) {
            for (String line; (line = in.readLine()) != null; ) lines.add(line);
        }
        return parse(lines);
    }

    /** Everything to switch off besides the wizard and the screensaver, which the launcher itself needs off. */
    private Map<String, String> extras() throws IOException {
        Map<String, String> all = new LinkedHashMap<>();
        String[] files = ctx.getAssets().list("off/" + profile());
        Arrays.sort(files);
        for (String file : files) if (!file.startsWith("06-") && !file.startsWith("07-")) all.putAll(list(file));
        return all;
    }

    private Set<String> packages(String flag) throws IOException {
        Set<String> found = new TreeSet<>();
        for (String line : adb.sh("pm list packages " + flag).split("\n")) {
            if (line.startsWith("package:")) found.add(line.substring(8).trim());
        }
        return found;
    }

    /** Names of the extras that are on this TV and still on. */
    Set<String> offer() throws IOException {
        Set<String> on = packages("-e");
        if (on.isEmpty()) throw new IOException("the app list came back empty");
        Set<String> names = new LinkedHashSet<>();
        for (Map.Entry<String, String> extra : extras().entrySet()) {
            if (!on.contains(extra.getKey())) continue;
            String name = launcher.label(extra.getKey());
            names.add(name.equals(extra.getKey()) ? extra.getValue() : name);   // no name of its own: what the list says
        }
        return names;
    }

    // ---- setup

    void run(boolean extrasOff, Theme theme, Progress progress) throws IOException {
        try { steps(extrasOff, theme, progress); }
        finally { back(); }
    }

    /** Starting the launcher and switching the home screen cover this app: its progress and answer have to be seen. */
    private void back() {
        try { adb.sh("am start -n " + ctx.getPackageName() + "/" + MainActivity.class.getName()); }
        catch (IOException lost) { Log.w("LauncherManager", "could not come back to the front", lost); }
    }

    private void steps(boolean extrasOff, Theme theme, Progress progress) throws IOException {
        progress.at(R.string.doing_check);
        String before = home();
        if (before.startsWith(WIZARD)) throw new Problem(R.string.problem_wizard, null);
        wifi();
        remember(before);

        // The launcher has to come up before anything else is switched off.
        grants();
        String start = adb.sh("am start -W -n " + HOME);
        if (!start.contains("Status: ok") || start.startsWith("Error")) throw new Problem(R.string.problem_start, start);
        back();

        if (extrasOff) {
            progress.at(R.string.doing_apps);
            off(extras().keySet());
        }
        progress.at(R.string.doing_home);
        off(list("06-setupwraith.txt").keySet());
        handover();
        helper();
        adb.sh("settings put secure screensaver_components " + PKG + "/.ClockDream");
        off(list("07-dreamx.txt").keySet());

        progress.at(R.string.applying);
        if (launcher.currentConfig() == null) launcher.apply(theme);
        else launcher.refreshHome();   // no more sending the old home screen back: it is off
        adb.sh("cmd package compile -m speed -f " + PKG);

        progress.at(R.string.doing_check);
        if (!home().startsWith(PKG + "/")) throw new Problem(R.string.problem_home, home());
        // App-ops and package states reach the disk lazily; a restart right after would lose them.
        adb.sh("appops write-settings; sync");
    }

    private String home() throws IOException {
        String[] lines = adb.sh(HOME_QUERY).split("\n");
        return lines[lines.length - 1].trim();
    }

    /** Networks saved during the TV's first setup belong to the wizard and go when it is switched off. */
    private void wifi() throws IOException {
        if (!packages("-e").contains(WIZARD)) return;
        List<String> owned = ownedBy(WIZARD, adb.sh("dumpsys wifi | grep -oE 'ID: [0-9]+ SSID: \"[^\"]*\"|cname=[^ ]*'"));
        if (!owned.isEmpty()) throw new Problem(R.string.problem_wifi, String.join(", ", owned));
    }

    static List<String> ownedBy(String pkg, String dump) {
        Set<String> names = new LinkedHashSet<>();
        Pattern network = Pattern.compile("^ID: \\d+ SSID: \"(.*)\"$");
        String current = null;
        for (String line : dump.split("\n")) {
            Matcher m = network.matcher(line.trim());
            if (m.matches()) current = m.group(1);
            else if (line.startsWith("cname=") && current != null) {
                if (line.contains(pkg)) names.add(current);
                current = null;
            }
        }
        return new ArrayList<>(names);
    }

    /** What the TV was like, once: for undo. */
    private void remember(String home) throws IOException {
        if (record.contains("off_before")) return;
        Set<String> off = packages("-d");
        // Set up by setup.sh before: what its lists switched off is not how the TV came.
        if (home.startsWith(PKG + "/")) off.removeAll(everything());
        record.edit().putStringSet("off_before", off)
                .putString("screensaver", adb.sh("settings get secure screensaver_components")).commit();
    }

    private Set<String> everything() throws IOException {
        Set<String> all = new LinkedHashSet<>(KNOWN_HOMES);
        all.addAll(extras().keySet());
        all.addAll(list("06-setupwraith.txt").keySet());
        all.addAll(list("07-dreamx.txt").keySet());
        return all;
    }

    private void off(Collection<String> list) throws IOException {
        Set<String> on = packages("-e");
        Set<String> ours = new LinkedHashSet<>(record.getStringSet("off", Collections.emptySet()));
        for (String pkg : list) {
            if (!on.contains(pkg)) continue;
            ours.add(pkg);
            record.edit().putStringSet("off", ours).commit();   // first, so that a cut connection leaves a record
            Log.i("LauncherManager", adb.sh("pm disable-user --user 0 " + pkg));
        }
    }

    private void grants() throws IOException {
        adb.sh("pm grant " + PKG + " android.permission.ACCESS_FINE_LOCATION");
        // For ServiceRepair, and for this app to switch Wireless debugging by itself from now on.
        adb.sh("pm grant " + PKG + " android.permission.WRITE_SECURE_SETTINGS");
        adb.sh("pm grant " + ctx.getPackageName() + " android.permission.WRITE_SECURE_SETTINGS");
        // TCL does not start an app's accessibility service at boot without this; other TVs do not know it.
        adb.sh("cmd appops set " + PKG + " AUTO_START allow; cmd appops set " + PKG + " APP_AUTO_START allow; appops write-settings");
    }

    private void handover() throws IOException {
        String stock = home().split("/")[0];
        if (!stock.equals(PKG) && !KNOWN_HOMES.contains(stock)) {
            stock = null;
            Set<String> on = packages("-e");
            for (String known : KNOWN_HOMES) if (on.contains(known)) stock = known;
            // A TV maker's own home screen: setup.sh leaves it on too, and so does this.
            if (stock == null) {
                helper();
                throw new Problem(R.string.problem_other_home, home());
            }
        }
        if (!stock.equals(PKG)) {
            record.edit().putString("stock", stock).commit();
            off(Collections.singleton(stock));
        }
        adb.sh("cmd package set-home-activity --user 0 " + HOME);
        String now = home();
        if (now.startsWith(PKG + "/")) return;
        if (!stock.equals(PKG)) stockBack(stock);
        throw new Problem(R.string.problem_home, now);
    }

    private void helper() throws IOException {
        // Written anew even when it is on: Android starts a service it had refused only when the list changes.
        adb.sh("s=$(settings get secure enabled_accessibility_services); case \"$s\" in *HomeKeyService*) "
                + "settings put secure enabled_accessibility_services ''; settings put secure accessibility_enabled 0; sleep 1; "
                + "settings put secure enabled_accessibility_services \"$s\" ;; null|'') settings put secure "
                + "enabled_accessibility_services " + HELPER + " ;; *) settings put secure enabled_accessibility_services \"$s:"
                + HELPER + "\" ;; esac; settings put secure accessibility_enabled 1");
    }

    // ---- undo

    private void stockBack(String stock) throws IOException {
        adb.sh("pm enable --user 0 " + stock);
        adb.sh("cmd package set-home-activity --user 0 $(" + HOME_QUERY + " " + stock + " | tail -n 1)");
    }

    /** The TV as it was: its own home screen first, so that there always is one; then the launcher goes. */
    void undo(String stock) throws IOException {
        if (stock == null) throw new Problem(R.string.no_stock_text, null);
        stockBack(stock);
        if (!packages("-e").contains(stock)) throw new Problem(R.string.problem_home, stock);

        Set<String> ours = new LinkedHashSet<>(record.getStringSet("off", Collections.emptySet()));
        if (!record.contains("off")) ours.addAll(everything());   // set up by setup.sh: no record here, its lists are known
        ours.removeAll(record.getStringSet("off_before", Collections.emptySet()));
        ours.retainAll(packages("-d"));
        for (String pkg : ours) {
            if (!KNOWN_HOMES.contains(pkg) || pkg.equals(stock)) adb.sh("pm enable --user 0 " + pkg);
        }
        String saver = record.getString("screensaver", "");
        if (saver.contains("/") && !saver.startsWith(PKG)) adb.sh("settings put secure screensaver_components " + saver);
        else adb.sh("settings delete secure screensaver_components");

        String gone = adb.sh("pm uninstall " + PKG);
        if (!gone.contains("Success")) throw new IOException(gone);
        adb.sh("sync");
        record.edit().clear().commit();
    }
}
