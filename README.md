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
nothing when opened. The launcher and its theme are inside, and the app has no internet permission.

- **Control**: install, update or reinstall the launcher, open it, or remove it and go back to the TV's own home screen.
- **Themes**: the looks of the launcher. For now there is one, Violet.

The TV asks for two permissions at the first install, and the app leads to both screens: to install apps, and to
turn on the accessibility service "Home button". An app cannot switch the TV's own home screen off, so
that one stays on, and the service opens the launcher in its place. It can show for a moment on Home or after a restart.

If `setup.sh` switched the TV's own home screen off, Remove first leads to the screen that turns it on again:
without it the TV would have no home screen.

`setup.sh` does more: it also switches off the bloat and the stock home screen, and sets the clock screensaver.

Limitations:

- The TV's own home screen shows for a moment on every Home press. On a TCL C8L it also stays after a restart: TCL
  does not start the Home button service at boot without a permission that only ADB can give. `setup.sh` has neither
  problem, because it switches the TV's own home screen off.
- Google Play Protect can block this app as "may be harmful".
- Some TVs have no accessibility settings for other apps' services. There the Home button cannot be taken over
  from the app; use `setup.sh`.
- The APK is signed with the debug key of the Mac that built it. A launcher built on another Mac has to be removed first.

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
with the script alone.
