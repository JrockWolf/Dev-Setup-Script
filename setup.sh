#!/usr/bin/env bash
# ================================================================
#  The setup itself: questions, plan, steps, report
#
#  Start install.sh instead, it brings along what this needs (bash,
#  curl, root rights) and explains the options with --help.
# ================================================================

# No pipefail: in "command | grep -q" the command is often cut off early
set -u

if ((BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] < 404)); then
    echo "This needs bash 4.4 or newer, here is $BASH_VERSION." >&2
    exit 1
fi

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for file in ui detect system packages hardware desktop apps dev nixos; do
    # shellcheck source=/dev/null
    . "$SRC/lib/$file.sh"
done

PARTS_ALL=(upgrade hardware wm browsers editors chat media notes dev shell)
RUN_DATE="$(date +%Y-%m-%d_%H%M%S)"

# ── Options ──────────────────────────────────────────────────────
MACHINE=""
WMS=()
WM_CHOSEN=no
WANT_GPU=auto
WANT_SOUND=auto
WANT_BLUETOOTH=auto
WANT_WIFI=auto
WANT_USER=""
PARTS=("${PARTS_ALL[@]}")
DRY_RUN=no

# one_of OPTION VALUE ALLOWED...
one_of() {
    local option="$1" value="$2" allowed
    shift 2
    for allowed; do [ "$value" != "$allowed" ] || return 0; done
    die "$option: '$value' is not one of: $*"
}

wants() { [[ " ${PARTS[*]} " == *" $1 "* ]]; }

without_part() {
    local part
    local -a left=()
    for part in "${PARTS[@]}"; do [ "$part" = "$1" ] || left+=("$part"); done
    PARTS=("${left[@]}")
}

read_options() {
    local name
    while [ $# -gt 0 ]; do
        case "$1" in --*=*) set -- "${1%%=*}" "${1#*=}" "${@:2}" ;; esac
        case "$1" in
            --wm | --gpu | --sound | --bluetooth | --wifi | --skip | --only | --user)
                [ -n "${2:-}" ] || die "$1 needs a value, see --help"
                ;;
        esac
        case "$1" in
            --laptop | --desktop) MACHINE="${1#--}"; shift; continue ;;
            -y | --yes) ASSUME_YES=yes; shift; continue ;;
            --dry-run) DRY_RUN=yes; shift; continue ;;
            -v | --verbose) VERBOSE=yes; shift; continue ;;
            --wm)
                WMS=()
                for name in ${2//,/ }; do
                    one_of "$1" "$name" "${WM_ALL[@]}" none
                    if [ "$name" != none ] && ! wants_wm "$name"; then WMS+=("$name"); fi
                done
                WM_CHOSEN=yes
                ;;
            --gpu)
                for name in ${2//,/ }; do one_of "$1" "$name" auto nvidia amd intel none; done
                WANT_GPU="${2//,/ }"
                ;;
            --sound) one_of "$1" "$2" auto pipewire pulseaudio keep none; WANT_SOUND="$2" ;;
            --bluetooth) one_of "$1" "$2" auto yes no; WANT_BLUETOOTH="$2" ;;
            --wifi) one_of "$1" "$2" auto yes no; WANT_WIFI="$2" ;;
            --skip)
                for name in ${2//,/ }; do
                    one_of "$1" "$name" "${PARTS_ALL[@]}"
                    without_part "$name"
                done
                ;;
            --only)
                PARTS=()
                for name in ${2//,/ }; do
                    one_of "$1" "$name" "${PARTS_ALL[@]}"
                    PARTS+=("$name")
                done
                ;;
            --user) WANT_USER="$2" ;;
            *) die "Unknown option $1, see --help" ;;
        esac
        shift 2
    done
}

# ── Questions ────────────────────────────────────────────────────
choose_machine() {      # [DEFAULT]
    local default=2
    [ -z "$MACHINE" ] || return 0
    if [ "$ASSUME_YES" = yes ]; then
        MACHINE="$MACHINE_GUESS"
        info "Looks like a $MACHINE_GUESS: $MACHINE_REASON."
        return
    fi
    if [ "${1:-$MACHINE_GUESS}" = laptop ]; then default=1; fi
    say ""
    say "${BOLD}What kind of computer is this?${NC}  It looks like a $MACHINE_GUESS: $MACHINE_REASON."
    say "  1)  Laptop    battery in the bar, brightness keys, touchpad gestures, power saving"
    say "  2)  Desktop   full performance, never sleeps by itself, no battery widgets"
    while :; do
        ask "Your choice" "$default"
        case "${REPLY,,}" in
            1 | laptop) MACHINE=laptop ;;
            2 | desktop) MACHINE=desktop ;;
            *) say "  Please enter 1 or 2."; continue ;;
        esac
        return
    done
}

