#!/usr/bin/env bash
# setup.sh - put my panel (launcher, theme, clock screensaver, power menu) on an Android TV from this Mac.
# English; setup-ru.sh is the same script in Russian.
#
#   ./setup.sh                 the whole thing (finds the TV on the network, or asks its IP:port)
#   ./setup.sh --from STEP     resume at a step;  --to STEP  stop after one
#   ./setup.sh --undo          put the TV back the way it was
#
# Steps: deps connect checks backup questions wifi debloat launcher verify close
# Profiles: my TCL C8L (device G17) -> work/tcl-c8l (full debloat); any other TV -> work/generic
# (panel + theme, Google's ad packages if agreed). Per-TV state: run/<device>/, backups: backup/<device>-*.
# No pipefail: several checks are `... | grep -q`, and grep -q closing the pipe early would read as failure.
set -u

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
SELF="${SETUP_SELF:-$0}"   # what to tell the user to run again (setup-ru.sh passes its own name)
STEPS="deps connect checks backup questions wifi debloat launcher verify close"
STAMP="$(date +%Y%m%d-%H%M%S)"
PY=tools/venv/bin/python
export TV_ADB_BINARY="${TV_ADB_BINARY:-adb}"
PROFILE=""; CFG=""; RUN=""; DEV=""; SHOTS=""; HOST_IN=""
SETUP_PKG=com.google.android.tungsten.setupwraith
KNOWN_STOCK="com.google.android.tvlauncher com.google.android.apps.tv.launcherx com.google.android.leanbacklauncher com.mitv.tvhome"
RU=0; [ "${SETUP_LANG:-en}" = ru ] && RU=1
L() { if [ "$RU" = 1 ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }   # L "english" "русский"

# ---------------------------------------------------------------- helpers
if [ -t 1 ]; then B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'; else B=; G=; Y=; R=; N=; fi
say()  { printf '%s\n' "${B}==>${N} $*"; }
ok()   { printf '%s\n' "${G}  ok${N} $*"; }
info() { printf '%s\n' "     $*"; }
warn() { printf '%s\n' "${Y}  !!${N} $*" >&2; }
die()  {
  printf '%s\n' "${R}$(L ERROR ОШИБКА):${N} $*" >&2
  if [ "${MODE:-setup}" = undo ]; then L "Run --undo again when it is fixed." "Исправь и запусти --undo ещё раз." >&2
  else L "Resume with: $SELF --from ${CUR_STEP:-deps}" "Продолжить: $SELF --from ${CUR_STEP:-deps}" >&2; fi
  echo >&2; exit 1
}
# ASSUME_DEFAULTS=1 answers every question with its default (for unattended runs and testing).
tty_read() {  # tty_read VAR [read options]: read from the terminal, fail loudly without one
  local __v="$1"; shift
  if [ "${ASSUME_DEFAULTS:-0}" = 1 ]; then eval "$__v=''"; echo; return 0; fi
  read -r "$@" "$__v" </dev/tty 2>/dev/null && return 0
  local rc=$?; [ "$rc" -gt 128 ] && return "$rc"   # a read -t timeout
  die "$(L "no terminal: run it in Terminal (or ASSUME_DEFAULTS=1)" "нет терминала: запусти в Терминале (или ASSUME_DEFAULTS=1)")"
}
pause(){ printf '%s' "${B}  -> ${N}$* [Enter] "; tty_read _; }
ask_yn() {  # ask_yn "question" Y|N  -> returns 0 for yes
  local def="$2" a hint
  if [ "$def" = Y ]; then hint="$(L Y/n Д/н)"; else hint="$(L y/N д/Н)"; fi
  while :; do
    printf '%s' "${B}  ?${N} $1 [$hint] "
    tty_read a; [ -n "$a" ] || a="$def"
    case "$a" in Y*|y*|Д*|д*) return 0 ;; N*|n*|Н*|н*) return 1 ;; esac
  done
}
ask_str() { local a; printf '%s' "${B}  ?${N} $1 " >&2; tty_read a >&2; printf '%s' "$a"; }
tmo() { local s="$1"; shift; perl -e 'alarm shift @ARGV; exec @ARGV or exit 127' "$s" "$@"; }   # timeout
sleep_s() { perl -e 'select(undef,undef,undef,$ARGV[0])' "$1"; }
T() { "$PY" -I tools/tv.py "$@" </dev/null; }   # never let tv.py eat a loop's stdin
Tq() { T "$@" 2>/dev/null | tr -d '\r'; }
shot() { mkdir -p "$SHOTS"; T --screenshot "$SHOTS/$1.png" HOME --wait 3 >/dev/null 2>&1 && info "screenshot $SHOTS/$1.png"; }
save_answer() { mkdir -p "$RUN"; grep -v "^$1=" "$RUN/answers.env" 2>/dev/null > "$RUN/answers.tmp" || true; echo "$1=$2" >> "$RUN/answers.tmp"; mv "$RUN/answers.tmp" "$RUN/answers.env"; }
home_now() { Tq 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' | tail -n 1; }
focused() { Tq 'dumpsys activity activities' | grep -m1 mFocusedApp; }
installed() { Tq 'pm list packages' | sed 's/^package://' | sort -u; }
has_pkg() { Tq "pm list packages $1" | grep -qx "package:$1"; }
pkgs_of() { grep -vE '^\s*(#|$)' "$1" | awk '{print $1}'; }

# ---------------------------------------------------------------- the TV's address, asked first
tv_help() {
  if [ "$RU" = 1 ]; then cat <<EOF

  ${B}На телевизоре${N} (один раз):
   1. Настройки > Система > Об устройстве > «Сборка ОС Android TV» — нажать 7 раз
      (старые ТВ: Настройки > Настройки устройства > Об устройстве > «Сборка»).
   2. Настройки > Система > Для разработчиков: «Отладка по USB» — вкл.
      Android 11+: «Отладка по Wi-Fi» — вкл., там же видны IP:порт (только по Wi-Fi, не по кабелю).
   3. Если ТВ спросит «Разрешить отладку?» — «Всегда разрешать» и OK.
  Старые ТВ без «Отладки по Wi-Fi»: введи только IP (Настройки > Сеть).

EOF
  else cat <<EOF

  ${B}On the TV${N} (once):
   1. Settings > System > About > "Android TV OS build" - click 7 times
      (older TVs: Settings > Device Preferences > About > "Build").
   2. Settings > System > Developer options: USB debugging ON.
      Android 11+: Wireless debugging ON - it shows IP:port (Wi-Fi only, not on a cable).
   3. If the TV asks "Allow debugging?" - "Always allow" and OK.
  Older TVs without Wireless debugging: type just the IP (Settings > Network).

EOF
  fi
}

# ---------------------------------------------------------------- deps
step_deps() {
  say "$(L "Tools on this Mac" "Инструменты на Mac")"
  [ "$(uname)" = Darwin ] || warn "$(L "written for macOS" "скрипт для macOS")"
  for f in work/tcl-c8l/debloat.txt work/tcl-c8l/theme/config.json work/generic/batches tools/tv.py tools/disable.sh launcher/build-and-install.sh; do
    [ -e "$f" ] || die "$(L "$f is missing - keep the whole folder together" "нет $f — держи папку целиком")"
  done
  BREW="$(command -v brew || true)"
  need_brew() { [ -n "$BREW" ] || die "$(L "Homebrew is needed for $1: https://brew.sh" "для $1 нужен Homebrew: https://brew.sh")"; }

  if ! command -v adb >/dev/null; then
    need_brew adb
    ask_yn "$(L "Install adb with Homebrew?" "Поставить adb через Homebrew?")" Y || die "adb"
    brew install --cask android-platform-tools || die "brew install android-platform-tools"
  fi
  ok "adb"

  JH=""
  for d in /opt/homebrew/opt/openjdk@17 /usr/local/opt/openjdk@17; do [ -x "$d/bin/java" ] && JH="$d" && break; done
  if [ -z "$JH" ]; then
    need_brew "JDK 17"
    ask_yn "$(L "Install JDK 17 with Homebrew (to build the panel)?" "Поставить JDK 17 через Homebrew (для сборки панели)?")" Y || die "JDK 17"
    brew install openjdk@17 || die "brew install openjdk@17"
    for d in /opt/homebrew/opt/openjdk@17 /usr/local/opt/openjdk@17; do [ -x "$d/bin/java" ] && JH="$d" && break; done
  fi
  export JAVA_HOME="$JH"; ok "JDK 17"

  SDK=""
  for d in "${ANDROID_HOME:-}" ~/Library/Android/sdk /opt/homebrew/share/android-commandlinetools /usr/local/share/android-commandlinetools; do
    [ -n "$d" ] && [ -d "$d" ] && SDK="$d" && break
  done
  if [ -z "$SDK" ]; then
    need_brew "Android SDK"
    ask_yn "$(L "Install the Android SDK with Homebrew (~1 GB)?" "Поставить Android SDK через Homebrew (~1 ГБ)?")" Y || die "Android SDK"
    brew install --cask android-commandlinetools || die "brew install android-commandlinetools"
    for d in /opt/homebrew/share/android-commandlinetools /usr/local/share/android-commandlinetools; do [ -d "$d" ] && SDK="$d" && break; done
  fi
  export ANDROID_HOME="$SDK"
  if [ ! -d "$SDK/platforms/android-34" ] || [ ! -d "$SDK/build-tools/34.0.0" ]; then
    SM="$(ls "$SDK"/cmdline-tools/*/bin/sdkmanager 2>/dev/null | head -n 1)"
    [ -n "$SM" ] || die "no sdkmanager under $SDK/cmdline-tools"
    say "$(L "Android platform 34 (a few minutes)" "Android platform 34 (несколько минут)")"
    yes | JAVA_HOME="$JAVA_HOME" "$SM" --sdk_root="$SDK" --licenses >/dev/null 2>&1
    JAVA_HOME="$JAVA_HOME" "$SM" --sdk_root="$SDK" "platforms;android-34" "build-tools;34.0.0" >/dev/null || die "sdkmanager"
  fi
  ok "Android SDK"
  [ -f launcher/local.properties ] || echo "sdk.dir=$SDK" > launcher/local.properties

  if [ ! -x "$PY" ]; then
    command -v python3 >/dev/null || die "python3: xcode-select --install"
    python3 -m venv tools/venv || die "python3 -m venv tools/venv"
  fi
  if ! "$PY" -I -c 'import adb_shell, PIL, numpy' 2>/dev/null; then
    "$PY" -m pip install -q -r tools/requirements.txt pillow numpy || die "pip install"
  fi
  ok "Python"
  if [ ! -f work/tcl-c8l/theme/wallpaper.jpg ]; then
    "$PY" -I work/tcl-c8l/make_wallpaper.py || die "make_wallpaper.py"
  fi
}

# ---------------------------------------------------------------- connect
mdns_lines() { tmo 10 adb mdns services 2>/dev/null | awk -F'\t' -v t="$1" '$2 ~ t {print $3}' | sort -u; }
works() { [ "$(tmo 15 adb -s "$1" shell echo ok 2>/dev/null | tr -d '\r')" = ok ]; }
connected() { export TV_HOST="$1"; TV_IP="${1%:*}"; ok "$(L connected подключено): $TV_HOST"; }
mdns_on() { mdns_lines "$1" | grep "^$2:" | head -n 1; }   # mdns_on <service> <ip> -> ip:port
wait_mdns() { local i r; for i in 1 2 3 4 5 6; do r="$(mdns_on "$1" "$2")"; [ -n "$r" ] && { echo "$r"; return; }; sleep_s 2; done; }
as_hostport() {  # as_hostport <ip> <answer> -> ip:port for "port" or "ip:port", empty for Enter, yes, да or anything else
  local a; a="$(printf '%s' "$2" | tr -d ' \t\r')"
  case "$a" in
    *[!0-9.:]*|'') ;;
    *:*) case "${a##*:}" in ''|*[!0-9]*) ;; *) printf '%s' "$a" ;; esac ;;
    *.*) ;;
    *) printf '%s:%s' "$1" "$a" ;;
  esac
}
pair_with() {  # pair_with ip:pairing-port -> asks the code, pairs, shows adb's own error on failure
  local code out
  code="$(ask_str "$(L "6-digit code from the pairing window:" "6-значный код из окна сопряжения:")")" || exit 1
  code="$(printf '%s' "$code" | tr -cd '0-9')"
  out="$(tmo 40 adb pair "$1" "$code" 2>&1)"
  case "$out" in *Successfully*) ok "$(L paired сопряжено)"; return 0 ;; esac
  warn "$(L "pairing failed" "сопряжение не удалось"): $(printf '%s' "$out" | tail -n 1)"
  return 1
}
pair_manual() {  # pair_manual <ip>: this Mac was never paired with the TV; retries, never trusts a stale port
  info "$(L "This Mac is not paired with the TV. On the TV: Wireless debugging > \"Pair device with pairing code\" (keep it open)." \
            "Mac не сопряжён с ТВ. На ТВ: Отладка по Wi-Fi > «Подключить устройство с кодом» (не закрывай окно).")"
  local try pp list typed
  for try in 1 2 3 4 5; do
    if [ -n "$typed" ]; then pp="$typed"
    else
      # adb remembers pairing windows that are already closed: with several, the TV's own window decides.
      list=""; for _ in 1 2 3 4 5 6; do list="$(mdns_lines _adb-tls-pairing | grep "^$1:")"; [ -n "$list" ] && break; sleep_s 2; done
      case "$(printf '%s\n' "$list" | grep -c .)" in
        0) pp="" ;;
        1) pp="$list" ;;
        *) pp=""; info "$(L "several pairing windows remembered (old ones too):" "запомнено несколько окон сопряжения (есть и старые):") $(printf '%s ' $list)" ;;
      esac
      if [ -n "$pp" ]; then
        typed="$(ask_str "$(L "pairing window: $pp - the same IP:port as under the code on the TV? (Enter = yes, or type the TV's)" \
                                  "окно сопряжения: $pp — такой же IP:порт, как под кодом на ТВ? (Enter = да, или введи тот, что на ТВ)")" "")" || exit 1
        typed="$(as_hostport "$1" "$typed")"   # Enter, yes, да: keep the found port
        [ -n "$typed" ] && pp="$typed"
      fi
      while [ -z "$pp" ]; do
        pp="$(ask_str "$(L "IP:port shown under the code in that window:" "IP:порт под кодом в этом окне:")")" || exit 1
        pp="$(as_hostport "$1" "$pp")"
      done
    fi
    typed=""
    pair_with "$pp" && return 0
    info "$(L "On the TV close the pairing window and open it again (new code and port)." \
              "На ТВ закрой окно сопряжения и открой снова (будут новые код и порт).")"
    typed="$(ask_str "$(L "IP:port under the new code (Enter = find it on the network):" "IP:порт под новым кодом (Enter = найти в сети):")" "")" || exit 1
    typed="$(as_hostport "$1" "$typed")"
  done
  return 1
}
try_host() {  # try_host IP[:PORT] -> 0 when connected
  local h="$1" ip i c
  case "$h" in *:*) ;; *) h="$h:5555" ;; esac
  ip="${h%:*}"
  # The pairing window's port typed instead of the main screen's: pair there, then connect to the real port.
  if [ "$h" = "$(mdns_on _adb-tls-pairing "$ip")" ]; then
    info "$(L "$h is the pairing window's port - pairing first" "$h — это порт окна сопряжения, сначала сопрягаю")"
    pair_with "$h" || pair_manual "$ip" || return 1
    c="$(wait_mdns _adb-tls-connect "$ip")"
    [ -n "$c" ] || { warn "$(L "now type IP:port from the main Wireless debugging screen" "теперь введи IP:порт с главного экрана Отладки по Wi-Fi")"; return 1; }
    h="$c"
  fi
  tmo 15 adb connect "$h" >/dev/null 2>&1
  for i in 1 2 3 4 5 6 7 8 9 10; do
    if works "$h"; then connected "$h"; return 0; fi
    case "$(adb devices 2>/dev/null | grep -F "$h")" in
      *unauthorized*) [ "$i" = 1 ] && info "$(L "On the TV: \"Allow debugging?\" -> Always allow, OK" "На ТВ: «Разрешить отладку?» -> Всегда разрешать, OK")"; sleep_s 3 ;;
      *) break ;;
    esac
  done
  case "$h" in
    *:5555) warn "$(L "no answer on $h" "нет ответа на $h")" ;;
    *) adb disconnect "$h" >/dev/null 2>&1
       if pair_manual "$ip"; then
         c="$(wait_mdns _adb-tls-connect "$ip")"; [ -n "$c" ] && h="$c"
         tmo 15 adb connect "$h" >/dev/null 2>&1; works "$h" && { connected "$h"; return 0; }
       fi
       warn "$(L "could not connect to $h" "не удалось подключиться к $h")" ;;
  esac
  return 1
}
pick_one() {  # several TVs on the network: let the user pick
  local list="$1" n i=1
  n="$(printf '%s\n' "$list" | grep -c .)"
  if [ "$n" -le 1 ]; then printf '%s' "$list"; return; fi
  printf '%s\n' "$list" | while read -r l; do echo "     $i) $l" >&2; i=$((i + 1)); done
  i="$(ask_str "$(L "Several TVs found, which one? (number)" "Найдено несколько ТВ, какой? (номер)")")" || exit 1
  printf '%s\n' "$list" | sed -n "${i}p"
}
search_tv() {  # search_tv -> 0 when connected through what the TV advertises on the network (mDNS)
  local i cp pp
  info "$(L "searching the network..." "ищу ТВ в сети...")"
  for i in 1 2 3 4 5; do
    cp="$(mdns_lines _adb-tls-connect)"; pp="$(mdns_lines _adb-tls-pairing)"
    [ -n "$cp$pp" ] && break
    sleep_s 2
  done
  if [ -n "$cp" ]; then
    cp="$(pick_one "$cp")"; info "$(L found найден): $cp"
    try_host "$cp"; return
  fi
  if [ -n "$pp" ]; then   # only the pairing window is visible: pair, then connect
    pp="$(pick_one "$pp")"; info "$(L "pairing window found" "найдено окно сопряжения"): $pp"
    try_host "$pp"; return
  fi
  return 1
}
step_connect() {  # never gives up: searches, then asks, until the TV answers (Ctrl-C to stop)
  say "$(L "Connecting to the TV" "Подключаюсь к ТВ")"
  adb start-server >/dev/null 2>&1
  if [ -n "${TV_HOST:-}" ] && works "$TV_HOST"; then connected "$TV_HOST"; return; fi
  [ -n "${TV_HOST:-}" ] && HOST_IN="$TV_HOST"
  unset TV_HOST
  while :; do
    if [ -n "$HOST_IN" ]; then try_host "$HOST_IN" && { HOST_IN=""; return; }
    else search_tv && return
      warn "$(L "not found automatically (Wireless debugging off, or the network hides devices)" "автоматически не найден (Отладка по Wi-Fi выключена или сеть скрывает устройства)")"
    fi
    HOST_IN="$(ask_str "$(L "TV IP:port (? = where to find it, Enter = search again):" "IP:порт ТВ (? — где взять, Enter — искать снова):")")" || exit 1
    [ "$HOST_IN" = "?" ] && { tv_help; HOST_IN=""; }
  done
}

