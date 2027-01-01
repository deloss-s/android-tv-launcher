#!/usr/bin/env bash
# Builds the APK of Launcher Manager, with the launcher inside, and puts it into installers/. Nothing is pushed.
#   ci-cd-exec/build.sh
# 1. Installs the tools that are missing.
# 2. Deletes the build that is there, whatever it is.
# 3. Builds a new one from main as it is in this folder.
# 4. Cleans up. What makes the next build fast stays: downloaded packages and compiled libraries.
#
# push.sh reads this file too, for the settings and the functions.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export PATH="/opt/homebrew/bin:$PATH"
# Without a UTF-8 locale makensis crashes. With CI set, nothing asks Finder to arrange the window of
# the .dmg, which can keep a build waiting forever.
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 CI=true

# ---- this project ----
# The APK is launcher/manager; it carries the launcher (launcher/app) and its theme. setup.sh builds only the launcher.
platforms="android"
version_file=launcher/app/build.gradle
version=$(sed -n "s/^ *versionName '\(.*\)'/\1/p" "$version_file")
installer() { echo "android-tv-launcher-$version-Android.apk"; }
# Everything outside launcher/ is not in the app, except the theme in work/tcl-c8l/theme/.
not_in_app=(':!*.md' ':(exclude,glob)[!lw]*/**' ':(exclude,glob)[!lw]*' ':!launcher/build-and-install*'
  ':!work/generic' ':!work/tcl-c8l/batches' ':(exclude,glob)work/tcl-c8l/*')

tools() {
  android_sdk "platforms;android-34" "build-tools;37.0.0"
  # Gradle signs with the debug key of this Mac and makes one if there is none.
  [ -f launcher/local.properties ] || echo "sdk.dir=$ANDROID_HOME" >launcher/local.properties
}

clean() { remove launcher/app/build launcher/manager/build; }

build_android() {
  (cd launcher && ./gradlew --console=plain -q :manager:assembleRelease)
  local apk=launcher/manager/build/outputs/apk/release/manager-release.apk
  "$(newest "$ANDROID_HOME/build-tools")/apksigner" verify "$apk"
  publish "$apk" android
}

# ---- the same in every project with installers ----
fail() { echo "$1" >&2; exit 1; }
say() { printf '\n== %s\n' "$1"; }

[ -n "$version" ] || fail "This project has no version"

# For every installer: the commit it was built from.
state="$(git rev-parse --absolute-git-dir)/ci-cd-exec"
mkdir -p "$state"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# <program> <Homebrew package>, and so on: installs the packages whose program is not there.
brew_tools() {
  xcode-select -p >/dev/null 2>&1 || {
    xcode-select --install || true
    fail "Command Line Tools are missing: finish the installation that has just opened, then run this again"
  }
  command -v brew >/dev/null || fail "Install Homebrew first: https://brew.sh"
  local packages=""
  while [ $# -gt 0 ]; do
    command -v "$1" >/dev/null 2>&1 || packages="$packages $2"
    shift 2
  done
  [ -n "$packages" ] || return 0
  say "Installing$packages"
  # shellcheck disable=SC2086
  brew install $packages
}

# JDK 17 and the parts of the Android SDK, given as sdkmanager names them. Where it asks to accept a
# license, that is yours to answer.
android_sdk() {
  brew_tools /opt/homebrew/opt/openjdk@17/bin/java openjdk@17
  export JAVA_HOME=/opt/homebrew/opt/openjdk@17
  export ANDROID_HOME="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}"
  local manager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" part folder
  [ -x "$manager" ] || brew install --cask android-commandlinetools
  for part in "$@"; do
    folder="$ANDROID_HOME/$(printf '%s' "$part" | tr ';' '/')"
    [ -d "$folder" ] || "$manager" "$part"
  done
}
newest() { ls -d "$1"/* | sort -V | tail -1; }

# Gradle may still be writing there for a moment after a build.
remove() { rm -rf "$@" 2>/dev/null || { sleep 3; rm -rf "$@"; } || echo "Not everything could be deleted: $*" >&2; }

# Puts a finished file into installers/.
publish() { # <built file> <platform>
  local to
  to=$(installer "$2")
  mkdir -p installers
  cp "$1" "installers/$to.part"
  mv "installers/$to.part" "installers/$to"
  echo "$built_from" >"$state/$to"
}

extension() {
  case $1 in macos) echo dmg ;; windows) echo exe ;; android) echo apk ;; esac
}

build() { # [platform]...
  local platform
  [ $# -gt 0 ] || set -- $platforms
  for platform in "$@"; do
    case " $platforms " in *" $platform "*) ;; *) fail "Unknown platform: $platform. There are: $platforms" ;; esac
  done
  built_from=$(git rev-parse HEAD)
  if [ -n "$(git status --porcelain)" ]; then
    echo "Also in this build: changes that are not committed yet"
    built_from=uncommitted
  fi
  tools "$@"

  say "Deleting the old build"
  for platform in "$@"; do
    find installers -maxdepth 1 -type f -name "*.$(extension "$platform")" -print -delete 2>/dev/null || true
  done
  # Also when the build fails or is stopped.
  trap 'rm -rf "$work"; clean' EXIT
  clean
  for platform in "$@"; do
    say "Building $(installer "$platform")"
    "build_$platform"
  done
}

# push.sh needs only what is above.
[ "${BASH_SOURCE[0]}" = "$0" ] || return 0

[ "$(git branch --show-current)" = main ] || fail "Switch to main first"
build "$@"
say "Done: $version"
ls -lh installers