wm_installed() {
    case "$1" in
        hyprland) have Hyprland ;;
        kde) have plasmashell ;;
        xfce) have xfce4-session ;;
        cinnamon) have cinnamon-session ;;
        *) have "$1" ;;
    esac
}

# Is there any way to get this one here?
wm_exists() {
    ! wm_installed "$1" || return 0
    if [ "$PM" = nix ]; then [ "$1" != dwm ]; return; fi
    [ "$PACKAGES" = yes ] || return 1
    case "$1" in
        qtile | dwm) return 0 ;;        # from PyPI, from source
        hyprland) offered hyprland || [ -n "$(hyprland_copr)" ] ;;
        *) offered "$1" ;;
    esac
}

wm_missing() {
    if [ "$PACKAGES" = yes ]; then echo "$DISTRO_NAME has no package for it"
    elif [ "$PM" = nix ]; then echo "not available through this script on NixOS"
    else echo "it has to be installed first, see above"
    fi
}

choose_wm() {           # [DEFAULT]
    local i name note default="${1:-1}" valid
    [ "$WM_CHOSEN" = no ] && wants wm || return 0
    if [ $# -eq 0 ] && [ "$CONTAINER$WSL" != nono ]; then default=0; fi
    if [ "$ASSUME_YES" = yes ]; then
        if [ "$default" = 1 ] && wm_exists i3; then WMS=(i3); fi
        return
    fi
    say ""
    say "${BOLD}Which window managers or desktops do you want?${NC}  Several are fine, for example 1,3."
    for i in "${!WM_ALL[@]}"; do
        name="${WM_ALL[i]}"
        note="$(wm_about "$name")"
        wm_exists "$name" || note="${YELLOW}not available for $DISTRO_NAME${NC}"
        say "$(printf '  %-4s%-12s%s' "$((i + 1)))" "$(wm_title "$name")" "$note")"
    done
    say "  0)  None        only the apps and tools"
    while :; do
        ask "Your choice" "$default"
        WMS=()
        valid=yes
        for name in ${REPLY//,/ }; do
            case "$name" in
                0 | none) ;;
                [1-9] | 1[01])
                    name="${WM_ALL[name - 1]}"
                    wants_wm "$name" || WMS+=("$name")
                    ;;
                *)
                    if [[ " ${WM_ALL[*]} " == *" ${name,,} "* ]]; then wants_wm "${name,,}" || WMS+=("${name,,}")
                    else valid=no
                    fi
                    ;;
            esac
        done
        [ "$valid" = no ] || return 0
        say "  Please enter numbers from the list, separated by commas."
    done
}

# Everything that wasn't asked for follows from the hardware
fill_defaults() {
    local virtual=no
    if [ "$CONTAINER$WSL" != nono ]; then virtual=yes; fi
    case "$WANT_GPU" in
        auto) if [ "$virtual" = yes ]; then WANT_GPUS=(); else WANT_GPUS=("${GPUS[@]}"); fi ;;
        none) WANT_GPUS=() ;;
        *) read -ra WANT_GPUS <<<"$WANT_GPU" ;;
    esac
    if [ "$WANT_SOUND" = auto ]; then
        if [ -n "$(sound_server)" ]; then WANT_SOUND=keep
        elif [ "${#WMS[@]}" -eq 0 ] || [ "$virtual" = yes ]; then WANT_SOUND=none
        else WANT_SOUND=pipewire
        fi
    fi
    if [ "$WANT_BLUETOOTH" = auto ]; then
        WANT_BLUETOOTH=no
        if [ "$virtual" = no ] && [ "${#WMS[@]}" -gt 0 ] && { [ "$MACHINE" = laptop ] || has_bluetooth; }; then
            WANT_BLUETOOTH=yes
        fi
    fi
    if [ "$WANT_WIFI" = auto ]; then
        WANT_WIFI=no
        if [ "$virtual" = no ] && { [ "$MACHINE" = laptop ] || has_wifi; }; then WANT_WIFI=yes; fi
    fi
    wants wm || WMS=()
}

