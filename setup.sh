#!/usr/bin/env bash
# setup.sh - put my panel (the clean launcher, my theme, the clock screensaver) on an Android TV from this Mac,
# explaining every manual step on the way, then close ADB again.
#
#   ./setup.sh                 the whole thing, asking a few questions on the way
#   ./setup.sh --from STEP     resume at a step (answers from the last run on that TV are reused)
#   ./setup.sh --to STEP       stop after a step
#   ./setup.sh --undo          put a TV back the way it was before setup.sh (stock Home, apps enabled)
#   ./setup.sh --help
#
# Steps: deps connect checks backup questions wifi debloat launcher verify close
#
# Two profiles, picked by the TV itself:
#   tcl     - my TCL C8L (device G17): the full debloat in work/tcl-c8l/ plus the launcher, exactly like home.
#   generic - any other Android TV / Google TV (a friend's): the launcher and theme, Google's ad and
#             auto-install packages (asked), nothing of the TV maker's own apps. Config in work/generic/.
# Each TV gets its own run/<device>/ folder (answers, what was disabled, what to undo) and backup/<device>-*.
# Undo later with: ./setup.sh --undo   (my TCL also has work/tcl-c8l/restore.sh)
# No pipefail: several checks are `... | grep -q`, and grep -q closing the pipe early would read as failure.
set -u

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
STEPS="deps connect checks backup questions wifi debloat launcher verify close"
STAMP="$(date +%Y%m%d-%H%M%S)"
PY=tools/venv/bin/python
export TV_ADB_BINARY="${TV_ADB_BINARY:-adb}"
PROFILE=""; CFG=""; RUN=""; DEV=""; SHOTS=""
SETUP_PKG=com.google.android.tungsten.setupwraith
KNOWN_STOCK="com.google.android.tvlauncher com.google.android.apps.tv.launcherx com.google.android.leanbacklauncher com.mitv.tvhome"

