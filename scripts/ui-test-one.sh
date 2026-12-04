#!/usr/bin/env bash
# Runs only the named iOS UI tests, with as little around them as possible:
# the project is regenerated only when project.yml or the file list changed,
# the build is for one simulator (arm64 only), and the /tmp libraries that
# scripts/ui-test-ios.sh seeds are re-seeded only with --seed. Use it for a
# slice's own tests; use ui-test-ios.sh for the whole suite.
#
# Usage: scripts/ui-test-one.sh [options] <Class[/testMethod]>... [-- extra xcodebuild args]
#   --device <udid|name>  default: an iPhone nobody else is using (see sim-common.sh)
#   --seed                re-seed ui-test-ios.sh's /tmp libraries first
#   --no-build            run the last build again (test code unchanged)
# e.g. scripts/ui-test-one.sh ReadOnlyUITests/testReadOnlyPutsTheToolsAwayAndKeepsThePageAsItIs
#      scripts/ui-test-one.sh --device "iPad Pro 13-inch (M5)" ReadOnlyUITests
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
source scripts/sim-common.sh

DEVICE="" SEED=0 BUILD=1 TESTS=() EXTRA=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --device) DEVICE="$2"; shift 2 ;;
        --seed) SEED=1; shift ;;
        --no-build) BUILD=0; shift ;;
        --) shift; EXTRA=("$@"); break ;;
        -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
        -*) echo "unknown option $1 (see --help)" >&2; exit 64 ;;
        *) TESTS+=("$1"); shift ;;
    esac
done
[[ ${#TESTS[@]} -gt 0 ]] || { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 64; }

UDID="$(resolve_simulator "$DEVICE")"
[[ -n "$UDID" ]] || { echo "no simulator matches '${DEVICE:-an iPhone}'" >&2; exit 69; }
take_simulator "$UDID"

# Which of ui-test-ios.sh's seeded libraries do these tests read?
SEEDED=()
while IFS= read -r lib; do SEEDED+=("$lib"); done \
    < <(grep -oE '/tmp/papertack-[a-z0-9-]+' scripts/ui-test-ios.sh | sort -u)
NEEDED=()
for test in "${TESTS[@]}"; do
    class="${test%%/*}"
    file="$(grep -lE "class ${class}([^A-Za-z0-9_]|$)" Apps/iOS/UITests/*.swift | head -1 || true)"
    [[ -n "$file" ]] || { echo "no UI test class named $class in Apps/iOS/UITests" >&2; exit 65; }
    for lib in "${SEEDED[@]}"; do
        grep -qF "\"$lib" "$file" && NEEDED+=("$lib")
    done
done

if [[ $SEED == 1 ]]; then
    # The libraries are shared by every checkout's runs: never re-seed under one.
    if [[ -n "$(busy_simulators)" ]]; then
        echo "--seed refused: another xcodebuild test run is going, and re-seeding would change its libraries." >&2
        exit 75
    fi
    PAPERTACK_SEED_ONLY=1 scripts/ui-test-ios.sh "$UDID"
elif [[ ${#NEEDED[@]} -gt 0 ]]; then
    for lib in "${NEEDED[@]}"; do
        if ! compgen -G "${lib}*" >/dev/null; then
            echo "These tests read $lib, which is not seeded. Run again with --seed." >&2
            exit 66
        fi
    done
    echo "Using the seeded libraries as they are (a test that changes them may need --seed): ${NEEDED[*]}"
fi

START=$SECONDS
ensure_booted "$UDID"
COMMON=(-project PaperTack.xcodeproj -scheme PaperTack-iOS -destination "platform=iOS Simulator,id=$UDID"
        -derivedDataPath "$SCRATCH/xcodeproj")
if [[ $BUILD == 1 ]]; then
    generate_project
    xcodebuild build-for-testing "${COMMON[@]}" -quiet
fi
BUILT=$SECONDS

ONLY=()
for test in "${TESTS[@]}"; do ONLY+=("-only-testing:PaperTack-iOSUITests/$test"); done
LOG="$SCRATCH/ui-test-one-$UDID.log"
set +e
xcodebuild test-without-building "${COMMON[@]}" "${ONLY[@]}" ${EXTRA[@]+"${EXTRA[@]}"} 2>&1 | tee "$LOG" \
    | grep --line-buffered -E "^Test Case .*(passed|failed|skipped)|: error: " \
    | sed -E 's/^Test Case .-\[PaperTackUITests\./  /; s/\]. / /'
STATUS=${PIPESTATUS[0]}
set -e

grep -E "\*\* TEST .*\*\*" "$LOG" || true
RESULT="$(grep -A1 "Test session results" "$LOG" | tail -1 | sed 's/^[[:space:]]*//' || true)"
echo "Log: $LOG"
[[ -n "$RESULT" ]] && echo "Result bundle (screenshots of failures): $RESULT"
echo "Seconds: build $((BUILT - START)), tests $((SECONDS - BUILT)), total $((SECONDS - START)) on $UDID"
exit $STATUS
