#!/bin/sh
# ================================================================
#  Session helper for the bare window managers
#  Deployed to ~/.config/dev-setup/session. Every WM config calls it, so
#  locking, tray applets, idle handling and wallpaper live in one place.
#  (KDE, XFCE and Cinnamon bring their own versions of all this.)
#
#    session start <wm>      compositor, notifications, tray applets, ...
#    session bar             Waybar; the old one goes when Sway reloads
#    session notifications   whatever shows notifications in this desktop
#    session wallpaper <wm>  ~/.config/<wm>/wallpaper.{jpg,png}, else black
#    session menu [window]   the app launcher, or the list of open windows
#    session lock            lock the screen now
#    session idle-suspend    suspend, but only when running on battery
#    session battery         "82%", "82%+" while charging, or nothing
#    session sound           PipeWire, on systems without systemd
#    session dwm-status      status text loop for dwm's bar
# ================================================================

# Seconds without input before the screen locks, then switches off
# [laptop]
LOCK_AFTER=300
SCREEN_OFF_AFTER=600
# [/laptop]
# [desktop]
LOCK_AFTER=900
SCREEN_OFF_AFTER=1200
# [/desktop]

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
SELF="$CONFIG/dev-setup/session"

have()    { command -v "$1" >/dev/null 2>&1; }

# Someone else may be logged in as well, so only look at our own programs.
# The small pgrep of busybox can't tell them apart.
mine=""
pgrep --version >/dev/null 2>&1 && mine="-u $(id -u)"
# shellcheck disable=SC2086  # an empty $mine must vanish
find_mine() { pgrep $mine "$@" >/dev/null 2>&1; }
running()   { find_mine -x "$1"; }

# Start a program in the background unless it is missing or already running.
once() {
    have "$1" || return 0
    running "$1" && return 0
    "$@" >/dev/null 2>&1 &
}

on_wayland() { [ -n "${WAYLAND_DISPLAY:-}" ]; }

# In a virtual machine the processor usually has to do the graphics card's work
in_vm() { grep -qsw hypervisor /proc/cpuinfo; }

