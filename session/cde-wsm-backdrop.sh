#!/bin/sh
# cde-wsm-backdrop — apply a backdrop chosen in the Style Manager (dtstyle).
#
# dtstyle's Backdrop module calls _DtWsmChangeBackdrop(), which appends a
# CHANGE_BACKDROP request to the WM window's _DT_WM_REQUEST property.  That
# property lives in the client's private X server and cannot reach dtwm, so the
# DtSvc overlay (patches/dtsvc-backdrop.patch) also runs this helper with the
# chosen backdrop path.  It sets CoW's output background and records the choice
# per workspace, so cde-wsm-desk restores it when the workspace is shown again.
#
# Usage: cde-wsm-backdrop PATH
set -u

path="${1:-}"
[ -n "$path" ] || exit 0

if [ -n "${CDE_RUNTIME_DIR:-}" ]; then
    state_dir="$CDE_RUNTIME_DIR"
elif [ -n "${XDG_RUNTIME_DIR:-}" ]; then
    state_dir="$XDG_RUNTIME_DIR/cde-wayland"
else
    state_dir="/tmp/cde-wayland-$(id -u)"
fi
mkdir -p -m 0700 "$state_dir" 2>/dev/null || true
# Diagnostic: record what dtstyle asked for when CDE_DEBUG=1.
if [ "${CDE_DEBUG:-0}" = 1 ]; then
    printf '%s\n' "$path" >> "$state_dir/backdrop.calls" 2>/dev/null || true
fi

# dtstyle passes just the bitmap name (no directory, often no extension);
# resolve it against the backdrop directories, preferring the PNG that
# install-panel-data.sh generates (some CDE XPMs use a '\' colour symbol that
# CoW cannot parse).
if [ ! -f "$path" ]; then
    base="$path"
    found=""
    for d in "${CDE_ROOT:-/usr/dt}/backdrops" "$HOME/.dt/backdrops"; do
        for ext in .png .xpm .pm .svg; do
            if [ -f "$d/$base$ext" ]; then found="$d/$base$ext"; break 2; fi
        done
        if [ -f "$d/$base" ]; then found="$d/$base"; break; fi
    done
    [ -n "$found" ] && path="$found"
fi

idx=$(sed -n 's/^current=//p' "$state_dir/workspace" 2>/dev/null)
idx="${idx:-0}"

command -v moocow >/dev/null 2>&1 || exit 0

# CDE's .pm backdrops are XPM; install-panel-data.sh keeps a .png copy
# alongside each (CoW cannot parse the XPMs that use a '\' colour symbol).
case "$path" in
    *.pm|*.xpm)
        for _p in "${path%.*}.png" "$path"; do
            [ -f "$_p" ] && { path="$_p"; break; }
        done ;;
esac

case "$path" in
    *NoBackdrop*)
        moocow background image none >/dev/null 2>&1 ;;
    *)
        if [ -f "$path" ]; then
            moocow background image "$path" >/dev/null 2>&1
        else
            exit 0
        fi ;;
esac

printf '%s\n' "$path" > "$state_dir/backdrop.$idx"
