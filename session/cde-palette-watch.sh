#!/bin/sh
# cde-palette-watch — follow a palette chosen in the Style Manager.
#
# Clients read their resource database once, when they start, so a palette
# change only reaches newly started clients.  That is CDE's own behaviour on a
# display without dynamic colour -- the Style Manager's colour editor shows
# "The selected palette will take effect at your next session." for exactly that
# reason -- but it leaves the desktop looking unchanged.
#
# dtsession's colour server republishes the palette as the _DT_SM_PREFERENCES
# property, and the shim relays that property between clients (see
# config/cde-env.sh), so the change can be seen from here.  When it changes,
# restart the colour server and the Front Panel:
#
#   * dtsession holds the colour pixel set that Motif's colour object fetches
#     (XmeGetPixelData, which the Front Panel builds its colours from), and a
#     restarted dtwm keeps getting the old set from it;
#   * dtwm then re-fetches that pixel set and repaints the panel.
#
# Applications are left alone and pick the palette up the next time they start,
# which is what CDE does at the next session.
set -u
umask 077
: "${CDE_ROOT:=/usr/dt}"
export PATH="$CDE_ROOT/bin:$PATH"

if [ -n "${CDE_SHIM_SMPROPS:-}" ]; then
    store="$CDE_SHIM_SMPROPS"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
    store="$XDG_RUNTIME_DIR/xlib-wayland/smprops"
else
    store="/tmp/xlib-wayland-$(id -u)/smprops"
fi
store_dir="$(dirname "$store")"
if [ -n "${CDE_RUNTIME_DIR:-}" ]; then
    runtime_dir="$CDE_RUNTIME_DIR"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
    runtime_dir="$XDG_RUNTIME_DIR/cde-wayland"
else
    runtime_dir="/tmp/cde-wayland-$(id -u)"
fi
ds_log="$runtime_dir/dtsession.log"

# Scope signal/process lookups to this session, not another desktop's.
_my_sid="$(ps -o sid= -p $$ 2>/dev/null | tr -d '[:space:]')"
case "$_my_sid" in
    ''|0*|*[!0-9]*) _my_sid="" ;;
esac
[ "${#_my_sid}" -le 7 ] || _my_sid=""
session_pkill() {
    [ -n "$_my_sid" ] && pkill "$@" -s "$_my_sid" 2>/dev/null
    return 0
}
session_pgrep() {
    [ -n "$_my_sid" ] && pgrep "$@" -s "$_my_sid" >/dev/null 2>&1
}

# The property holds just the palette (*0*ColorPalette, *background,
# *foreground), so comparing it whole is enough.  dtwm's own RESOURCE_MANAGER
# writes (workspace and backdrop resources) do not touch it, so they cannot
# trigger a restart.
sig() { grep -a '^_DT_SM_PREFERENCES' "$store" 2>/dev/null | head -1; }

# The store the palette lives in is under XDG_RUNTIME_DIR, so it does not
# survive a logout or reboot.  Keep a copy in the session state; cde-session.sh
# puts it back before dtsession starts, so the chosen palette is still in force
# at the next login.
state="${XDG_STATE_HOME:-$HOME/.local/state}/cde-wayland"
save_palette() {
    _line="${1:-$(grep -a '^RESOURCE_MANAGER' "$store" 2>/dev/null | head -1)}"
    [ -n "$_line" ] || return 0
    mkdir -p "$state" 2>/dev/null || true
    chmod 0700 "$state" 2>/dev/null || true
    if printf '%s\n' "$_line" >"$state/resource-manager.tmp" 2>/dev/null; then
        chmod 0600 "$state/resource-manager.tmp" 2>/dev/null || true
        mv -f "$state/resource-manager.tmp" "$state/resource-manager" 2>/dev/null
    fi
}

# Saving is driven by the relayed database itself rather than by the restart
# path, so the copy stays current even when a change does not need a restart (or
# the restart fails): any palette the colour server publishes is recorded.
rm_sig() { grep -a '^RESOURCE_MANAGER' "$store" 2>/dev/null | head -1; }

# The panel watcher must not outlive the session: a leftover instance would see
# the next session's palette as a change and restart its colour server.  Prefer
# the session leader recorded by run-session.sh, falling back to a cached CoW
# PID only when the script is run outside a recorded session; check either with
# kill -0 instead of forking pgrep every wakeup.
session_pid=""
if [ -r "$runtime_dir/session.pid" ]; then
    IFS= read -r session_pid <"$runtime_dir/session.pid" || session_pid=""
