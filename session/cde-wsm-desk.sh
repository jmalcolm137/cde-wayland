#!/bin/sh
# cde-wsm-desk — bridge a CDE Workspace Manager desk change to CoW.
#
# dtwm changes its active workspace in ChangeToWorkspace(); this is run from
# there to make CoW show the matching desk, record the workspace state that the
# shim publishes on its synthetic WM window, and apply the workspace's backdrop
# (see docs/WORKSPACE-MANAGER.md).
#
# Usage: cde-wsm-desk INDEX [NAMES]
#   INDEX  zero-based desk index
#   NAMES  comma-separated workspace names (optional)
set -u

idx="${1:-0}"
names="${2:-ws0,ws1,ws2,ws3}"
# INDEX is also used as a filename suffix for the per-workspace backdrop
# choice and passed to moocow; accept only a small decimal index.
case "$idx" in
    ''|*[!0-9]*) idx=0 ;;
esac
[ "${#idx}" -le 6 ] || idx=0
if [ -n "${CDE_RUNTIME_DIR:-}" ]; then
    state_dir="$CDE_RUNTIME_DIR"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
    state_dir="$XDG_RUNTIME_DIR/cde-wayland"
else
    state_dir="/tmp/cde-wayland-$(id -u)"
fi
mkdir -p "$state_dir" 2>/dev/null || true
chmod 0700 "$state_dir" 2>/dev/null || true
_tmp="$state_dir/.workspace.$$"
if printf 'names=%s\ncurrent=%s\n' "$names" "$idx" >"$_tmp" 2>/dev/null; then
    mv -f "$_tmp" "$state_dir/workspace" 2>/dev/null || rm -f "$_tmp"
fi

_has_moocow=0
command -v moocow >/dev/null 2>&1 && _has_moocow=1

# Switch CoW's desk, if CoW is running and reachable.
if [ "$_has_moocow" = 1 ]; then
    moocow desk -d "$idx" >/dev/null 2>&1 || true
fi

# Apply this workspace's backdrop.  A backdrop chosen in the Style Manager for
# this workspace (recorded by cde-wsm-backdrop) wins over the configured default
# (config/backdrops.conf: INDEX COLOUR [IMAGE]).
if [ "$_has_moocow" = 1 ]; then
    _chosen="$state_dir/backdrop.$idx"
    if [ -f "$_chosen" ]; then
        _p=$(cat "$_chosen" 2>/dev/null)
        case "$_p" in
            *NoBackdrop*)
                moocow background image none >/dev/null 2>&1 ;;
            *)
                [ -f "$_p" ] && moocow background image "$_p" >/dev/null 2>&1 ;;
        esac
    else
        _conf="${CDE_ROOT:-/usr/dt}/config/backdrops.conf"
        if [ -f "$_conf" ]; then
            colour=""
            image=""
            while read -r _i _c _img _; do
                case "$_i" in
                    ''|'#'*) continue ;;
                esac
                if [ "$_i" = "$idx" ]; then
                    colour="$_c"
                    image="$_img"
                    break
                fi
            done < "$_conf"
            # Allow the configured path to be relative to the CDE root.
            case "$image" in
                '$CDE_ROOT'*) image="${CDE_ROOT:-/usr/dt}${image#\$CDE_ROOT}" ;;
            esac
            [ -n "$colour" ] && moocow background colour "$colour" >/dev/null 2>&1
            if [ -n "$image" ]; then
                moocow background image "$image" >/dev/null 2>&1
            elif [ -n "$colour" ]; then
                # Clear the image so a previous workspace's does not persist.
                moocow background image none >/dev/null 2>&1
            fi
        fi
    fi
fi