# True while the graphical session that started us is still there.
session_alive() {
    if on_wayland; then
        case "$WAYLAND_DISPLAY" in
            /*) [ -S "$WAYLAND_DISPLAY" ] ;;
            *)  [ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/$WAYLAND_DISPLAY" ] ;;
        esac
    else
        xset q >/dev/null 2>&1
    fi
}

# ── Battery ──────────────────────────────────────────────────────
# Mice and headsets also show up as batteries; those have scope "Device".
battery_dir() {
    for d in /sys/class/power_supply/*; do
        [ "$(cat "$d/type" 2>/dev/null)" = "Battery" ] || continue
        [ "$(cat "$d/scope" 2>/dev/null)" = "Device" ] && continue
        [ -r "$d/capacity" ] || continue
        echo "$d"
        return 0
    done
    return 1
}

on_battery() {
    bat="$(battery_dir)" || return 1
    [ "$(cat "$bat/status" 2>/dev/null)" = "Discharging" ]
}

battery() {
    bat="$(battery_dir)" || return 0
    level="$(cat "$bat/capacity")"
    case "$(cat "$bat/status" 2>/dev/null)" in
        Charging) echo "${level}%+" ;;
        *)        echo "${level}%" ;;
    esac
}

# One notification at 15% and another at 5%; both re-arm once charging.
battery_watch() {
    warned=100
    while session_alive; do
        if on_battery; then
            level="$(cat "$bat/capacity" 2>/dev/null || echo 100)"
            for limit in 5 15; do
                if [ "$level" -le "$limit" ] && [ "$warned" -gt "$limit" ]; then
                    notify-send -u critical "Battery low" "${level}% left. Plug in the charger."
                    warned="$limit"
                    break
                fi
            done
        else
            warned=100
        fi
        sleep 60
    done
}

# ── Lock / suspend ───────────────────────────────────────────────
lock() {
    if ! on_wayland; then
        # --nofork: xss-lock needs to see when the screen is unlocked again
        exec i3lock --nofork --color=0a0a0a
    elif [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && have hyprlock; then
        running hyprlock && return 0
        # It waits for a picture of the screen that it can fade in from. Where
        # that can't be had, as in virtual machines, it would stay black.
        case "$(hyprlock --help 2>&1)" in
            *--immediate-render*) exec hyprlock --immediate-render ;;
        esac
        exec hyprlock
    else
        running swaylock || exec swaylock -f -c 0a0a0a \
            --indicator-radius 80 --ring-color 9b30ff --key-hl-color bf5fff \
            --inside-color 130020 --text-color e2d9f3 --separator-color 00000000
    fi
}

# Hyprland without hypridle, as on Alpine. The rest is like in hypridle.conf.
swayidle_for_hyprland() {
    off="hyprctl dispatch dpms off" on="hyprctl dispatch dpms on"
    if [ -e "$CONFIG/hypr/hyprland.lua" ]; then
        off="hyprctl dispatch 'hl.dsp.dpms({action = \"off\"})'" on="hyprctl dispatch 'hl.dsp.dpms({action = \"on\"})'"
    fi
    set -- timeout "$LOCK_AFTER" "$SELF lock" timeout "$SCREEN_OFF_AFTER" "$off" resume "$on" before-sleep "$SELF lock"
    # [laptop]
    set -- "$@" timeout 1200 "$SELF idle-suspend"
    # [/laptop]
    once swayidle -w "$@"
}

# Without xss-lock: nobody gets in by opening the lid of a laptop
sleep_watch() {
    dbus-monitor --system "type='signal',member='PrepareForSleep'" 2>/dev/null | while read -r line; do
        session_alive || exit 0
        case "$line" in *"boolean true"*) "$SELF" lock & ;; esac
    done
}

# RHEL has no xautolock either. Then the screen locks as soon as it goes dark.
dark_watch() {
    while state="$(xset q 2>/dev/null)"; do
        case "$state" in
            *"Monitor is On"*) ;;
            *"Monitor is "*) running i3lock || "$SELF" lock ;;
        esac
        sleep 5
    done
}

idle_suspend() {
    on_battery || return 0
    if [ -d /run/systemd/system ]; then systemctl suspend
    elif have loginctl; then loginctl suspend
    fi
}

# ── Wallpaper ────────────────────────────────────────────────────
wallpaper() {
    image=""
    for f in "$CONFIG/$1/wallpaper.jpg" "$CONFIG/$1/wallpaper.png"; do
        [ -f "$f" ] && { image="$f"; break; }
    done
    if [ -n "${SWAYSOCK:-}" ]; then
        # sway runs swaybg itself and forgets this on a config reload, which
        # is why the sway config calls us through exec_always
        if [ -n "$image" ]; then swaymsg "output * bg \"$image\" fill" >/dev/null
        else swaymsg "output * bg #0a0a0a solid_color" >/dev/null
        fi
    elif on_wayland; then
        have swaybg || return 0
        pkill -x swaybg 2>/dev/null
        if [ -n "$image" ]; then swaybg -m fill -i "$image" >/dev/null 2>&1 &
        else swaybg -c '#0a0a0a' >/dev/null 2>&1 &
        fi
    elif [ -n "$image" ] && have feh; then
        feh --no-fehbg --bg-fill "$image"
    elif have xsetroot; then
        xsetroot -solid '#0a0a0a'
    fi
}

# ── Launcher ─────────────────────────────────────────────────────
menu() {
    # RHEL has no rofi
    have rofi || exec dmenu_run -nb '#0a0a0a' -nf '#e2d9f3' -sb '#4b0082' -sf '#e2d9f3'
    set -- -show "$1" -theme "$CONFIG/rofi/launcher.rasi"
    # rofi ignores the setting that makes other X11 programs larger
    dpi=""
    on_wayland || ! have xrdb ||
        dpi="$(xrdb -query 2>/dev/null | sed -n 's/^Xft\.dpi:[^0-9]*\([0-9]*\).*/\1/p')"
    [ -z "$dpi" ] || set -- "$@" -dpi "$dpi"
    exec rofi "$@"
}

