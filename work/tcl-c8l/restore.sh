#!/usr/bin/env bash
# Undo everything done to the TCL C8L on 2026-11-03: re-enable every package in debloat.txt, give Home back
# to the stock Google TV launcher, and put Google's screensaver back.
#
# Usage (from anywhere):
#   TV_HOST=<tv ip>:<port> work/tcl-c8l/restore.sh            # undo the debloat, keep the new launcher installed
#   TV_HOST=<tv ip>:<port> work/tcl-c8l/restore.sh --uninstall-launcher   # ...and remove com.gathin.tvhome too
#
# This TV only has Wireless debugging (encrypted, Wi-Fi only), so connect first with Google's adb:
#   adb pair <tv ip>:<pairing port> <code>; adb connect <tv ip>:<connect port>
# and the script uses that connection (TV_ADB_BINARY=adb, set below unless you set it yourself).
#
# It does not depend on the records tools/disable.sh wrote in ~/.cleanyourtv (they are keyed by the TV's
# Wi-Fi IP at the time): before the debloat NO package was disabled on this TV
# (backup/2026-11-03/packages-disabled.txt is empty), so enabling every listed package is the exact undo.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${TV_HOST:?set TV_HOST=<tv ip>:<wireless debugging connect port>}"
export TV_ADB_BINARY="${TV_ADB_BINARY:-adb}"
T() { tools/venv/bin/python -I tools/tv.py "$@"; }
LIST=work/tcl-c8l/debloat.txt
STOCK=com.google.android.apps.tv.launcherx

# 1. Stock launcher first, so Home always has an owner.
T "pm enable --user 0 $STOCK"
T "cmd package set-home-activity --user 0 $STOCK/.home.HomeActivity"

# 2. Every listed package, one pm call per package (chained pm calls can stop after the first).
grep -vE '^\s*(#|$)' "$LIST" | awk '{print $1}' | while read -r pkg; do
  T "pm enable --user 0 $pkg" </dev/null
done
# Also the soundbar updater, in case it was ever disabled by hand (it is commented out in the list).
T 'pm enable --user 0 com.tcl.UpdatePeripheral' </dev/null || true

# 3. Google's screensaver back (the clock screensaver was the launcher's).
T 'settings delete secure screensaver_components'

# 4. Optional: remove the new launcher.
if [ "${1:-}" = --uninstall-launcher ]; then
  T 'pm uninstall com.gathin.tvhome'
fi

# 5. Check.
echo "--- still disabled (should be empty):"
T 'pm list packages -d'
echo "--- Home resolves to:"
T 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME | tail -n 1'
echo "Press Home on the remote. Optional: the time zone was set by hand to Europe/Moscow;"
echo "to let the TV pick it again: tools/tv.py 'settings put global auto_time_zone 1'"
