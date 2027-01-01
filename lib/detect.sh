# shellcheck shell=bash
# ================================================================
#  What are we running on? Only looks, never changes anything.
# ================================================================

# Tests point this at a made-up machine
SYS="${DEV_SETUP_SYSFS:-/sys}"

read_first() { head -n 1 "$1" 2>/dev/null; }

os_release() {
    local file=/etc/os-release
    [ -r "$file" ] || file=/usr/lib/os-release
    [ -r "$file" ] || return 0
    # shellcheck disable=SC1090
    ( set +u; . "$file" >/dev/null 2>&1; eval "printf '%s' \"\${$1:-}\"" )
}

# ── Distro ───────────────────────────────────────────────────────
pm_command() {
    case "$1" in
        apt) echo apt-get ;;
        xbps) echo xbps-install ;;
        nix) echo nixos-rebuild ;;
        *) echo "$1" ;;
    esac
}

detect_distro() {
    DISTRO="$(os_release ID)"
    DISTRO_NAME="$(os_release PRETTY_NAME)"
    DISTRO_VERSION="$(os_release VERSION_ID)"
    DISTRO_CODENAME="$(os_release VERSION_CODENAME)"
    UBUNTU_CODENAME="$(os_release UBUNTU_CODENAME)"
    DISTRO_NAME="${DISTRO_NAME:-${DISTRO:-unknown Linux}}"
    local manager

    PM=""
    case " $DISTRO $(os_release ID_LIKE) " in
        *" nixos "*) PM=nix ;;
        *" debian "* | *" ubuntu "*) PM=apt ;;
        *" arch "* | *" archlinux "* | *" artix "*) PM=pacman ;;
        *" fedora "* | *" rhel "* | *" centos "* | *" mageia "* | *" openmandriva "*) PM=dnf ;;
        *" suse "* | *" opensuse "* | *" opensuse-"*) PM=zypper ;;
        *" void "*) PM=xbps ;;
        *" alpine "* | *" chimera "*) PM=apk ;;
        *" gentoo "*) PM=emerge ;;
        *" solus "*) PM=eopkg ;;
    esac
    # A distro this list doesn't know, or one that swapped its package manager
    if [ -z "$PM" ] || ! have "$(pm_command "$PM")"; then
        PM=none
        for manager in apt dnf pacman zypper xbps apk emerge eopkg nix; do
            if have "$(pm_command "$manager")"; then PM="$manager"; break; fi
        done
    fi

    # Distros with a read-only system: Silverblue, Bazzite, SteamOS, MicroOS, ...
    READONLY=no
    if [ -e /run/ostree-booted ] || [ "$DISTRO" = steamos ] || is_readonly /usr; then
        READONLY=yes
    fi
    [ "$PM" != nix ] || READONLY=no

    # Can packages be installed the usual way?
    PACKAGES=yes
    if [ "$READONLY" = yes ] || [ "$PM" = nix ] || [ "$PM" = none ]; then PACKAGES=no; fi

    IS_UBUNTU=no
    if [ "$PM" = apt ] && { [ "$DISTRO" = ubuntu ] || [ -n "$UBUNTU_CODENAME" ]; }; then
        IS_UBUNTU=yes
    fi
}

explain_system() {
    local add=""
    if [ "$READONLY" = yes ]; then
        if have rpm-ostree; then add="rpm-ostree install"
        elif have transactional-update; then add="transactional-update pkg install"
        fi
        warn "$DISTRO_NAME has a read-only system. You get the apps from Flathub, the dev tools"
        warn "and the configs; window managers have to be added to the system itself${add:+, for example:}"
        [ -z "$add" ] || say "            $add i3 i3status rofi picom feh dunst maim xdotool i3lock alacritty"
        warn "Once one is installed, run this again to get its config."
    elif [ "$PM" = nix ]; then
        info "On NixOS everything goes into a module, /etc/nixos/dev-setup.nix, and one nixos-rebuild."
    elif [ "$PM" = none ]; then
        warn "This script doesn't know the package manager of $DISTRO_NAME. You get the apps"
        warn "from Flathub (if flatpak is installed), the dev tools and the configs. Install the"
        warn "window manager with your package manager, then run this again to get its config."
    fi
}

is_readonly() {
    awk -v path="$1" '
        $2 == "/" || $2 == path || index(path, $2 "/") == 1 {
            if (length($2) >= best) { best = length($2); ro = ($4 ~ /(^|,)ro(,|$)/) }
        }
        END { exit !ro }' /proc/self/mounts 2>/dev/null
}

detect_arch() {
    ARCH="$(uname -m)"
    # A 32-bit system can run on a 64-bit kernel, as on many Raspberry Pis
    if [ "$(getconf LONG_BIT 2>/dev/null || echo 64)" = 32 ]; then
        case "$ARCH" in
            x86_64) ARCH=i686 ;;
            aarch64) ARCH=armv7l ;;
        esac
    fi
    # Alpine, Chimera and half of Void use musl, where most prebuilt
    # programs (Node, Java, Neovim, ...) don't run
    LIBC=glibc
    if ! getconf GNU_LIBC_VERSION >/dev/null 2>&1; then
        case "$(ldd --version 2>&1)" in
            *GLIBC* | *"GNU libc"*) ;;
            *) LIBC=musl ;;
        esac
    fi
}