yes_no() { if confirm "$1" "$2"; then echo yes; else echo no; fi; }

change_plan() {
    local part name now="$MACHINE"
    local -a before=("${PARTS[@]}") numbers=()
    header "Change the plan"
    say "Press Enter to keep what is in brackets."
    for part in "${!WM_ALL[@]}"; do
        if wants_wm "${WM_ALL[part]}"; then numbers+=("$((part + 1))"); fi
    done
    MACHINE="" WM_CHOSEN=no PARTS=(hardware wm)
    choose_machine "$now"
    choose_wm "$(if [ "${#numbers[@]}" -eq 0 ]; then echo 0; else comma_list "${numbers[@]}"; fi)"
    while :; do
        ask "Graphics driver: nvidia, amd, intel (several with commas) or none" "$(comma_list "${WANT_GPUS[@]}")"
        WANT_GPU="${REPLY//,/ }"
        for part in $WANT_GPU; do
            case "$part" in nvidia | amd | intel | none) ;; *) continue 2 ;; esac
        done
        break
    done
    while :; do
        ask "Sound: pipewire, pulseaudio, keep (what is there now) or none" "$WANT_SOUND"
        case "$REPLY" in pipewire | pulseaudio | keep | none) WANT_SOUND="$REPLY"; break ;; esac
    done
    WANT_BLUETOOTH="$(yes_no "Bluetooth?" "$WANT_BLUETOOTH")" || exit 1
    WANT_WIFI="$(yes_no "Network and Wi-Fi with NetworkManager?" "$WANT_WIFI")" || exit 1
    for part in "${PARTS_ALL[@]}"; do
        case "$part" in hardware | wm) continue ;; upgrade) [ "$PACKAGES" = yes ] || continue ;; esac
        name="$(if [[ " ${before[*]} " == *" $part "* ]]; then echo yes; else echo no; fi)"
        if confirm "$(part_title "$part")?" "$name"; then PARTS+=("$part"); fi
    done
    fill_defaults
}

# ── Plan ─────────────────────────────────────────────────────────
part_title() {
    case "$1" in
        upgrade) echo "Upgrade the system first (recommended)" ;;
        browsers) echo "Browsers: Firefox, Brave, LibreWolf" ;;
        editors) echo "Editors: Neovim, Helix, VS Code" ;;
        chat) echo "Chat: Discord, Telegram" ;;
        media) echo "Media: OBS Studio, VLC, Spotify, Dopamine" ;;
        notes) echo "Notes: Obsidian" ;;
        dev) echo "Dev tools: Git, tmux, Node.js, Python, Docker, Rust, Go, Java, psql, opencode, Beekeeper Studio" ;;
        shell) echo "Shell: fastfetch with the wolf, paths for the dev tools" ;;
    esac
}