# ---------------------------------------------------------------- checks (also picks the profile and run/ folder)
step_checks() {
  local model sdk lb pre
  DEV="$(Tq 'getprop ro.product.device' | tr -c 'A-Za-z0-9._\n-' '_')"; model="$(Tq 'getprop ro.product.model')"
  sdk="$(Tq 'getprop ro.build.version.sdk')"
  [ -n "$sdk" ] && [ -n "$DEV" ] || die "$(L "the TV did not answer" "ТВ не отвечает")"
  say "$model ($DEV), SDK $sdk"
  [ "$sdk" -ge 26 ] || die "$(L "Android older than 8 (SDK $sdk): the panel cannot run here. Nothing was changed." "Android старше 8 (SDK $sdk): панель тут не работает. Ничего не изменено.")"
  lb="$(Tq 'pm list features' | grep -c 'android.software.leanback' || true)"
  if [ "$lb" = 0 ]; then ask_yn "$(L "This is not a TV. Continue?" "Это не телевизор. Продолжить?")" N || die "$(L stopped остановлено)"; fi
  RUN="run/$DEV"; SHOTS="shots/$DEV-$STAMP"; mkdir -p "$RUN"
  if [ "$DEV" = G17 ]; then
    PROFILE=tcl; CFG=work/tcl-c8l; ok "$(L "my TCL C8L: full profile" "мой TCL C8L: полный профиль")"
  else
    PROFILE=generic; CFG=work/generic
    info "$(L "Generic profile: panel + theme. TV maker's apps, inputs and streaming apps are not touched." \
              "Общий профиль: панель + тема. Приложения производителя, входы и стриминг не трогаю.")"
  fi
  if [ "$FROM" != deps ] && [ "$FROM" != connect ] && [ "$FROM" != checks ] && [ -f "$RUN/answers.env" ]; then
    . "$RUN/answers.env"; ok "$(L "answers from the last run" "ответы с прошлого запуска")"
  fi
  pre="$(Tq 'pm list packages -d' | grep -c package: || true)"
  [ "$pre" = 0 ] || info "$(L "$pre apps were already off (left as they are)" "$pre приложений уже были выключены (не трогаю)")"
}

