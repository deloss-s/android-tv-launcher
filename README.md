# android-tv-launcher

My TCL C8L Google TV (device G17, Android 14): debloated, with a clean custom launcher as Home,
my theme (dock, wallpaper), a clock screensaver and a power button panel.

Based on [cleanyourtv](https://github.com/Gathin23/cleanyourtv) (MIT), trimmed down to what this TV needs.

## Set up a TV from scratch

```bash
./setup.sh
```

One script, no AI needed: installs the Mac tools it is missing (adb, JDK 17, Android SDK, Python venv),
connects over Wireless debugging, backs up the TV, disables the bloat in batches, builds and installs the
launcher, pushes the theme, verifies after a reboot and closes ADB again.

- `./setup.sh --from STEP` resumes, `./setup.sh --to STEP` stops early.
  Steps: `deps connect checks backup questions wifi debloat launcher verify close`.
- Undo everything: `TV_HOST=<ip>:<port> work/tcl-c8l/restore.sh`.

## Layout

| Path | What |
|---|---|
| `setup.sh` | The one-shot redeploy script |
| `launcher/` | The launcher (`com.gathin.tvhome`), plain Java, `minSdk` 26 |
| `work/tcl-c8l/` | This TV's config: `debloat.txt`, `batches/`, `theme/` (config.json, wallpaper), `restore.sh` |
| `work/tcl-c8l/README.md` | Notes: what was changed, how to tweak the dock/wallpaper, firmware updates |
| `tools/` | ADB client (`tv.py`) and the disable / theme / restore helpers |

`backup/` and `shots/` hold the TV's dumps and screenshots and stay local (git-ignored).

## Rule

Every change to the TV also goes into `setup.sh` / `work/tcl-c8l/`, so a fresh TV can be rebuilt
with the script alone.
