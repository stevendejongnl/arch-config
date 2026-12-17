#!/usr/bin/env python3
"""Claude usage chip for the dwm status bar: "✦ CS 54% · PH 94%" (work and personal account).

A profile with stale data is greyed out in its own chip. Each number is the worse of the 5 hour and weekly window. The popup with the details is the
Claude tab of dwm-popup.py. The data is the cache of claude-usage-collect, no network here.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from popup import claude_data as cd  # noqa: E402

# status bar chip escapes of dwm: grey, yellow, orange, red
BADGE_GREY, BADGE_YELLOW, BADGE_ORANGE, BADGE_RED = "\x0e", "\x02", "\x03", "\x05"
CLICK_BYTE = "\x14"  # statuscmd byte 20, handled in click.sh
ICON = "\uf0e7"  # Nerd Font bolt, the icon of the Claude tab


def bar():
    live, stale, worst = [], [], None
    for profile, label, _name, _accent in cd.PROFILES:
        data = cd.load(profile)
        if not data:
            continue
        w = cd.summarize(data)
        pct = max(w["session"]["pct"], w["week"]["pct"])
        text = f"{label} {round(pct)}%"
        if cd.health(data)[0]:
            live.append(text)
            worst = pct if worst is None else max(worst, pct)
        else:
            stale.append(text)  # old data is greyed out in its own chip, without an age
    if not live and not stale:
        return
    chips = []
    if live:
        chips.append(f"{CLICK_BYTE}{level_badge(worst)} {ICON} {' \u00b7 '.join(live)} \x01 ")
    if stale:
        icon = "" if live else f" {ICON}"
        chips.append(f"{CLICK_BYTE}{BADGE_GREY}{icon} {' \u00b7 '.join(stale)} \x01 ")
    sys.stdout.write("".join(chips))


def level_badge(pct):
    if pct >= 95:
        return BADGE_RED
    if pct >= 80:
        return BADGE_ORANGE
    if pct >= 60:
        return BADGE_YELLOW
    return BADGE_GREY


if __name__ == "__main__":
    if sys.argv[1:] == ["bar"]:
        bar()
    else:
        sys.exit(__doc__)