# ---------------------------------------------------------------- helpers
if [ -t 1 ]; then B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'; else B=; G=; Y=; R=; N=; fi
say()  { printf '%s\n' "${B}==>${N} $*"; }
ok()   { printf '%s\n' "${G}  ok${N} $*"; }
warn() { printf '%s\n' "${Y}  !!${N} $*" >&2; }
die()  {
  printf '%s\n' "${R}ERROR:${N} $*" >&2
  if [ "${MODE:-setup}" = undo ]; then echo "Run ./setup.sh --undo again when it is fixed." >&2
  else echo "Resume later with: ./setup.sh --from ${CUR_STEP:-deps}" >&2; fi
  exit 1
}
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
sleep_s() { perl -e 'select(undef,undef,undef,$ARGV[0])' "$1"; }
T() { "$PY" -I tools/tv.py "$@" </dev/null; }   # never let tv.py eat a loop's stdin
Tq() { T "$@" 2>/dev/null | tr -d '\r'; }
shot() { mkdir -p "$SHOTS"; T --screenshot "$SHOTS/$1.png" HOME --wait 3 >/dev/null 2>&1 && echo "  screenshot $SHOTS/$1.png"; }
save_answer() { mkdir -p "$RUN"; grep -v "^$1=" "$RUN/answers.env" 2>/dev/null > "$RUN/answers.tmp" || true; echo "$1=$2" >> "$RUN/answers.tmp"; mv "$RUN/answers.tmp" "$RUN/answers.env"; }
home_now() { Tq 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' | tail -n 1; }
focused() { Tq 'dumpsys activity activities' | grep -m1 mFocusedApp; }
installed() { Tq 'pm list packages' | sed 's/^package://' | sort -u; }
has_pkg() { Tq "pm list packages $1" | grep -qx "package:$1"; }
pkgs_of() { grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'; }

# ---------------------------------------------------------------- intro
intro() {
  cat <<EOF

${B}Android TV panel setup${N}
  This puts the panel (home screen, dock, wallpaper, clock screensaver, power menu) on an Android TV.
  Nothing is uninstalled: apps are only switched off, and ./setup.sh --undo puts the TV back.

  You need:
   - this Mac and the TV on the ${B}same network${N} (at a friend's: join their Wi-Fi on the Mac first);
   - the TV's remote, and about 20-30 minutes (the first run on this Mac also downloads ~1-2 GB of
     Android build tools);
   - for apps from the Play Store: a Google account signed in on the TV.
  The script tells you every time it needs you to do something on the TV.

EOF
  pause "Ready?"
}

# ---------------------------------------------------------------- deps
step_deps() {
  say "Checking the tools on this Mac"
  [ "$(uname)" = Darwin ] || warn "written for macOS; on Linux install JDK 17, adb and the Android SDK yourself"
  for f in work/tcl-c8l/debloat.txt work/tcl-c8l/theme/config.json work/generic/batches tools/tv.py tools/disable.sh launcher/build-and-install.sh; do
    [ -e "$f" ] || die "$f is missing - this script has to stay in the folder with tools/, launcher/ and work/"
  done
  BREW="$(command -v brew || true)"
  need_brew() { [ -n "$BREW" ] || die "Homebrew is needed for $1: install it from https://brew.sh (one line in Terminal) and run again"; }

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
    command -v python3 >/dev/null || die "python3 is missing (install the Xcode command line tools: xcode-select --install)"
    python3 -m venv tools/venv || die "could not create tools/venv"
  fi
  if ! "$PY" -I -c 'import adb_shell, PIL, numpy' 2>/dev/null; then
    say "Installing the Python packages into tools/venv"
    "$PY" -m pip install -q -r tools/requirements.txt pillow numpy || die "pip install failed"
  fi
  ok "Python venv: tools/venv"
  if [ ! -f work/tcl-c8l/theme/wallpaper.jpg ]; then
    "$PY" -I work/tcl-c8l/make_wallpaper.py || die "could not draw the wallpaper"
  fi
  ok "theme: work/tcl-c8l/theme (wallpaper.jpg, config.json)"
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
connected() { export TV_HOST="$1"; TV_IP="${1%:*}"; ok "connected: $TV_HOST"; }
connect_help() {
  cat <<EOF

  ${B}On the TV${N} (once per TV; skip what is already done):
   1. Developer options - click the build number 7 times until it says "You are now a developer":
        Google TV (newer):   Settings > System > About > "Android TV OS build"
        Android TV (older):  Settings > Device Preferences > About > "Build"
   2. Settings > System (or Device Preferences) > Developer options:
        - USB debugging: ON (on older TVs this alone often allows the network connection too)
        - If there is ${B}Wireless debugging${N} (Android 11 and newer): turn it ON, then open
          "Pair device with pairing code" and leave that screen open. It only works over Wi-Fi:
          if the TV is on a cable, unplug it and join Wi-Fi in Settings > Network & Internet.
        - If there is "Network debugging" / "ADB over network" instead: turn it ON.
   3. If the TV shows "Allow USB debugging?" / "Allow debugging?": tick "Always allow from this
      computer" and press OK.
  This Mac looks for the TV by itself (Wireless debugging). If it does not find it, type the TV's IP
  address here - it is in Settings > Network & Internet > (your network), or About > Status.

EOF
}
step_connect() {
  say "Connecting to the TV"
  adb start-server >/dev/null 2>&1
  if [ -n "${TV_HOST:-}" ] && works "$TV_HOST"; then connected "$TV_HOST"; return; fi
  local shown=0 cp pp code manual h
  while :; do
    cp="$(pick_one "$(mdns_lines _adb-tls-connect)")"
    if [ -n "$cp" ]; then
      tmo 15 adb connect "$cp" >/dev/null 2>&1
      if works "$cp"; then connected "$cp"; return; fi
    fi
    pp="$(pick_one "$(mdns_lines _adb-tls-pairing)")"
    if [ -n "$pp" ]; then
      code="$(ask_str "Pairing code shown on the TV (6 digits):")"
      if tmo 40 adb pair "$pp" "$code" 2>&1 | grep -q Successfully; then ok "paired with $pp"; else warn "pairing failed - open the code screen again"; fi
      for _ in 1 2 3 4 5 6; do sleep_s 2; [ -n "$(mdns_lines _adb-tls-connect)" ] && break; done
      continue
    fi
    if [ "$shown" = 0 ]; then connect_help; shown=1; fi
    printf '%s' "  ... looking for the TV (Enter = search again, or type the TV's IP, or IP:PORT from the Wireless debugging screen) "
    tty_read manual -t 10 || manual=""
    [ "${ASSUME_DEFAULTS:-0}" = 1 ] && sleep_s 5
    [ -n "$manual" ] || continue
    case "$manual" in *:*) h="$manual" ;; *) h="$manual:5555" ;; esac
    tmo 15 adb connect "$h" 2>&1 | sed 's/^/     /'
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      if works "$h"; then connected "$h"; return; fi
      case "$(adb devices 2>/dev/null | grep -F "$h")" in
        *unauthorized*) [ "$_" = 1 ] && echo "     The TV asks \"Allow debugging?\" - tick \"Always allow\" and press OK (waiting...)"; sleep_s 3 ;;
        *) break ;;
      esac
    done
    case "$h" in
      *:5555) warn "nothing answered on $h. On Android 11+ use Wireless debugging (its screen shows IP:PORT);"
              warn "on older TVs check that USB debugging / Network debugging is ON and the IP is right." ;;
      *) warn "that did not work; if it says 'failed to authenticate', open the pairing screen on the TV" ;;
    esac
  done
}

