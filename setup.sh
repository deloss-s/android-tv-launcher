#!/usr/bin/env bash
# setup.sh - set up a TCL C8L Google TV (or a fresh copy of one) exactly like the living-room TV:
# debloat, the clean launcher as Home, the theme (dock, wallpaper), the clock screensaver - then close ADB.
#
#   ./setup.sh                 the whole thing, asking a few questions on the way
#   ./setup.sh --from STEP     resume at a step (answers from the last run are reused)
#   ./setup.sh --to STEP       stop after a step
#   ./setup.sh --help
#
# Steps: deps connect checks backup questions wifi debloat launcher verify close
#
# Everything it uses lives in this folder: tools/ and launcher/ (the cleanyourtv repo), and this TV's own
# config in work/tcl-c8l/ (debloat.txt, batches/, theme/, restore.sh, README.md). Nothing is downloaded
# except Homebrew/SDK/pip packages when they are missing (it asks first).
# Undo everything later with:  TV_HOST=<ip>:<port> work/tcl-c8l/restore.sh
# No pipefail: several checks are `... | grep -q`, and grep -q closing the pipe early would read as failure.
set -u

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
CFG=work/tcl-c8l
RUN="$CFG/run"
STEPS="deps connect checks backup questions wifi debloat launcher verify close"
STAMP="$(date +%Y%m%d-%H%M%S)"
SHOTS="shots/setup-$STAMP"
PY=tools/venv/bin/python
export TV_ADB_BINARY="${TV_ADB_BINARY:-adb}"

