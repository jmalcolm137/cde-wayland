#!/bin/sh
# cde-cow-colours — give CoW the CDE palette's colours for its own chrome.
#
# CoW draws the window frames, the window/workspace menus and the minimized
# icons, but it is a Wayland compositor and not an X client, so it cannot read
# the palette dtsession's colour server publishes.  cde-palette-colours reads
# that palette the way CDE's own dtwm does (the active, inactive and primary
# pixel sets behind XmeGetPixelData) and prints the colours; this hands them to
# CoW, so the whole desktop follows a palette change instead of keeping the
# hand-picked colours in config/cow.conf.
#
#   frames : active set for the focused window, inactive set for the rest
#   menus  : the client colours, with the active set for menu titles
#
# Run by cde-session.sh once the palette is up, and by cde-palette-watch.sh
# whenever it changes.
set -u
: "${CDE_ROOT:=/usr/dt}"
export PATH="$CDE_ROOT/bin:${CDE_PREFIX:+$CDE_PREFIX/bin:}$PATH"

command -v moocow >/dev/null 2>&1 || exit 0
command -v cde-palette-colours >/dev/null 2>&1 || exit 0

# Parse the known KEY=#rrggbb lines directly instead of eval'ing the output.
active_bg=""; active_fg=""; inactive_bg=""; inactive_fg="";
primary_bg=""; primary_fg=""
while IFS='=' read -r key value; do
    case "$value" in
        '#'[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
        *) continue ;;
    esac
    case "$key" in
        active_bg)   active_bg="$value" ;;
        active_fg)   active_fg="$value" ;;
        inactive_bg) inactive_bg="$value" ;;
        inactive_fg) inactive_fg="$value" ;;
        primary_bg)  primary_bg="$value" ;;
        primary_fg)  primary_fg="$value" ;;
    esac
done <<EOF
$(cde-palette-colours 2>/dev/null)
EOF
[ -n "$active_bg" ] && [ -n "$active_fg" ] && \
    [ -n "$inactive_bg" ] && [ -n "$inactive_fg" ] && \
    [ -n "$primary_bg" ] && [ -n "$primary_fg" ] || exit 0

# Convert #rrggbb -> 0xrrggbb in-process (no subshell forks).
abg="0x${active_bg#\#}"
afg="0x${active_fg#\#}"
ibg="0x${inactive_bg#\#}"
ifg="0x${inactive_fg#\#}"
pbg="0x${primary_bg#\#}"
pfg="0x${primary_fg#\#}"

# Frames and minimized icons.
moocow decor -d default titlebar.active_colour   "$abg" >/dev/null 2>&1
moocow decor -d default titlebar.fg_active       "$afg" >/dev/null 2>&1
moocow decor -d default titlebar.inactive_colour "$ibg" >/dev/null 2>&1
moocow decor -d default titlebar.fg_inactive     "$ifg" >/dev/null 2>&1
moocow decor -d default border.colour            "$abg" >/dev/null 2>&1
moocow decor -d default icon.background          "$abg" >/dev/null 2>&1
moocow decor -d default icon.foreground          "$afg" >/dev/null 2>&1
moocow decor -d default icon.active.background   "$abg" >/dev/null 2>&1
moocow decor -d default icon.active.foreground   "$afg" >/dev/null 2>&1
moocow decor -a default >/dev/null 2>&1

# Menus: the client colours, with the active set for titles and the inactive set
# for the separators and disabled entries.
moocow menu-style bg             "$pbg" >/dev/null 2>&1
moocow menu-style fg             "$pfg" >/dev/null 2>&1
moocow menu-style title.bg       "$abg" >/dev/null 2>&1
moocow menu-style title.fg       "$afg" >/dev/null 2>&1
moocow menu-style border.colour  "$abg" >/dev/null 2>&1
moocow menu-style separator      "$ibg" >/dev/null 2>&1
moocow menu-style disabled       "$ibg" >/dev/null 2>&1
# Explicitly leave the side strip off: it is drawn only when it has a colour,
# and it is 24px wide (side.width), so giving it one makes every menu wider.
moocow menu-style side.colour    none   >/dev/null 2>&1