# ---------------------------------------------------------------- checks (also picks the profile and run/ folder)
step_checks() {
  say "Checking the TV"
  local model sdk build lb
  DEV="$(Tq 'getprop ro.product.device' | tr -c 'A-Za-z0-9._\n-' '_')"; model="$(Tq 'getprop ro.product.model')"
  sdk="$(Tq 'getprop ro.build.version.sdk')"; build="$(Tq 'getprop ro.build.display.id')"
  echo "     $model ($DEV), SDK $sdk, $build"
  [ -n "$sdk" ] && [ -n "$DEV" ] || die "the TV did not answer"
  [ "$sdk" -ge 26 ] || die "this TV runs Android SDK $sdk (older than Android 8): the panel needs SDK 26 or newer, so it cannot be installed here. Nothing was changed."
  lb="$(Tq 'pm list features' | grep -c 'android.software.leanback' || true)"
  [ "$lb" -gt 0 ] || { warn "this device does not say it is a TV (no leanback feature): a phone or tablet is not what this is for."; ask_yn "Continue anyway?" N || die "stopped before changing anything"; }
  RUN="run/$DEV"; SHOTS="shots/$DEV-$STAMP"; mkdir -p "$RUN"
  if [ "$DEV" = G17 ]; then
    PROFILE=tcl; CFG=work/tcl-c8l
    ok "this is my TCL C8L: full profile (work/tcl-c8l)"
  else
    PROFILE=generic; CFG=work/generic
    echo "     Not my TCL, so the 'generic' profile: the panel with my theme as Home, the clock screensaver,"
    echo "     and (if you agree) Google's ad / auto-install packages switched off. The TV maker's own apps,"
    echo "     the TV/HDMI inputs and the streaming apps are left alone."
    if [ "${MODE:-setup}" = setup ]; then ask_yn "Continue on this TV?" Y || die "stopped before changing anything"; fi
  fi
  if [ "$FROM" != deps ] && [ "$FROM" != connect ] && [ "$FROM" != checks ] && [ -f "$RUN/answers.env" ]; then
    . "$RUN/answers.env"; ok "answers from the last run reused ($RUN/answers.env)"
  fi
  local pre; pre="$(Tq 'pm list packages -d' | grep -c package: || true)"
  [ "$pre" = 0 ] || echo "     $pre packages were already disabled before this run (left as they are; --undo does not touch them)"
  ok "TV is reachable and supported"
}