# ---------------------------------------------------------------- helpers
if [ -t 1 ]; then B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'; else B=; G=; Y=; R=; N=; fi
say()  { printf '%s\n' "${B}==>${N} $*"; }
ok()   { printf '%s\n' "${G}  ok${N} $*"; }
warn() { printf '%s\n' "${Y}  !!${N} $*" >&2; }
die()  { printf '%s\n' "${R}ERROR:${N} $*" >&2; echo "Resume later with: ./setup.sh --from ${CUR_STEP:-deps}" >&2; exit 1; }
# ASSUME_DEFAULTS=1 answers every question with its default (for unattended runs and testing).
tty_read() {  # tty_read VAR [read options]: read from the terminal, fail loudly without one
  local __v="$1"; shift
  if [ "${ASSUME_DEFAULTS:-0}" = 1 ]; then eval "$__v=''"; echo; return 0; fi
  read -r "$@" "$__v" </dev/tty 2>/dev/null && return 0
  local rc=$?; [ "$rc" -gt 128 ] && return "$rc"   # a read -t timeout
  die "no terminal to ask on: run ./setup.sh in Terminal (or set ASSUME_DEFAULTS=1)"
}
pause(){ printf '%s' "${B}  -> ${N}$* [Enter] "; tty_read _; }
ask_yn() {  # ask_yn "question" Y|N  -> returns 0 for yes
  local def="$2" a
  while :; do
    if [ "$def" = Y ]; then printf '%s' "${B}  ?${N} $1 [Y/n] "; else printf '%s' "${B}  ?${N} $1 [y/N] "; fi
    tty_read a; a="${a:-$def}"
    case "$a" in [Yy]*) return 0 ;; [Nn]*) return 1 ;; esac
  done
}
ask_str() { local a; printf '%s' "${B}  ?${N} $1 " >&2; tty_read a >&2; printf '%s' "$a"; }
tmo() { local s="$1"; shift; perl -e 'alarm shift @ARGV; exec @ARGV or exit 127' "$s" "$@"; }   # timeout
T() { "$PY" -I tools/tv.py "$@" </dev/null; }   # never let tv.py eat a loop's stdin
Tq() { T "$@" 2>/dev/null | tr -d '\r'; }
shot() { mkdir -p "$SHOTS"; T --screenshot "$SHOTS/$1.png" HOME --wait 3 >/dev/null 2>&1 && echo "  screenshot $SHOTS/$1.png"; }
save_answer() { mkdir -p "$RUN"; grep -v "^$1=" "$RUN/answers.env" 2>/dev/null > "$RUN/answers.tmp" || true; echo "$1=$2" >> "$RUN/answers.tmp"; mv "$RUN/answers.tmp" "$RUN/answers.env"; }
home_now() { Tq 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' | tail -n 1; }
focused() { Tq 'dumpsys activity activities' | grep -m1 mFocusedApp; }
installed() { Tq 'pm list packages' | sed 's/^package://' | sort -u; }
pkgs_of() { grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'; }

# ---------------------------------------------------------------- deps
step_deps() {
  say "Checking the tools on this Mac"
  [ "$(uname)" = Darwin ] || warn "written for macOS; on Linux install JDK 17, adb and the Android SDK yourself"
  for f in "$CFG/debloat.txt" "$CFG/theme/config.json" tools/tv.py tools/disable.sh launcher/build-and-install.sh; do
    [ -e "$f" ] || die "$f is missing - this script has to stay in the folder with tools/, launcher/ and $CFG/"
  done
  BREW="$(command -v brew || true)"
  need_brew() { [ -n "$BREW" ] || die "Homebrew is needed for $1: install it from https://brew.sh and run again"; }

  if ! command -v adb >/dev/null; then
    need_brew adb
    ask_yn "adb (Android platform-tools) is missing. Install it with Homebrew?" Y || die "adb is required"
    brew install --cask android-platform-tools || die "could not install platform-tools"
  fi
  ok "adb: $(adb version | head -n 1)"

  JH=""
  for d in /opt/homebrew/opt/openjdk@17 /usr/local/opt/openjdk@17; do [ -x "$d/bin/java" ] && JH="$d" && break; done
  if [ -z "$JH" ]; then
    need_brew "JDK 17"
    ask_yn "JDK 17 is missing (needed to build the launcher). Install openjdk@17 with Homebrew?" Y || die "JDK 17 is required"
    brew install openjdk@17 || die "could not install openjdk@17"
    for d in /opt/homebrew/opt/openjdk@17 /usr/local/opt/openjdk@17; do [ -x "$d/bin/java" ] && JH="$d" && break; done
  fi
  export JAVA_HOME="$JH"; ok "JDK 17: $JAVA_HOME"

  SDK=""
  for d in "${ANDROID_HOME:-}" ~/Library/Android/sdk /opt/homebrew/share/android-commandlinetools /usr/local/share/android-commandlinetools; do
    [ -n "$d" ] && [ -d "$d" ] && SDK="$d" && break
  done
  if [ -z "$SDK" ]; then
    need_brew "the Android SDK"
    ask_yn "The Android SDK is missing. Install android-commandlinetools with Homebrew?" Y || die "the Android SDK is required"
    brew install --cask android-commandlinetools || die "could not install android-commandlinetools"
    for d in /opt/homebrew/share/android-commandlinetools /usr/local/share/android-commandlinetools; do [ -d "$d" ] && SDK="$d" && break; done
  fi
  export ANDROID_HOME="$SDK"
  if [ ! -d "$SDK/platforms/android-34" ] || [ ! -d "$SDK/build-tools/34.0.0" ]; then
    SM="$(ls "$SDK"/cmdline-tools/*/bin/sdkmanager 2>/dev/null | head -n 1)"
    [ -n "$SM" ] || die "no sdkmanager under $SDK/cmdline-tools"
    say "Installing Android platform 34 and build-tools 34.0.0 (a few minutes)"
    yes | JAVA_HOME="$JAVA_HOME" "$SM" --sdk_root="$SDK" --licenses >/dev/null 2>&1
    JAVA_HOME="$JAVA_HOME" "$SM" --sdk_root="$SDK" "platforms;android-34" "build-tools;34.0.0" >/dev/null || die "sdkmanager failed"
  fi
  ok "Android SDK: $SDK"
  [ -f launcher/local.properties ] || echo "sdk.dir=$SDK" > launcher/local.properties

  if [ ! -x "$PY" ]; then
    command -v python3 >/dev/null || die "python3 is missing (install the Xcode command line tools or python from Homebrew)"
    python3 -m venv tools/venv || die "could not create tools/venv"
  fi
  if ! "$PY" -I -c 'import adb_shell, PIL, numpy' 2>/dev/null; then
    say "Installing the Python packages into tools/venv"
    "$PY" -m pip install -q -r tools/requirements.txt pillow numpy || die "pip install failed"
  fi
  ok "Python venv: tools/venv"
  if [ ! -f "$CFG/theme/wallpaper.jpg" ]; then
    "$PY" -I "$CFG/make_wallpaper.py" || die "could not draw the wallpaper"
  fi
  ok "theme: $CFG/theme (wallpaper.jpg, config.json)"
}

# ---------------------------------------------------------------- connect
mdns_lines() { tmo 10 adb mdns services 2>/dev/null | awk -F'\t' -v t="$1" '$2 ~ t {print $3}' | sort -u; }
pick_one() {  # several TVs on the network: let the user pick
  local list="$1" n i=1
  n="$(printf '%s\n' "$list" | grep -c .)"
  if [ "$n" -le 1 ]; then printf '%s' "$list"; return; fi
  printf '%s\n' "$list" | while read -r l; do echo "     $i) $l" >&2; i=$((i + 1)); done
  i="$(ask_str "Several devices found, which one? (number)")"
  printf '%s\n' "$list" | sed -n "${i}p"
}
works() { [ "$(tmo 15 adb -s "$1" shell echo ok 2>/dev/null | tr -d '\r')" = ok ]; }
step_connect() {
  say "Connecting to the TV (Wireless debugging)"
  adb start-server >/dev/null 2>&1
  if [ -n "${TV_HOST:-}" ] && works "$TV_HOST"; then ok "already connected: $TV_HOST"; export TV_HOST; TV_IP="${TV_HOST%:*}"; return; fi
  local shown=0 cp pp code
  while :; do
    cp="$(pick_one "$(mdns_lines _adb-tls-connect)")"
    if [ -n "$cp" ]; then
      tmo 15 adb connect "$cp" >/dev/null 2>&1
      if works "$cp"; then export TV_HOST="$cp"; TV_IP="${cp%:*}"; save_answer TV_IP "$TV_IP"; ok "connected: $TV_HOST"; return; fi
    fi
    pp="$(pick_one "$(mdns_lines _adb-tls-pairing)")"
    if [ -n "$pp" ]; then
      code="$(ask_str "Pairing code shown on the TV (6 digits):")"
      if tmo 40 adb pair "$pp" "$code" 2>&1 | grep -q Successfully; then ok "paired with $pp"; else warn "pairing failed - open the code screen again"; fi
      for _ in 1 2 3 4 5 6; do perl -e 'select(undef,undef,undef,2)'; [ -n "$(mdns_lines _adb-tls-connect)" ] && break; done
      continue
    fi
    if [ "$shown" = 0 ]; then
      cat <<'EOF'

  On the TV:
   1. Unplug the Ethernet cable - Wireless debugging only works on Wi-Fi (it switches itself off on cable).
   2. Settings > Network & Internet: join your Wi-Fi HERE (not in the first-setup wizard).
   3. Settings > System > About: click "Android TV OS build" 7 times (Developer options appear).
   4. Settings > System > Developer options > Wireless debugging: turn it ON.
   5. If this Mac was never paired with the TV: open "Pair device with pairing code" and keep it open.
  The script finds the TV on the network by itself; you only type the 6-digit code.

EOF
      shown=1
    fi
    printf '%s' "  ... looking for the TV (Enter to search again, or type IP:PORT from the Wireless debugging screen) "
    tty_read manual -t 10 || manual=""
    [ "${ASSUME_DEFAULTS:-0}" = 1 ] && perl -e 'select(undef,undef,undef,5)'
    if [ -n "$manual" ]; then
      tmo 15 adb connect "$manual" 2>&1 | sed 's/^/     /'
      if works "$manual"; then export TV_HOST="$manual"; TV_IP="${manual%:*}"; save_answer TV_IP "$TV_IP"; ok "connected: $TV_HOST"; return; fi
      warn "that did not work; if it says 'failed to authenticate', open the pairing screen on the TV"
    fi
  done
}

# ---------------------------------------------------------------- checks
step_checks() {
  say "Checking the TV"
  local dev model sdk build
  dev="$(Tq 'getprop ro.product.device')"; model="$(Tq 'getprop ro.product.model')"
  sdk="$(Tq 'getprop ro.build.version.sdk')"; build="$(Tq 'getprop ro.build.display.id')"
  echo "     $model ($dev), SDK $sdk, $build"
  [ -n "$sdk" ] || die "the TV did not answer"
  [ "$sdk" -ge 26 ] || die "SDK $sdk is below the launcher's minSdk 26 - the launcher cannot be installed on this TV"
  if [ "$dev" != G17 ]; then
    warn "this list was made for the TCL C8L (device G17); this TV is '$dev'. Package names may differ:"
    warn "only packages that are installed get disabled, but check $CFG/debloat.txt against the TV first."
    ask_yn "Continue anyway?" N || die "stopped before changing anything"
  fi
  local pre; pre="$(Tq 'pm list packages -d' | grep -c package: || true)"
  [ "$pre" = 0 ] || warn "$pre packages were already disabled before this run (restore.sh will enable those too)"
  ok "TV is reachable and supported"
}

# ---------------------------------------------------------------- backup
step_backup() {
  local d="backup/$STAMP"; mkdir -p "$d"
  say "Backing up the TV's state to $d"
  T 'pm list packages -f -u' > "$d/packages-all.txt"
  T 'pm list packages -d' > "$d/packages-disabled.txt"
  T 'pm list packages -s' > "$d/packages-system.txt"
  T 'pm list packages -3' > "$d/packages-thirdparty.txt"
  T 'getprop' > "$d/getprop.txt"
  for n in global secure system; do T "settings list $n" > "$d/settings-$n.txt"; done
  T 'cmd package query-activities -a android.intent.action.MAIN -c android.intent.category.HOME' > "$d/home-activities.txt"
  home_now > "$d/home-resolved.txt"
  T 'wm size; wm density; settings get secure display_density_forced' > "$d/display.txt"
  [ -s "$d/packages-all.txt" ] || die "backup came back empty"
  ok "$(wc -l < "$d/packages-all.txt" | tr -d ' ') packages recorded"
}

# ---------------------------------------------------------------- questions
APPS_OPTIONAL="com.amazon.amazonvideo.livingroom:Prime Video
com.netflix.ninja:Netflix
com.google.android.youtube.tvmusic:YouTube Music
com.google.android.play.games:Google Play Games
com.tcl.ui_mediaCenter:TCL USB media player"
MY_APPS="org.jellyfin.androidtv:Jellyfin
org.videolan.vlc:VLC
com.happproxy:Happ
com.alphainventor.filemanager:File Manager+
com.goodtoolapps.zeus:Internet Browser
org.moonfin.androidtv:Moonfin
com.github.damontecres.wholphin:Wholphin"
step_questions() {
  say "A few questions"
  : > "$RUN/apps-off.txt" 2>/dev/null || { mkdir -p "$RUN"; : > "$RUN/apps-off.txt"; }
  if ask_yn "Turn off the same preloaded apps as on the living-room TV (Prime Video, Netflix, YouTube Music, Play Games, TCL USB player)?" Y; then
    printf '%s\n' "$APPS_OPTIONAL" | cut -d: -f1 > "$RUN/apps-off.txt"
  else
    printf '%s\n' "$APPS_OPTIONAL" | while IFS=: read -r p name; do
      if ask_yn "  turn off $name?" Y; then echo "$p" >> "$RUN/apps-off.txt"; fi
    done
  fi
  local mactz tvtz
  mactz="$(readlink /etc/localtime 2>/dev/null | sed 's#.*/zoneinfo/##')"; tvtz="$(Tq 'getprop persist.sys.timezone')"
  SET_TZ=""
  if [ -n "$mactz" ] && [ "$mactz" != "$tvtz" ]; then
    ask_yn "The TV's time zone is $tvtz, this Mac's is $mactz. Set the TV to $mactz?" Y && SET_TZ="$mactz"
  fi
  save_answer SET_TZ "$SET_TZ"
  echo "     The remote's Settings button stops working with the new Home. Bringing it back needs a key helper"
  echo "     that, on this TV, makes a HELD volume button change one step per press instead of ramping."
  if ask_yn "Bring the Settings button back (and lose volume hold-to-ramp)?" N; then SETTINGS_KEY=1; else SETTINGS_KEY=0; fi
  save_answer SETTINGS_KEY "$SETTINGS_KEY"
  if ask_yn "Open the Play Store pages for your apps (Jellyfin, VLC, Happ, File Manager+, Internet Browser, Moonfin, Wholphin) so you can press Install?" Y; then OPEN_PLAY=1; else OPEN_PLAY=0; fi
  save_answer OPEN_PLAY "$OPEN_PLAY"
  if ask_yn "Stop after each batch so you can look at the TV? (otherwise it checks the TV by itself)" N; then PAUSE=1; else PAUSE=0; fi
  save_answer PAUSE "$PAUSE"
  ok "answers saved in $RUN/answers.env"
}

# ---------------------------------------------------------------- wifi (setupwraith owns networks joined in setup)
wifi_owned() {  # prints "id<TAB>ssid" of saved networks whose creator is setupwraith
  Tq "dumpsys wifi | grep -oE 'ID: [0-9]+ SSID: \"[^\"]*\"|cname=[^ ]*'" \
    | awk '/^ID:/{id=$2; s=$0; sub(/^ID: [0-9]+ SSID: /,"",s); next} /cname=/{if (id!="") print id "\t" s "\t" $0; id=""}' \
    | grep 'setupwraith' | cut -f1,2 | sort -u
}
step_wifi() {
  say "Checking which app owns the saved Wi-Fi networks"
  local cur owned
  while :; do
    cur="$(Tq 'cmd wifi status' | sed -n 's/.*connected to \(".*"\).*/\1/p' | head -n 1)"
    owned="$(wifi_owned)"
    [ -z "$owned" ] && { ok "no network belongs to the setup wizard (setupwraith) - safe to disable it"; return; }
    if printf '%s\n' "$owned" | cut -f2 | grep -qxF "$cur"; then
      warn "the network the TV is on now ($cur) was saved by the setup wizard. Disabling the wizard would"
      warn "delete it and take the TV off Wi-Fi. On the TV: Settings > Network & Internet > $cur > Forget,"
      warn "then join $cur again from that list. Then turn Wireless debugging back on (it switches off)."
      pause "Done that?"
      unset TV_HOST; step_connect
      continue
    fi
    printf '%s\n' "$owned" | while IFS="$(printf '\t')" read -r id ssid; do echo "     saved by the setup wizard: $ssid (id $id)"; done
    if ask_yn "These old networks would be deleted when the setup wizard is disabled. Forget them now?" Y; then
      printf '%s\n' "$owned" | cut -f1 | while read -r id; do T "cmd wifi forget-network $id" </dev/null; done
    else
      die "keep them by forgetting and re-joining each one in Settings > Network & Internet, then resume with --from wifi"
    fi
  done
}

# ---------------------------------------------------------------- debloat
make_list() {  # make_list <out> <source list...>: keep only installed packages, with a header
  local out="$1"; shift
  { echo "# generated by setup.sh from: $*"; cat "$@" | grep -vE '^\s*(#|$)' | awk '{print $1}' | grep -xF -f "$RUN/installed.txt" || true; } > "$out"
}
health() {  # the TV answers and Home resolves to something sane
  local h; h="$(home_now)"
  [ -n "$h" ] || die "the TV stopped answering or Home resolves to nothing - check the screen; undo with $CFG/restore.sh"
  case "$h" in *RecoveryActivity*) die "setupwraith's recovery screen took Home - re-enable com.google.android.apps.tv.launcherx, do not reboot" ;; esac
}
run_batch() {  # run_batch <list> <name>
  local list="$1" name="$2"
  if [ "$(grep -vc '^#' "$list")" = 0 ]; then echo "     $name: nothing installed from this batch"; return; fi
  say "Disabling: $name ($(grep -vc '^#' "$list") packages)"
  tools/disable.sh "$list" 2>&1 | grep -E 'new state|rror|efus|kip' | sed 's/^/     /'
  health; shot "$name"
  [ "${PAUSE:-0}" = 1 ] && pause "Look at the TV: does Home work? (Ctrl-C to stop; undo with $CFG/restore.sh)"
  return 0
}
step_debloat() {
  installed > "$RUN/installed.txt"
  [ -s "$RUN/installed.txt" ] || die "could not read the package list"
  local missing; missing="$(pkgs_of "$CFG/debloat.txt" | grep -vxF -f "$RUN/installed.txt" || true)"
  [ -n "$missing" ] && echo "     not on this TV (skipped): $(echo $missing)"
  local b
  for b in 01-telemetry 02-content 03-demo 04-helpers; do
    make_list "$RUN/$b.txt" "$CFG/batches/$b.txt"; run_batch "$RUN/$b.txt" "$b"
  done
  make_list "$RUN/05-apps.txt" "$RUN/apps-off.txt"; run_batch "$RUN/05-apps.txt" 05-apps
  [ -n "$(wifi_owned)" ] && die "a Wi-Fi network still belongs to setupwraith - run ./setup.sh --from wifi"
  make_list "$RUN/06-setupwraith.txt" "$CFG/batches/06-setupwraith.txt"; run_batch "$RUN/06-setupwraith.txt" 06-setupwraith
  if [ -n "${SET_TZ:-}" ]; then
    T 'settings put global auto_time_zone 0' >/dev/null; T "cmd alarm set-timezone $SET_TZ" >/dev/null
    ok "time zone: $(Tq 'getprop persist.sys.timezone')"
  fi
}

# ---------------------------------------------------------------- launcher
step_launcher() {
  if [ "${OPEN_PLAY:-0}" = 1 ]; then
    say "Your apps from the Play Store"
    printf '%s\n' "$MY_APPS" | while IFS=: read -r p name; do
      if Tq "pm list packages $p" | grep -qx "package:$p"; then ok "$name already installed"; continue; fi
      T "am start -a android.intent.action.VIEW -d market://details?id=$p" >/dev/null </dev/null
      echo "     The Play Store shows $name on the TV: press Install. Waiting for it (Enter to skip)..."
      while ! Tq "pm list packages $p" </dev/null | grep -qx "package:$p"; do
        if [ "${ASSUME_DEFAULTS:-0}" = 1 ]; then break; fi
        if tty_read _ -t 5; then break; fi
      done
      Tq "pm list packages $p" </dev/null | grep -qx "package:$p" && ok "$name installed"
    done
  fi
  say "Building the launcher and making it Home (a few minutes the first time)"
  rm -rf "$RUN/theme"; cp -R "$CFG/theme" "$RUN/theme"
  # The Home key helper is always on: the power button (Turn off / Restart) works through it. Without the
  # Settings button it runs with key_filter false, so it filters no keys and volume hold-to-ramp stays.
  if [ "${SETTINGS_KEY:-0}" = 1 ]; then
    "$PY" -I -c 'import json,sys; p=sys.argv[1]; c=json.load(open(p)); c["settings_key_keycodes"]=[83]; c["key_filter"]=True; json.dump(c,open(p,"w"),indent=2)' "$RUN/theme/config.json"
  else
    "$PY" -I -c 'import json,sys; p=sys.argv[1]; c=json.load(open(p)); c["key_filter"]=False; json.dump(c,open(p,"w"),indent=2)' "$RUN/theme/config.json"
  fi
  HOME_KEY_SERVICE=1 RESTORE_KEY_SERVICES=1 launcher/build-and-install.sh || die "the launcher install failed (the stock Home was left in place)"
  T 'settings put secure screensaver_components com.gathin.tvhome/.ClockDream' >/dev/null
  ok "clock screensaver set"
  say "Pushing the theme (dock, wallpaper, layout)"
  tools/theme.sh "$RUN/theme" 2>&1 | tail -n 1 | sed 's/^/     /'
  make_list "$RUN/07-dreamx.txt" "$CFG/batches/07-dreamx.txt"; run_batch "$RUN/07-dreamx.txt" 07-dreamx
  T 'input keyevent HOME' >/dev/null; perl -e 'select(undef,undef,undef,2)'
  case "$(focused)" in *com.gathin.tvhome*) ;; *) die "Home is not showing the new launcher: $(focused)" ;; esac
  ok "Home shows the new launcher"; shot launcher
}

