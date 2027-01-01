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

## Set up a TV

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
| `launcher/` | The launcher (`com.gathin.tvhome`), plain Java, `minSdk` 26 |
| `work/tcl-c8l/` | My TCL's config: `debloat.txt`, `batches/`, `theme/` (config.json, wallpaper), `restore.sh` |
| `work/generic/batches/` | What the generic profile switches off on other TVs |
| `work/tcl-c8l/README.md` | Notes: what was changed, how to tweak the dock/wallpaper, firmware updates |
| `tools/` | ADB client (`tv.py`) and the disable / theme / restore helpers |

`backup/`, `shots/` and `run/` (per TV: answers, what was switched off, the undo record) stay on this Mac (git-ignored).

## Build and release

```bash
ci-cd-exec/build.sh    # only the APK of the launcher, to installers/
ci-cd-exec/push.sh     # push main and publish it as release v<version> on both git servers
```

The version is `versionName` in `launcher/app/build.gradle`. A TV is still set up with `./setup.sh`, which builds its own APK.

## Rule

Every change to the TV also goes into `setup.sh` / `work/tcl-c8l/`, so a fresh TV can be rebuilt
with the script alone.