# ---------------------------------------------------------------- backup
step_backup() {
  local d="backup/$DEV-$STAMP"; mkdir -p "$d"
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
  # What --undo needs, recorded once: the state from before the first run, not after a half-done one.
  [ -f "$RUN/pre-disabled.txt" ] || sed 's/^package://' "$d/packages-disabled.txt" | tr -d '\r' | sort -u > "$RUN/pre-disabled.txt"
  [ -f "$RUN/screensaver-before.txt" ] || Tq 'settings get secure screensaver_components' > "$RUN/screensaver-before.txt"
  if [ ! -f "$RUN/stock-home.txt" ]; then
    case "$(cat "$d/home-resolved.txt")" in com.gathin.tvhome/*|android/*|"") ;; *) cp "$d/home-resolved.txt" "$RUN/stock-home.txt" ;; esac
  fi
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
  : > "$RUN/apps-off.txt"
  GOOGLE_ADS=0
  if [ "$PROFILE" = tcl ]; then
    if ask_yn "Turn off the same preloaded apps as on the living-room TV (Prime Video, Netflix, YouTube Music, Play Games, TCL USB player)?" Y; then
      printf '%s\n' "$APPS_OPTIONAL" | cut -d: -f1 > "$RUN/apps-off.txt"
    else
      printf '%s\n' "$APPS_OPTIONAL" | while IFS=: read -r p name; do
        if ask_yn "  turn off $name?" Y; then echo "$p" >> "$RUN/apps-off.txt"; fi
      done
    fi
  else
    echo "     Google's partner-app auto-installer, partner attribution and feedback uploader can be switched off"
    echo "     (nothing anyone uses; --undo turns them back on)."
    if ask_yn "Switch them off?" Y; then GOOGLE_ADS=1; fi
  fi
  save_answer GOOGLE_ADS "$GOOGLE_ADS"
  local mactz tvtz
  mactz="$(readlink /etc/localtime 2>/dev/null | sed 's#.*/zoneinfo/##')"; tvtz="$(Tq 'getprop persist.sys.timezone')"
  SET_TZ=""
  if [ -n "$mactz" ] && [ "$mactz" != "$tvtz" ]; then
    ask_yn "The TV's time zone is $tvtz, this Mac's is $mactz. Set the TV to $mactz?" "$([ "$PROFILE" = tcl ] && echo Y || echo N)" && SET_TZ="$mactz"
  fi
  save_answer SET_TZ "$SET_TZ"
  echo "     With the new Home, the remote's Settings button may stop opening Settings (the panel has its own"
  echo "     Settings tile). A key helper can bring the button back, but on some TVs (like my TCL) a HELD"
  echo "     volume button then changes one step per press instead of ramping."
  if ask_yn "Bring the Settings button back?" N; then SETTINGS_KEY=1; else SETTINGS_KEY=0; fi
  save_answer SETTINGS_KEY "$SETTINGS_KEY"
  if ask_yn "Open the Play Store on the TV for my apps (Jellyfin, VLC, Happ, File Manager+, Internet Browser, Moonfin, Wholphin), so you press Install for the ones you want?" "$([ "$PROFILE" = tcl ] && echo Y || echo N)"; then OPEN_PLAY=1; else OPEN_PLAY=0; fi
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
  if ! has_pkg "$SETUP_PKG"; then ok "no Google TV setup wizard on this TV - nothing to check for Wi-Fi"; return; fi
  say "Checking which app owns the saved Wi-Fi networks"
  local cur owned
  while :; do
    cur="$(Tq 'cmd wifi status' | sed -n 's/.*connected to \(".*"\).*/\1/p' | head -n 1)"
    owned="$(wifi_owned)"
    [ -z "$owned" ] && { ok "no network belongs to the setup wizard (setupwraith) - safe to disable it"; return; }
    if printf '%s\n' "$owned" | cut -f2 | grep -qxF "$cur"; then
      warn "the Wi-Fi the TV is on now ($cur) was saved during the TV's first setup. The panel needs that setup"
      warn "wizard switched off, and Android would then forget this network and the TV would drop off Wi-Fi."
      cat <<EOF
     Fix it on the TV (needs the Wi-Fi password):
      1. Settings > Network & Internet > $cur > Forget network
      2. In the same list pick $cur again and type the password.
      3. Developer options > Wireless debugging: turn it ON again (it switches off when Wi-Fi drops).
EOF
      pause "Done that?"
      unset TV_HOST; step_connect
      continue
    fi
    printf '%s\n' "$owned" | while IFS="$(printf '\t')" read -r id ssid; do echo "     saved by the setup wizard: $ssid (id $id)"; done
    if ask_yn "These old networks (not the current one) would be forgotten when the setup wizard is switched off. Forget them now?" Y; then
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
  [ -n "$h" ] || die "the TV stopped answering or Home resolves to nothing - check the screen; undo with ./setup.sh --undo"
  case "$h" in *RecoveryActivity*) die "the setup wizard's recovery screen took Home - re-enable the stock launcher (./setup.sh --undo), do not reboot" ;; esac
}
run_batch() {  # run_batch <list> <name>
  local list="$1" name="$2"
  if [ "$(grep -vc '^#' "$list")" = 0 ]; then echo "     $name: nothing installed from this batch"; return; fi
  say "Disabling: $name ($(grep -vc '^#' "$list") packages)"
  tools/disable.sh "$list" 2>&1 | grep -E 'new state|rror|efus|kip' | sed 's/^/     /'
  health; shot "$name"
  [ "${PAUSE:-0}" = 1 ] && pause "Look at the TV: does Home work? (Ctrl-C to stop; undo with ./setup.sh --undo)"
  return 0
}
step_debloat() {
  installed > "$RUN/installed.txt"
  [ -s "$RUN/installed.txt" ] || die "could not read the package list"
  local b
  if [ "$PROFILE" = tcl ]; then
    local missing; missing="$(pkgs_of "$CFG/debloat.txt" | grep -vxF -f "$RUN/installed.txt" || true)"
    [ -n "$missing" ] && echo "     not on this TV (skipped): $(echo $missing)"
    for b in 01-telemetry 02-content 03-demo 04-helpers; do
      make_list "$RUN/$b.txt" "$CFG/batches/$b.txt"; run_batch "$RUN/$b.txt" "$b"
    done
    make_list "$RUN/05-apps.txt" "$RUN/apps-off.txt"; run_batch "$RUN/05-apps.txt" 05-apps
  elif [ "${GOOGLE_ADS:-0}" = 1 ]; then
    make_list "$RUN/01-google-ads.txt" "$CFG/batches/01-google-ads.txt"; run_batch "$RUN/01-google-ads.txt" 01-google-ads
  fi
  [ -n "$(wifi_owned)" ] && die "a Wi-Fi network still belongs to setupwraith - run ./setup.sh --from wifi"
  make_list "$RUN/06-setupwraith.txt" "$CFG/batches/06-setupwraith.txt"; run_batch "$RUN/06-setupwraith.txt" 06-setupwraith
  if [ -n "${SET_TZ:-}" ]; then
    T 'settings put global auto_time_zone 0' >/dev/null; T "cmd alarm set-timezone $SET_TZ" >/dev/null
    ok "time zone: $(Tq 'getprop persist.sys.timezone')"
  fi
}