# ---------------------------------------------------------------- verify
expected_off() { { cat "$RUN"/0[1-7]-*.txt 2>/dev/null | grep -v '^#'; echo com.google.android.apps.tv.launcherx; } | grep -xF -f "$RUN/installed.txt" | sort -u; }
check_disabled() {
  local now; now="$(Tq 'pm list packages -d' | sed 's/^package://')"
  local back; back="$(comm -23 <(expected_off) <(printf '%s\n' "$now" | sort -u))"
  if [ -n "$back" ]; then warn "enabled again: $(echo $back)"; return 1; fi
  ok "$(expected_off | grep -c .) packages disabled as planned"
}
step_verify() {
  say "Verifying"
  check_disabled
  echo "     waiting 15 s so Android writes the package state to disk..."
  perl -e 'select(undef,undef,undef,15)'; T sync >/dev/null
  if ask_yn "Reboot the TV now to check that everything survives a restart? (Wireless debugging switches off on reboot; you will turn it on again)" Y; then
    T --reboot >/dev/null 2>&1
    echo "     rebooting... when the TV is back: Settings > System > Developer options > Wireless debugging ON"
    perl -e 'select(undef,undef,undef,40)'
    unset TV_HOST; step_connect
    check_disabled || warn "the firmware re-enabled the packages above at boot; ./setup.sh --from debloat disables them again"
    if Tq 'logcat -b events -d' | grep wm_set_resumed_activity | head -n 3 | grep -q com.gathin.tvhome; then ok "the TV powers on into the new launcher"
    else warn "the first screen after boot was: $(Tq 'logcat -b events -d' | grep -m3 wm_set_resumed_activity | tail -n 1)"; fi
    [ "$(Tq 'logcat -d' | grep -c RecoveryActivity)" = 0 ] || warn "setupwraith's RecoveryActivity showed up in the log"
    case "$(focused)" in *com.gathin.tvhome*) ok "Home: com.gathin.tvhome" ;; *) warn "focused: $(focused)" ;; esac
  fi
}

