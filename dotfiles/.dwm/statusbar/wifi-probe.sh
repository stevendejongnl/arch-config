#!/bin/bash

# Wifi health probe. Runs in the background (started from ~/.dwm/autostart.sh), pings the default gateway
# once a second and keeps the last WINDOW results. Writes one line to $XDG_RUNTIME_DIR/wifi-health:
#   <level> <loss percent> <average round trip in ms>
# level is ok, slow or bad. network.sh reads that file; it must not ping itself, because the status bar
# runs it every second. The gateway is the first hop, so this measures the wifi link and not the internet.

WINDOW=10
SLOW_LOSS_PERCENT=10
BAD_LOSS_PERCENT=30
SLOW_RTT_MS=60
BAD_RTT_MS=200

STATE_FILE="${XDG_RUNTIME_DIR:-/tmp}/wifi-health"
SAMPLES=()

wifi_gateway() {
    ip route show default 2>/dev/null | awk '/default/ && /dev (wl|wlan)/ {for (i = 1; i <= NF; i++) if ($i == "via") {print $(i + 1); exit}}'
}

# Prints the round trip time in ms, or "x" when the gateway did not answer within one second.
ping_once() {
    local reply
    reply=$(ping -n -c1 -W1 "$1" 2>/dev/null | sed -n 's/.*time=\([0-9.]*\) ms.*/\1/p')
    echo "${reply:-x}"
}

add_sample() {
    SAMPLES+=("$1")
    [ "${#SAMPLES[@]}" -gt "$WINDOW" ] && SAMPLES=("${SAMPLES[@]:1}")
    return 0
}

# Prints "<loss percent> <average ms>" for the samples in the window.
summarize_samples() {
    printf '%s\n' "${SAMPLES[@]}" | awk '
        $1 == "x" { lost++; next }
        { total += $1; answered++ }
        END {
            count = lost + answered
            average = answered ? total / answered : 0
            printf "%d %d\n", count ? lost * 100 / count : 0, average
        }'
}

# Prints ok, slow or bad for a loss percentage and an average round trip time.
classify() {
    local loss=$1 average=$2
    if [ "$loss" -ge "$BAD_LOSS_PERCENT" ] || [ "$average" -ge "$BAD_RTT_MS" ]; then
        echo bad
    elif [ "$loss" -ge "$SLOW_LOSS_PERCENT" ] || [ "$average" -ge "$SLOW_RTT_MS" ]; then
        echo slow
    else
        echo ok
    fi
}

write_state() {
    local loss average
    read -r loss average <<<"$(summarize_samples)"
    echo "$(classify "$loss" "$average") $loss $average" >"$STATE_FILE.tmp"
    mv "$STATE_FILE.tmp" "$STATE_FILE"
}

probe_forever() {
    local gateway
    while true; do
        gateway=$(wifi_gateway)
        if [ -z "$gateway" ]; then
            rm -f "$STATE_FILE"
            SAMPLES=()
        else
            add_sample "$(ping_once "$gateway")"
            write_state
        fi
        sleep 1
    done
}

# Source the file to use the functions in tests without starting the loop.
[ "${BASH_SOURCE[0]}" = "$0" ] && probe_forever
