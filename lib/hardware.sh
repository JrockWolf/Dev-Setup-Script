# shellcheck shell=bash
# ================================================================
#  Graphics, sound, Bluetooth, network and the laptop/desktop tuning
# ================================================================

wants_wm() { [[ " ${WMS[*]} " == *" $1 "* ]]; }

# ── Graphics ─────────────────────────────────────────────────────
setup_graphics() {
    local gpu
    extras mesa
    for gpu in "${WANT_GPUS[@]}"; do
        case "$gpu" in
            nvidia) nvidia_driver ;;
            amd)
                [ "$DISTRO" != debian ] || enable_nonfree       # for the firmware
                needed amd-graphics && ok "AMD graphics" "Mesa"
                extras amd-x11 amd-firmware
                ;;
            intel)
                [ "$DISTRO" != debian ] || enable_nonfree
                needed intel-graphics && ok "Intel graphics" "Mesa"
                extras intel-video intel-firmware
                ;;
        esac
    done
}

# From 590 on, NVIDIA's drivers don't know the cards before the GTX 16 and
# RTX 20 series any more. One of those would leave such a computer with a
# black screen, so better none at all than the wrong one.
fits_card() {    # GENERATION PACKAGE
    local version=""
    [ "$1" = 580 ] || return 0
    case "$PM" in
        dnf) version="$(dnf -q repoquery --qf '%{version}\n' "$2")" ;;
        eopkg) version="$(eopkg --no-color info "$2" | sed -n 's/.*version: *\([0-9.]*\).*/\1/p')" ;;
    esac
    version="$(printf '%s\n' "$version" | sort -V | tail -n 1)"
    echo "+ $2 is version ${version:-unknown}"
    [ "${version%%.*}" -lt 590 ] 2>/dev/null
}