fi
case "$session_pid" in
    ''|0*|*[!0-9]*) session_pid="" ;;
esac
[ "${#session_pid}" -le 7 ] || session_pid=""
if [ -n "$session_pid" ]; then
    cow_pid=""
elif [ -n "$_my_sid" ]; then
    cow_pid="$(pgrep -x cow -s "$_my_sid" 2>/dev/null | head -1)"
else
    cow_pid="$(pgrep -x cow 2>/dev/null | head -1)"
fi
session_alive() {
    if [ -n "$session_pid" ]; then
        kill -0 "$session_pid" 2>/dev/null
    elif [ -n "$cow_pid" ]; then
        kill -0 "$cow_pid" 2>/dev/null
    else
        pgrep -x cow >/dev/null 2>&1
    fi
}

store_stamp() {
    stat -c '%Y:%s' "$store" 2>/dev/null || echo ""
}

has_inotify=0
command -v inotifywait >/dev/null 2>&1 && has_inotify=1
wait_store_change() {
    if [ "$has_inotify" = 1 ] && [ -d "$store_dir" ]; then
        inotifywait -qq -t 5 -e close_write,moved_to,create "$store_dir" 2>/dev/null || true
    else
        sleep 2
    fi
}

restart_colour_server_and_panel() {
    session_pkill -x dtsession
    for _ in 1 2 3 4 5 6; do
        session_pgrep -x dtsession || break
        sleep 0.5
    done
    session_pkill -9 -x dtsession
    sleep 1
    # Same invocation cde-session.sh uses: dtsession must not start a window
    # manager of its own, CoW is the one here.
    dtsession -xrm 'Dtsession*wmStartupCommand: /bin/true' >>"$ds_log" 2>&1 &
    # Let it come up and publish its palette before the panel asks for colours.
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        grep -qa '^_DT_SM_PREFERENCES' "$store" 2>/dev/null && break
        sleep 1
    done
    sleep 2
    if command -v cde-restart-dtwm >/dev/null 2>&1; then
        cde-restart-dtwm
    fi
}

# dtsession publishes its preferences more than once while it starts up, so wait
# for the value to settle before watching: otherwise the flurry at session start
# looks like a palette change and restarts the front-end for nothing.
prev=""
i=0
while [ -z "$prev" ] && [ "$i" -lt 150 ]; do
    prev="$(sig)"
    [ -n "$prev" ] && break
    sleep 0.2
    i=$((i + 1))
done
[ -n "$prev" ] || exit 0

stable=0
while [ "$stable" -lt 3 ]; do
    session_alive || exit 0
    sleep 2
    cur="$(sig)"
    if [ "$cur" = "$prev" ]; then
        stable=$((stable + 1))
    else
        prev="$cur"
        stable=0
    fi
done
save_palette

prev_rm=""
prev_stamp=""
while :; do
    session_alive || exit 0
    # Skip grepping smprops when neither its mtime nor size changed.
    cur_stamp="$(store_stamp)"
    if [ "$cur_stamp" = "$prev_stamp" ]; then
        wait_store_change
        continue
    fi
    prev_stamp="$cur_stamp"

    # Record the palette whenever the relayed database changes, independently of
    # whether a restart is needed, so the durable copy cannot lag behind.
    cur_rm="$(rm_sig)"
    if [ -n "$cur_rm" ] && [ "$cur_rm" != "$prev_rm" ]; then
        prev_rm="$cur_rm"
        save_palette "$cur_rm"
    fi
    cur="$(sig)"
    if [ "$cur" = "$prev" ]; then
        wait_store_change
        continue
    fi
    prev="$cur"

    # CoW's own chrome can follow at once: cde-cow-colours reads the palette from
    # the colour server, which already has the new one by the time the change is
    # visible here, and CoW takes the colours directly -- no restart involved.
    # Only the clients need the restart below, because they read their resource
    # database once, when they start.
    if command -v cde-cow-colours >/dev/null 2>&1; then
        cde-cow-colours
    fi

    restart_colour_server_and_panel
    # Absorb whatever the restarted components republish, so a re-published
    # palette cannot start a restart loop.
    stable=0
    while [ "$stable" -lt 3 ]; do
        session_alive || exit 0
        sleep 2
        cur="$(sig)"
        if [ "$cur" = "$prev" ]; then
            stable=$((stable + 1))
        else
            prev="$cur"
            stable=0
        fi
    done
    # Re-apply: the restarted components republish a palette, and this also
    # covers any colour the new one introduced.
    if command -v cde-cow-colours >/dev/null 2>&1; then
        cde-cow-colours
    fi
done