# ---------------------------------------------------------------- close
step_close() {
  say "Closing debugging on the TV"
  local ip="${TV_HOST%:*}" port="${TV_HOST##*:}"
  [ -n "$ip" ] || ip="${TV_IP:-}"
  cat <<EOF

  On the TV: Settings > System > Developer options
   1. "Revoke USB debugging authorisations" -> OK
   2. Wireless debugging -> OFF
   3. USB debugging -> OFF

EOF
  pause "Done?"
  adb disconnect "$TV_HOST" >/dev/null 2>&1
  local rc=1
  while :; do
    "$PY" -I tools/adb-closed.py "$ip" "$port"; rc=$?
    [ "$rc" = 0 ] && break
    ask_yn "Port $port does not report closed yet. Check again?" Y || break
  done
  echo
  pause "Now restart the TV (hold Power > Restart), wait until it has booted"
  while :; do
    "$PY" -I tools/adb-closed.py "$ip"; rc=$?
    [ "$rc" = 0 ] && break
    ask_yn "5555 did not report closed (the TV may still be booting). Check again?" Y || break
  done
  if [ -n "$(mdns_lines _adb-tls-connect | grep "^$ip:" || true)" ]; then warn "Wireless debugging is advertised again - switch it off"; else ok "Wireless debugging stays off"; fi
  cat <<EOF

  Done. Plug the Ethernet cable back in and check Settings > Network & Internet shows Ethernet.
  Screenshots: $SHOTS    Backup: backup/$STAMP    Notes: $CFG/README.md
  Undo everything later: TV_HOST=<ip>:<port> $CFG/restore.sh
EOF
}

# ---------------------------------------------------------------- main
FROM=deps; TO=close
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --from|--to)
      case " $STEPS " in *" ${2:-} "*) ;; *) echo "steps: $STEPS" >&2; exit 2 ;; esac
      if [ "$1" = --from ]; then FROM="$2"; else TO="$2"; fi; shift 2 ;;
    *) echo "usage: ./setup.sh [--from STEP] [--to STEP]   (steps: $STEPS)" >&2; exit 2 ;;
  esac
done
mkdir -p "$RUN"
[ -f "$RUN/answers.env" ] && [ "$FROM" != deps ] && . "$RUN/answers.env"
started=0
for s in $STEPS; do
  [ "$s" = "$FROM" ] && started=1
  if [ "$started" = 1 ] || [ "$s" = deps ] || [ "$s" = connect ]; then
    CUR_STEP="$s"; "step_$s"
  fi
  [ "$s" = "$TO" ] && break
done
[ "$TO" = close ] || say "Stopped after step '$TO' (--to). Continue with: ./setup.sh --from <next step>"