# ── Startup ──────────────────────────────────────────────────────
# The message bus of the session: notifications, tray icons and screen sharing
# all need it. systemd starts one for every user, and on X11 the first program
# that wants one does it. Wayland without systemd is on its own. Programs look
# for the bus in exactly this place.
bus_answers() {
    dbus-send --session --print-reply --dest=org.freedesktop.DBus / org.freedesktop.DBus.GetId >/dev/null 2>&1
}

start_bus() {
    [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] && have dbus-daemon || return 0
    on_wayland || ! have dbus-launch || return 0
    DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
    export DBUS_SESSION_BUS_ADDRESS
    # The bar gets here at the same moment as the rest, and there must be only one
    lock="$XDG_RUNTIME_DIR/dev-setup-bus"
    for _ in 1 2 3 4 5; do
        bus_answers && return 0
        mkdir "$lock" 2>/dev/null && break
        sleep 1
    done
    if ! bus_answers; then
        rm -f "$XDG_RUNTIME_DIR/bus"        # left over from a session that crashed
        bus="$(dbus-daemon --session --address="$DBUS_SESSION_BUS_ADDRESS" --nopidfile --fork --print-pid)"
        { while session_alive; do sleep 30; done; kill "$bus"; } >/dev/null 2>&1 &
    fi
    rmdir "$lock" 2>/dev/null
}

# dunst, mako and the desktops all offer themselves to D-Bus for showing
# notifications, and it takes whichever it finds first: dunst in KDE, or mako
# on X11, where it can't run. So D-Bus asks here (see notifications.service).
notifier_of_desktop() {
    for name in $desktop; do
        for dir in $(printf '%s' "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}" | tr ':' ' '); do
            for file in "$dir"/dbus-1/services/*"$name"*; do
                grep -qsx 'Name=org.freedesktop.Notifications' "$file" || continue
                sed -n 's/^Exec=//p' "$file"
                return
            done
        done
    done
}

notifications() {
    desktop="$(printf '%s' "${XDG_CURRENT_DESKTOP:-}" | tr ':' ' ' | tr '[:upper:]' '[:lower:]')"
    running awesome && desktop=awesome
    case " $desktop " in
        "  " | *" i3 "* | *" sway "* | *" hyprland "* | *" bspwm "* | *" qtile "* | *" fluxbox "* | *" dwm "*)
            if on_wayland && session_alive && have mako; then exec mako; fi
            ;;
        *)
            command="$(notifier_of_desktop)"
            [ -z "$command" ] || exec sh -c "exec $command"
            # It does that itself as soon as it is up
            for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
                dbus-send --session --print-reply --dest=org.freedesktop.DBus / org.freedesktop.DBus.GetNameOwner \
                    string:org.freedesktop.Notifications >/dev/null 2>&1 && exit 0
                sleep 1
            done
            ;;
    esac
    exec dunst
}

bar() {
    start_bus
    file="${XDG_RUNTIME_DIR:-/tmp}/dev-setup-bar"
    old="$(cat "$file" 2>/dev/null)"
    [ -z "$old" ] || ! grep -qs waybar "/proc/$old/cmdline" || kill "$old"
    echo "$$" >"$file"
    exec waybar "$@"
}

# Our own loops, each only once
watch() { { find_mine -f "dev-setup/session $1-watch" || exec "$SELF" "$1-watch"; } >/dev/null 2>&1 & }

# The dialog that asks for your password when an app needs admin rights.
# Every distro keeps the program somewhere else.
start_polkit_agent() {
    find_mine -f 'polkit-.*-authentication-agent|lxpolkit|hyprpolkitagent' && return 0
    for agent in \
        /usr/lib/*/polkit-mate/polkit-mate-authentication-agent-1 \
        /usr/lib*/polkit-*/polkit-*-authentication-agent-1 \
        /usr/lib*/mate-polkit/polkit-*-authentication-agent-1 \
        /usr/lib/policykit-1-gnome/polkit-gnome-authentication-agent-1 \
        /usr/libexec/polkit-*-authentication-agent-1 \
        /usr/libexec/*/polkit-*-authentication-agent-1 \
        /usr/lib*/polkit-kde-authentication-agent-1 \
        /usr/libexec/lxpolkit /usr/bin/lxpolkit \
        /run/current-system/sw/libexec/polkit-*-authentication-agent-1
    do
        [ -x "$agent" ] && { "$agent" >/dev/null 2>&1 & return 0; }
    done
}

