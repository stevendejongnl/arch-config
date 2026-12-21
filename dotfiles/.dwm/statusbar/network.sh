#!/bin/sh

# Network chips: wifi signal strength while on wifi, and the VPN that is connected (home or work).
# Reads /proc and /sys only, because the status bar runs this every second.
# A click on a VPN chip stops that VPN (see click.sh). Home VPN = WireGuard interface wg-home or wg-home2, work VPN = OpenVPN tun interface (see ~/.local/bin/vpn).

WIFI=$(printf '\xef\x87\xab')       # Nerd Font wifi (U+F1EB)
LOCK=$(printf '\xef\x80\xa3')       # Nerd Font lock (U+F023)
BADGE=$(printf '\x0e')              # grey chip
RESET=$(printf '\x01')
CLICK_HOME=$(printf '\x18')       # statuscmd byte: click runs `vpn home stop`
CLICK_WORK=$(printf '\x19')       # statuscmd byte: click runs `vpn work stop`

# wifi health from wifi-probe.sh: "<level> <loss percent> <average ms>". A file older than 10 seconds means the probe died, so it is ignored.
HEALTH_FILE="${XDG_RUNTIME_DIR:-/tmp}/wifi-health"
BADGE_SLOW=$(printf '\x02')         # yellow chip
BADGE_BAD=$(printf '\x05')          # red chip

# Prints the badge byte and the extra text for the chip: nothing extra while the link is fine.
wifi_health() {
    BADGE_NOW=$BADGE
    HEALTH_TEXT=""
    [ -f "$HEALTH_FILE" ] || return 0
    [ $(( $(date +%s) - $(stat -c %Y "$HEALTH_FILE") )) -le 10 ] || return 0
    read -r level loss average < "$HEALTH_FILE"
    case "$level" in
        slow) BADGE_NOW=$BADGE_SLOW ;;
        bad) BADGE_NOW=$BADGE_BAD ;;
        *) return 0 ;;
    esac
    if [ "$loss" -gt 0 ]; then
        HEALTH_TEXT=" ${loss}% lost"
    else
        HEALTH_TEXT=" ${average}ms"
    fi
}

# wifi: first wireless interface that is up; link quality is out of 70
while read -r iface rest; do
    iface=${iface%:}
    [ -d "/sys/class/net/$iface/wireless" ] || continue
    [ "$(cat "/sys/class/net/$iface/operstate" 2>/dev/null)" = up ] || continue
    quality=$(echo "$rest" | awk '{print int($2)}')
    percent=$((quality * 100 / 70))
    [ "$percent" -gt 100 ] && percent=100
    wifi_health
    printf '%s %s %d%%%s %s ' "$BADGE_NOW" "$WIFI" "$percent" "$HEALTH_TEXT" "$RESET"
    break
done <<WIRELESS
$(tail -n +3 /proc/net/wireless 2>/dev/null)
WIRELESS

# vpn
if [ -d /sys/class/net/wg-home ] || [ -d /sys/class/net/wg-home2 ]; then
    printf '%s%s %s home %s ' "$CLICK_HOME" "$BADGE" "$LOCK" "$RESET"
fi
if ls -d /sys/class/net/tun* >/dev/null 2>&1; then
    printf '%s%s %s work %s ' "$CLICK_WORK" "$BADGE" "$LOCK" "$RESET"
fi
exit 0