# ---------------------------------------------------------------- backup
step_backup() {
  local d="backup/$DEV-$STAMP"; mkdir -p "$d"
  say "$(L "Backup" "Резервная копия"): $d"
  T 'pm list packages -f -u' > "$d/packages-all.txt"
  T 'pm list packages -d' > "$d/packages-disabled.txt"
  T 'pm list packages -s' > "$d/packages-system.txt"
  T 'pm list packages -3' > "$d/packages-thirdparty.txt"
  T 'getprop' > "$d/getprop.txt"
  for n in global secure system; do T "settings list $n" > "$d/settings-$n.txt"; done
  T 'cmd package query-activities -a android.intent.action.MAIN -c android.intent.category.HOME' > "$d/home-activities.txt"
  home_now > "$d/home-resolved.txt"
  T 'wm size; wm density; settings get secure display_density_forced' > "$d/display.txt"
  [ -s "$d/packages-all.txt" ] || die "$(L "backup came back empty" "копия пустая")"
  # What --undo needs, recorded once: the state from before the first run, not after a half-done one.
  [ -f "$RUN/pre-disabled.txt" ] || sed 's/^package://' "$d/packages-disabled.txt" | tr -d '\r' | sort -u > "$RUN/pre-disabled.txt"
  [ -f "$RUN/screensaver-before.txt" ] || Tq 'settings get secure screensaver_components' > "$RUN/screensaver-before.txt"
  if [ ! -f "$RUN/stock-home.txt" ]; then
    case "$(cat "$d/home-resolved.txt")" in com.gathin.tvhome/*|android/*|"") ;; *) cp "$d/home-resolved.txt" "$RUN/stock-home.txt" ;; esac
  fi
  ok "$(wc -l < "$d/packages-all.txt" | tr -d ' ') $(L packages пакетов)"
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
  say "$(L "Questions" "Вопросы")"
  : > "$RUN/apps-off.txt"
  GOOGLE_ADS=0
  if [ "$PROFILE" = tcl ]; then
    if ask_yn "$(L "Turn off Prime Video, Netflix, YouTube Music, Play Games, TCL USB player (as at home)?" "Выключить Prime Video, Netflix, YouTube Music, Play Games, TCL USB player (как дома)?")" Y; then
      printf '%s\n' "$APPS_OPTIONAL" | cut -d: -f1 > "$RUN/apps-off.txt"
    else
      printf '%s\n' "$APPS_OPTIONAL" | while IFS=: read -r p name; do
        if ask_yn "  $(L "turn off" "выключить") $name?" Y; then echo "$p" >> "$RUN/apps-off.txt"; fi
      done
    fi
  else
    ask_yn "$(L "Turn off Google's partner-app auto-installer and feedback uploader?" "Выключить автоустановщик партнёрских приложений и отправку отзывов Google?")" Y && GOOGLE_ADS=1
  fi
  save_answer GOOGLE_ADS "$GOOGLE_ADS"
  local mactz tvtz
  mactz="$(readlink /etc/localtime 2>/dev/null | sed 's#.*/zoneinfo/##')"; tvtz="$(Tq 'getprop persist.sys.timezone')"
  SET_TZ=""
  if [ -n "$mactz" ] && [ "$mactz" != "$tvtz" ]; then
    ask_yn "$(L "Time zone: TV $tvtz, Mac $mactz. Set the TV to $mactz?" "Часовой пояс: ТВ $tvtz, Mac $mactz. Поставить на ТВ $mactz?")" "$([ "$PROFILE" = tcl ] && echo Y || echo N)" && SET_TZ="$mactz"
  fi
  save_answer SET_TZ "$SET_TZ"
  if ask_yn "$(L "Keep the remote's Settings button working? (on some TVs holding volume then moves one step at a time)" "Оставить рабочей кнопку «Настройки» на пульте? (на некоторых ТВ громкость при удержании будет меняться по шагу)")" N; then SETTINGS_KEY=1; else SETTINGS_KEY=0; fi
  save_answer SETTINGS_KEY "$SETTINGS_KEY"
  if ask_yn "$(L "Open my apps in the Play Store (Jellyfin, VLC, Happ, ...) to install them?" "Открыть мои приложения в Play Store (Jellyfin, VLC, Happ, ...) для установки?")" "$([ "$PROFILE" = tcl ] && echo Y || echo N)"; then OPEN_PLAY=1; else OPEN_PLAY=0; fi
  save_answer OPEN_PLAY "$OPEN_PLAY"
  if ask_yn "$(L "Pause after each step to look at the TV?" "Делать паузу после каждого шага, чтобы посмотреть на ТВ?")" N; then PAUSE=1; else PAUSE=0; fi
  save_answer PAUSE "$PAUSE"
}