comma_list() { if [ $# -eq 0 ]; then echo none; else local IFS=,; echo "$*" | sed 's/,/, /g'; fi; }

wm_titles() { for name; do wm_title "$name"; done | paste -sd, - | sed 's/,/, /g'; }

show_plan() {
    local part free
    header "Plan for $DISTRO_NAME, user $USER_NAME"
    say "  Computer      $MACHINE"
    if wants wm; then say "  Desktop       $(if [ "${#WMS[@]}" -eq 0 ]; then echo none; else wm_titles "${WMS[@]}"; fi)"; fi
    if wants hardware && [ "$PACKAGES$PM" != nonone ] && [ "$READONLY" = no ]; then
        say "  Graphics      $(comma_list "${WANT_GPUS[@]}")"
        say "  Sound         $(if [ "$WANT_SOUND" = keep ]; then echo "left as it is, $(sound_server)" | sed 's/, $//'; else echo "$WANT_SOUND"; fi)"
        say "  Bluetooth     $WANT_BLUETOOTH"
        say "  Wi-Fi         $(if [ "$WANT_WIFI" = yes ]; then echo NetworkManager; else echo "left as it is"; fi)"
    fi
    for part in "${PARTS_ALL[@]}"; do
        case "$part" in hardware | wm) continue ;; esac
        if wants "$part"; then say "  - $(part_title "$part")"; fi
    done
    say ""
    if wants_wm hyprland && ! have Hyprland && ! offered hyprland && [ -n "$(hyprland_copr)" ]; then
        warn "$DISTRO_NAME has no Hyprland package. It will come from the community archive"
        warn "copr.fedorainfracloud.org/coprs/$(hyprland_copr), which Fedora doesn't check."
    fi
    for part in "${WMS[@]}"; do
        wm_exists "$part" || warn "$(wm_title "$part") will be left out: $(wm_missing)."
    done
    if [ "$USER_NAME" = root ] && [ "${#WMS[@]}" -gt 0 ] && [ "$CONTAINER" = no ]; then
        warn "There is no normal user, only root, and login screens don't let root in."
        warn "Better stop here, run 'useradd -m NAME && passwd NAME', and start again with --user NAME."
    fi
    if [ "$LIVE_USB" = yes ]; then
        warn "This is a live system. Everything will be gone after a restart; install $DISTRO_NAME first."
    fi
    free="$(df -Pk / 2>/dev/null | awk 'NR == 2 { print int($4 / 1048576) }')"
    if [ "${free:-99}" -lt 15 ]; then
        warn "Only $free GB are free on /. Everything together needs about 15 GB."
    fi
}

# The package names behind the plan. They are read out of the functions
# themselves, so this list can't get out of date.
show_packages() {
    local key names
    local -a functions=(basics setup_flatpak)
    [ "$PACKAGES" = yes ] || return 0
    if wants hardware; then
        for key in "${WANT_GPUS[@]}"; do [ "$key" = nvidia ] || functions+=(setup_graphics); done
        case "$WANT_SOUND" in pipewire | pulseaudio) functions+=(setup_sound) ;; esac
        if [ "$WANT_BLUETOOTH" = yes ]; then functions+=(setup_bluetooth); fi
        if [ "$WANT_WIFI" = yes ]; then functions+=(setup_wifi); fi
    fi
    if [ "${#WMS[@]}" -gt 0 ]; then
        functions+=(login_screen)
        for key in "${WMS[@]}"; do functions+=("wm_$key"); done
        if wants_x11_wm || wants_wayland_wm; then functions+=(shared_tools icon_font terminal_app); fi
        if wants_x11_wm; then functions+=(x11_tools); fi
        if wants_wayland_wm; then functions+=(wayland_tools); fi
    fi
    if wants dev; then functions+=(dev_basics); fi
    header "Packages"
    [ -s "$STATE/index" ] || info "There are no package lists on this computer yet, so the names are unchecked."
    declare -f "${functions[@]}" | sed -nE 's/.*(needed|extras) ([a-z0-9 -]+).*/\2/p' | tr ' ' '\n' |
        grep '^[a-z]' | sort -u | while read -r key; do
        if names="$(resolve "$key")"; then say "$(printf '  %-22s %s' "$key" "$names")"
        else say "$(printf '  %-22s %s' "$key" "${YELLOW}no package in $DISTRO_NAME${NC}")"
        fi
    done
}

# ── Steps ────────────────────────────────────────────────────────
prepare() {
    # Before any package brings its own along
    login_screen_now >"$STATE/login-screen"
    power_daemon >"$STATE/power-daemon"
    enable_archives
    if refresh_lists; then ok "Package lists"; else problem "Package lists" "could not be refreshed, see $LOG"; fi
    build_index
    hold_services
}

upgrade() {
    if upgrade_system; then ok "System upgrade"; else problem "System upgrade" "failed, see $LOG"; fi
    build_index
}

basics() {
    needed ca-certificates curl wget git gnupg tar gzip unzip zip xz procps && ok "Basics"
    extras xdg-utils
}

aur_helper() {
    [ "$USER_NAME" != root ] || return 0
    app "AUR helper" paru,yay pkg:paru pkg:yay aur:paru aur:yay
}

# Now that the package lists are complete: what can't be had is reported
# once, instead of letting every step around it fail
drop_missing_wms() {
    local wm
    local -a found=()
    for wm in "${WMS[@]}"; do
        if wm_exists "$wm"; then found+=("$wm"); else problem "$(wm_title "$wm")" "$(wm_missing)"; fi
    done
    WMS=("${found[@]}")
}

run_steps() {
    local wm
    if [ "$PACKAGES" = yes ]; then
        step "Package lists" prepare
        # Arch and its relatives only support fully upgraded systems
        if [ "$PM" = pacman ] || wants upgrade; then step "System upgrade" upgrade; fi
        step "Basics" basics
    fi
    drop_missing_wms
    if wants hardware && [ "$PACKAGES" = yes ]; then
        if [ "${#WANT_GPUS[@]}" -gt 0 ]; then step "Graphics" setup_graphics; fi
        case "$WANT_SOUND" in pipewire | pulseaudio) step "Sound" setup_sound ;; esac
    fi
    if [ "${#WMS[@]}" -gt 0 ]; then
        if [ "$PACKAGES" = yes ] && [ "$(init_system)" != systemd ]; then step "Session services" seat_services; fi
        if wants_x11_wm || wants_wayland_wm; then step "Tools for the desktop" shared_tools; fi
        if wants_x11_wm; then step "Tools for X11" x11_tools; fi
        if wants_wayland_wm; then step "Tools for Wayland" wayland_tools; fi
        for wm in "${WMS[@]}"; do step "$(wm_title "$wm")" "wm_$wm"; done
    fi
    # After the desktop, whose programs these tray icons can share
    if wants hardware && [ "$PACKAGES" = yes ]; then
        if [ "$WANT_BLUETOOTH" = yes ]; then step "Bluetooth" setup_bluetooth; fi
        if [ "$WANT_WIFI" = yes ]; then step "NetworkManager" setup_wifi; fi
    fi
    if [ "${#WMS[@]}" -gt 0 ] && [ "$PACKAGES" = yes ]; then step "Login screen" login_screen; fi
    if wants hardware && [ "$PACKAGES" = yes ] && [ "$CONTAINER$WSL" = nono ]; then
        step "Settings for a $MACHINE" "setup_$MACHINE"
    fi
    if wants browsers || wants editors || wants chat || wants media || wants notes || wants dev; then
        step "Flatpak" setup_flatpak
        if [ "$PM" = pacman ] && [ "$PACKAGES" = yes ]; then step "AUR helper" aur_helper; fi
    fi
    for wm in browsers editors chat media notes; do
        if wants "$wm"; then step "$(part_title "$wm")" "install_$wm"; fi
    done
    if wants dev; then step "Dev tools" install_dev; fi
    if wants shell; then step "Shell" setup_shell; fi
    # Last, because from here on the network may be a different one
    if wants hardware && [ "$WANT_WIFI" = yes ] && [ "$PACKAGES" = yes ]; then step "Network" switch_network; fi
}

