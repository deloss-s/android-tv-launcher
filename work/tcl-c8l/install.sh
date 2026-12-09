#!/usr/bin/env bash
# Build the launcher, install it as Home, push this TV's theme and set the clock screensaver.
# Safe to run again (after a firmware update, or to rebuild): the repo's script keeps its Home guard.
#
# Usage:  TV_HOST=<tv ip>:<connect port> work/tcl-c8l/install.sh
#         TV_HOST=<tv ip>:<connect port> work/tcl-c8l/install.sh --theme-only   # just push theme/ (dock, wallpaper)
#
# Needs: JDK 17 (brew install openjdk@17) and the Android SDK with platform 34 + build-tools 34.0.0
# (sdkmanager "platforms;android-34" "build-tools;34.0.0"), plus the venv:
#   python3 -m venv tools/venv && tools/venv/bin/pip install -r tools/requirements.txt
# Connect first with Google's adb over Wireless debugging (adb pair ..., adb connect ...).
#
# Before the very first install on a fresh TV the order matters (see README.md): forget any Wi-Fi network
# owned by setupwraith, disable setupwraith, then run this; it disables launcherx itself only after the new
# launcher is confirmed as Home.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${TV_HOST:?set TV_HOST=<tv ip>:<wireless debugging connect port>}"
export TV_ADB_BINARY="${TV_ADB_BINARY:-adb}"
if [ -z "${JAVA_HOME:-}" ] && [ -d /opt/homebrew/opt/openjdk@17 ]; then export JAVA_HOME=/opt/homebrew/opt/openjdk@17; fi

if [ "${1:-}" != --theme-only ]; then
  # HomeKeyService runs with key_filter false (set in theme/config.json): the power button needs it, and
  # without key filtering it does not break volume hold-to-repeat on this board.
  HOME_KEY_SERVICE=1 RESTORE_KEY_SERVICES=1 launcher/build-and-install.sh
  tools/venv/bin/python -I tools/tv.py 'settings put secure screensaver_components com.gathin.tvhome/.ClockDream'
fi
tools/theme.sh work/tcl-c8l/theme
tools/venv/bin/python -I tools/tv.py 'dumpsys activity activities | grep -m1 mFocusedApp'
