# ================================================================
#  Qtile Config — Black & Purple Theme
#  Deps: qtile, python-psutil, rofi, alacritty, picom, feh, pactl,
#        xdotool, maim
#  Blocks marked [laptop] are kept or dropped by install.sh
# ================================================================

import os
import re
import subprocess
from libqtile import bar, layout, widget, hook
from libqtile.config import Click, Drag, Group, Key, Match, Screen
from libqtile.lazy import lazy

# ── Palette ──────────────────────────────────────────────────────
BG        = "#0a0a0a"
BG_ALT    = "#130020"
BG_PANEL  = "#0f0018"
FG        = "#e2d9f3"
FG_DIM    = "#9b7ec8"
PURPLE    = "#9b30ff"
PURPLE_D  = "#4b0082"
PURPLE_G  = "#bf5fff"
PURPLE_S  = "#c084fc"
INACTIVE  = "#1e1e2e"
URGENT    = "#ff4466"
OK        = "#50fa7b"
MUTED     = "#3a3050"

# ── Modifier ─────────────────────────────────────────────────────
mod = "mod4"

# Session helper: lock screen, tray applets, wallpaper, ...
SESSION = os.path.expanduser("~/.config/dev-setup/session")

# ── Keybindings ──────────────────────────────────────────────────
keys = [
    # Focus
    Key([mod], "h",     lazy.layout.left(),  desc="Focus left"),
    Key([mod], "j",     lazy.layout.down(),  desc="Focus down"),
    Key([mod], "k",     lazy.layout.up(),    desc="Focus up"),
    Key([mod], "l",     lazy.layout.right(), desc="Focus right"),
    Key([mod], "Left",  lazy.layout.left()),
    Key([mod], "Down",  lazy.layout.down()),
    Key([mod], "Up",    lazy.layout.up()),
    Key([mod], "Right", lazy.layout.right()),

    # Move
    Key([mod, "shift"], "h",     lazy.layout.shuffle_left()),
    Key([mod, "shift"], "j",     lazy.layout.shuffle_down()),
    Key([mod, "shift"], "k",     lazy.layout.shuffle_up()),
    Key([mod, "shift"], "l",     lazy.layout.shuffle_right()),
    Key([mod, "shift"], "Left",  lazy.layout.shuffle_left()),
    Key([mod, "shift"], "Down",  lazy.layout.shuffle_down()),
    Key([mod, "shift"], "Up",    lazy.layout.shuffle_up()),
    Key([mod, "shift"], "Right", lazy.layout.shuffle_right()),

    # Resize
    Key([mod, "control"], "h", lazy.layout.grow_left()),
    Key([mod, "control"], "j", lazy.layout.grow_down()),
    Key([mod, "control"], "k", lazy.layout.grow_up()),
    Key([mod, "control"], "l", lazy.layout.grow_right()),
    Key([mod, "control"], "n", lazy.layout.normalize()),

    # Layout
    Key([mod], "space",          lazy.next_layout()),
    Key([mod], "f",              lazy.window.toggle_fullscreen()),
    Key([mod, "shift"], "space", lazy.window.toggle_floating()),
    Key([mod], "m",              lazy.layout.maximize()),

    # Apps
    Key([mod], "Return", lazy.spawn("alacritty")),
    Key([mod], "d",      lazy.spawn(f"{SESSION} menu")),
    Key([mod], "Tab",    lazy.spawn(f"{SESSION} menu window")),

    # Kill
    Key([mod, "shift"], "q", lazy.window.kill()),

    # Lock screen
    Key([mod, "shift"], "x", lazy.spawn([SESSION, "lock"])),

    # Reload / quit
    Key([mod, "shift"], "r", lazy.reload_config()),
    Key([mod, "shift"], "e", lazy.shutdown()),

    # Volume
    Key([], "XF86AudioRaiseVolume", lazy.spawn("pactl set-sink-volume @DEFAULT_SINK@ +5%")),
    Key([], "XF86AudioLowerVolume", lazy.spawn("pactl set-sink-volume @DEFAULT_SINK@ -5%")),
    Key([], "XF86AudioMute",        lazy.spawn("pactl set-sink-mute @DEFAULT_SINK@ toggle")),
    Key([], "XF86AudioMicMute",     lazy.spawn("pactl set-source-mute @DEFAULT_SOURCE@ toggle")),
    Key([], "XF86AudioPlay",        lazy.spawn("playerctl play-pause")),
    Key([], "XF86AudioNext",        lazy.spawn("playerctl next")),
    Key([], "XF86AudioPrev",        lazy.spawn("playerctl previous")),

    # [laptop]
    # Brightness
    Key([], "XF86MonBrightnessUp",   lazy.spawn("brightnessctl set +5%")),
    Key([], "XF86MonBrightnessDown", lazy.spawn("brightnessctl set 5%-")),

    # [/laptop]
    # Screenshots
    Key([], "Print", lazy.spawn(
        'bash -c "maim \\"$HOME/Pictures/$(date +%Y%m%d_%H%M%S).png\\" && notify-send \\"Screenshot saved\\""')),
    Key([mod], "Print", lazy.spawn(
        'bash -c "maim --window $(xdotool getactivewindow) \\"$HOME/Pictures/$(date +%Y%m%d_%H%M%S).png\\""')),
    Key(["shift"], "Print", lazy.spawn(
        'bash -c "maim --select \\"$HOME/Pictures/$(date +%Y%m%d_%H%M%S).png\\""')),
]