# ---------------------------------------------------------------- wifi (setupwraith owns networks joined in setup)
wifi_owned() {  # prints "id<TAB>ssid" of saved networks whose creator is setupwraith
  Tq "dumpsys wifi | grep -oE 'ID: [0-9]+ SSID: \"[^\"]*\"|cname=[^ ]*'" \
    | awk '/^ID:/{id=$2; s=$0; sub(/^ID: [0-9]+ SSID: /,"",s); next} /cname=/{if (id!="") print id "\t" s "\t" $0; id=""}' \
    | grep 'setupwraith' | cut -f1,2 | sort -u
}
step_wifi() {
  has_pkg "$SETUP_PKG" || return 0
  local cur owned
  while :; do
    cur="$(Tq 'cmd wifi status' | sed -n 's/.*connected to \(".*"\).*/\1/p' | head -n 1)"
    owned="$(wifi_owned)"
    [ -z "$owned" ] && { ok "Wi-Fi"; return; }
    if printf '%s\n' "$owned" | cut -f2 | grep -qxF "$cur"; then
      warn "$(L "Wi-Fi $cur was saved during the TV's first setup and would be lost. On the TV:" "Wi-Fi $cur сохранён при первой настройке ТВ и пропадёт. На ТВ:")"
      info "$(L "Settings > Network > $cur > Forget, join $cur again, turn Wireless debugging back on." "Настройки > Сеть > $cur > Удалить, подключиться к $cur заново, снова включить Отладку по Wi-Fi.")"
      pause "$(L Done? Готово?)"
      unset TV_HOST; HOST_IN=""; step_connect
      continue
    fi
    if ask_yn "$(L "Forget old Wi-Fi networks from the first setup: $(printf '%s\n' "$owned" | cut -f2 | tr '\n' ' ')?" "Удалить старые сети Wi-Fi с первой настройки: $(printf '%s\n' "$owned" | cut -f2 | tr '\n' ' ')?")" Y; then
      printf '%s\n' "$owned" | cut -f1 | while read -r id; do T "cmd wifi forget-network $id" </dev/null; done
    else
      die "$(L "forget and re-join them in Settings > Network, then --from wifi" "удали и подключи их заново в Настройки > Сеть, потом --from wifi")"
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
  [ -n "$h" ] || die "$(L "the TV stopped answering; undo: $SELF --undo" "ТВ перестал отвечать; откат: $SELF --undo")"
  case "$h" in *RecoveryActivity*) die "$(L "the setup wizard took Home - do not reboot, run $SELF --undo" "Home захватил мастер настройки — не перезагружай, запусти $SELF --undo")" ;; esac
}
run_batch() {  # run_batch <list> <name>
  local list="$1" name="$2"
  [ "$(grep -vc '^#' "$list")" = 0 ] && return 0
  say "$(L "Turning off" "Выключаю"): $name ($(grep -vc '^#' "$list"))"
  tools/disable.sh "$list" 2>&1 | grep -E 'new state|rror|efus|kip' | sed 's/^/     /'
  health; shot "$name"
  [ "${PAUSE:-0}" = 1 ] && pause "$(L "Check the TV" "Посмотри на ТВ")"
  return 0
}
step_debloat() {
  installed > "$RUN/installed.txt"
  [ -s "$RUN/installed.txt" ] || die "$(L "could not read the app list" "не удалось прочитать список приложений")"
  local b
  if [ "$PROFILE" = tcl ]; then
    for b in 01-telemetry 02-content 03-demo 04-helpers; do
      make_list "$RUN/$b.txt" "$CFG/batches/$b.txt"; run_batch "$RUN/$b.txt" "$b"
    done
    make_list "$RUN/05-apps.txt" "$RUN/apps-off.txt"; run_batch "$RUN/05-apps.txt" 05-apps
  elif [ "${GOOGLE_ADS:-0}" = 1 ]; then
    make_list "$RUN/01-google-ads.txt" "$CFG/batches/01-google-ads.txt"; run_batch "$RUN/01-google-ads.txt" 01-google-ads
  fi
  [ -n "$(wifi_owned)" ] && die "$(L "Wi-Fi still belongs to the setup wizard: --from wifi" "Wi-Fi всё ещё у мастера настройки: --from wifi")"
  make_list "$RUN/06-setupwraith.txt" "$CFG/batches/06-setupwraith.txt"; run_batch "$RUN/06-setupwraith.txt" 06-setupwraith
  if [ -n "${SET_TZ:-}" ]; then
    T 'settings put global auto_time_zone 0' >/dev/null; T "cmd alarm set-timezone $SET_TZ" >/dev/null
    ok "$(L "time zone" "часовой пояс"): $(Tq 'getprop persist.sys.timezone')"
  fi
}

