# TCL C8L Google TV — cleanup notes

Done on 3 November 2026 in one session, on the real TV, with screenshots after every step (`shots/`).
TCL C8L, board G17 (`G17_4K_GB`, MediaTek tcl9655), Android 14, firmware `UTT2.250416.001 AU08` — the
same global build as `examples/tcl-65c8l-google-tv`, which this started from.

## What changed

- **29 packages disabled** (`pm disable-user --user 0`), listed with reasons in [debloat.txt](debloat.txt):
  TCL tracking (Samba TV ACR, logkit, user center), TCL Channel / promos / recommendations / message box,
  AstroTV, retail demo and hotel menu, e-manual, repair guide, TCL "cleaner", the silent partner-app
  installers, Google feedback, Prime Video, Netflix, YouTube Music, Play Games, the TCL USB player,
  the setup wizard (setupwraith), Google's promo screensaver (dreamx) and the Google TV home (launcherx).
- **Nothing uninstalled.** Every preloaded app here is a *system* app (Prime Video, Netflix, YouTube Music,
  Play Games included), so `pm uninstall --user 0` does not apply to them and they cannot be removed
  completely without root: they are disabled and keep their space on `/system`. The only non-system apps
  are the ones you installed from Play (Happ, Jellyfin, VLC), and those were left alone.
- **New Home:** the launcher from `launcher/` (`com.gathin.tvhome`). Dock: YouTube, Jellyfin, VLC, Play Store,
  Happ; the rest below in 5 columns. Clock, date and greeting top left; Inputs / Wi-Fi / Settings pills and a
  round **power button** top right (Turn off = standby; Restart = opens the system power menu and presses
  its Restart for you - an app may not reboot Android itself).
  It opens at power-on, and Home and Back lead to it. Live TV, Quick panel, T-solo and TV Settings are hidden
  from the grid only (still enabled: Live TV is in the Inputs menu, Settings is the pill).
- **Clock screensaver** from the launcher replaces Google's promo screensaver.
- **Time zone** set to Europe/Moscow by hand (auto time zone had picked America/Dominica).
- The saved Wi-Fi network `openwrt-5G` was removed (it belonged to setupwraith); `keenetic-5g` is untouched.

Kept on purpose: Google Assistant, Chromecast, AirPlay, Miracast, the game bar, YouTube, Play Store and
Play Services, firmware updates, and the **TCL soundbar updater** (`com.tcl.UpdatePeripheral` — the TCL
Q75H on HDMI 1 eARC uses it). Load-bearing TCL/MediaTek packages (Live TV, HDMI, Input panel, remote
pairing, key overlay) were checked with `dumpsys package` and never touched.

Checked after a reboot: the same 29 packages stay disabled (nothing re-enables at boot), the TV powers on
into the new launcher, the Input button and the Quick menu button work, the app buttons work, volume
hold-to-repeat works, HDMI switching from the Inputs pill works and Home returns over HDMI.

**Launcher helper (HomeKeyService):** an accessibility service of the launcher, enabled with
`HOME_KEY_SERVICE=1`. The power button needs it. It runs with `"key_filter": false`, so it filters no
remote keys (key filtering is what costs volume hold-to-ramp on TCL boards).

**Remote Settings button:** it sends keycode 83 and does nothing now (the Google TV home used to answer
it). Mapping it needs key filtering on, which on this board turns volume hold-to-ramp into one step per
press — you chose to keep volume repeat. Use the Settings pill or the Quick menu instead. To change your
mind later: in `theme/config.json` add `"settings_key_keycodes": [83]` and set `"key_filter": true`, then
`work/tcl-c8l/install.sh --theme-only` (or answer yes to that question in `setup.sh`).

**Launcher code changes (this fork):** `power_button` (config.xml / theme key, off by default) adds the
power button: `res/layout/activity_main.xml` (`btnPower`), `MainActivity.showPowerMenu()`,
`HomeKeyService.sleepNow()/restartNow()`, `res/xml/home_key_service.xml` (may read window content, used
only to press Restart), `res/drawable/ic_power.xml`, strings in `values/` and `values-ru/`.

**DNS:** Private DNS was deliberately *not* set. Your network has its own dnsmasq server; Private DNS
would bypass it, so its rules would stop applying to the TV. Keep filtering on the router.

## Connecting to the TV (needed for every command below)

This TV has only **Wireless debugging**, and Android allows it on **Wi-Fi only** — on Ethernet the switch
flips straight back to off. So: unplug the cable, let the TV join Wi-Fi, then on the TV:
Settings > System > Developer options > Wireless debugging > on. The pairing is remembered; if the Mac
asks again, use "Pair device with pairing code". Then:

