#!/usr/bin/env bash
# ================================================================
#  Polybar launch script — called by bspwmrc, also on a restart
# ================================================================

# Close any bars that are still running, politely first
pkill -x polybar 2>/dev/null
for _ in {1..20}; do pgrep -x polybar >/dev/null || break; sleep 0.1; done
pkill -KILL -x polybar 2>/dev/null

# Names of the battery, charger and network cards differ per machine
for dev in /sys/class/power_supply/*; do
    [[ "$(cat "$dev/scope" 2>/dev/null)" == "Device" ]] && continue  # mouse, headset, ...
    case "$(cat "$dev/type" 2>/dev/null)" in
        Battery) export POLYBAR_BATTERY="${POLYBAR_BATTERY:-${dev##*/}}" ;;
        Mains)   export POLYBAR_ADAPTER="${POLYBAR_ADAPTER:-${dev##*/}}" ;;
    esac
done
for dev in /sys/class/net/*; do
    [[ -e "$dev/device" ]] || continue  # lo, docker0, VPN tunnels, ...
    if [[ -e "$dev/wireless" || -e "$dev/phy80211" ]]; then
        export POLYBAR_WLAN="${POLYBAR_WLAN:-${dev##*/}}"
    else
        export POLYBAR_ETH="${POLYBAR_ETH:-${dev##*/}}"
    fi
done

# One bar per connected monitor (versions before 3.6 need the path spelled out)
config="${XDG_CONFIG_HOME:-$HOME/.config}/polybar/config.ini"
mapfile -t monitors < <(polybar --list-monitors 2>/dev/null | cut -d: -f1)
for monitor in "${monitors[@]:-}"; do
    MONITOR="$monitor" polybar --reload --config="$config" main >/dev/null 2>&1 &
done