# ---------------------------------------------------------------- launcher
generic_theme() {  # my theme, minus the TCL-only bits (live TV app, TCL apps to hide)
  installed > "$RUN/installed.txt"
  "$PY" -I - work/tcl-c8l/theme/config.json "$RUN/theme/config.json" "$RUN/installed.txt" <<'PYEOF'
import json, sys
src, dst, inst_path = sys.argv[1:4]
c = json.load(open(src))
inst = set(open(inst_path).read().split())
c.pop("live_tv_package", None)
c["hidden_apps"] = [p for p in c.get("hidden_apps", []) if p in inst]
json.dump(c, open(dst, "w"), indent=2)
PYEOF
}
step_launcher() {
  if [ "${OPEN_PLAY:-0}" = 1 ]; then
    say "Play Store"
    printf '%s\n' "$MY_APPS" | while IFS=: read -r p name; do
      has_pkg "$p" && { ok "$name"; continue; }
      if [ "$PROFILE" = generic ] && ! ask_yn "  $name?" Y; then continue; fi
      T "am start -a android.intent.action.VIEW -d market://details?id=$p" >/dev/null </dev/null
      info "$(L "Press Install on the TV (Enter = skip)..." "Нажми «Установить» на ТВ (Enter — пропустить)...")"
      while ! has_pkg "$p"; do
        [ "${ASSUME_DEFAULTS:-0}" = 1 ] && break
        tty_read _ -t 5 && break
      done
      has_pkg "$p" && ok "$name"
    done
  fi

  say "$(L "Building and installing the panel (a few minutes the first time)" "Собираю и ставлю панель (в первый раз несколько минут)")"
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
      [ "$hp" = "$SETUP_PKG" ] && die "$(L "finish the TV's first setup on screen, then --from debloat" "заверши первую настройку ТВ на экране, потом --from debloat")"
      ask_yn "$(L "Home is the TV maker's own ($hp); it stays on next to the panel. Continue?" "Домашний экран производителя ($hp) останется рядом с панелью. Продолжить?")" Y || die "$(L stopped остановлено)"
      stock_env=none ;;
  esac
  env ${stock_env:+STOCK_LAUNCHER=$stock_env} HOME_KEY_SERVICE=1 RESTORE_KEY_SERVICES=1 launcher/build-and-install.sh \
    || die "$(L "panel install failed (old Home left in place)" "установка панели не удалась (старый Home на месте)")"
  local sp; sp="$(stock_pkg || true)"
  if [ -n "$sp" ] && Tq 'pm list packages -d' | grep -qx "package:$sp"; then STOCK_OFF=1; else STOCK_OFF=0; fi
  save_answer STOCK_OFF "$STOCK_OFF"
  T 'settings put secure screensaver_components com.gathin.tvhome/.ClockDream' >/dev/null
  local tout; if ! tout="$(tools/theme.sh "$RUN/theme" 2>&1)"; then
    printf '%s\n' "$tout" | tail -n 4 | sed 's/^/     /' >&2
    die "$(L "theme push failed" "тема не загрузилась")"
  fi
  ok "$(L "theme" "тема")"
  make_list "$RUN/07-dreamx.txt" "$CFG/batches/07-dreamx.txt"; run_batch "$RUN/07-dreamx.txt" 07-dreamx
  T 'input keyevent HOME' >/dev/null; sleep_s 2
  case "$(focused)" in
    *com.gathin.tvhome*) ok "$(L "the panel is Home" "панель стала домашним экраном")"; shot launcher ;;
    *) if [ -n "$stock_env" ]; then warn "$(L "Home still opens $hp; the panel is in the apps list" "Home всё ещё открывает $hp; панель есть в списке приложений")"
       else die "$(L "Home is not the panel" "Home — не панель"): $(focused)"; fi ;;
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
  if [ -n "$back" ]; then warn "$(L "on again" "снова включены"): $(echo $back)"; return 1; fi
  n="$(expected_off | grep -c . || true)"
  ok "$(L "$n apps off as planned" "$n приложений выключено как надо")"
}
step_verify() {
  say "$(L Checking Проверка)"
  check_disabled
  sleep_s 15; T sync >/dev/null
  if ask_yn "$(L "Reboot the TV to check everything survives?" "Перезагрузить ТВ для проверки?")" Y; then
    T --reboot >/dev/null 2>&1
    info "$(L "After the reboot turn Wireless debugging on again (new port)." "После перезагрузки снова включи Отладку по Wi-Fi (порт будет новый).")"
    sleep_s 40
    unset TV_HOST; HOST_IN=""; step_connect
    check_disabled || warn "$(L "firmware turned them back on: --from debloat" "прошивка включила их обратно: --from debloat")"
    case "$(focused)" in *com.gathin.tvhome*) ok "$(L "boots into the panel" "загружается в панель")" ;; *) warn "$(focused)" ;; esac
  fi
}

