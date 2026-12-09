# android-tv-launcher

Personal setup for one TCL C8L Google TV (G17, Android 14). See README.md.

- The user talks Russian; code, files and commits are in English.
- Every change to the TV (launcher, dock, theme, debloat list, remote keys) must also go into `setup.sh`
  and `work/tcl-c8l/` so a fresh TV can be redeployed without AI; update `work/tcl-c8l/README.md` too.
- Safety: disable, never uninstall (`pm disable-user --user 0`); keep the Home guard in
  `launcher/build-and-install.sh` and `tools/disable.sh`; keep `com.tcl.UpdatePeripheral` (soundbar on HDMI 1).
- No `INTERNET` permission or background polling in the launcher; `minSdk` stays 26.
- Build: in `launcher/`, `./gradlew --no-daemon assembleRelease` (JDK 17, SDK 34).
- Never commit `backup/`, `shots/`, `tools/adbkey/`, `work/*/run/`.
