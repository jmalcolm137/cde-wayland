#!/usr/bin/env bash
# cde-session-restore.sh — bring back the applications recorded by
# cde-session-save.sh (see that script for why the session is captured this
# way).  Each record is cwd, argc and argv in a NUL-delimited stream, so the
# client is re-exec'd directly in that directory without eval or a shell.
set -u

log() { printf "cde-session: %s\n" "$*" >&2; }

: "${CDE_SESSION_DIR:=${XDG_STATE_HOME:-$HOME/.local/state}/cde-wayland/sessions/current}"
file="$CDE_SESSION_DIR/session"

if [ ! -s "$file" ]; then
    log "no saved session to restore ($file)"
    exit 0
fi

exec 3<"$file"
if ! IFS= read -r -d '' magic <&3 || [ "$magic" != "CDE-SESSION-V2" ]; then
    exec 3<&-
    log "ignoring saved session in unsupported format: $file"
    exit 0
fi

n=0
while IFS= read -r -d '' cwd <&3; do
    if ! IFS= read -r -d '' argc <&3; then
        log "malformed saved session (missing argc); stopping"
        break
    fi
    case "$argc" in
        ''|*[!0-9]*)
            log "malformed saved session (bad argc); stopping"
            break ;;
    esac
    if [ "$argc" -lt 1 ] || [ "$argc" -gt 4096 ]; then
        log "malformed saved session (argc out of range); stopping"
        break
    fi
    argv=()
    complete=1
    for ((i = 0; i < argc; i++)); do
        if ! IFS= read -r -d '' arg <&3; then
            complete=0
            break
        fi
        argv+=("$arg")
    done
    if [ "$complete" -ne 1 ]; then
        log "truncated saved session record; stopping"
        break
    fi
    prog="${argv[0]}"
    # Skip a client whose program no longer exists.
    if [ ! -x "$prog" ] || [ -d "$prog" ]; then
        continue
    fi
    ( cd -- "$cwd" 2>/dev/null || cd -- "$HOME" 2>/dev/null || exit; exec "${argv[@]}" ) >/dev/null 2>&1 &
    n=$((n + 1))
done
exec 3<&-
log "restored $n application(s) from $file"