# ---------------------------------------------------------------- launcher
generic_theme() {  # my theme, minus the TCL-only bits, with a dock of the apps this TV has
  installed > "$RUN/installed.txt"
  "$PY" -I - work/tcl-c8l/theme/config.json "$RUN/theme/config.json" "$RUN/installed.txt" <<'PYEOF'
import json, sys
src, dst, inst_path = sys.argv[1:4]
c = json.load(open(src))
inst = set(open(inst_path).read().split())
c.pop("live_tv_package", None)
dock = c.get("dock_apps", []) + ["com.netflix.ninja", "com.amazon.amazonvideo.livingroom", "com.disney.disneyplus",
                                 "com.google.android.youtube.tvmusic", "com.android.vending"]
seen = []
for p in dock:
    if p in inst and p not in seen:
        seen.append(p)
c["dock_apps"] = seen[:6]
c["hidden_apps"] = [p for p in c.get("hidden_apps", []) if p in inst]
json.dump(c, open(dst, "w"), indent=2)
print("     dock: " + ", ".join(c["dock_apps"]))
PYEOF
}
step_launcher() {
  if [ "${OPEN_PLAY:-0}" = 1 ]; then
    say "Apps from the Play Store"
    printf '%s\n' "$MY_APPS" | while IFS=: read -r p name; do
      if has_pkg "$p"; then ok "$name already installed"; continue; fi
      if [ "$PROFILE" = generic ] && ! ask_yn "  open $name in the Play Store?" Y; then continue; fi
      T "am start -a android.intent.action.VIEW -d market://details?id=$p" >/dev/null </dev/null
      echo "     The Play Store shows $name on the TV: press Install. Waiting for it (Enter to skip)..."
      while ! has_pkg "$p"; do
        if [ "${ASSUME_DEFAULTS:-0}" = 1 ]; then break; fi
        if tty_read _ -t 5; then break; fi
      done
      has_pkg "$p" && ok "$name installed"
    done
  fi

  say "Building the panel and making it Home (a few minutes the first time)"
  rm -rf "$RUN/theme"; cp -R work/tcl-c8l/theme "$RUN/theme"
  [ "$PROFILE" = generic ] && generic_theme
  # The Home key helper is always on: the power button (Turn off / Restart) works through it. Without the
  # Settings button it runs with key_filter false, so it filters no keys and volume hold-to-ramp stays.
  if [ "${SETTINGS_KEY:-0}" = 1 ]; then
    "$PY" -I -c 'import json,sys; p=sys.argv[1]; c=json.load(open(p)); c["settings_key_keycodes"]=[83]; c["key_filter"]=True; json.dump(c,open(p,"w"),indent=2)' "$RUN/theme/config.json"
  else
    "$PY" -I -c 'import json,sys; p=sys.argv[1]; c=json.load(open(p)); c["key_filter"]=False; json.dump(c,open(p,"w"),indent=2)' "$RUN/theme/config.json"
  fi

  # Which launcher owns Home now: a known stock one is disabled once the panel is Home; another one
  # (a TV maker's own home screen) can only be left enabled next to the panel.
  local hp stock_env=""; hp="$(home_now | cut -d/ -f1)"
  case " $KNOWN_STOCK com.gathin.tvhome android " in
    *" $hp "*) ;;
    *)
      [ "$hp" = "$SETUP_PKG" ] && die "the Google TV setup wizard owns Home - finish the TV's first setup on screen, then --from debloat"
      warn "Home belongs to '$hp', a home screen this script does not know (a TV maker's own one)."
      echo "     The panel can be installed next to it and set as the default Home, but '$hp' stays enabled:"
      echo "     on some TVs the Home button then still opens the old one, and the panel opens from the apps list."
      ask_yn "Install the panel next to it?" Y || die "stopped; Home was left as it is"
      stock_env=none ;;
  esac
  env ${stock_env:+STOCK_LAUNCHER=$stock_env} HOME_KEY_SERVICE=1 RESTORE_KEY_SERVICES=1 launcher/build-and-install.sh \
    || die "the panel install failed (the old Home was left in place)"
  local sp; sp="$(stock_pkg || true)"
  if [ -n "$sp" ] && Tq 'pm list packages -d' | grep -qx "package:$sp"; then STOCK_OFF=1; else STOCK_OFF=0; fi
  save_answer STOCK_OFF "$STOCK_OFF"
  T 'settings put secure screensaver_components com.gathin.tvhome/.ClockDream' >/dev/null
  ok "clock screensaver set"
  say "Pushing the theme (dock, wallpaper, layout)"
  tools/theme.sh "$RUN/theme" 2>&1 | tail -n 1 | sed 's/^/     /'
  make_list "$RUN/07-dreamx.txt" "$CFG/batches/07-dreamx.txt"; run_batch "$RUN/07-dreamx.txt" 07-dreamx
  T 'input keyevent HOME' >/dev/null; sleep_s 2
  case "$(focused)" in
    *com.gathin.tvhome*) ok "Home shows the panel"; shot launcher ;;
    *) if [ -n "$stock_env" ]; then warn "the Home button still opens $hp on this TV; the panel is in the apps list and opens on boot"
       else die "Home is not showing the panel: $(focused)"; fi ;;
  esac
}

