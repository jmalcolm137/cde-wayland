#!/usr/bin/env bash
# run-session.sh — start a CDE session: River + CoW + the real CDE Front Panel.
#
# Normally run this from a TTY or a display manager (it needs a seat/DRM).  For
# testing inside another Wayland session, --nested runs River on wlroots'
# Wayland backend so the whole CDE desktop appears in a window.
#
# ToolTalk (used by the Front Panel to launch applications) needs a portmapper.
# If the system rpcbind is not running, this script re-runs itself inside an
# unprivileged user+network namespace with tools/tt-portmapper, so no root is
# required.
set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)/build/lib.sh"

NESTED="${CDE_NESTED:-0}"
for arg in "$@"; do
    case "$arg" in
        --nested) NESTED=1 ;;
        -h|--help) echo "usage: $0 [--nested]"; exit 0 ;;
        *) die "unknown option: $arg" ;;
    esac
done

export CDE_PREFIX CDE_ROOT
export PATH="$CDE_PREFIX/bin:$CDE_ROOT/bin:$PATH"

# Keep session state in a private per-user directory.  Compute the fallback
# before the user-namespace re-exec below so an unmapped uid inside the
# namespace cannot change the path.
if [ -z "${CDE_RUNTIME_DIR:-}" ]; then
    if [ -n "${XDG_RUNTIME_DIR:-}" ]; then
        CDE_RUNTIME_DIR="$XDG_RUNTIME_DIR/cde-wayland"
    else
        CDE_RUNTIME_DIR="/tmp/cde-wayland-$(id -u)"
    fi
fi
export CDE_RUNTIME_DIR

require_cmd river
command -v cow >/dev/null 2>&1 || die "cow not found; run build/build-cow.sh"
[ -x "$CDE_PREFIX/bin/dtwm" ] || warn \
    "dtwm not installed (the CDE panel): run build/build-cde.sh panel"

# ---------------------------------------------------------------------------
# ToolTalk: a portmapper is required.  Prefer a running rpcbind; otherwise run
# our own tt-portmapper inside an unprivileged user+network namespace (where
# binding port 111 is allowed).
# ---------------------------------------------------------------------------
portmapper_ok() { rpcinfo -T tcp 127.0.0.1 >/dev/null 2>&1; }
PM_PID=""

# ToolTalk's ttsession binds a privileged RPC port (~912) and registers over an
# abstract portmapper socket.  A normal user can do neither, so the reliable
# setup is an unprivileged user+network namespace with our own tt-portmapper.
# Prefer it whenever the tools exist and we are not already root/inside the
# namespace: a system rpcbind being reachable is *not* enough, because ttsession
# still has to bind its own port.  Set CDE_NO_NS=1 to force the direct path.
ns_feasible() {
    [ "${CDE_SESSION_NS:-0}" != 1 ] && [ "${CDE_NO_NS:-0}" != 1 ] &&
    [ "$(id -u)" -ne 0 ] &&
    command -v unshare >/dev/null 2>&1 &&
    [ -x "$CDE_PREFIX/bin/tt-portmapper" ]
}

if ns_feasible; then
    log "re-running in an unprivileged user+network namespace (ToolTalk portmapper)"
    _args=(--nested)
    [ "$NESTED" = 1 ] || _args=()
    exec env CDE_SESSION_NS=1 CDE_NESTED="$NESTED" \
        unshare --user --map-root-user --net -- \
        bash -c 'ip link set lo up 2>/dev/null || true; exec "$0" "$@"' \
        "$0" "${_args[@]}"
fi

if [ "${CDE_SESSION_NS:-0}" != 1 ] && ! portmapper_ok; then
    warn "no portmapper reachable: the Front Panel will not launch applications."
    warn "Start rpcbind (sudo systemctl start rpcbind) or build build/build-tools.sh."
fi

# Create/validate the session state directory now (also when no portmapper is
# started in this process).
if [ -L "$CDE_RUNTIME_DIR" ]; then
    die "runtime state directory is a symlink: $CDE_RUNTIME_DIR"
