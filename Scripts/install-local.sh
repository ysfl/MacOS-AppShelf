#!/bin/zsh
# Installs the built bundle into /Applications as the only copy macOS resolves.
#
# Why this exists: an ad-hoc signed bundle is identified to TCC by its code signature, and
# `codesign --sign -` produces a new cdhash on every build. So a Screen Recording grant made
# for one build does not carry to the next, and it does not carry from one copy to another.
# With several copies registered — /Applications, a build directory, a DMG volume, something
# in the Trash — macOS is free to resolve the bundle id to any of them, and the symptom is a
# shortcut that does nothing on a machine where permission "was already given".
#
# This keeps exactly one copy, replaces it wholesale rather than merging, and unregisters the
# others. It never deletes anything outside the install target.
#
# Usage: Scripts/install-local.sh [--no-build] [--reset-permission]
set -euo pipefail
setopt null_glob   # /Volumes/*/AppShelf.app must not abort the script when nothing is mounted

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_ID="local.dan.AppShelf"
TARGET="/Applications/AppShelf.app"
BUNDLE="$PROJECT_DIR/dist/AppShelf.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister"

BUILD=1
RESET=0
for argument in "$@"; do
    case "$argument" in
        --no-build) BUILD=0 ;;
        --reset-permission) RESET=1 ;;
        *) echo "unknown option: $argument" >&2; exit 2 ;;
    esac
done

version_of() {
    /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$1/Contents/Info.plist" 2>/dev/null || echo "?"
}
cdhash_of() {
    # `-w` is not a codesign option, and a failed pipeline under `pipefail` would abort the
    # install for a value that is only printed for the user's benefit.
    codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=\([0-9a-f]*\).*/\1/p' | head -1 || true
}

if (( BUILD )); then
    echo "==> building"
    "$SCRIPT_DIR/build-app.sh" release
fi
[ -x "$BUNDLE/Contents/MacOS/AppShelf" ] || { echo "no bundle at $BUNDLE; run Scripts/build-app.sh first" >&2; exit 1 }

NEW_VERSION="$(version_of "$BUNDLE")"
NEW_CDHASH="$(cdhash_of "$BUNDLE")"

echo "==> quitting a running copy"
osascript -e "tell application id \"$APP_ID\" to quit" 2>/dev/null || true
pkill -x AppShelf 2>/dev/null || true
sleep 1

# A merge would leave the previous build's resources behind — `build-app.sh` recreates the
# bundle for the same reason, and installing must not undo that guarantee.
if [ -d "$TARGET" ]; then
    echo "==> replacing $(version_of "$TARGET") at $TARGET"
    rm -rf "$TARGET"
fi
echo "==> installing $NEW_VERSION"
ditto "$BUNDLE" "$TARGET"

echo "==> verifying"
codesign --verify --verbose=1 "$TARGET" 2>&1 | tail -1
[ "$(version_of "$TARGET")" = "$NEW_VERSION" ] || { echo "installed version does not match the build" >&2; exit 1 }

# Any other copy registered under the same bundle id competes for `open -b` and for the
# permission prompt. They are unregistered, not deleted: the files stay where they are.
echo "==> other copies still registered under $APP_ID"
STALE=0
# A bundle in the Trash is still registered and can still be resolved, so it counts.
for candidate in "$BUNDLE" "$HOME/Applications/AppShelf.app" "$HOME/.Trash/AppShelf.app" /Volumes/*/AppShelf.app; do
    [ -e "$candidate" ] || continue
    [ "$(cd "$candidate" && pwd)" = "$TARGET" ] && continue
    STALE=1
    if [ "$candidate" = "$BUNDLE" ]; then
        echo "    build directory (left registered, never launch it): $candidate"
        continue
    fi
    echo "    unregistering: $candidate"
    "$LSREGISTER" -u "$candidate" 2>/dev/null || echo "      (could not unregister)"
done
(( STALE )) || echo "    none"

if (( RESET )); then
    echo "==> clearing the stored Screen Recording grant for $APP_ID"
    tccutil reset ScreenCapture "$APP_ID"
    echo "    the grant has to be given again for this build"
fi

echo
echo "Installed: $TARGET  (version $NEW_VERSION, cdhash ${NEW_CDHASH:0:12}…)"
echo "Launch it from /Applications — not from dist/. The cdhash changes with every build,"
echo "so a Screen Recording grant taken for a previous build will not apply to this one."