# ---------------------------------------------------------------- verify
stock_pkg() { [ -f "$RUN/stock-home.txt" ] && cut -d/ -f1 "$RUN/stock-home.txt" | tr -d '\r\n'; }
pre_list() { if [ -f "$RUN/pre-disabled.txt" ]; then echo "$RUN/pre-disabled.txt"; else echo /dev/null; fi; }
expected_off() {  # what setup.sh disabled on this TV: the lists, plus the stock launcher if it was disabled
  { cat "$RUN"/0[1-7]-*.txt 2>/dev/null | grep -vE '^\s*(#|$)'; [ "${STOCK_OFF:-0}" = 1 ] && stock_pkg && echo; } \
    | grep -v '^$' | grep -xF -f "$RUN/installed.txt" | grep -vxF -f "$(pre_list)" | sort -u
}
check_disabled() {
  local now back n
  now="$(Tq 'pm list packages -d' | sed 's/^package://' | sort -u)"
  back="$(comm -23 <(expected_off) <(printf '%s\n' "$now"))"
  if [ -n "$back" ]; then warn "enabled again: $(echo $back)"; return 1; fi
  n="$(expected_off | grep -c . || true)"
  ok "$n packages disabled as planned"
}
step_verify() {
  say "Verifying"
  check_disabled
  echo "     waiting 15 s so Android writes the package state to disk..."
  sleep_s 15; T sync >/dev/null
  if ask_yn "Reboot the TV now to check that everything survives a restart? (Wireless debugging switches off on reboot; you will turn it on again)" Y; then
    T --reboot >/dev/null 2>&1
    echo "     rebooting... when the TV is back: Settings > System > Developer options > Wireless debugging ON"
    echo "     (older TVs with USB / Network debugging need nothing)"
    sleep_s 40
    unset TV_HOST; step_connect
    check_disabled || warn "the firmware re-enabled the packages above at boot; ./setup.sh --from debloat disables them again"
    if Tq 'logcat -b events -d' | grep wm_set_resumed_activity | head -n 3 | grep -q com.gathin.tvhome; then ok "the TV powers on into the panel"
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

  On the TV: Settings > System (or Device Preferences) > Developer options
   1. "Revoke USB debugging authorisations" -> OK
   2. Wireless debugging -> OFF   (or Network debugging / ADB over network -> OFF)
   3. USB debugging -> OFF

EOF
  pause "Done?"
  adb disconnect "$TV_HOST" >/dev/null 2>&1
  local rc=1
  if [ "$port" != 5555 ]; then
    while :; do
      "$PY" -I tools/adb-closed.py "$ip" "$port"; rc=$?
      [ "$rc" = 0 ] && break
      ask_yn "Port $port does not report closed yet. Check again?" Y || break
    done
  fi
  echo
  pause "Now restart the TV (hold Power > Restart), wait until it has booted"
  while :; do
    "$PY" -I tools/adb-closed.py "$ip"; rc=$?
    [ "$rc" = 0 ] && break
    ask_yn "5555 did not report closed (the TV may still be booting). Check again?" Y || break
  done
  if [ -n "$(mdns_lines _adb-tls-connect | grep "^$ip:" || true)" ]; then warn "Wireless debugging is advertised again - switch it off"; else ok "Wireless debugging stays off"; fi
  cat <<EOF

  Done. If you unplugged the TV's network cable, plug it back in.
  Screenshots: $SHOTS    Backup: backup/$DEV-*    This TV's run: $RUN
  Undo everything later (from this Mac, this folder): ./setup.sh --undo
EOF
}

