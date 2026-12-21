#! /bin/bash

# Hover dock + Super+Tab switcher (guarded: only one copy)
pgrep -f dwm-dock.py >/dev/null || nohup python3 -I "$HOME/workspace/builds/suckless/dwm-dock/dwm-dock.py" > /tmp/dwm-dock.log 2>&1 &

# Skip on dwm restart — session file only exists during restoreafterrestart
[ -f /tmp/dwm-session ] && exit 0

"$HOME/.config/systemd/user/scripts/autorandr-prompt.sh" &

# The case and mouse lights forget their colour at power off: set the saved case colour again
python3 -I "$HOME/.dwm/statusbar/popup/case_color.py" apply &

# sleep 5
gsettings set org.gnome.desktop.interface color-scheme prefer-dark &  # locked dark (modules/dark-mode.yaml)
# Re-apply the last used wallpaper. The picker (wallpaper.service) opens once, 5 minutes after boot.
"$HOME/.local/share/wallpaper-picker/bin/wallpaper.sh" --reapply &
systemctl --user start autostart.target &

watch-screenshots &

# Start statusbar updater loop. autostart runs again on every dwm restart, so the lock keeps it to one loop.
nohup flock -n "$XDG_RUNTIME_DIR/dwm-statusbar.lock" bash -c 'while true; do xsetroot -name "$($HOME/.dwm/statusbar/statusbar.sh)"; sleep 1; done' > /tmp/statusbar.log 2>&1 &

# Wifi health probe for the wifi chip in the status bar (see network.sh). The lock keeps it to one copy.
nohup flock -n "$XDG_RUNTIME_DIR/wifi-probe.lock" "$HOME/.dwm/statusbar/wifi-probe.sh" > /tmp/wifi-probe.log 2>&1 &
