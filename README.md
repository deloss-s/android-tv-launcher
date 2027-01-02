# android-tv-launcher

![Home with pinned apps in two rows and the App library button](docs/home-apps.jpg)

<details>
<summary>Right after setup, on a TV set to English</summary>

![Home after setup: only the Play Store is pinned](docs/home-fresh.jpg)

</details>

My Android TV panel: a clean custom launcher as Home with my theme (pinned apps, App library,
wallpaper), a clock screensaver and a power menu. Set up on my TCL C8L Google TV (G17, Android 14), and on any other
Android TV with the same script.

Based on [cleanyourtv](https://github.com/Gathin23/cleanyourtv) (MIT), trimmed down to what this TV needs.

## Launcher Manager: an app on the TV

![Launcher Manager: Control with Open, Reinstall and Remove](docs/manager.jpg)

One APK from the releases, installed on the TV from a USB stick, a file manager or with `adb install`. It changes
nothing when opened. The launcher, its theme and the lists of what to switch off are inside: nothing is downloaded.
The result is the same as with `setup.sh`, without a Mac.

- **Control**: install, update or reinstall the launcher, open it, or remove it and go back to the TV's own home screen.
- **Themes**: the looks of the launcher. For now there is one, Violet.

The first install takes three steps, and the app leads to each screen:

1. Allow it to install apps, and install the launcher.
2. Turn on the accessibility service "Home button".
3. Turn on Wireless debugging and open "Pair device with pairing code". The service reads the code from that screen
   and the app goes on by itself (leaving the screen cancels the code, so it cannot be typed in by hand).

Then the app does over ADB, on the TV itself, what `setup.sh` does from the Mac: gives the launcher its permissions,
switches off the bloat (it shows the list and asks), the setup wizard, the TV's own home screen and its screensaver,
sets the clock screensaver, checks that Home works and turns debugging off. It talks only to the TV it runs on; that is
what the internet permission is for, Android has none for local connections alone. Its ADB key is stored encrypted
with the Android Keystore.

Remove puts all of it back, also on a TV that was set up by `setup.sh`: its own home screen, what was switched off and
the screensaver. Without ADB it can only lead to the screen that turns the TV's own home screen on.

Limitations:

- Tested on a Google TV emulator (Android 14), not yet on a real TV. The TCL list and the TCL permission to start at
  boot could not be tested there.
- Wireless debugging needs Wi-Fi (not the internet). On a cable, connect Wi-Fi for the setup; the cable can go back after.
- Android 10 and older have no Wireless debugging. There the app needs ADB over the network on port 5555, or use `setup.sh`.
- Google Play Protect can block this app as "may be harmful".
- Some TVs have no accessibility settings for other apps' services; use `setup.sh` there.
- A TV maker's own home screen the app does not know stays on next to the launcher.
- Not done here, unlike in `setup.sh`: the backup on the Mac, setting the time zone and opening my apps in Google Play.
- The APK is signed with the debug key of the Mac that built it. A launcher built on another Mac has to be removed first.

ADB on the TV: [libadb-android](https://github.com/MuntashirAkon/libadb-android) (Apache-2.0 or GPL-3.0),
[spake2-java](https://github.com/MuntashirAkon/spake2-java) (LGPL-3.0), [Conscrypt](https://github.com/google/conscrypt) (Apache-2.0).

A new theme is a folder with `config.json` (`theme_id`, `theme_name`) and `wallpaper.jpg`, added to `packLauncher` in
`launcher/manager/build.gradle`.

## Set up a TV from a Mac

```bash
./setup.sh        # English
./setup-ru.sh     # Russian, same script
```

One script on the Mac, no AI needed. It installs what the Mac is missing (adb, JDK 17, Android SDK,
Python venv). Turn on Wireless debugging on the TV, run the script on a Mac on the same Wi-Fi: it finds the
TV, asks if it found the right one, asks the pairing code (and says what to switch on when macOS or the Wi-Fi
keeps the Mac from reaching the TV), backs up the TV, switches off the bloat, builds and
installs the panel as Home, pushes the theme, sets the clock screensaver, checks a reboot and walks you
through closing ADB.

The TV decides the profile:

| TV | What it gets |
|---|---|
| My TCL C8L (device G17) | `work/tcl-c8l/`: the full TCL debloat + the panel, exactly like at home |
| Any other Android TV / Google TV, e.g. a friend's | `work/generic/`: the panel with my theme (dock built from the apps that TV has), the clock screensaver, Google's ad / auto-install packages (asked). The TV maker's apps, inputs and streaming apps are left alone. |

At a friend's: join their Wi-Fi on the Mac, run `./setup.sh` (or `./setup-ru.sh`), follow what it says. Needs Android 8 (SDK 26)
or newer; a TV maker's own home screen that the script does not know stays enabled next to the panel.

- `./setup.sh --from STEP` resumes, `./setup.sh --to STEP` stops early.
  Steps: `deps connect checks backup questions wifi debloat launcher verify close`.
- `./setup.sh --undo` puts a TV back: old Home, every app setup.sh switched off back on, the old
  screensaver, and (asked) removes the panel. It uses `run/<device>/`, which only this Mac has.
  My TCL's original November setup is undone with `TV_HOST=<ip>:<port> work/tcl-c8l/restore.sh`.

## Look and Home

The theme (`work/tcl-c8l/theme/config.json`, used on every TV) turns on:

- `"material_you": true` with `"seed_color"`: a Material 3 dark palette from one colour - tonal pills, a solid
  focus ring, rounder tiles, a tonal dock band; `make_wallpaper.py` draws the matching wallpaper.
- `"columns": 5`, and only the Play Store in the dock.
- `"home_pinned_only"`: like a phone - every installed app is in the App library (the button under the
  apps); press an app there to open it, hold it to pin it to Home or unpin it. Hold a tile on Home for
  "Unpin from Home". Only the Play Store is pinned at first. Texts follow the TV's language (English or Russian).

## Layout

| Path | What |
|---|---|
| `setup.sh` | The one-shot redeploy script |
| `launcher/app/` | The launcher (`com.gathin.tvhome`), plain Java, `minSdk` 26 |
| `launcher/manager/` | Launcher Manager (`com.gathin.tvhome.manager`), the app that carries it |
| `work/tcl-c8l/` | My TCL's config: `debloat.txt`, `batches/`, `theme/` (config.json, wallpaper), `restore.sh` |
| `work/generic/batches/` | What the generic profile switches off on other TVs |
| `work/tcl-c8l/README.md` | Notes: what was changed, how to tweak the dock/wallpaper, firmware updates |
| `tools/` | ADB client (`tv.py`) and the disable / theme / restore helpers |

`backup/`, `shots/` and `run/` (per TV: answers, what was switched off, the undo record) stay on this Mac (git-ignored).

## Build and release

```bash
ci-cd-exec/build.sh    # the APK of Launcher Manager with the launcher inside, to installers/
ci-cd-exec/push.sh     # push main and publish it as release v<version> on both git servers
```

The version of both is `versionName` in `launcher/app/build.gradle`; raise `versionCode` with it. A TV is still set up with `./setup.sh`, which builds its own APK.

## Rule

Every change to the TV also goes into `setup.sh` / `work/tcl-c8l/`, so a fresh TV can be rebuilt
with the script alone, and into `Setup.java` of Launcher Manager if it is a new command: the package
lists and the theme are shared, the commands are not.