# ---------------------------------------------------------------- undo
step_undo() {
  say "Putting the TV back the way it was before setup.sh"
  if [ ! -f "$RUN/pre-disabled.txt" ]; then
    [ "$PROFILE" = tcl ] && die "no $RUN from a setup.sh run on this Mac; for my TCL use work/tcl-c8l/restore.sh"
    die "this Mac has no record of a setup.sh run on this TV ($RUN is missing) - nothing to undo from here"
  fi
  [ -f "$RUN/installed.txt" ] || installed > "$RUN/installed.txt"
  local stock pkgs p ss
  stock="$(tr -d '\r\n' < "$RUN/stock-home.txt" 2>/dev/null || true)"
  # 1. The old Home first, so Home always has an owner.
  if [ -n "$stock" ]; then
    T "pm enable --user 0 ${stock%%/*}" >/dev/null
    T "cmd package set-home-activity --user 0 $stock" >/dev/null
    ok "Home handed back to ${stock%%/*}"
  else
    warn "no record of the old Home; Android will offer a choice when the Home button is pressed"
  fi
  # 2. Every package setup.sh disabled, one pm call each; ones that were off before stay off.
  pkgs="$(cat "$RUN"/0[1-7]-*.txt 2>/dev/null | grep -vE '^\s*(#|$)' | grep -vxF -f "$(pre_list)" | sort -u)"
  for p in $pkgs; do T "pm enable --user 0 $p" >/dev/null && echo "     enabled $p"; done
  # 3. The screensaver as it was.
  ss="$(tr -d '\r\n' < "$RUN/screensaver-before.txt" 2>/dev/null || true)"
  case "$ss" in ""|null) T 'settings delete secure screensaver_components' >/dev/null ;;
    *) T "settings put secure screensaver_components $ss" >/dev/null ;; esac
  ok "screensaver restored"
  # 4. The panel itself.
  if ask_yn "Remove the panel app (com.gathin.tvhome) from the TV too?" Y; then
    T 'pm uninstall com.gathin.tvhome' | sed 's/^/     /'
  fi
  [ -n "${SET_TZ:-}" ] && T 'settings put global auto_time_zone 1' >/dev/null && ok "time zone back on automatic"
  T 'input keyevent HOME' >/dev/null; sleep_s 2
  echo "     Home resolves to: $(home_now)"
  echo "     still disabled: $(Tq 'pm list packages -d' | sed 's/^package://' | tr '\n' ' ')"
  mv "$RUN" "$RUN-undone-$STAMP" && ok "done; the record was kept as $RUN-undone-$STAMP"
  RUN="$RUN-undone-$STAMP"
}

