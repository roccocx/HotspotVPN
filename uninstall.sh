#!/system/bin/sh
# Hotspot VPN Share - uninstall: stop the watchdog and remove all rules.
MODDIR=${0%/*}
PIDFILE="$MODDIR/run/watchdog.pid"
if [ -f "$PIDFILE" ]; then
    kill "$(cat "$PIDFILE" 2>/dev/null)" 2>/dev/null
fi
sh "$MODDIR/hotspot-vpn.sh" remove 2>/dev/null
