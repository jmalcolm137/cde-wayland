#!/bin/sh
# cde-restart-dtwm — restart the CDE Front Panel (dtwm).
#
# The root menu's "Restart Workspace Manager..." item.  dtwm is normally started
# by cde-session.sh and is not supervised, so kill it and start it again with
# the same options the session uses.  Installed as $CDE_ROOT/bin/cde-restart-dtwm
# and run by CoW in the session environment.
set -u
: "${CDE_ROOT:=/usr/dt}"
export PATH="$CDE_ROOT/bin:$PATH"

# Scope signals to this session so a nested test session never restarts the
# outer desktop's dtwm.
_sid="$(ps -o sid= -p $$ 2>/dev/null | tr -d '[:space:]')"
case "$_sid" in
    ''|0*|*[!0-9]*) _sid="" ;;
esac
[ "${#_sid}" -le 7 ] || _sid=""

# dtwm handles SIGTERM for session save, so ask politely and then force it.
if [ -n "$_sid" ]; then
    pkill -x dtwm -s "$_sid" 2>/dev/null
    for _ in 1 2 3 4 5 6; do
        pgrep -x dtwm -s "$_sid" >/dev/null 2>&1 || break
        sleep 0.5
    done
    pkill -9 -x dtwm -s "$_sid" 2>/dev/null
else
    pkill -x dtwm 2>/dev/null
    for _ in 1 2 3 4 5 6; do
        pgrep -x dtwm >/dev/null 2>&1 || break
        sleep 0.5
    done
    pkill -9 -x dtwm 2>/dev/null
fi
sleep 1
# Detach so dtwm outlives this helper.
CDE_NO_WM_INFO=1 setsid dtwm -xrm '*useFrontPanel: True' >/dev/null 2>&1 &
