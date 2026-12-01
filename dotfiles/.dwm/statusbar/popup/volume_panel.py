"""Volume tab: the outputs, the microphones and the playing apps, each with a volume slider and a mute button.
The default output and microphone are marked as active, a click on another one makes it the default.
A Bluetooth headset also gets a button that switches between music quality and calls (the microphone)."""
import json
import shutil
import subprocess
import time

from gi.repository import GLib, Gtk

from .theme import MARKUP, MUTED, button, clear, label, margins, run_async

REFRESH_SECONDS = 1
SET_DELAY_MS = 60  # a drag fires many changes a second: send the last value once per delay
HOLD_SECONDS = 1.5  # after a change by hand, the reading of the sound server must not move the slider back
SECTION_TITLES = {"sink": "OUTPUT", "source": "MICROPHONE", "stream": "APPS"}
VOLUME_COMMANDS = {"sink": "set-sink-volume", "source": "set-source-volume", "stream": "set-sink-input-volume"}
MUTE_COMMANDS = {"sink": "set-sink-mute", "source": "set-source-mute", "stream": "set-sink-input-mute"}
DEFAULT_COMMANDS = {"sink": "set-default-sink", "source": "set-default-source"}
GLYPH_MICROPHONE, GLYPH_HEADPHONES, GLYPH_DISPLAY, GLYPH_SPEAKER = "\uf130", "\uf025", "\uf26c", "\uf028"
GLYPH_MUTED, GLYPH_LOUD = "\uf026", "\uf028"  # volume-off and volume-up
MUSIC_PROFILE, CALLS_PROFILE = "a2dp-sink", "headset-head-unit"


def pactl(*arguments):
    return subprocess.run(["pactl", *arguments], capture_output=True, text=True, timeout=5, check=True).stdout


def pactl_json(*arguments):
    return json.loads(pactl("-f", "json", *arguments))


def percent_of(volume):
    """The loudest channel as a percentage of the normal level (65536 is 100 percent)."""
    return round(max(channel["value"] for channel in volume.values()) * 100 / 65536) if volume else 0


def glyph_for(kind, properties, port_name):
    if kind == "source":
        return GLYPH_MICROPHONE
    if properties.get("device.form_factor") in ("headphone", "headset", "hands-free") or "headphones" in port_name:
        return GLYPH_HEADPHONES
    if "hdmi" in port_name:
        return GLYPH_DISPLAY
    return GLYPH_SPEAKER


def active_port(device):
    return next((port for port in device.get("ports", []) if port["name"] == device.get("active_port")), None)


def card_profiles(cards):
    """The active profile of each card, found by the object id that its sinks and sources carry as device.id."""
    return {card["properties"].get("object.id"): card for card in cards}


def device_item(kind, device, default_name, cards):
    properties = device["properties"]
    port = active_port(device)
    port_name = port["name"] if port else ""
    card = cards.get(properties.get("device.id"))
    bluetooth = properties.get("device.bus") == "bluetooth"
    title = device["description"] if bluetooth or not port else port["description"]
    detail = device["description"] if not bluetooth and port else "Bluetooth"
    profile = card["active_profile"] if bluetooth and card else None
    if profile:
        detail = "Bluetooth  ·  " + ("Calls, microphone on" if profile.startswith(CALLS_PROFILE) else "Music quality")
    return {
        "kind": kind, "id": device["name"], "title": title, "detail": detail,
        "glyph": glyph_for(kind, properties, port_name), "percent": percent_of(device["volume"]),
        "muted": device["mute"], "default": device["name"] == default_name,
        "card": card["name"] if profile else None, "profile": profile,
        "hidden": bool(port) and port["availability"] == "not available" and device["name"] != default_name,
    }


def stream_item(stream):
    properties = stream["properties"]
    return {
        "kind": "stream", "id": str(stream["index"]), "title": properties.get("application.name", "Unknown app"),
        "detail": properties.get("media.name", ""), "glyph": GLYPH_SPEAKER, "percent": percent_of(stream["volume"]),
        "muted": stream["mute"], "default": False, "card": None, "profile": None, "hidden": False,
    }


