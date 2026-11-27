#!/system/bin/sh
# Hotspot VPN Share - late-start service entry (KernelSU / Magisk / APatch)
MODDIR=${0%/*}
setsid sh "$MODDIR/watchdog.sh" >/dev/null 2>&1 &
