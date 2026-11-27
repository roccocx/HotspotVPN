#!/system/bin/sh
# Hotspot VPN Share - watchdog
# Polls the hotspot state and lets the core script apply/remove rules on
# transitions. Also self-heals while active: if the system re-attaches
# the BPF tethering programs or a rule disappears, the next tick fixes it.

MODDIR=${0%/*}
RUNDIR="$MODDIR/run"
PIDFILE="$RUNDIR/watchdog.pid"

mkdir -p "$RUNDIR"

# singleton (verify the pid really is a watchdog: the pidfile survives
# reboots, and a stale pid may have been reused by another process)
if [ -f "$PIDFILE" ]; then
    oldpid=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$oldpid" ] && [ -r "/proc/$oldpid/cmdline" ] && \
       grep -aq "watchdog.sh" "/proc/$oldpid/cmdline" 2>/dev/null; then
        exit 0
    fi
fi
echo $$ > "$PIDFILE"

while true; do
    sh "$MODDIR/hotspot-vpn.sh" tick
    sleep 3
done