# ── Mouse ─────────────────────────────────────────────────────────
mouse = [
    Drag([mod],  "Button1", lazy.window.set_position_floating(), start=lazy.window.get_position()),
    Drag([mod],  "Button3", lazy.window.set_size_floating(),     start=lazy.window.get_size()),
    Click([mod], "Button2", lazy.window.bring_to_front()),
]

# ── Groups (workspaces) ───────────────────────────────────────────
groups = [Group(str(i)) for i in range(1, 11)]

for i, g in enumerate(groups):
    key = str((i + 1) % 10)
    keys.extend([
        Key([mod],          key, lazy.group[g.name].toscreen()),
        Key([mod, "shift"], key, lazy.window.togroup(g.name, switch_group=True)),
    ])

# ── Layouts ───────────────────────────────────────────────────────
_lkw = dict(
    border_width  = 2,
    border_focus  = PURPLE,
    border_normal = INACTIVE,
    margin        = 8,
)

layouts = [
    layout.Columns(**_lkw),
    layout.MonadTall(**_lkw),
    layout.MonadWide(**_lkw),
    layout.Max(),
    layout.Floating(border_focus=PURPLE, border_normal=INACTIVE, border_width=2),
]

# ── Widget helpers ────────────────────────────────────────────────
widget_defaults = dict(
    font       = "monospace",
    # [scaled]
    fontsize   = 12,
    padding    = 4,
    # [/scaled]
    foreground = FG,
    background = BG_PANEL,
)
extension_defaults = widget_defaults.copy()


def _sep():
    return widget.TextBox(text=" | ", foreground=PURPLE_D, padding=0)


def _icon(ch):
    return widget.TextBox(text=ch + " ", foreground=PURPLE_G, padding=2)


def _layout_icon():
    # Versions before 0.33 have a separate widget for this
    if hasattr(widget, "CurrentLayoutIcon"):
        return widget.CurrentLayoutIcon(scale=0.7)
    return widget.CurrentLayout(mode="icon", scale=0.7)


# Icons as \u escapes (code points from Symbols Nerd Font / Font Awesome),
# because editors like to drop the characters themselves
CLOCK, CPU, MEMORY, VOLUME = "\uf017", "\uf2db", "\uf0c9", "\uf028"
# [laptop]
BATTERY, CHARGING, PLUG = "\uf240", "\uf0e7", "\uf1e6"


def _battery_name():
    """The laptop's own battery. Wireless mice and headsets report one too."""
    base = "/sys/class/power_supply"

    def read(name, item):
        try:
            with open(os.path.join(base, name, item)) as f:
                return f.read().strip()
        except OSError:
            return ""

    for name in sorted(os.listdir(base)) if os.path.isdir(base) else []:
        if read(name, "type") == "Battery" and read(name, "scope") != "Device":
            return name
    return None