clean_up() {
    release_services
    rm -rf "$STATE"
}

interrupted() {
    say ""
    say "${RED}Stopped.${NC} Run the same command again to continue; what is done stays done."
    exit 130
}

open_log() {
    LOG=/var/log/dev-setup.log
    mkdir -p /var/log
    if [ -f "$LOG" ]; then mv -f "$LOG" "$LOG.1"; fi
    : >"$LOG" || die "Cannot write $LOG. Is the disk full or read-only?"
    chmod 644 "$LOG"
}

# ── Main ─────────────────────────────────────────────────────────
main() {
    local machine
    read_options "$@"
    machine="$MACHINE"
    STATE="$(mktemp -d)" || die "Cannot create a temporary folder. Is the disk full?"
    trap clean_up EXIT
    trap interrupted INT TERM HUP
    cd / || exit 1

    detect_everything
    [ "$PACKAGES" = yes ] || without_part upgrade
    load_names
    header "Dev Environment Setup"
    info "$DISTRO_NAME ($ARCH)"
    explain_system
    if [ "$DRY_RUN" = no ] && [ "$(id -u)" -ne 0 ]; then die "This needs root rights. Start install.sh instead."; fi
    detect_user "$WANT_USER"
    build_index cached

    choose_machine
    choose_wm
    fill_defaults
    while :; do
        show_plan
        if [ "$DRY_RUN" = yes ]; then
            show_packages
            say ""
            info "Nothing was changed. Leave out --dry-run to start."
            return 0
        fi
        ask "Start? (yes, no, change)" yes
        case "${REPLY,,}" in
            y | yes) break ;;
            n | no) say "Nothing was changed."; return 0 ;;
            c | change) change_plan ;;
            *) say "  Please answer yes, no or change." ;;
        esac
    done

    open_log
    say ""
    say "This can take up to an hour, mostly for downloads. It won't ask anything else."
    {
        echo "$DISTRO_NAME, $ARCH, $LIBC, $PM, $(init_system), user $USER_NAME"
        echo "options: $*  (machine: ${machine:-not given} -> $MACHINE, wm: ${WMS[*]:-none})"
    } >>"$LOG"
    if [ "$PM" = nix ]; then run_nixos; else run_steps; fi
    print_report
}

main "$@"
exit $?