# ---------------------------------------------------------------- main
FROM=deps; TO=close; MODE=setup
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --undo) MODE=undo; shift ;;
    --from|--to)
      case " $STEPS " in *" ${2:-} "*) ;; *) echo "steps: $STEPS" >&2; exit 2 ;; esac
      if [ "$1" = --from ]; then FROM="$2"; else TO="$2"; fi; shift 2 ;;
    *) echo "usage: ./setup.sh [--from STEP] [--to STEP] | --undo   (steps: $STEPS)" >&2; exit 2 ;;
  esac
done
if [ "$MODE" = undo ]; then
  for s in deps connect checks; do CUR_STEP="$s"; "step_$s"; done
  [ -f "$RUN/answers.env" ] && . "$RUN/answers.env"
  step_undo
  ask_yn "Close debugging on the TV now?" Y && step_close
  exit 0
fi
[ "$FROM" = deps ] && intro
started=0
for s in $STEPS; do
  [ "$s" = "$FROM" ] && started=1
  # deps, connect and checks always run: they set up the tools, the connection and this TV's run/ folder.
  if [ "$started" = 1 ] || [ "$s" = deps ] || [ "$s" = connect ] || [ "$s" = checks ]; then
    CUR_STEP="$s"; "step_$s"
  fi
  [ "$s" = "$TO" ] && break
done
[ "$TO" = close ] || say "Stopped after step '$TO' (--to). Continue with: ./setup.sh --from <next step>"