fi
mkdir -p -m 0700 "$CDE_RUNTIME_DIR" 2>/dev/null ||     die "cannot create runtime state directory: $CDE_RUNTIME_DIR"
if [ "$(stat -c '%u' -- "$CDE_RUNTIME_DIR" 2>/dev/null)" != "$(id -u)" ]; then
    die "runtime state directory is not owned by uid $(id -u): $CDE_RUNTIME_DIR"
fi
chmod 0700 "$CDE_RUNTIME_DIR" 2>/dev/null || \
    die "cannot secure runtime state directory: $CDE_RUNTIME_DIR"

if [ "${CDE_SESSION_NS:-0}" = 1 ]; then
    _pm_dir="$CDE_RUNTIME_DIR"
    "$CDE_PREFIX/bin/tt-portmapper" >"$_pm_dir/tt-portmapper.log" 2>&1 &
    PM_PID=$!
    printf '%s\n' "$PM_PID" >"$_pm_dir/tt-portmapper.pid" 2>/dev/null || true
    sleep 1
fi
cleanup() { [ -n "$PM_PID" ] && kill "$PM_PID" 2>/dev/null || true; }
trap cleanup EXIT

# ---------------------------------------------------------------------------
# Session configuration.
# ---------------------------------------------------------------------------
conf_home="${XDG_CONFIG_HOME:-$HOME/.config}/cde-wayland"
log "installing session config into $conf_home"
mkdir -p "$conf_home/cow" "$conf_home/river"
cp "$PROJECT_ROOT/config/cow.conf"        "$conf_home/cow/cow.conf"
cp "$PROJECT_ROOT/config/after-start.sh"  "$conf_home/cow/after-start.sh"
cp "$PROJECT_ROOT/config/river-init"      "$conf_home/river/init"
chmod +x "$conf_home/cow/after-start.sh" "$conf_home/river/init"

install -d "$CDE_PREFIX/share/cde-wayland"
cp "$PROJECT_ROOT/config/cde-env.sh"      "$CDE_PREFIX/share/cde-wayland/cde-env.sh"
cp "$PROJECT_ROOT/config/cde-session.sh"  "$CDE_PREFIX/share/cde-wayland/cde-session.sh"
chmod +x "$CDE_PREFIX/share/cde-wayland/cde-session.sh"

# The session's resource file is CDE's own default session resources followed by
# ours, so CDE's Motif tuning (thin shadows, etched-in menus, default buttons,
# toggle visuals, ...) applies while our font and per-application settings win
# where they overlap: in Xrm the later entry wins, and ours are instance
# resources where CDE's are class resources.
install_session_resources() {
    _dst="$1"
    install -d "$(dirname "$_dst")"
    if [ -f "$CDE_ROOT/config/C/sys.resources" ]; then
        cat "$CDE_ROOT/config/C/sys.resources" >"$_dst"
    else
        : >"$_dst"
    fi
    cat "$PROJECT_ROOT/config/Xresources" >>"$_dst"
    chmod 0644 "$_dst"
}
install_session_resources "$CDE_PREFIX/share/cde-wayland/Xresources"

# The shim (xlib-wayland) reads this session resource file independently of
# XENVIRONMENT, so clients started without the CDE environment still get CDE's
# fontsets (DtTerm's *userFont) and app-defaults.  Without it, DtTerm falls back
# to a single core font and draws only a quarter of each multibyte string.
install_session_resources "$conf_home/xlib-wayland/Xresources"

# The shim falls back to ~/.config/xlib-wayland/Xresources when XDG_CONFIG_HOME
# is not set (a client started outside the session, a diagnostic run).  Keep
# that copy in step as well: an old one from before the *Background/*Foreground
# fallback was dropped still carried those hand-picked colours, and because they
# are more specific than the relayed palette's bare *background they won in Xrm
# and painted the client with them instead of the palette.
install_session_resources "${HOME:-/nonexistent}/.config/xlib-wayland/Xresources"

export XDG_CONFIG_HOME="$conf_home"

