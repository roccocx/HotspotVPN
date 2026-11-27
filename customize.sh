#!/system/bin/sh
# Hotspot VPN Share - install script
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/hotspot-vpn.sh" 0 0 0755
set_perm "$MODPATH/watchdog.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
ui_print "- Hotspot VPN Share installed"
ui_print "- Open the module WebUI to toggle it; it activates automatically"
ui_print "  whenever the hotspot is on."
