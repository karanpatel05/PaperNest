# Simulator helpers for scripts/sim-try.sh and scripts/ui-test-one.sh
# (sourced, not executed).

# Several sessions share this Mac's simulators. Three signs that a simulator
# is someone else's right now:
# - a running `xcodebuild test` names it: a second run, or an install of the
#   app, breaks that run, and the other run can even execute this checkout's
#   tests;
# - another caller of these scripts claimed it in the last 30 minutes and is
#   still running (a file in $SIM_CLAIMS);
# - the desktop app's Simulator panel is showing it (its orientation watcher,
#   `simctl spawn <udid> notifyutil`), so a session may be tapping on it.
# Nothing here sees a session that drives a simulator only with plain simctl.
SIM_CLAIMS="$HOME/Library/Caches/PaperTack/sim-claims"

busy_simulators() {
    ps -axo command= | grep -E '[x]codebuild.* (test|test-without-building)( |$)' \
        | grep -oE 'id=[0-9A-F-]{36}' | cut -c4- | sort -u
}

watched_simulators() {
    ps -axo command= | grep -E '[s]imctl spawn [0-9A-F-]{36} notifyutil' \
        | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | sort -u
}

# The process that stands for whoever runs the script: the first ancestor that
# is not a shell or a wrapper. That is the Claude or Codex session (each of its
# commands gets a fresh shell), or a Terminal tab's login.
claim_owner() {
    local pid=$PPID name
    while [[ "$pid" -gt 1 ]]; do
        name="$(ps -o comm= -p "$pid" 2>/dev/null)" || break
        case "${name##*/}" in
            bash|zsh|sh|-bash|-zsh|-sh|dash|env|perl|disclaimer|timeout|xargs|nohup) ;;
            *) echo "$pid"; return ;;
        esac
        pid="$(ps -o ppid= -p "$pid" | tr -d ' ')"
    done
    echo "$PPID"
}

# claim_simulator <udid>: records that this caller is using the simulator.
claim_simulator() {
    mkdir -p "$SIM_CLAIMS"
    printf '%s %s %s\n' "$(claim_owner)" "$(date +%s)" "$REPO_ROOT" > "$SIM_CLAIMS/$1"
}

# claim_of <udid>: prints "mine", or who else claimed it, if the claim is
# under 30 minutes old and its owner still runs; prints nothing otherwise.
claim_of() {
    local owner when where
    [[ -f "$SIM_CLAIMS/$1" ]] || return 0
    read -r owner when where < "$SIM_CLAIMS/$1" || return 0
    (( $(date +%s) - when < 1800 )) && kill -0 "$owner" 2>/dev/null || return 0
    if [[ "$owner" == "$(claim_owner)" ]]; then
        echo mine
    else
        echo "pid $owner ($(ps -o comm= -p "$owner" | sed 's|.*/||')) from $where, $(( ($(date +%s) - when) / 60 )) min ago"
    fi
}

# resolve_simulator [udid-or-name]: prints a UDID. A name prefers a booted
# simulator of that name. With no argument, an iPhone that is nobody else's:
# the one this caller claimed last, else a booted one no panel is showing,
# else a shut-down one to boot. A two-screen iPhone Duo only when named.
resolve_simulator() {
    local busy mine="" others="" file udid claim
    busy="$(busy_simulators | tr '\n' ' ') "
    if [[ -d "$SIM_CLAIMS" ]]; then
        for file in "$SIM_CLAIMS"/*; do
            [[ -f "$file" ]] || continue
            udid="${file##*/}"
            claim="$(claim_of "$udid")"
            if [[ "$claim" == mine ]]; then mine="$mine $udid"; elif [[ -n "$claim" ]]; then others="$others $udid"; fi
        done
    fi
    xcrun simctl list devices available -j | python3 -c '
import json, sys
want, busy, mine, others, watched = sys.argv[1], *(set(a.split()) for a in sys.argv[2:])
devices = [d for runtime in json.load(sys.stdin)["devices"].values() for d in runtime]
if want:
    exact = [d for d in devices if d["udid"] == want]
    named = sorted((d for d in devices if d["name"] == want), key=lambda d: d["state"] != "Booted")
    pick = (exact or named or [None])[0]
else:
    # Not a two-screen iPhone Duo: screenshots and taps need a display chosen.
    phones = [d for d in devices if "iPhone" in d["name"] and "Duo" not in d["name"] and d["udid"] not in busy | others]
    claimed = [d for d in phones if d["udid"] in mine]
    booted = [d for d in phones if d["state"] == "Booted" and d["udid"] not in watched]
    idle = sorted((d for d in phones if d["state"] == "Shutdown"), key=lambda d: not d["name"].startswith("PaperTack"))
    pick = (claimed or booted or idle or [None])[0]
print(pick["udid"] if pick else "")
' "${1:-}" "$busy" "$mine" "$others" "$(watched_simulators | tr '\n' ' ')"
}

# take_simulator <udid>: exits if a test run uses the simulator or someone
# else claimed it; otherwise claims it for this caller. A panel showing it
# only warns, since that may be this caller's own panel.
take_simulator() {
    local claim
    if busy_simulators | grep -qx "$1"; then
        echo "Another xcodebuild test run is using simulator $1. Wait for it, or pass --device <another udid>." >&2
        ps -axo pid=,command= | grep -E '[x]codebuild.*'"$1" | cut -c1-200 >&2
        exit 75
    fi
    claim="$(claim_of "$1")"
    if [[ -n "$claim" && "$claim" != mine ]]; then
        echo "Simulator $1 is claimed by $claim. Pass --device <another udid>, or delete $SIM_CLAIMS/$1 if that is stale." >&2
        exit 75
    fi
    if [[ "$claim" != mine ]] && watched_simulators | grep -qx "$1"; then
        echo "note: a Simulator panel is showing $1; if another session is using it, pick another --device." >&2
    fi
    claim_simulator "$1"
}

# ensure_booted <udid>: boots the simulator if needed and waits until it is ready.
ensure_booted() {
    if ! xcrun simctl list devices | grep -qF "($1) (Booted)"; then
        echo "Booting simulator $1. A boot can take minutes and slows the whole Mac (load reached 500 on 2026-12-02); shut it down when done (xcrun simctl shutdown $1)." >&2
    fi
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