def load_items():
    info = pactl_json("info")
    cards = card_profiles(pactl_json("list", "cards"))
    sinks = [device_item("sink", sink, info["default_sink_name"], cards) for sink in pactl_json("list", "sinks")]
    sources = [device_item("source", source, info["default_source_name"], cards)
               for source in pactl_json("list", "sources") if not source["monitor_source"]]
    streams = [stream_item(stream) for stream in pactl_json("list", "sink-inputs")]
    return [item for item in sinks + sources + streams if not item["hidden"]]


def link_button(text, on_click):
    """A flat text button under a device name."""
    flat = button(text, "dismiss", on_click)
    flat.get_style_context().remove_class("action")
    flat.set_halign(Gtk.Align.START)
    return flat


def set_volume(item, percent):
    pactl(VOLUME_COMMANDS[item["kind"]], item["id"], f"{percent}%")


def toggle_mute(item):
    pactl(MUTE_COMMANDS[item["kind"]], item["id"], "toggle")


def make_default(item):
    command = DEFAULT_COMMANDS.get(item["kind"])
    if command:
        pactl(command, item["id"])


def switch_profile(item):
    wanted = MUSIC_PROFILE if item["profile"].startswith(CALLS_PROFILE) else CALLS_PROFILE
    pactl("set-card-profile", item["card"], wanted)


class DeviceRow(Gtk.Box):
    """One output, microphone or app: glyph, name, slider, level and mute button."""

    def __init__(self, item, refresh):
        super().__init__(spacing=12)
        self.item = item
        self.refresh = refresh
        self.dragging = False
        self.pending = None
        self.timer = None
        self.holding_until = 0.0
        self.get_style_context().add_class("row-now" if item["default"] else "row")

        self.glyph = label(item["glyph"], "apptile", 0.5)
        self.glyph.set_valign(Gtk.Align.CENTER)
        self.scale = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
        self.scale.set_draw_value(False)
        self.scale.set_hexpand(True)
        self.scale.set_valign(Gtk.Align.CENTER)
        self.scale.connect("button-press-event", self.on_press)
        self.scale.connect("button-release-event", self.on_release)
        self.scale.connect("value-changed", self.on_changed)
        self.level = label("", "amount", 1.0)
        self.level.set_size_request(46, -1)
        self.mute = button("", None, self.on_mute)
        self.mute.get_style_context().add_class("dismiss")
        self.mute.get_style_context().remove_class("action")

        self.pack_start(self.glyph, False, False, 0)
        self.pack_start(self.text_column(), False, False, 0)
        self.pack_start(self.scale, True, True, 0)
        self.pack_start(self.level, False, False, 0)
        self.pack_start(self.mute, False, False, 0)
        self.update(item)

    def text_column(self):
        column = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2, valign=Gtk.Align.CENTER)
        column.set_size_request(250, -1)
        self.title = label(self.item["title"], "rowname", ellipsize=True)
        self.detail = label(self.item["detail"], "muted", ellipsize=True)
        for text in (self.title, self.detail):
            text.set_max_width_chars(30)  # a long device name shortens instead of widening the column
        column.pack_start(self.title, False, False, 0)
        column.pack_start(self.detail, False, False, 0)
        if self.item["profile"]:
            column.pack_start(self.profile_button(), False, False, 0)
        if self.item["kind"] in DEFAULT_COMMANDS and not self.item["default"]:
            column.pack_start(link_button("Use this one", self.on_make_default), False, False, 0)
        column.set_halign(Gtk.Align.START)
        return column

    def profile_button(self):
        calls = self.item["profile"].startswith(CALLS_PROFILE)
        text = "Switch to music quality" if calls else "Switch to calls (microphone)"
        return link_button(text, self.on_switch_profile)

    def update(self, item):
        self.item = item
        self.level.set_text(f"{item['percent']}%")
        self.mute.set_label(GLYPH_MUTED if item["muted"] else GLYPH_LOUD)
        style = self.scale.get_style_context()
        style.add_class("mutedscale") if item["muted"] else style.remove_class("mutedscale")
        if self.dragging or time.monotonic() < self.holding_until:
            return
        self.scale.handler_block_by_func(self.on_changed)
        self.scale.set_value(item["percent"])
        self.scale.handler_unblock_by_func(self.on_changed)

    def on_press(self, *_):
        self.dragging = True
        return False

    def on_release(self, *_):
        self.dragging = False
        return False

    def on_changed(self, scale):
        self.pending = round(scale.get_value())
        self.holding_until = time.monotonic() + HOLD_SECONDS
        self.level.set_text(f"{self.pending}%")
        if self.timer is None:
            self.timer = GLib.timeout_add(SET_DELAY_MS, self.send_volume)

    def send_volume(self):
        self.timer = None
        run_async(lambda: set_volume(self.item, self.pending), lambda _done: None)
        return False

    def on_mute(self):
        run_async(lambda: toggle_mute(self.item), lambda _done: self.refresh())

    def on_make_default(self):
        run_async(lambda: make_default(self.item), lambda _done: self.refresh())

    def on_switch_profile(self):
        run_async(lambda: switch_profile(self.item), lambda _done: self.refresh())