# ---------------------------------------------------------------- close
step_close() {
  local ip="${TV_HOST%:*}" port="${TV_HOST##*:}" rc
  say "$(L "Closing debugging" "Закрываю отладку")"
  info "$(L "On the TV, Developer options: Revoke USB debugging authorisations; Wireless debugging OFF; USB debugging OFF." \
            "На ТВ, Для разработчиков: Отозвать доступ для отладки по USB; Отладка по Wi-Fi — выкл; Отладка по USB — выкл.")"
  pause "$(L Done? Готово?)"
  adb disconnect "$TV_HOST" >/dev/null 2>&1
  if [ "$port" != 5555 ]; then
    while :; do
      "$PY" -I tools/adb-closed.py "$ip" "$port" >/dev/null 2>&1; rc=$?
      [ "$rc" = 0 ] && break
      ask_yn "$(L "Port $port still open. Check again?" "Порт $port ещё открыт. Проверить снова?")" Y || break
    done
  fi
  pause "$(L "Restart the TV (hold Power > Restart) and wait for it" "Перезагрузи ТВ (держать Питание > Перезапуск) и дождись загрузки")"
  while :; do
    "$PY" -I tools/adb-closed.py "$ip" >/dev/null 2>&1; rc=$?
    [ "$rc" = 0 ] && { ok "$(L "ADB closed" "ADB закрыт")"; break; }
    ask_yn "$(L "Port 5555 still open (still booting?). Check again?" "Порт 5555 ещё открыт (ещё грузится?). Проверить снова?")" Y || break
  done
  echo
  ok "$(L "Done. Undo later from this Mac: $SELF --undo" "Готово. Откат потом с этого Mac: $SELF --undo")"
}

