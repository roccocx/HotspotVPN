#!/system/bin/sh
# Hotspot VPN Share - core logic
# Routes hotspot (tethering) client traffic into the phone's VPN TUN.
# All parameters (AP interface, subnet, TUN interface/table) are detected
# at runtime; nothing device-specific is hardcoded.
#
# Subcommands: apply | remove | tick | status
#   apply   detect parameters and install rules (idempotent)
#   remove  uninstall rules using the recorded state
#   tick    one watchdog pass: apply when hotspot is on, remove when off
#   status  print key=value status lines (used by the WebUI)

MODDIR=${0%/*}
RUNDIR="$MODDIR/run"
STATE="$RUNDIR/state"
CONFIG="$MODDIR/config.conf"
RULE_PRIO=20900

mkdir -p "$RUNDIR"

# ---- config -------------------------------------------------------------
ENABLED=1
IPV6_MODE=drop
[ -f "$CONFIG" ] && . "$CONFIG"

# ---- detection ----------------------------------------------------------

# The system's own tethering rule ("iif <ap> lookup <upstream>") is the
# most reliable signal that an interface is the active hotspot AP.
detect_ap() {
    for iface in /sys/class/net/*; do
        iface=${iface##*/}
        case "$iface" in
            wlan*|ap*|swlan*|rndis*) ;;
            *) continue ;;
        esac
        ip -4 addr show dev "$iface" 2>/dev/null | grep -q "inet " || continue
        if ip rule list 2>/dev/null | grep -q "iif $iface lookup"; then
            echo "$iface"
            return 0
        fi
    done
    return 1
}

# Echo the AP interface's IPv4 network in CIDR form, e.g. 10.156.87.0/24
detect_subnet() {
    cidr=$(ip -4 addr show dev "$1" 2>/dev/null | awk '/inet /{print $2; exit}')
    [ -n "$cidr" ] || return 1
    addr=${cidr%/*}
    pfx=${cidr#*/}
    o1=${addr%%.*}; rest=${addr#*.}
    o2=${rest%%.*}; rest=${rest#*.}
    o3=${rest%%.*}; o4=${rest#*.}
    ipnum=$(( (o1 << 24) | (o2 << 16) | (o3 << 8) | o4 ))
    if [ "$pfx" -eq 0 ]; then mask=0; else mask=$(( 0xFFFFFFFF << (32 - pfx) )); fi
    net=$(( ipnum & mask ))
    echo "$(( (net >> 24) & 255 )).$(( (net >> 16) & 255 )).$(( (net >> 8) & 255 )).$(( net & 255 ))/$pfx"
}

# The VPN's TUN interface: a tun* interface whose routing table (Android
# names per-network tables after the interface) holds a default route.
detect_tun() {
    for iface in /sys/class/net/*; do
        iface=${iface##*/}
        case "$iface" in
            tun*) ;;
            *) continue ;;
        esac
        if ip route show table "$iface" 2>/dev/null | grep -q "^default"; then
            echo "$iface"
            return 0
        fi
    done
    t=$(ip route show table all 2>/dev/null | awk '/^default dev tun/{print $3; exit}')
    [ -n "$t" ] && { echo "$t"; return 0; }
    return 1
}

# ---- BPF tethering fast path --------------------------------------------
# Android 12+ forwards tethered traffic in TC/eBPF programs attached to
# the AP interface ingress (prog_offload_schedcls_tether_upstream*).
# Those packets never reach the IP routing stack, so routing rules alone
# cannot capture them. Detaching the programs makes the traffic fall
# back to the classic path. The system re-attaches them the next time
# the hotspot starts; the watchdog re-detaches while the feature is on.

bpf_present() {
    tc filter show dev "$1" ingress 2>/dev/null | grep -q tether
}

