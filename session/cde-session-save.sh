#!/usr/bin/env bash
# cde-session-save.sh — record the CDE session's running applications.
#
# There is no shared X server, so the X session protocol (XSMP over ICE) cannot
# see the other clients: each application is its own X server and its own
# Wayland client.  Instead the session is captured on the Wayland/Linux side:
# every application launched by the session inherits CDE_SESSION_DIR (set in
# cde-env.sh), so the running applications are exactly the processes carrying
# that marker.  Their command line and working directory are what a session
# manager needs to bring them back.
#
# The result is written to $CDE_SESSION_DIR/session as a NUL-delimited v2
# stream: a "CDE-SESSION-V2" magic field, then one record per client consisting
# of cwd, argc and each argv element.  NUL separation preserves arbitrary
# filenames and arguments (spaces, tabs, newlines) and lets restore re-exec the
# stored argv directly without evoking a shell.
#
# cde-session.sh replays it on the next start (cde-session-restore.sh).
set -euo pipefail
umask 077

log() { printf "cde-session: %s\n" "$*" >&2; }

: "${CDE_SESSION_DIR:=${XDG_STATE_HOME:-$HOME/.local/state}/cde-wayland/sessions/current}"
: "${CDE_SESSION_TAG:=cde-wayland-session}"
dir="$CDE_SESSION_DIR"
file="$dir/session"
mkdir -p -m 0700 "$dir"
chmod 0700 "$dir"

# Infrastructure that carries the marker but is not a session client.
is_infra() {
    case "$1" in
        river|cow|dtwm|dtsession|ttsession|tt-portmapper|rpc.cmsd|dsdm|moocow) return 0 ;;
        ibus-daemon|ibus-dconf|ibus-extension-gtk3|ibus-wayland|ibus-engine-simple) return 0 ;;
        dbus-daemon|dbus-launch|dbus-run-session|xembedsniproxy) return 0 ;;
        cde-session.sh|cde-session-save.sh|cde-session-restore.sh|cde-logout.sh) return 0 ;;
        cde-wsm|cde-wsm-desk|cde-wsm-backdrop|cde-motif-apply|cde-panel) return 0 ;;
        # The palette watcher polls with sleep, and both would otherwise be
        # recorded as session clients (it lives in the session's process tree,
        # so it inherits the marker like any other application).
        cde-palette-watch|sleep) return 0 ;;
        bash|sh|env) return 0 ;;
        *) return 1 ;;
    esac
}

# Stage in the private state directory so the final rename is atomic and the
# temporary file is mode 0600 from the start.
tmp="$(mktemp "$dir/.session.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
printf 'CDE-SESSION-V2\0' >"$tmp"

declare -A seen=()
count=0
# Filter matching PIDs in a single grep pass rather than forking grep per PID.
mapfile -t env_matches < <(
    grep -lzF "CDE_SESSION_TAG=$CDE_SESSION_TAG" /proc/[0-9]*/environ 2>/dev/null || true
)
for envf in "${env_matches[@]}"; do
    pid="${envf#/proc/}"; pid="${pid%/environ}"
    # Verify an exact NUL-delimited entry (not a prefix match).
    mapfile -d '' -t env_entries 2>/dev/null <"$envf" || continue
    matched=0
    for entry in "${env_entries[@]}"; do
        if [ "$entry" = "CDE_SESSION_TAG=$CDE_SESSION_TAG" ]; then
            matched=1
            break
        fi
    done
    [ "$matched" = 1 ] || continue

    # Command line (NUL-separated) and cwd of the client.
    mapfile -d '' -t argv 2>/dev/null <"/proc/$pid/cmdline" || continue
    [ "${#argv[@]}" -gt 0 ] || continue
    argv0="${argv[0]}"
    [ -n "$argv0" ] || continue
    # argv[0] base name, for the infrastructure filter.
    is_infra "${argv0##*/}" && continue
    cwd="$(readlink "/proc/$pid/cwd" 2>/dev/null || printf '%s' "$HOME")"

    # De-duplicate identical command/cwd pairs without sorting or spawning a
    # process; length-prefixing each field makes the key unambiguous.
    key="${#cwd}:$cwd"
    for a in "${argv[@]}"; do
        key+="|${#a}:$a"
    done
    if [[ -n "${seen[$key]+x}" ]]; then
        continue
    fi
    seen[$key]=1

    printf '%s\0%d\0' "$cwd" "${#argv[@]}" >>"$tmp"
    printf '%s\0' "${argv[@]}" >>"$tmp"
    count=$((count + 1))
done

chmod 0600 "$tmp"
mv -f "$tmp" "$file"
printf 'cde-session-save: %d running client(s) saved to %s\n' "$count" "$file" >&2
if [ "${CDE_DEBUG:-0}" = 1 ]; then
    # Show the saved argv in a readable form only for explicit debugging.
    cat -v "$file" >&2
fi