def _battery():
    name = _battery_name()
    if name is None:
        return []
    return [
        widget.Battery(
            battery           = name,
            format            = "{char} {percent:2.0%}",
            charge_char       = CHARGING,
            discharge_char    = BATTERY,
            full_char         = PLUG,
            not_charging_char = PLUG,
            unknown_char      = BATTERY,
            show_short_text   = False,
            foreground        = FG,
            low_foreground    = URGENT,
            low_percentage    = 0.2,
            update_interval   = 30,
        ),
        _sep(),
    ]
# [/laptop]


# ── Screens ───────────────────────────────────────────────────────
screens = [
    Screen(
        top=bar.Bar(
            [
                widget.GroupBox(
                    background              = BG_PANEL,
                    foreground              = FG,
                    active                  = FG,
                    inactive                = MUTED,
                    highlight_method        = "block",
                    block_highlight_text_color = FG,
                    this_current_screen_border = PURPLE_D,
                    this_screen_border      = PURPLE_D,
                    urgent_alert_method     = "block",
                    urgent_border           = URGENT,
                    rounded                 = False,
                    # [scaled]
                    padding                 = 6,
                    margin_x                = 0,
                    font                    = "monospace",
                    fontsize                = 12,
                    # [/scaled]
                    borderwidth             = 2,
                    use_mouse_wheel         = False,
                ),
                _sep(),
                widget.WindowName(foreground=FG_DIM, max_chars=50),
                widget.Spacer(),
                _icon(CLOCK),
                # [scaled]
                widget.Clock(format="%H:%M", foreground=PURPLE_G, fontsize=13),
                # [/scaled]
                widget.Spacer(length=6),
                _sep(),
                _icon(CPU), widget.CPU(format="{load_percent:2.0f}%", foreground=FG, update_interval=2),
                _sep(),
                _icon(MEMORY), widget.Memory(format="{MemPercent:2.0f}%", foreground=FG, update_interval=3),
                _sep(),
                _icon(VOLUME), widget.Volume(
                    foreground          = FG,
                    get_volume_command  = "pactl get-sink-volume @DEFAULT_SINK@",
                    check_mute_command  = "pactl get-sink-mute @DEFAULT_SINK@",
                    check_mute_string   = "yes",
                    volume_up_command   = "pactl set-sink-volume @DEFAULT_SINK@ +5%",
                    volume_down_command = "pactl set-sink-volume @DEFAULT_SINK@ -5%",
                    mute_command        = "pactl set-sink-mute @DEFAULT_SINK@ toggle",
                    volume_app          = "pavucontrol",
                ),
                _sep(),
                # [laptop]
                *_battery(),
                # [/laptop]
                # [scaled]
                widget.Systray(background=BG_PANEL, icon_size=20, padding=4),
                # [/scaled]
                widget.Spacer(length=4),
                _layout_icon(),
            ],
            # [scaled]
            28,
            # [/scaled]
            background   = BG_PANEL,
            border_width = [0, 0, 2, 0],
            border_color = [BG_PANEL, BG_PANEL, PURPLE_D, BG_PANEL],
        ),
    ),
]

# ── Floating rules ────────────────────────────────────────────────
floating_layout = layout.Floating(
    float_rules=[
        *layout.Floating.default_float_rules,
        Match(wm_class=re.compile(r"(?i)(.*pavucontrol|lxappearance)$")),
        Match(title="Picture-in-Picture"),
    ],
    border_focus  = PURPLE,
    border_normal = INACTIVE,
    border_width  = 2,
)

# ── General settings ──────────────────────────────────────────────
dgroups_key_binder         = None
dgroups_app_rules          = []
follow_mouse_focus         = True
bring_front_click          = False
cursor_warp                = False
auto_fullscreen            = True
focus_on_window_activation = "smart"
reconfigure_screens        = True
auto_minimize              = True
wl_input_rules             = None
wmname                     = "LG3D"

# ── Autostart ─────────────────────────────────────────────────────
@hook.subscribe.startup_once
def autostart():
    # Compositor, notifications, tray applets, screen lock and wallpaper.
    # Place a wallpaper at ~/.config/qtile/wallpaper.jpg (or .png) to use it.
    subprocess.Popen([SESSION, "start", "qtile"])