```
adb mdns services                          # shows _adb-tls-connect._tcp <tv ip>:<port>
adb connect <tv ip>:<port>
export TV_ADB_BINARY=adb TV_HOST=<tv ip>:<port>
```

Wireless debugging switches itself off on every reboot and whenever Wi-Fi drops. When you're done, turn it
off, plug the cable back in.

## Re-enable one app

On the TV: **Settings > Apps > See all apps > Show system apps**, pick the app, **Enable**. Or:

```
tools/venv/bin/python -I tools/tv.py 'pm enable com.netflix.ninja'
```

and put a `#` in front of its line in `debloat.txt`. Leave `launcherx` and `setupwraith` disabled while
the new launcher is Home (use the full undo below instead).

## Change the dock order or the apps on Home

**On the TV:** hold **OK** on a tile (or press the remote's Menu key) → **Move** → arrows → **Back**
to place it, **Back** again to finish. **Replace with another app** swaps a dock slot. This is saved on
the TV and survives reboots (a theme push resets it to `config.json`).

**From the Mac:** edit [theme/config.json](theme/config.json) — `dock_apps` (order = left to right),
`columns`, `hidden_apps`, `rows_below_dock` (0 = dock at the bottom, 1 = one grid row visible under it)
— then:

```
work/tcl-c8l/install.sh --theme-only
```

Every key is listed in `themes/README.md`.

## Change the wallpaper

- **Your own picture:** replace `theme/wallpaper.jpg` (1920×1080, dark, under ~300 KB), then
  `work/tcl-c8l/install.sh --theme-only`.
- **Another generated one:** edit the colours at the top of [make_wallpaper.py](make_wallpaper.py), then
  `tools/venv/bin/python -I work/tcl-c8l/make_wallpaper.py` and push as above.
- **None** (pure black): set `"wallpaper": false`.
- `"wallpaper_true_color": true` stays on: without it the launcher decodes in 16-bit colour and dark
  gradients show steps (the TV has 2.3 GB RAM, so the extra 4 MB is fine).
- The coloured glow behind the dock comes from the focused app; `"ambient_glow": false` turns it off.

## Switch back to the stock Google TV home

Everything, in one go (Google TV home, all 29 apps, Google's screensaver):

```
work/tcl-c8l/restore.sh                         # keep the new launcher installed but unused
work/tcl-c8l/restore.sh --uninstall-launcher    # ...or remove it too
```

Only the Google TV home, keeping the debloat (setupwraith must come back too, or its recovery screen can
take Home):

```
tools/venv/bin/python -I tools/tv.py 'pm enable com.google.android.apps.tv.launcherx'
tools/venv/bin/python -I tools/tv.py 'pm enable com.google.android.tungsten.setupwraith'
tools/venv/bin/python -I tools/tv.py 'cmd package set-home-activity --user 0 com.google.android.apps.tv.launcherx/.home.HomeActivity'
```

Back to the new launcher afterwards: `work/tcl-c8l/install.sh`.

## After a firmware update

```
tools/venv/bin/python -I tools/check.py work/tcl-c8l/debloat.txt com.gathin.tvhome
```

Add `--fix` after `check.py` to re-disable whatever came back and put the launcher back on Home.

## Reproduce this on a fresh TV with one script

From the folder that holds `setup.sh` (the repo root):

```
./setup.sh
```

It installs what is missing on the Mac (asks first), finds the TV on the network by itself (mDNS), asks
only for the 6-digit pairing code and a few yes/no questions, then: backup, Wi-Fi ownership check,
debloat in batches with a health check and a screenshot after each, opens the Play Store pages for
Jellyfin/VLC/Happ, builds and installs the launcher, pushes `theme/`, sets the clock screensaver,
verifies across a reboot and walks you through closing debugging. If it stops, it prints
`./setup.sh --from <step>` to resume; `./setup.sh --help` lists the steps.

Keep the whole folder together: `setup.sh` uses `tools/`, `launcher/` and `work/tcl-c8l/`.
`work/` is git-ignored, so a fresh `git clone` does not contain it — copy the folder, not the repo URL.

## Reproduce this on a fresh TV, by hand

Same model (TCL C8L / G17, Google TV 14). On another model the package names differ: compare
`pm list packages` with `debloat.txt` first and drop or check (`dumpsys package <name>`) what differs.

**Keep this folder.** `work/` and `backup/` are git-ignored: `debloat.txt`, `theme/`, the scripts and this
README exist only on this Mac until you copy them (e.g. `tar czf ~/tcl-c8l.tgz work/tcl-c8l`).

1. **Mac, once:**
   ```
   brew install openjdk@17 && brew install --cask android-platform-tools android-commandlinetools
   sdkmanager --sdk_root=/opt/homebrew/share/android-commandlinetools "platforms;android-34" "build-tools;34.0.0"
   git clone https://github.com/Gathin23/cleanyourtv && cd cleanyourtv
   python3 -m venv tools/venv && tools/venv/bin/pip install -r tools/requirements.txt pillow numpy
   tar xzf ~/tcl-c8l.tgz            # puts work/tcl-c8l back
   ```
2. **TV:** finish the Google TV setup. Unplug Ethernet. Join Wi-Fi **in Settings > Network & Internet**
   (a network joined during the setup wizard belongs to setupwraith and is deleted when it is disabled;
   if it was joined there, forget it and join it again in Settings). Set the time zone in
   Settings > System > Date & time if it is wrong.
3. **Developer options:** Settings > System > About > click *Android TV OS build* 7 times. Then Developer
   options > **Wireless debugging** on > *Pair device with pairing code*:
   ```
   adb pair <tv ip>:<pairing port> <code>
   adb connect <tv ip>:<connect port>        # from the main Wireless debugging screen, or adb mdns services
   export TV_ADB_BINARY=adb TV_HOST=<tv ip>:<connect port>
   T() { tools/venv/bin/python -I tools/tv.py "$@"; }
   ```
4. **Backup:**
   ```
   mkdir -p backup/fresh && T 'pm list packages -f -u' > backup/fresh/packages-all.txt
   T 'pm list packages -d' > backup/fresh/packages-disabled.txt   # must be empty for restore.sh to be exact
   T getprop > backup/fresh/getprop.txt
   for n in global secure system; do T "settings list $n" > backup/fresh/settings-$n.txt; done
   ```
5. **Check setupwraith owns no Wi-Fi network:** `T "dumpsys wifi | grep -o 'cname=[^ ]*' | sort -u"`
   must not print `setupwraith` (if it does: `T 'cmd wifi list-networks'`, then
   `T 'cmd wifi forget-network <id>'` for that network, or forget and re-join it in Settings).
6. **Debloat**, in the same batches, pressing Home and looking at the TV after each:
   ```
   for b in work/tcl-c8l/batches/0{1,2,3,4,5,6}-*.txt; do tools/disable.sh "$b"; done
   ```
   (`tools/disable.sh` refuses core Android packages and skips setupwraith/launcherx when they are unsafe.)
7. **Launcher, clock screensaver and theme** (builds the APK, installs it, makes it Home, disables
   launcherx only once Home is confirmed, pushes `theme/`):
   ```
   work/tcl-c8l/install.sh
   tools/disable.sh work/tcl-c8l/batches/07-dreamx.txt
   ```
8. **Verify:** `T 'pm list packages -d'` lists the 29 packages; Home shows the new launcher;
   `T 'dumpsys activity activities | grep -m1 mFocusedApp'` names `com.gathin.tvhome`. Wait 15 s,
   `T sync`, reboot, compare `pm list packages -d` again.
9. **Close debugging:** Developer options > *Revoke USB debugging authorisations*, Wireless debugging off,
   USB debugging off; `tools/adb-closed.py <tv ip> <connect port>`; reboot;
   `tools/adb-closed.py <tv ip>` must say 5555 is closed. Plug the Ethernet cable back in.

What each part does under the hood, if you want to do it without the repo's scripts:

| Step | Plain command |
|---|---|
| disable an app for the user (no root, reversible) | `adb shell pm disable-user --user 0 <pkg>` / undo `pm enable <pkg>` |
| install the launcher | `adb push app-release.apk /data/local/tmp/ && adb shell pm install -r /data/local/tmp/app-release.apk` |
| make it Home | `adb shell cmd package set-home-activity --user 0 com.gathin.tvhome/.MainActivity`, then `pm disable-user --user 0 com.google.android.apps.tv.launcherx` |
| clock screensaver | `adb shell settings put secure screensaver_components com.gathin.tvhome/.ClockDream` |
| theme | `tools/theme.sh` copies `config.json` + `wallpaper.jpg` into the launcher's files folder on the TV and restarts it |

## Files

| File | What |
|---|---|
| `../../setup.sh` | the one-shot installer for a fresh TV (see above) |
| `run/` | what `setup.sh` generated on its last run: answers, the filtered batches, the theme it pushed |
| `debloat.txt` | the list that was applied, with reasons |
| `batches/` | the same list in the small batches it was applied in |
| `theme/` | `config.json` + `wallpaper.jpg` pushed to the launcher |
| `install.sh` | build + install the launcher, push the theme, clock screensaver |
| `restore.sh` | undo everything |
| `make_wallpaper.py` | draws `theme/wallpaper.jpg` |
| `../../backup/2026-11-03/` | package lists, getprop, all settings from before any change |
