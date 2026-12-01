#!/bin/sh

# Volume chip: a speaker glyph and the level of the default output. Yellow chip while it is muted.
# A crossed microphone follows it while the default microphone is muted.
# A click opens the Volume tab of the popup (see click.sh). Reads wpctl only, the status bar runs this every second.

SPEAKER_LOW=$(printf '\xef\x80\xa7')    # Nerd Font volume-down (U+F027), used below 50 percent
SPEAKER_HIGH=$(printf '\xef\x80\xa8')   # Nerd Font volume-up (U+F028)
SPEAKER_MUTED=$(printf '\xef\x80\xa6')  # Nerd Font volume-off (U+F026), with the yellow chip
MICROPHONE_OFF=$(printf '\xef\x84\xb1') # Nerd Font microphone-slash (U+F131)
CLICK=$(printf '\x1a')                  # statuscmd byte: click opens the Volume tab (see click.sh)
BADGE=$(printf '\x0e')                  # grey chip
BADGE_MUTED=$(printf '\x02')            # yellow chip
RESET=$(printf '\x01')

command -v wpctl >/dev/null 2>&1 || exit 0

output=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null) || exit 0
percent=$(printf '%s' "$output" | awk '{printf "%d", $2 * 100 + 0.5}')

icon=$SPEAKER_HIGH
[ "$percent" -lt 50 ] && icon=$SPEAKER_LOW
badge=$BADGE
case "$output" in
    *MUTED*) icon=$SPEAKER_MUTED; badge=$BADGE_MUTED ;;
esac

microphone=""
case "$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null)" in
    *MUTED*) microphone=" $MICROPHONE_OFF" ;;
esac

printf '%s%s %s %d%%%s %s ' "$CLICK" "$badge" "$icon" "$percent" "$microphone" "$RESET"