# In nested mode River is a client of the outer compositor, but the session's
# own clients - and the ToolTalk daemon below, which auto-starts ptype
# processes such as `dtpad -server` - must talk to *River*, not to the outer
# compositor.  It is the same environment variable, so remember the outer
# display, point the session tree at the socket River will create, and hand
# River the outer one.
RIVER_DISPLAY=""	# the display River itself connects to (empty: DRM backend)
if [ "$NESTED" = 1 ]; then
    log "nested mode: River on the wlroots Wayland backend"
    export WLR_BACKENDS=wayland WLR_LIBINPUT_NO_DEVICES=1
    RIVER_DISPLAY="${WAYLAND_DISPLAY:-wayland-0}"
    _rt="${XDG_RUNTIME_DIR:-/tmp}"
    _n=0
    while [ -e "$_rt/wayland-$_n" ]; do _n=$((_n + 1)); done
    export WAYLAND_DISPLAY="wayland-$_n"
    log "session display: $WAYLAND_DISPLAY (River connects to $RIVER_DISPLAY)"
fi

# Our clients never connect to Xwayland: the shim ignores DISPLAY and speaks
# Wayland directly.  River may still start Xwayland for other tools, so we only
# disable it in the unprivileged namespace, where it cannot create its socket.
#
# Start the whole session inside a ToolTalk process-tree session.  ToolTalk
# advertises its session address through an X property, which cannot work here
# (the shim gives every client its own private X server); `ttsession -c`
# instead exports TT_SESSION (and the start token) to the process tree, so
# every CDE client joins the session directly.  This is what makes the
# ToolTalk-based apps (File Manager, Mailer, ...) work.
command -v ttsession >/dev/null 2>&1 || \
    die "ttsession not found; run build/install-panel-data.sh"

if [ -n "$RIVER_DISPLAY" ]; then
    # River reaches the outer compositor; ttsession itself (and everything it
    # auto-starts) keeps $WAYLAND_DISPLAY, which is River's socket.
    TT_ARGS=( -a unix -c env "WAYLAND_DISPLAY=$RIVER_DISPLAY" river )
else
    TT_ARGS=( -a unix -c river )
fi
if [ "${CDE_SESSION_NS:-0}" = 1 ]; then
    TT_ARGS+=( -no-xwayland )
fi
TT_ARGS+=( -c "$conf_home/river/init" )

log "starting River under a ToolTalk session (init: $conf_home/river/init)"
# The shim only relays shared properties when XLIB_WAYLAND_SHARE_PROPERTIES names
# them, and only reads the session resource file when XENVIRONMENT points at it.
# ttsession inherits this environment, and so does everything it starts on its
# own -- in particular the ToolTalk ptype servers such as `dtpad -server`, which
# is what actually opens those windows (the `dtpad` we launch just messages it).
# Without these two variables those clients build a resource database with no
# *background from the colour server and paint Motif's default grey, while a
# client launched directly with the full environment is palette-coloured.
# cde-env.sh sets both for the clients we launch ourselves; set them for the
# ToolTalk tree too.
export XLIB_WAYLAND_SHARE_PROPERTIES="${XLIB_WAYLAND_SHARE_PROPERTIES-_DT_SM_,RESOURCE_MANAGER}"
if [ -z "${XENVIRONMENT:-}" ] && [ -f "$CDE_PREFIX/share/cde-wayland/Xresources" ]; then
    export XENVIRONMENT="$CDE_PREFIX/share/cde-wayland/Xresources"
fi

# A fresh session starts with auto-repeat on and a clean atom table; the shim
# shares both through XDG_RUNTIME_DIR, so stale state from a previous session
# would otherwise leak in.
if [ -n "${XDG_RUNTIME_DIR:-}" ]; then
    rm -f "$XDG_RUNTIME_DIR/xlib-wayland-keyboard" "$XDG_RUNTIME_DIR/xlib-wayland-atoms"
fi
printf '%s\n' "$$" >"$CDE_RUNTIME_DIR/session.pid" 2>/dev/null || true
exec ttsession "${TT_ARGS[@]}"
