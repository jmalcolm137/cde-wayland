#!/bin/sh
# cde-logout — end the CDE session.
#
# Run for the Front Panel's Exit control (the ExitSession action is rewritten to
# this in install-panel-data.sh) and for the root menu's "Log out..." item.
# dtsession's own XSession_Exit flow assumes it owns the whole session, which it
# does not under the shim, so end the session here instead: stop the components
# most-dependent first -- the session manager, Front Panel, calendar service,
# then the window manager, compositor and ToolTalk session.
set -u
umask 077

# Ask for confirmation first, unless the user turned the dialog off.  The Style
# Manager's Startup module records that in $CDE_STARTUP_PREF (see
# patches/dtstyle-startup.patch); CDE_LOGOUT_CONFIRM=0/1 overrides it.
want_confirm=0
case "${CDE_LOGOUT_CONFIRM:-}" in
    1) want_confirm=1 ;;
    0) want_confirm=0 ;;
    *) pref="${CDE_STARTUP_PREF:-}"
       [ -n "$pref" ] || \
           pref="${CDE_SESSION_ROOT:-${XDG_STATE_HOME:-$HOME/.local/state}/cde-wayland/sessions}/startup"
       [ "$(sed -n '2p' "$pref" 2>/dev/null)" = "on" ] && want_confirm=1 ;;
esac
if [ "$want_confirm" = 1 ] && command -v cde-confirm >/dev/null 2>&1; then
    cde-confirm "Log out" "Do you want to end your session?" || exit 0
fi

# Record what is running before tearing the session down, so the next start can
# bring it back (cde-session.sh runs cde-session-restore.sh).
if command -v cde-session-save.sh >/dev/null 2>&1; then
    cde-session-save.sh >/dev/null 2>&1 || true
fi

# Keep the palette for the next login: dtsession's colour server publishes it
# into the shim's shared-property store, which is under XDG_RUNTIME_DIR and does
# not survive.  cde-session.sh puts this copy back before dtsession starts.
_state="${XDG_STATE_HOME:-$HOME/.local/state}/cde-wayland"
if [ -n "${CDE_SHIM_SMPROPS:-}" ]; then
    _shp="$CDE_SHIM_SMPROPS"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
    _shp="$XDG_RUNTIME_DIR/xlib-wayland/smprops"
else
    _shp="/tmp/xlib-wayland-$(id -u)/smprops"
fi
_pal="$(grep -a '^RESOURCE_MANAGER' "$_shp" 2>/dev/null | head -1)"
if [ -n "$_pal" ]; then
    mkdir -p "$_state" 2>/dev/null || true
    chmod 0700 "$_state" 2>/dev/null || true
    printf '%s\n' "$_pal" >"$_state/resource-manager" 2>/dev/null || true
fi

# Reject anything that is not a plausible positive PID before passing a value
# from a state file to kill(1); "-1" would otherwise target every process we
# can signal.
valid_pid() {
    case "$1" in
        ''|0*|*[!0-9]*) return 1 ;;
    esac
    [ "${#1}" -le 7 ]
}

# Stop this session's processes without killing an unrelated outer compositor.
# When run-session.sh recorded the session leader (ttsession), signal its
# descendants; fall back to name-based pkill only if no PID file is present.
if [ -n "${CDE_RUNTIME_DIR:-}" ]; then
    _rt_dir="$CDE_RUNTIME_DIR"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
    _rt_dir="$XDG_RUNTIME_DIR/cde-wayland"
else
    _rt_dir="/tmp/cde-wayland-$(id -u)"
fi
_spid="$(cat "$_rt_dir/session.pid" 2>/dev/null || true)"
if valid_pid "$_spid" && kill -0 "$_spid" 2>/dev/null; then
    _sid="$(ps -o sid= -p "$_spid" 2>/dev/null | tr -d '[:space:]')"
    pkill -P "$_spid" -f '^/bin/sh .*/cde-palette-watch$' 2>/dev/null || true
    # Walk session descendants: stop clients/daemons first, then compositor.
    if valid_pid "$_sid"; then
        for _proc in dtsession dtwm rpc.cmsd cow; do
            pkill -x "$_proc" -s "$_sid" 2>/dev/null || true
        done
        sleep 1
        pkill -x river -s "$_sid" 2>/dev/null || true
    fi
    kill "$_spid" 2>/dev/null || true
    _pmpid="$(cat "$_rt_dir/tt-portmapper.pid" 2>/dev/null || true)"
    if valid_pid "$_pmpid"; then
        kill "$_pmpid" 2>/dev/null || true
    fi
    rm -f "$_rt_dir/session.pid" "$_rt_dir/tt-portmapper.pid"
else
    # No usable session PID file: still scope name-based signals to this
    # logout helper's own session instead of touching an outer compositor.
    _sid="$(ps -o sid= -p $$ 2>/dev/null | tr -d '[:space:]')"
    if valid_pid "$_sid"; then
        pkill -s "$_sid" -f '^/bin/sh .*/cde-palette-watch$' 2>/dev/null || true
        for _proc in dtsession dtwm rpc.cmsd cow; do
            pkill -x "$_proc" -s "$_sid" 2>/dev/null || true
        done
        sleep 1
        pkill -x river -s "$_sid" 2>/dev/null || true
        pkill -x ttsession -s "$_sid" 2>/dev/null || true
    fi
fi
