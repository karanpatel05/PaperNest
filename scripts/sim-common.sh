# Simulator helpers for scripts/sim-try.sh and scripts/ui-test-one.sh
# (sourced, not executed).

# UDIDs that a running `xcodebuild test` or `test-without-building` is using.
# A second run, or an install of the app, on the same simulator breaks that
# run, and the other run can even execute this checkout's tests.
busy_simulators() {
    ps -axo command= | grep -E '[x]codebuild.* (test|test-without-building)( |$)' \
        | grep -oE 'id=[0-9A-F-]{36}' | cut -c4- | sort -u
}

# resolve_simulator [udid-or-name]: prints a UDID. With no argument, the first
# booted iPhone that no test run is using, else a shut-down one to boot (the
# "PaperTack" ones first). A name prefers a booted simulator of that name.
resolve_simulator() {
    local busy
    busy="$(busy_simulators | tr '\n' ' ')"
    xcrun simctl list devices available -j | python3 -c '
import json, sys
want, busy = sys.argv[1], set(sys.argv[2].split())
devices = [d for runtime in json.load(sys.stdin)["devices"].values() for d in runtime]
if want:
    exact = [d for d in devices if d["udid"] == want]
    named = sorted((d for d in devices if d["name"] == want), key=lambda d: d["state"] != "Booted")
    pick = (exact or named or [None])[0]
else:
    phones = [d for d in devices if "iPhone" in d["name"] and d["udid"] not in busy]
    booted = [d for d in phones if d["state"] == "Booted"]
    ours = [d for d in phones if d["name"].startswith("PaperTack")]
    pick = (booted or ours or phones or [None])[0]
print(pick["udid"] if pick else "")
' "${1:-}" "$busy"
}

# refuse_if_busy <udid>: exits if a test run is using this simulator.
refuse_if_busy() {
    if busy_simulators | grep -qx "$1"; then
        echo "Another xcodebuild test run is using simulator $1. Wait for it, or pass --device <another udid>." >&2
        ps -axo pid=,command= | grep -E '[x]codebuild.*'"$1" | cut -c1-200 >&2
        exit 75
    fi
}

# ensure_booted <udid>: boots the simulator if needed and waits until it is ready.
ensure_booted() {
    xcrun simctl bootstatus "$1" -b >/dev/null
}

# generate_project: regenerates PaperTack.xcodeproj only when project.yml or
# the list of files changed (XcodeGen's cache), so an unchanged project is
# not rewritten before every build. A project written since the cache (a
# plain `xcodegen generate`, e.g. by ui-test-ios.sh on another branch) may
# not match the cache, so that forces a fresh one. Needs $SCRATCH (env.sh).
generate_project() {
    local cache="$SCRATCH/xcodegen.cache"
    if [[ ! -f PaperTack.xcodeproj/project.pbxproj || PaperTack.xcodeproj/project.pbxproj -nt "$cache" ]]; then
        rm -f "$cache"
    fi
    xcodegen generate --quiet --use-cache --cache-path "$cache"
}