class VolumePanel(Gtk.Box):
    name = "volume"
    title = "Volume"

    def __init__(self):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=0, valign=Gtk.Align.START)
        self.visible = False
        self.items = None
        self.busy = False
        self.since_refresh = 0
        self.signature = None
        self.rows = {}
        self.heading = label("Sound", "name")
        self.summary = label("", "muted")
        titles = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=2)
        titles.pack_start(self.heading, False, False, 0)
        titles.pack_start(self.summary, False, False, 0)
        head = Gtk.Box()
        head.pack_start(titles, True, True, 0)
        head.get_style_context().add_class("head")
        self.list = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        self.pack_start(head, False, False, 0)
        self.pack_start(self.list, False, False, 0)

    @staticmethod
    def available():
        return shutil.which("pactl") is not None

    def load(self):
        return load_items()

    def refresh(self):
        if self.busy:
            return
        self.busy = True
        self.since_refresh = 0

        def done(items):
            self.busy = False
            if items is not None:
                self.apply(items)

        run_async(self.load, done)

    def tick(self, seconds):
        self.since_refresh += seconds
        if self.items is None or (self.visible and self.since_refresh >= REFRESH_SECONDS):
            self.refresh()

    def hint(self):
        default = next((item for item in self.items or [] if item["kind"] == "sink" and item["default"]), None)
        return f"{default['percent']}%" if default else ""

    def apply(self, items):
        self.items = items
        self.summary.set_markup(self.summary_text(items))
        signature = tuple((item["kind"], item["id"], item["title"], item["detail"], item["default"]) for item in items)
        if signature != self.signature:
            self.signature = signature
            self.rebuild(items)
            return
        for item in items:
            self.rows[(item["kind"], item["id"])].update(item)

    def summary_text(self, items):
        labels = {"sink": "Output", "source": "Microphone"}
        active = [f"{labels[item['kind']]}: {item['title']}" for item in items if item["default"]]
        return MARKUP.format(c=MUTED, t="  ·  ".join(active).replace("&", "&amp;"))

    def rebuild(self, items):
        clear(self.list)
        self.rows = {}
        for kind, title in SECTION_TITLES.items():
            section_items = [item for item in items if item["kind"] == kind]
            if section_items:
                self.add_section(title, section_items)
        if not items:
            self.list.pack_start(margins(label("No sound devices found", "muted"), 30, 30, 20, 20), False, False, 0)
        self.list.show_all()

    def add_section(self, title, section_items):
        self.list.pack_start(margins(label(title, "section"), 14, 4, 20, 20), False, False, 0)
        for item in section_items:
            row = DeviceRow(item, self.refresh)
            self.rows[(item["kind"], item["id"])] = row
            self.list.pack_start(row, False, False, 0)
