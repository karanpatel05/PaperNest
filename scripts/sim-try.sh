#!/usr/bin/env bash
# The quick loop for trying a change in the iOS Simulator. Builds only the
# app (no UI-test bundle) for one simulator, so arm64 only, installs it and
# launches it straight onto a screen with a throwaway library, then saves a
# screenshot once the screen settles. The simulator stays on that screen for
# taps by hand or by the Simulator tool. Prove the finished slice with
# scripts/ui-test-one.sh; this is for the many looks before that.
#
# Usage: scripts/sim-try.sh [options] [-- extra app arguments]
#   --device <udid|name>  default: an iPhone nobody else is using (see sim-common.sh)
#   --library <dir>       default /tmp/papertack-try-library, seeded from
#                         Samples/ the first time; delete it to start afresh
#   --open <item name>    open this document or notebook at launch
#   --lang <en|fr|es>     app language and region
#   --no-build            relaunch the last build (e.g. in another language)
#   --show                bring the Simulator window to the front
#   --shot <file.png>     where the screenshot goes (default: $DIST/sim-try.png)
# e.g. scripts/sim-try.sh --open "multilingual-letter" --lang fr
#      scripts/sim-try.sh --open "multilingual-letter" -- -PaperTackDebugShowExport YES
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
source scripts/sim-common.sh

DEVICE="" LIBRARY="/tmp/papertack-try-library" OPEN="" LANG_CODE="" BUILD=1 SHOW=0 SHOT=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --device) DEVICE="$2"; shift 2 ;;
        --library) LIBRARY="$2"; shift 2 ;;
        --open) OPEN="$2"; shift 2 ;;
        --lang) LANG_CODE="$2"; shift 2 ;;
        --no-build) BUILD=0; shift ;;
        --show) SHOW=1; shift ;;
        --shot) SHOT="$2"; shift 2 ;;
        --) shift; break ;;
        -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
        *) echo "unknown option $1 (see --help)" >&2; exit 64 ;;
    esac
done
SHOT="${SHOT:-$DIST/sim-try.png}"

START=$SECONDS
UDID="$(resolve_simulator "$DEVICE")"
[[ -n "$UDID" ]] || { echo "no simulator matches '${DEVICE:-an iPhone}'" >&2; exit 69; }
take_simulator "$UDID"
ensure_booted "$UDID"
[[ $SHOW == 1 ]] && open -a Simulator --args -CurrentDeviceUDID "$UDID"
BOOTED=$SECONDS

APP="$SCRATCH/xcodeproj/Build/Products/Debug-iphonesimulator/PaperTack.app"
if [[ $BUILD == 1 ]]; then
    generate_project
    # Same scheme, configuration and derived data as ui-test-ios.sh, so the
    # three scripts share one incremental build. A named simulator (not
    # 'generic/platform=iOS Simulator') builds one architecture, not two.
    xcodebuild build -project PaperTack.xcodeproj -scheme PaperTack-iOS -configuration Debug \
        -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$SCRATCH/xcodeproj" -quiet
fi
[[ -d "$APP" ]] || { echo "no build at $APP; run without --no-build first" >&2; exit 66; }
BUILT=$SECONDS