nvidia_driver() {
    local generation package="" done_by="" release archive
    generation="$(nvidia_generation)"
    if [ "$LIBC" = musl ]; then
        skipped "NVIDIA driver" "NVIDIA makes none for $DISTRO_NAME, the free nouveau driver stays in use"
        return
    fi
    case "$PM" in apt | xbps) enable_nonfree ;; esac

    if [ "$IS_UBUNTU" = yes ]; then
        # Ubuntu's own tool knows the right driver for every card
        pm_install ubuntu-drivers-common && ubuntu-drivers install
        if dpkg-query -W -f='${db:Status-Status}\n' 'nvidia-driver-*' 2>/dev/null | grep -qx installed; then
            done_by="chosen by ubuntu-drivers"
        else
            case "$generation" in
                open) package="$(grep -xE 'nvidia-driver-[0-9]+-open' "$STATE/index" | sort -V | tail -n 1)" ;;
                580) package=nvidia-driver-580 ;;
            esac
            if [ -n "$package" ] && pm_install "$package"; then done_by="$package"; fi
        fi
    elif [ "$PM" = apt ]; then
        pm_install nvidia-detect "linux-headers-$(dpkg --print-architecture)"
        package="$(nvidia-detect | grep -oE 'nvidia-(legacy-[0-9a-z]+-|tesla-([0-9]+-)?)?driver' | head -n 1)"
        if [ -n "$package" ] && pm_install "$package"; then done_by="$package"; fi
    elif have mhwd; then        # Manjaro
        mhwd -a pci nonfree 0300 && done_by="chosen by mhwd"
    elif have chwd; then        # CachyOS
        chwd -a && done_by="chosen by chwd"
    elif [ "$generation" = old ]; then
        skipped "NVIDIA driver" "this card is too old for the current ones, the free nouveau driver stays in use"
        return
    else
        case "$PM" in
            dnf)
                if [ "$generation" = 580 ] && available akmod-nvidia-580xx; then
                    pm_install akmod-nvidia-580xx && done_by="RPM Fusion, 580 series"
                elif fits_card "$generation" akmod-nvidia && pm_install akmod-nvidia; then done_by="RPM Fusion"
                fi
                ;;
            pacman)
                # Built for every installed kernel, so that one is never left out
                for release in /usr/lib/modules/*/pkgbase; do
                    [ -r "$release" ] && pm_install "$(cat "$release")-headers"
                done
                if [ "$generation" = open ]; then
                    pm_install nvidia-open-dkms nvidia-utils && done_by="open kernel module"
                elif aur_install nvidia-580xx-utils; then done_by="580 series from the AUR"
                fi
                ;;
            zypper)
                case "$DISTRO" in
                    *tumbleweed*) archive=openSUSE-repos-Tumbleweed-NVIDIA ;;
                    *slowroll*) archive=openSUSE-repos-Slowroll-NVIDIA ;;
                    *) archive=openSUSE-repos-Leap-NVIDIA ;;
                esac
                if installed "$archive"; then archive=""; else pm_install "$archive"; fi
                zypper_ refresh
                build_index
                # The meta package keeps the kernel module at the version of all the rest
                package="$(grep -xE 'nvidia-open-driver-G[0-9]+-signed-kmp-meta' "$STATE/index" | sort -V | tail -n 1)"
                release="$(grep -oE 'G[0-9]+' <<<"$package")"
                if [ "$generation" = 580 ]; then
                    pm_install nvidia-driver-G06-kmp-default nvidia-video-G06 nvidia-gl-G06 && done_by="580 series"
                elif [ -n "$package" ]; then
                    pm_install "$package" "nvidia-video-$release" "nvidia-gl-$release" && done_by="open kernel module"
                fi
                # If NVIDIA's server can't be reached, every later upgrade would fail because of it
                if [ -z "$done_by" ] && [ -n "$archive" ]; then
                    zypper_ remove "$archive"
                fi
                ;;
            xbps)
                package=nvidia
                [ "$generation" = open ] || package=nvidia580
                pm_install "$package" && done_by="$package from void-repo-nonfree"
                ;;
            eopkg)
                package=nvidia-glx-driver-current
                case "$(uname -r)" in *lts*) package=nvidia-glx-driver ;; esac
                fits_card "$generation" "$package" && pm_install "$package" && done_by="$package"
                ;;
        esac
    fi
    if [ -z "$done_by" ]; then
        problem "NVIDIA driver" "could not be installed on $DISTRO_NAME, the free nouveau driver stays in use"
        return
    fi
    # Wayland needs this; it is the default only in the newest drivers
    mkdir -p /etc/modprobe.d
    echo "options nvidia_drm modeset=1" >/etc/modprobe.d/dev-setup-nvidia.conf
    ok "NVIDIA driver" "$done_by"
    if secure_boot; then
        remember "Secure Boot is on. If the NVIDIA driver doesn't load, sign its module (your distro's wiki explains how) or switch Secure Boot off in the firmware."
    fi
}

secure_boot() {
    local file
    for file in "$SYS"/firmware/efi/efivars/SecureBoot-*; do
        [ -r "$file" ] && [ "$(od -An -tu1 -j4 -N1 "$file" 2>/dev/null | tr -d ' ')" = 1 ] && return 0
    done
    return 1
}

# ── Sound ────────────────────────────────────────────────────────
# The sound server that is there now, if any
sound_server() {
    if have pipewire-pulse || [ -e /usr/share/pipewire/pipewire-pulse.conf ] && have wireplumber; then echo pipewire
    elif have pulseaudio; then echo pulseaudio
    fi
}

setup_sound() {
    local name
    local -a names
    extras alsa-utils sof-firmware
    if [ "$WANT_SOUND" = pulseaudio ]; then
        needed pulseaudio pactl && ok PulseAudio
        [ "$WANT_BLUETOOTH" = no ] || extras pulseaudio-bluetooth
        return
    fi
    if have pulseaudio; then
        # Only one of them can own the sound card
        read -ra names <<<"$(resolve pipewire)"
        case "$PM" in
            # Takes out just what can't stay. Removing it first would take along
            # everything that needs a sound server, like the volume control of XFCE.
            dnf) dnf install -y --allowerasing "${names[@]}" ;;
            zypper)
                zypper_ install --force-resolution "${names[@]}" pipewire-alsa
                # Next to PulseAudio, this keeps PipeWire away from the sound card
                if installed wireplumber-video-only-profile; then zypper_ remove wireplumber-video-only-profile; fi
                ;;
            pacman | xbps)
                for name in pulseaudio-alsa pulseaudio-bluetooth pulseaudio-module-bluetooth pulseaudio; do
                    if installed "$name"; then pm_remove "$name"; fi
                done
                ;;
            apt)
                if have systemctl; then systemctl --global disable pulseaudio.service pulseaudio.socket; fi
                ;;
        esac
    fi
    needed pipewire pactl && ok PipeWire
    extras pipewire-alsa pipewire-gstreamer
    [ "$WANT_BLUETOOTH" = no ] || extras pipewire-bluetooth
    if have systemctl; then
        for name in pipewire.socket pipewire-pulse.socket wireplumber.service; do
            systemctl --global enable "$name"
        done
    elif wants_wm kde || wants_wm xfce || wants_wm cinnamon; then
        # No per-user services without systemd. The window managers start it
        # from their session helper, the big desktops need an autostart entry.
        put session/session.sh "$OURS/session" 755
        user_dir "$USER_HOME/.config/autostart"
        as_user sh -c 'cat >"$HOME/.config/autostart/dev-setup-sound.desktop"' <<EOF
[Desktop Entry]
Type=Application
Name=PipeWire
Exec=$USER_HOME/$OURS/session sound
EOF
    fi
}

# ── Bluetooth ────────────────────────────────────────────────────
setup_bluetooth() {
    needed bluez || return
    extras bluez-utils
    # Plasma has its own program for this
    if wants_wm kde; then extras bluedevil; fi
    if [ "${WMS[*]}" != kde ]; then helpers blueman; fi
    [ "$(init_system)" = systemd ] || service_enable dbus
    service_enable bluetooth bluetoothd || { problem Bluetooth "its service could not be enabled"; return; }
    service_start bluetooth
    service_start bluetoothd
    join_groups bluetooth lp
    if have blueman-manager; then ok Bluetooth "blueman in the tray"
    elif wants_wm kde; then ok Bluetooth "in the tray of KDE"
    else ok Bluetooth "bluetoothctl in a terminal"
    fi
}

# ── Network ──────────────────────────────────────────────────────
setup_wifi() {
    if [ "$DISTRO" = debian ]; then
        enable_nonfree
        # Wi-Fi chips don't work without the firmware of their vendor
        wifi_firmware
    fi
    needed networkmanager networkmanager-wifi || return
    extras nmtui nm-applet
    join_groups network plugdev
    if [ "${#WMS[@]}" -gt 0 ]; then ok "NetworkManager" "network icon in the tray, or run nmtui"
    else ok "NetworkManager" "run nmtui to pick a network"
    fi
}

# join_groups NAME...    Alpine, Void and Gentoo let only the members of
# certain groups change the network or use Bluetooth
join_groups() {
    local name
    case "$PM" in xbps | apk | emerge) ;; *) return 0 ;; esac
    for name; do
        if getent group "$name" >/dev/null; then add_to_group "$name"; fi
    done
}

wifi_firmware() {
    local device
    for device in "$SYS"/bus/pci/devices/*; do
        case "$(read_first "$device/class")" in 0x0280*) ;; *) continue ;; esac
        case "$(read_first "$device/vendor")" in
            0x8086) extras firmware-iwlwifi ;;
            0x10ec) extras firmware-realtek ;;
            0x168c | 0x17cb) extras firmware-atheros ;;
            0x14e4) extras firmware-brcm80211 ;;
            0x14c3) extras firmware-mediatek firmware-misc-nonfree ;;
        esac
    done
}

# NetworkManager's files need some characters to be written differently
keyfile_text() {
    local text="${1//\\/\\\\}"
    case "$text" in " "*) text="\\s${text# }" ;; esac
    case "$text" in *" ") text="${text% }\\s" ;; esac
    printf '%s' "$text"
}

# wifi_profile SSID PASSWORD    the same network, as a NetworkManager file.
# A name that starts with "=" is written in hexadecimal. The password has to
# be ready for the file.
wifi_profile() {
    local dir=/etc/NetworkManager/system-connections file ssid="$1"
    if [[ "$ssid" =~ ^=([0-9a-fA-F]{2})+$ ]]; then
        # shellcheck disable=SC2059  # the name is the format, with \x in it
        ssid="$(printf "$(sed 's/^=//; s/../\\x&/g' <<<"$ssid")")"
    fi
    file="$dir/${ssid//\//_}.nmconnection"
    [ -n "$ssid" ] && [ ! -e "$file" ] || return 0
    mkdir -p "$dir"
    ssid="$(keyfile_text "$ssid")"
    (
        umask 077
        printf '[connection]\nid=%s\ntype=wifi\n\n[wifi]\nmode=infrastructure\nssid=%s\n' "$ssid" "$ssid"
        if [ -n "$2" ]; then printf '\n[wifi-security]\nkey-mgmt=wpa-psk\npsk=%s\n' "$2"; fi
        printf '\n[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto\n'
    ) >"$file"
    chmod 600 "$file"
    echo "copied the Wi-Fi network $ssid"
}

# Saved networks of iwd, wpa_supplicant and Debian's interfaces file. Those
# of companies and universities, which need more than a password, are not
# among them.
import_wifi() {
    local file ssid password
    for file in /var/lib/iwd/*.psk /var/lib/iwd/*.open; do
        [ -f "$file" ] || continue
        ssid="$(basename "$file")"
        password="$(sed -n 's/^Passphrase=//p' "$file" | head -n 1)"
        [ -n "$password" ] || password="$(sed -n 's/^PreSharedKey=//p' "$file" | head -n 1)"
        wifi_profile "${ssid%.*}" "$password"
    done
    for file in /etc/wpa_supplicant/*.conf /etc/wpa_supplicant.conf; do
        [ -f "$file" ] || continue
        while IFS=$'\t' read -r ssid password; do
            wifi_profile "$ssid" "$(keyfile_text "$password")"
        done < <(awk '
            function value(line) { sub(/^[^=]*=[ \t]*/, "", line); sub(/[ \t\r]+$/, "", line); return line }
            function text(line) { gsub(/^"|"$/, "", line); return line }
            /^[ \t]*network[ \t]*=/ { ssid = psk = open = "" }
            /^[ \t]*ssid[ \t]*=/ { ssid = value($0); ssid = (ssid ~ /^"/) ? text(ssid) : "=" ssid }
            /^[ \t]*(psk|sae_password)[ \t]*=/ { psk = text(value($0)) }
            /^[ \t]*key_mgmt[ \t]*=[ \t]*NONE/ { open = 1 }
            /^[ \t]*wep_key/ { open = "" }
            /^[ \t]*}/ && ssid != "" { if (psk != "" || open) print ssid "\t" psk; ssid = "" }' "$file")
    done
    if [ -f /etc/network/interfaces ]; then
        while IFS=$'\t' read -r ssid password; do
            wifi_profile "$ssid" "$(keyfile_text "$password")"
        done < <(awk '
            function rest() { sub(/^[ \t]*[^ \t]+[ \t]+/, ""); gsub(/^"|"$/, ""); return $0 }
            function show() { if (ssid != "" && psk != "") print ssid "\t" psk; ssid = psk = "" }
            $1 == "iface" { show() }
            $1 == "wpa-ssid" { ssid = rest() }
            $1 == "wpa-psk" { psk = rest() }
            END { show() }' /etc/network/interfaces)
    fi
}

# Fixed addresses, bridges, VPN tunnels: all this would be lost in the move
has_special_network() {
    local file
    grep -qsE '^[[:space:]]*(iface[[:space:]]+[^[:space:]]+[[:space:]]+inet6?[[:space:]]+static|address[[:space:]]+[0-9])' \
        /etc/network/interfaces /etc/network/interfaces.d/* && return 0
    grep -qsE '^[[:space:]]*Address[[:space:]]*=' /etc/systemd/network/*.network && return 0
    ls /etc/systemd/network/*.netdev >/dev/null 2>&1 && return 0
    grep -qsE '^[[:space:]]*static[[:space:]]+ip_address' /etc/dhcpcd.conf && return 0
    grep -qsE "^[[:space:]]*IP=[\"']?static" /etc/netctl/* && return 0
    grep -rqs '^IPv4.method=manual' /var/lib/connman && return 0
    grep -qsE '^[[:space:]]*config_[^=]+=.*[0-9]+\.[0-9]+\.' /etc/conf.d/net && return 0        # Gentoo
    for file in /etc/sysconfig/network/ifcfg-*; do                                              # openSUSE
        case "$file" in *-lo | *~ | *.bak | *.rpm*) continue ;; esac
        grep -qsE "^[[:space:]]*(BOOTPROTO=[\"']?static|IPADDR[^=]*=[\"']?[0-9a-f])" "$file" && return 0
    done
    return 1
}

# netplan can hand over everything it knows, fixed addresses and Wi-Fi
# passwords included. Almost: so this tries it on a copy first.
NETPLAN_FILE=90-dev-setup.yaml
netplan_agrees() {
    local copy="$STATE/netplan"
    rm -rf "$copy"
    mkdir -p "$copy/etc/netplan"
    cp /etc/netplan/*.yaml "$copy/etc/netplan/" 2>/dev/null
    printf 'network:\n  version: 2\n  renderer: NetworkManager\n' >"$copy/etc/netplan/$NETPLAN_FILE"
    chmod 600 "$copy"/etc/netplan/*
    netplan generate --root-dir "$copy" || return 1
    # Something in there insists on staying with networkd
    ! ls "$copy"/run/systemd/network/*.network >/dev/null 2>&1
}

# The very last step: from the next boot on, NetworkManager is in charge.
switch_network() {
    local rival manager special=no
    local -a rivals=(systemd-networkd systemd-networkd-wait-online dhcpcd iwd connman wicked netctl)
    release_services
    for manager in NetworkManager networkmanager network-manager; do service_file "$manager" && break; done
    if ! service_file "$manager"; then return; fi
    if LC_ALL=C nmcli -t -f RUNNING general 2>/dev/null | grep -qx running; then return; fi     # it already is
    if ls /etc/netplan/*.yaml >/dev/null 2>&1; then
        grep -qs NetworkManager /etc/netplan/*.yaml || netplan_agrees || special=yes
    elif has_special_network; then special=yes
    fi
    if [ "$special" = yes ]; then
        service_disable "$manager"
        remember "Your network has a fixed address or other special settings, so it was left as it is. To use NetworkManager instead, set it up in nmtui first."
        return
    fi
    import_wifi
    # Ubuntu's NetworkManager leaves wired networks alone until it is told not to
    if [ -d /etc/netplan ]; then
        if ! grep -qs NetworkManager /etc/netplan/*.yaml; then
            printf 'network:\n  version: 2\n  renderer: NetworkManager\n' >"/etc/netplan/$NETPLAN_FILE"
            chmod 600 "/etc/netplan/$NETPLAN_FILE"
        fi
    elif [ -e /usr/lib/NetworkManager/conf.d/10-globally-managed-devices.conf ]; then
        : >/etc/NetworkManager/conf.d/10-globally-managed-devices.conf
    fi
    if [ "$(init_system)" = systemd ]; then
        systemctl disable systemd-networkd.socket 2>/dev/null
        # Services for a single device, such as wpa_supplicant@wlan0
        for rival in /etc/systemd/system/*.wants/*@*.service; do
            case "${rival##*/}" in
                wpa_supplicant*@* | dhcpcd@* | dhclient@* | netctl*@*) systemctl disable "${rival##*/}" ;;
            esac
        done
    else
        # NetworkManager starts a wpa_supplicant of its own. With systemd that
        # goes through the service of this name, so there it has to stay.
        rivals+=(wpa_supplicant)
        for rival in /etc/runlevels/*/net.*; do         # Gentoo
            case "$rival" in *"*"* | */net.lo) ;; *) rivals+=("$(basename "$rival")") ;; esac
        done
        service_enable dbus
    fi
    for rival in "${rivals[@]}"; do
        if service_enabled "$rival"; then service_disable "$rival"; fi
    done
    move_interfaces
    service_enable "$manager" || problem NetworkManager "its service could not be enabled"
    remember "From the next start on, NetworkManager runs your network. If the Wi-Fi doesn't come back by itself, pick it once more, for example in nmtui."
}