detach_bpf() {
    ap=$1
    prefs=$(tc filter show dev "$ap" ingress 2>/dev/null | awk '
        /filter protocol/ { pref=""; for (i=1; i<=NF; i++) if ($i == "pref") pref=$(i+1) }
        /tether/          { if (pref != "") print pref }
    ' | sort -u)
    for p in $prefs; do
        tc filter del dev "$ap" ingress pref "$p" 2>/dev/null
    done
}

# ---- apply / remove ------------------------------------------------------

apply() {
    ap=$(detect_ap) || return 1
    tun=$(detect_tun) || return 1
    subnet=$(detect_subnet "$ap") || return 1
    [ -n "$subnet" ] || return 1

    detach_bpf "$ap"

    ip rule list 2>/dev/null | grep -q "iif $ap lookup $tun" || \
        ip rule add iif "$ap" lookup "$tun" priority $RULE_PRIO 2>/dev/null

    iptables -w -C FORWARD -i "$ap" -o "$tun" -j ACCEPT 2>/dev/null || \
        iptables -w -I FORWARD 1 -i "$ap" -o "$tun" -j ACCEPT
    iptables -w -C FORWARD -i "$tun" -o "$ap" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null || \
        iptables -w -I FORWARD 1 -i "$tun" -o "$ap" -m state --state RELATED,ESTABLISHED -j ACCEPT
    iptables -w -t nat -C POSTROUTING -s "$subnet" -o "$tun" -j MASQUERADE 2>/dev/null || \
        iptables -w -t nat -A POSTROUTING -s "$subnet" -o "$tun" -j MASQUERADE

    if [ "$IPV6_MODE" = "drop" ]; then
        ip6tables -w -C FORWARD -i "$ap" -j DROP 2>/dev/null || \
            ip6tables -w -I FORWARD 1 -i "$ap" -j DROP
    fi

    printf 'AP=%s\nTUN=%s\nSUBNET=%s\n' "$ap" "$tun" "$subnet" > "$STATE"
    return 0
}

remove() {
    [ -f "$STATE" ] || return 0
    AP=""; TUN=""; SUBNET=""
    . "$STATE"
    [ -n "$AP" ] && [ -n "$TUN" ] || { rm -f "$STATE"; return 0; }

    ip rule del iif "$AP" lookup "$TUN" priority $RULE_PRIO 2>/dev/null
    iptables -w -D FORWARD -i "$AP" -o "$TUN" -j ACCEPT 2>/dev/null
    iptables -w -D FORWARD -i "$TUN" -o "$AP" -m state --state RELATED,ESTABLISHED -j ACCEPT 2>/dev/null
    [ -n "$SUBNET" ] && iptables -w -t nat -D POSTROUTING -s "$SUBNET" -o "$TUN" -j MASQUERADE 2>/dev/null
    ip6tables -w -D FORWARD -i "$AP" -j DROP 2>/dev/null
    rm -f "$STATE"
    return 0
}

# ---- watchdog tick --------------------------------------------------------

tick() {
    if [ "$ENABLED" != "1" ]; then
        [ -f "$STATE" ] && remove
        return 0
    fi
    if detect_ap >/dev/null 2>&1; then
        apply
    else
        [ -f "$STATE" ] && remove
    fi
    return 0
}

# ---- status ---------------------------------------------------------------

status() {
    echo "enabled=$ENABLED"
    echo "ipv6_mode=$IPV6_MODE"
    ap=$(detect_ap) || ap=""
    if [ -n "$ap" ]; then
        echo "hotspot=on"
        echo "ap=$ap"
        echo "subnet=$(detect_subnet "$ap")"
        if bpf_present "$ap"; then echo "bpf=attached"; else echo "bpf=detached"; fi
    else
        echo "hotspot=off"
    fi
    tun=$(detect_tun) || tun=""
    [ -n "$tun" ] && echo "tun=$tun" || echo "tun=none"
    if [ -f "$STATE" ]; then
        echo "applied=yes"
        cat "$STATE" | sed 's/^/state_/'
    else
        echo "applied=no"
    fi
}

case "$1" in
    apply)  apply ;;
    remove) remove ;;
    tick)   tick ;;
    status) status ;;
    *) echo "usage: $0 {apply|remove|tick|status}" >&2; exit 1 ;;
esac