# systemd openrc runit dinit s6 sysv none
init_system() {
    if [ -d /run/systemd/system ]; then echo systemd
    elif have rc-update; then echo openrc
    elif [ -d /etc/runit ]; then echo runit
    elif have dinitctl; then echo dinit
    elif have s6-rc; then echo s6
    elif have systemctl; then echo systemd
    elif have update-rc.d || have chkconfig; then echo sysv
    else echo none
    fi
}

detect_environment() {
    CONTAINER=no
    if [ -e /.dockerenv ] || [ -e /run/.containerenv ] || [ -n "${container:-}" ]; then CONTAINER=yes; fi
    WSL=no
    if grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; then WSL=yes; fi
    LIVE_USB=no
    if grep -qE 'archisobasedir=|boot=(live|casper)|rd\.live\.image' /proc/cmdline 2>/dev/null; then LIVE_USB=yes; fi
}

# ── The person this is for ───────────────────────────────────────
passwd_entry() { getent passwd "$1" 2>/dev/null || grep "^$1:" /etc/passwd; }

# Everything personal (configs, Rust, Node, ...) belongs to the user who
# started the script, not to root.
detect_user() {
    local name="$1" entry
    local -a people
    [ -n "$name" ] || name="${DEV_SETUP_USER:-${SUDO_USER:-${DOAS_USER:-}}}"
    if [ -z "$name" ] || { [ "$name" = root ] && [ -z "$1" ]; }; then
        name="$(logname 2>/dev/null)"
    fi
    if [ -z "$name" ] || { [ "$name" = root ] && [ -z "$1" ]; }; then
        # Started from a root shell: is there one normal account?
        mapfile -t people < <(awk -F: '$3 >= 1000 && $3 < 60000 && $7 !~ /(nologin|false)$/ { print $1 }' /etc/passwd)
        case "${#people[@]}" in
            0) name=root ;;
            1) name="${people[0]}" ;;
            *)
                info "Several people use this computer: ${people[*]}"
                ask "Who should get the configs and dev tools?" "${people[0]}"
                name="$REPLY"
                ;;
        esac
    fi
    entry="$(passwd_entry "$name")"
    [ -n "$entry" ] || die "There is no user called '$name' on this computer."
    USER_NAME="$name"
    USER_HOME="$(cut -d: -f6 <<<"$entry")"
    USER_SHELL="$(cut -d: -f7 <<<"$entry")"
    USER_ID="$(id -u "$name")"
    USER_GROUP="$(id -gn "$name")"
    [ -d "$USER_HOME" ] || die "The home folder of $name ($USER_HOME) does not exist."
}

# ── Laptop or desktop? ───────────────────────────────────────────
has_battery() {
    local supply
    for supply in "$SYS"/class/power_supply/*; do
        [ "$(read_first "$supply/type")" = Battery ] || continue
        # Mice, headsets and styluses have batteries too
        [ "$(read_first "$supply/scope")" = Device ] && continue
        [ "$(read_first "$supply/present")" = 0 ] && continue
        return 0
    done
    return 1
}

detect_machine() {
    MACHINE_GUESS=desktop
    MACHINE_REASON="no battery found"
    if has_battery; then
        MACHINE_GUESS=laptop
        MACHINE_REASON="it has a battery"
        return
    fi
    # The battery may be taken out; the firmware still knows the case type
    case "$(read_first "$SYS/class/dmi/id/chassis_type")" in
        8 | 9 | 10 | 11 | 14 | 30 | 31 | 32)
            MACHINE_GUESS=laptop
            MACHINE_REASON="the firmware says it is a portable"
            ;;
    esac
}

# ── Hardware ─────────────────────────────────────────────────────
# Fills GPUS with nvidia, amd and/or intel. Laptops often have two.
detect_gpus() {
    local device
    GPUS=()
    NVIDIA_ID=""
    for device in "$SYS"/bus/pci/devices/*; do
        case "$(read_first "$device/class")" in 0x03*) ;; *) continue ;; esac
        case "$(read_first "$device/vendor")" in
            0x10de)
                NVIDIA_ID="$(read_first "$device/device")"
                GPUS+=(nvidia)
                ;;
            0x1002) GPUS+=(amd) ;;
            0x8086) GPUS+=(intel) ;;
        esac
    done
    if ((${#GPUS[@]} > 1)); then mapfile -t GPUS < <(printf '%s\n' "${GPUS[@]}" | sort -u); fi
}

# Which NVIDIA driver the card needs, by PCI device number:
#   open    Turing (GTX 16xx, RTX 20xx) and newer
#   580     Maxwell, Pascal, Volta (GTX 750 to GTX 10xx): dropped after 580
#   old     everything before: the free nouveau driver is the sane choice
nvidia_generation() {
    local id=$((${NVIDIA_ID:-0}))
    if ((id >= 0x1e00)); then echo open
    elif ((id >= 0x1340)); then echo 580
    else echo old
    fi
}

has_wifi() {
    local path
    for path in "$SYS"/class/net/*/wireless "$SYS"/class/net/*/phy80211; do
        [ -e "$path" ] && return 0
    done
    # Found on the bus, but its driver or firmware is still missing
    grep -qs '^0x0280' "$SYS"/bus/pci/devices/*/class
}

has_bluetooth() {
    local path
    for path in "$SYS"/class/bluetooth/hci*; do [ -e "$path" ] && return 0; done
    return 1
}

detect_everything() {
    detect_distro
    detect_arch
    detect_environment
    detect_machine
    detect_gpus
}