# ---------------------------------------------------------------- undo
step_undo() {
  say "$(L "Putting the TV back" "Возвращаю ТВ как было")"
  if [ ! -f "$RUN/pre-disabled.txt" ]; then
    [ "$PROFILE" = tcl ] && die "$(L "no record on this Mac; for my TCL use work/tcl-c8l/restore.sh" "нет записи на этом Mac; для моего TCL: work/tcl-c8l/restore.sh")"
    die "$(L "this Mac has no record of a setup on this TV ($RUN)" "на этом Mac нет записи о настройке этого ТВ ($RUN)")"
  fi
  [ -f "$RUN/installed.txt" ] || installed > "$RUN/installed.txt"
  local stock pkgs p ss
  stock="$(tr -d '\r\n' < "$RUN/stock-home.txt" 2>/dev/null || true)"
  # 1. The old Home first, so Home always has an owner.
  if [ -n "$stock" ]; then
    T "pm enable --user 0 ${stock%%/*}" >/dev/null
    T "cmd package set-home-activity --user 0 $stock" >/dev/null
    ok "Home: ${stock%%/*}"
  fi
  # 2. Every package setup.sh disabled, one pm call each; ones that were off before stay off.
  pkgs="$(cat "$RUN"/0[1-7]-*.txt 2>/dev/null | grep -vE '^\s*(#|$)' | grep -vxF -f "$(pre_list)" | sort -u)"
  for p in $pkgs; do T "pm enable --user 0 $p" >/dev/null && info "$(L "on" "вкл"): $p"; done
  # 3. The screensaver as it was.
  ss="$(tr -d '\r\n' < "$RUN/screensaver-before.txt" 2>/dev/null || true)"
  case "$ss" in ""|null) T 'settings delete secure screensaver_components' >/dev/null ;;
    *) T "settings put secure screensaver_components $ss" >/dev/null ;; esac
  # 4. The panel itself.
  if ask_yn "$(L "Remove the panel app too?" "Удалить и саму панель?")" Y; then
    T 'pm uninstall com.gathin.tvhome' >/dev/null
  fi
  [ -n "${SET_TZ:-}" ] && T 'settings put global auto_time_zone 1' >/dev/null
  T 'input keyevent HOME' >/dev/null
  mv "$RUN" "$RUN-undone-$STAMP"; RUN="$RUN-undone-$STAMP"
  ok "$(L "done; Home is" "готово; Home"): $(home_now)"
}