if [[ ! -e "$LIBRARY/Library.sqlite" ]]; then
    swift run --scratch-path "$SCRATCH" papertack-seed "$LIBRARY" \
        Samples/*.pdf Samples/*.jpg Samples/*.png --password sample
fi

BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")"
ARGS=(-PaperTackLibraryPath "$LIBRARY" -PaperTackDebugSkipWelcome YES)
[[ -n "$OPEN" ]] && ARGS+=(-PaperTackDebugOpenItem "$OPEN")
if [[ -n "$LANG_CODE" ]]; then
    case "$LANG_CODE" in fr) LOCALE=fr_FR ;; es) LOCALE=es_ES ;; *) LOCALE=en_US ;; esac
    ARGS+=(-AppleLanguages "($LANG_CODE)" -AppleLocale "$LOCALE")
fi

FRAME="$(mktemp -d)"
trap 'rm -rf "$FRAME"' EXIT

# True while the frame is one flat colour below the status bar: the blank
# launch screen, which can sit unchanged for seconds before the app draws,
# or a screen that is switched off.
is_flat() {
    sips -Z 48 -s format bmp "$1" --out "$FRAME/tiny.bmp" >/dev/null 2>&1 || return 1
    python3 -I - "$FRAME/tiny.bmp" <<'PY'
import struct, sys
data = open(sys.argv[1], "rb").read()
offset = struct.unpack_from("<I", data, 10)[0]
width, height = struct.unpack_from("<ii", data, 18)
depth = struct.unpack_from("<H", data, 28)[0] // 8
stride = (width * depth + 3) & ~3
rows, colours = abs(height), set()
for y in range(rows):
    top = rows - 1 - y if height > 0 else y  # BMP rows run bottom-up unless the height is negative
    if rows * 0.12 <= top <= rows * 0.94:    # skip the status bar and the home indicator
        start = offset + y * stride
        for x in range(width):
            colours.add(tuple(c >> 3 for c in data[start + x * depth:start + x * depth + 3]))
sys.exit(0 if len(colours) <= 3 else 1)
PY
}

# A simulator with two screens (an iPhone Duo) needs --display: use the one
# that is lit, i.e. not flat before the launch.
DISPLAY_ARG=()
shoot() { xcrun simctl io "$UDID" screenshot ${DISPLAY_ARG[@]+"${DISPLAY_ARG[@]}"} "$1" >/dev/null 2>&1; }

xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"
if ! xcrun simctl io "$UDID" screenshot "$FRAME/before.png" >/dev/null 2>"$FRAME/error.txt"; then
    for display in $(grep -oE -- '--display=[0-9]+' "$FRAME/error.txt" | cut -d= -f2); do
        DISPLAY_ARG=(--display="$display")
        if shoot "$FRAME/before.png" && ! is_flat "$FRAME/before.png"; then break; fi
        DISPLAY_ARG=()
    done
fi
xcrun simctl launch "$UDID" "$BUNDLE_ID" "${ARGS[@]}" ${1+"$@"} >/dev/null
LAUNCHED=$SECONDS

# Settled = the screen has changed since before the launch, is not the blank
# launch screen, and stayed the same for three frames in a row. Gives up
# after 90 s and keeps the last frame, or after five failed screenshots.
BEFORE="$(md5 -q "$FRAME/before.png" 2>/dev/null || echo none)"
LAST="" SAME=0 FAILED=0
while (( SECONDS - LAUNCHED < 90 && FAILED < 5 )); do
    sleep 1
    shoot "$FRAME/now.png" || { FAILED=$((FAILED + 1)); continue; }
    NOW="$(md5 -q "$FRAME/now.png")"
    if is_flat "$FRAME/now.png"; then
        SAME=0
    elif [[ "$NOW" != "$BEFORE" && "$NOW" == "$LAST" ]]; then
        SAME=$((SAME + 1))
        (( SAME >= 2 )) && break
    else
        SAME=0
    fi
    LAST="$NOW"
done
echo "PaperTack ($BUNDLE_ID) on $UDID with library $LIBRARY${OPEN:+, opened \"$OPEN\"}${LANG_CODE:+, language $LANG_CODE}"
if [[ -f "$FRAME/now.png" ]]; then
    mkdir -p "$(dirname "$SHOT")"
    cp "$FRAME/now.png" "$SHOT"
    (( SAME >= 2 )) || echo "warning: the screen had not settled after 90 s; the screenshot may be mid-change" >&2
    echo "Screenshot: $SHOT"
else
    echo "warning: no screenshot could be taken of this simulator; the app is running, so look with the Simulator tool" >&2
fi
echo "Seconds: boot $((BOOTED - START)), build $((BUILT - BOOTED)), install and launch $((LAUNCHED - BUILT)), settle $((SECONDS - LAUNCHED)), total $((SECONDS - START))"