# Devices that are in this file belong to ifupdown. On Debian NetworkManager
# keeps its hands off them, so a laptop's Wi-Fi would never show up in the
# tray. On Alpine both would want the same device, so there they all move.
move_interfaces() {
    local file=/etc/network/interfaces devices='^wl'
    [ "$PM" != apk ] || devices='^(wl|eth|en|usb)'
    awk -v devices="$devices" '$1 == "iface" && $2 ~ devices && $4 == "dhcp" { found = 1 } END { exit !found }' \
        "$file" 2>/dev/null || return 0
    mkdir -p /var/backups/dev-setup
    [ -e /var/backups/dev-setup/interfaces ] || cp -p "$file" /var/backups/dev-setup/interfaces
    awk -v devices="$devices" '
        $1 ~ /^(iface|auto|allow-|mapping|source|source-directory)/ { off = 0 }
        $1 == "iface" && $2 ~ devices { off = 1 }
        ($1 == "auto" || $1 ~ /^allow-/) && $2 ~ devices && NF == 2 { print "# moved to NetworkManager: " $0; next }
        off && !/^[ \t]*(#|$)/ { print "# moved to NetworkManager: " $0; next }
        { print }' "$file" >"$STATE/interfaces" && cat "$STATE/interfaces" >"$file"
}

# ── Laptop ───────────────────────────────────────────────────────
power_daemon() {
    local name
    for name in tlp power-profiles-daemon tuned auto-cpufreq laptop-mode com.system76.PowerDaemon; do
        service_enabled "$name" && { echo "$name"; return 0; }
    done
    return 1
}

setup_laptop() {
    local daemon name
    daemon="$(cat "$STATE/power-daemon" 2>/dev/null)"
    if [ -n "$daemon" ]; then
        ok "Power saving" "$daemon was already there"
    elif daemon="$(power_daemon)"; then
        ok "Power saving" "$daemon came with the desktop"
    else
        # KDE has a switch for power-profiles-daemon; elsewhere TLP saves more
        daemon=tlp
        if wants_wm kde; then daemon=power-profiles-daemon; fi
        # They exclude each other, so one that is there but switched off is the one
        # to take. That is how every openSUSE comes with tuned.
        for name in tuned power-profiles-daemon tlp; do if service_file "$name"; then daemon="$name"; fi; done
        if needed "$daemon" && service_enable "$daemon"; then
            service_start "$daemon"
            if [ "$daemon" = tuned ]; then
                extras tuned-ppd        # changes over when on battery, and gives desktops their switch
                service_enable tuned-ppd && service_start tuned-ppd
            fi
            ok "Power saving" "$daemon"
        fi
    fi
    if grep -qsm1 GenuineIntel "$PROC/cpuinfo"; then
        extras thermald         # keeps Intel laptops from overheating
        if service_file thermald; then service_enable thermald; fi
    fi
    # Lets the brightness keys work where no login manager hands out the right
    if getent group video >/dev/null; then add_to_group video; fi
    x11_options 40-dev-setup-mouse.conf 40-dev-setup-touchpad.conf
    if wants_x11_wm || wants_wayland_wm; then
        ok "Laptop settings" "touchpad, brightness keys, battery warnings, suspend on battery"
    fi
}

# ── Desktop ──────────────────────────────────────────────────────
setup_desktop() {
    x11_options 40-dev-setup-mouse.conf
    ok "Desktop settings" "full performance, never sleeps by itself, NumLock on"
}

# For the window managers, which have no settings for this themselves
x11_options() {
    local dir=/etc/X11/xorg.conf.d name
    wants_x11_wm || [ -e "$dir/40-dev-setup-mouse.conf" ] || return 0
    rm -f "$dir"/40-dev-setup-*.conf        # left over if the machine type changed
    mkdir -p "$dir"
    for name; do cat "$SRC/configs/xorg/$name" >"$dir/$name"; done
}

add_to_group() {
    [ "$USER_NAME" != root ] || return 0
    if have usermod; then usermod -aG "$1" "$USER_NAME"
    else addgroup "$USER_NAME" "$1"
    fi
}