# ---------------------------------------------------------------- main
FROM=deps; TO=close; MODE=setup
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) if [ "$RU" = 1 ]; then sed -n '2,5p' "$ROOT/setup-ru.sh"; else sed -n '2,11p' "$ROOT/setup.sh"; fi | sed 's/^# \{0,1\}//'; exit 0 ;;
    --undo) MODE=undo; shift ;;
    --from|--to)
      case " $STEPS " in *" ${2:-} "*) ;; *) echo "steps: $STEPS" >&2; exit 2 ;; esac
      if [ "$1" = --from ]; then FROM="$2"; else TO="$2"; fi; shift 2 ;;
    *) echo "$(L usage использование): $SELF [--from STEP] [--to STEP] | --undo   (steps: $STEPS)" >&2; exit 2 ;;
  esac
done
if [ "$MODE" = undo ]; then
  for s in deps connect checks; do CUR_STEP="$s"; "step_$s"; done
  [ -f "$RUN/answers.env" ] && . "$RUN/answers.env"
  step_undo
  ask_yn "$(L "Close debugging on the TV now?" "Закрыть отладку на ТВ?")" Y && step_close
  exit 0
fi
started=0
for s in $STEPS; do
  [ "$s" = "$FROM" ] && started=1
  # deps, connect and checks always run: they set up the tools, the connection and this TV's run/ folder.
  if [ "$started" = 1 ] || [ "$s" = deps ] || [ "$s" = connect ] || [ "$s" = checks ]; then
    CUR_STEP="$s"; "step_$s"
  fi
  [ "$s" = "$TO" ] && break
done
[ "$TO" = close ] || say "$(L "Stopped after '$TO'. Continue: $SELF --from <next step>" "Остановлено после '$TO'. Дальше: $SELF --from <следующий шаг>")"