# systemd starts PipeWire for each user on its own. OpenRC, runit and the
# others have no per-user services, so the session has to do it.
start_sound() {
    [ -d /run/systemd/system ] && return 0
    have pipewire || return 0
    once pipewire
    sleep 1
    once wireplumber
    once pipewire-pulse
}

# xrender needs no OpenGL. It is the fallback where that doesn't work, and the
# first choice in virtual machines.
start_picom() {
    have picom && ! running picom || return 0
    extra="" first=""
    in_vm && first="--backend xrender"
    # Blur needs the newer backends, which versions 8 and 9 hide behind a flag
    case "$(picom --version 2>/dev/null)" in v8*|v9*) extra="--experimental-backends" ;; esac
    for backend in "$first" "--backend xrender" "--backend xrender --no-vsync"; do
        # shellcheck disable=SC2086  # these are lists of options
        picom --config "$CONFIG/picom/picom.conf" $extra $backend -b >/dev/null 2>&1 && return 0
    done
}

start() {
    wm="$1"
    start_bus
    if on_wayland; then
        # Lets portals (screen sharing, file pickers) find this session
        if have dbus-update-activation-environment; then
            systemd=""
            [ -d /run/systemd/system ] && systemd="--systemd"
            # shellcheck disable=SC2086  # an empty $systemd must vanish
            dbus-update-activation-environment $systemd \
                WAYLAND_DISPLAY XDG_CURRENT_DESKTOP 2>/dev/null
        fi
        once mako
        once nm-applet --indicator
        [ -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || have hypridle || swayidle_for_hyprland
    else
        start_picom
        [ "$wm" = awesome ] || once dunst  # awesome shows notifications itself
        once nm-applet
        if have i3lock; then
            xset dpms "$SCREEN_OFF_AFTER" "$SCREEN_OFF_AFTER" "$SCREEN_OFF_AFTER" 2>/dev/null
            if have xss-lock; then
                xset s "$LOCK_AFTER" "$LOCK_AFTER"
                once xss-lock --transfer-sleep-lock -- "$SELF" lock
            else
                watch sleep
                if have xautolock; then
                    once xautolock -time $((LOCK_AFTER / 60)) -locker "$SELF lock"
                else
                    xset dpms "$LOCK_AFTER" "$LOCK_AFTER" "$LOCK_AFTER"
                    watch dark
                fi
            fi
        fi
        # [desktop]
        have numlockx && numlockx on
        # [/desktop]
    fi
    [ -n "${SWAYSOCK:-}" ] || wallpaper "$wm"
    once blueman-applet
    start_polkit_agent
    start_sound
    # [laptop]
    watch battery
    # [/laptop]
    return 0
}

dwm_status() {
    while :; do
        text="$(date '+%a %Y-%m-%d  %H:%M')"
        charge="$(battery)"
        xsetroot -name " ${charge:+BAT $charge  |  }$text " 2>/dev/null || exit 0
        sleep 20
    done
}

case "${1:-}" in
    start)         start "${2:-wm}" ;;
    bar)           shift; bar "$@" ;;
    notifications) notifications ;;
    wallpaper)     wallpaper "${2:-wm}" ;;
    menu)          menu "${2:-drun}" ;;
    lock)          lock ;;
    idle-suspend)  idle_suspend ;;
    battery)       battery ;;
    battery-watch) battery_watch ;;
    sleep-watch)   sleep_watch ;;
    dark-watch)    dark_watch ;;
    sound)         start_sound ;;
    dwm-status)    dwm_status ;;
    *)             sed -n '2,/^# ====.*$/p' "$0" | sed -n 's/^#  \{0,1\}//p'; exit 1 ;;
esac
