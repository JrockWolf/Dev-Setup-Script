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
for file in ui detect system packages hardware desktop choices apps dev nixos; do
    # shellcheck source=/dev/null
    . "$SRC/lib/$file.sh"
done

# What there is to do besides the apps, which are in choices.sh
PARTS_ALL=(upgrade hardware wm)
RUN_DATE="$(date +%Y-%m-%d_%H%M%S)"

# ── Options ──────────────────────────────────────────────────────
MACHINE=""
WMS=()
WM_CHOSEN=no
ASKED_GPU=auto
ASKED_SOUND=auto
ASKED_BLUETOOTH=auto
ASKED_WIFI=auto
WANT_USER=""
PARTS=("${PARTS_ALL[@]}")
PARTS_CHOSEN=no
SKIPPED=()
PARU_ASKED=no
DRY_RUN=no

# one_of OPTION VALUE ALLOWED...
one_of() {
    local option="$1" value="$2" allowed
    shift 2
    for allowed; do [ "$value" != "$allowed" ] || return 0; done
    die "$option: '$value' is not one of: $*"
}

wants() { is_in "$1" "${PARTS[@]}"; }

without_part() {
    local part
    local -a left=()
    for part in "${PARTS[@]}"; do [ "$part" = "$1" ] || left+=("$part"); done
    PARTS=("${left[@]}")
}

read_options() {
    local name
    local -a only=()
    while [ $# -gt 0 ]; do
        case "$1" in --*=*) set -- "${1%%=*}" "${1#*=}" "${@:2}" ;; esac
        case "$1" in
            --wm | --apps | --gpu | --sound | --bluetooth | --wifi | --skip | --only | --user)
                [ -n "${2:-}" ] || die "$1 needs a value, see --help"
                [ "$1" = --user ] || set -- "$1" "${2,,}" "${@:3}"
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
            --apps)
                for name in ${2//,/ }; do
                    one_of "$1" "$name" all none "${APP_GROUPS[@]}" "${APP_ALL[@]}"
                    APPS_ASKED+=("$name")
                done
                APPS_CHOSEN=yes
                ;;
            --gpu)
                for name in ${2//,/ }; do one_of "$1" "$name" auto nvidia amd intel none; done
                ASKED_GPU="${2//,/ }"
                ;;
            --sound) one_of "$1" "$2" auto pipewire pulseaudio keep none; ASKED_SOUND="$2" ;;
            --bluetooth) one_of "$1" "$2" auto yes no; ASKED_BLUETOOTH="$2" ;;
            --wifi) one_of "$1" "$2" auto yes no; ASKED_WIFI="$2" ;;
            --skip | --only)
                for name in ${2//,/ }; do
                    one_of "$1" "$name" "${PARTS_ALL[@]}" apps "${APP_GROUPS[@]}" "${APP_ALL[@]}"
                    if [ "$1" = --only ]; then only+=("$name")
                    elif [ "$name" = apps ]; then SKIPPED+=("${APP_GROUPS[@]}")
                    else SKIPPED+=("$name")
                    fi
                done
                ;;
            --user) WANT_USER="$2" ;;
            *) die "Unknown option $1, see --help" ;;
        esac
        shift 2
    done
    if [ "${#only[@]}" -gt 0 ]; then
        PARTS=() PARTS_CHOSEN=yes
        for name in "${PARTS_ALL[@]}"; do if is_in "$name" "${only[@]}"; then PARTS+=("$name"); fi; done
        # With "apps", which ones is as open as without --only
        if ! is_in apps "${only[@]}"; then
            APPS_ASKED+=("${only[@]}")
            APPS_CHOSEN=yes
        fi
    fi
    # Only worth a word if someone really asked for it
    if is_in paru "${APPS_ASKED[@]}"; then PARU_ASKED=yes; fi
    mapfile -t APPS_ASKED < <(app_names "${APPS_ASKED[@]}")
    mapfile -t APPS_SKIPPED < <(app_names "${SKIPPED[@]}")
    if [ "${#APPS_SKIPPED[@]}" -eq "${#APP_ALL[@]}" ]; then APPS_CHOSEN=yes; fi
}

can_do_hardware() { [ "$PACKAGES" = yes ] || [ "$PM" = nix ]; }

# Leaves out what was skipped and what this system can't do
decide_parts() {
    local name
    if [ "$PARTS_CHOSEN" = no ] && [ -n "$LAST_PARTS" ]; then
        PARTS=()
        for name in $LAST_PARTS; do if is_in "$name" "${PARTS_ALL[@]}"; then PARTS+=("$name"); fi; done
    fi
    for name in "${SKIPPED[@]}"; do without_part "$name"; done
    [ "$PACKAGES" = yes ] || without_part upgrade
    can_do_hardware || without_part hardware
}

# ── Questions ────────────────────────────────────────────────────
choose_machine() {
    [ -z "$MACHINE" ] || return 0
    case "$LAST_MACHINE" in laptop | desktop) MACHINE="$LAST_MACHINE" ;; *) MACHINE="$MACHINE_GUESS" ;; esac
    if [ "$ASSUME_YES" = no ]; then ask_machine
    else info "Looks like a $MACHINE_GUESS: $MACHINE_REASON."
    fi
}

ask_machine() {
    say ""
    say "${BOLD}What kind of computer is this?${NC}  It looks like a $MACHINE_GUESS: $MACHINE_REASON."
    say "  1)  Laptop    battery in the bar, brightness keys, touchpad gestures, power saving"
    say "  2)  Desktop   full performance, never sleeps by itself, no battery widgets"
    while :; do
        ask "Your choice" "$(if [ "$MACHINE" = laptop ]; then echo 1; else echo 2; fi)"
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
    ! is_in "$1" "${X11_WMS[@]}" || x11_possible || return 1
    case "$1" in
        qtile | dwm) return 0 ;;        # from PyPI, from source
        hyprland) offered hyprland || [ -n "$(hyprland_copr)" ] ;;
        *) offered "$1" ;;
    esac
}

wm_missing() {
    if [ "$PACKAGES" = yes ] && is_in "$1" "${X11_WMS[@]}" && ! x11_possible; then
        echo "it needs X11, which $DISTRO_NAME no longer has"
    elif [ "$PACKAGES" = yes ]; then echo "$DISTRO_NAME has no package for it"
    elif [ "$PM" = nix ]; then echo "not available through this script on NixOS"
    else echo "it has to be installed first, see above"
    fi
}

# Why this one may be no fun here
wm_doubt() {
    case "$1" in
        kde | cinnamon | hyprland) ;;
        *) return ;;
    esac
    if ! has_3d; then echo "slow here, without 3D graphics"
    elif [ "$1" != hyprland ] && little_memory; then echo "slow here, with $(memory_gb) GB of memory"
    fi
}

choose_wms() {
    local name
    [ "$WM_CHOSEN" = no ] && wants wm || return 0
    if [ -n "$LAST_WMS" ]; then
        for name in $LAST_WMS; do if is_in "$name" "${WM_ALL[@]}"; then WMS+=("$name"); fi; done
    elif [ "$CONTAINER$WSL" = nono ]; then
        if wm_exists i3; then WMS=(i3)          # light, works everywhere, easy to leave
        elif [ "$PACKAGES" = yes ] && ! x11_possible && wm_exists kde; then WMS=(kde)
        fi
    fi
    [ "$ASSUME_YES" = yes ] || ask_wms
}

ask_wms() {
    local i name note doubt default=0 valid
    local -a numbers=()
    say ""
    say "${BOLD}Which window managers or desktops do you want?${NC}  Several are fine, for example 1,3."
    for name in "${WMS[@]}"; do
        for i in "${!WM_ALL[@]}"; do if [ "${WM_ALL[i]}" = "$name" ]; then numbers+=("$((i + 1))"); fi; done
    done
    [ "${#numbers[@]}" -eq 0 ] || default="$(comma_list "${numbers[@]}")"
    for i in "${!WM_ALL[@]}"; do
        name="${WM_ALL[i]}"
        note="$(wm_about "$name")" doubt="$(wm_doubt "$name")"
        if ! wm_exists "$name"; then note="${YELLOW}not available for $DISTRO_NAME${NC}"
        elif [ -n "$doubt" ]; then note+=", ${YELLOW}$doubt${NC}"
        fi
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
                    if is_in "${name,,}" "${WM_ALL[@]}"; then wants_wm "${name,,}" || WMS+=("${name,,}")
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
    wants wm || WMS=()
    case "$ASKED_GPU" in
        auto) if [ "$virtual" = yes ]; then WANT_GPUS=(); else WANT_GPUS=("${GPUS[@]}"); fi ;;
        none) WANT_GPUS=() ;;
        *) read -ra WANT_GPUS <<<"$ASKED_GPU" ;;
    esac
    WANT_SOUND="$ASKED_SOUND" WANT_BLUETOOTH="$ASKED_BLUETOOTH" WANT_WIFI="$ASKED_WIFI"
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
}

ask_drivers() {
    local name
    while :; do
        ask "Graphics driver: nvidia, amd, intel (several with commas) or none" "$(comma_list "${WANT_GPUS[@]}")"
        ASKED_GPU="${REPLY//,/ }"
        for name in $ASKED_GPU; do
            case "$name" in nvidia | amd | intel | none) ;; *) continue 2 ;; esac
        done
        break
    done
    while :; do
        ask "Sound: pipewire, pulseaudio, keep (what is there now) or none" "$WANT_SOUND"
        case "$REPLY" in pipewire | pulseaudio | keep | none) ASKED_SOUND="$REPLY"; break ;; esac
    done
    if confirm "Bluetooth?" "$WANT_BLUETOOTH"; then ASKED_BLUETOOTH=yes; else ASKED_BLUETOOTH=no; fi
    if confirm "Network and Wi-Fi with NetworkManager?" "$WANT_WIFI"; then ASKED_WIFI=yes; else ASKED_WIFI=no; fi
    wants hardware || PARTS+=(hardware)
}

change_plan() {
    say ""
    say "${BOLD}What do you want to change?${NC}"
    say "  1)  The kind of computer"
    say "  2)  Window managers and desktops"
    say "  3)  Apps and tools"
    ! can_do_hardware || say "  4)  Drivers: graphics, sound, Bluetooth, Wi-Fi"
    while :; do
        ask "Your choice" 3
        case "$REPLY" in
            1) ask_machine ;;
            2)
                wants wm || PARTS+=(wm)
                ask_wms
                ;;
            3) ask_apps ;;
            4) if can_do_hardware; then ask_drivers; fi ;;
            *) say "  Please enter one of the numbers."; continue ;;
        esac
        fill_defaults
        return
    done
}

# ── Plan ─────────────────────────────────────────────────────────
comma_list() { if [ $# -eq 0 ]; then echo none; else local IFS=,; echo "$*" | sed 's/,/, /g'; fi; }

wm_titles() { for name; do wm_title "$name"; done | paste -sd, - | sed 's/,/, /g'; }

# A row of the plan, wrapped to fit into 80 columns
say_row() {
    local title="$1" line
    while IFS= read -r line; do
        say "$(printf '  %-13s %s' "$title" "${line% }")"
        title=""
    done < <(fold -s -w 62 <<<"$2")
}

show_plan() {
    local name
    local -a names=()
    header "Plan for $DISTRO_NAME, user $USER_NAME"
    say_row Computer "$MACHINE"
    if wants wm; then say_row Desktop "$(if [ "${#WMS[@]}" -eq 0 ]; then echo none; else wm_titles "${WMS[@]}"; fi)"; fi
    if wants hardware; then
        say_row Graphics "$(comma_list "${WANT_GPUS[@]}")"
        say_row Sound "$(if [ "$WANT_SOUND" = keep ]; then echo "left as it is, $(sound_server)" | sed 's/, $//'; else echo "$WANT_SOUND"; fi)"
        say_row Bluetooth "$WANT_BLUETOOTH"
        say_row Wi-Fi "$(if [ "$WANT_WIFI" = yes ]; then echo NetworkManager; else echo "left as it is"; fi)"
    fi
    for name in "${APP_GROUPS[@]}"; do
        mapfile -t names < <(group_apps "$name")
        [ "${#names[@]}" -eq 0 ] || say_row "$(group_title "$name")" "$(app_titles "${names[@]}")"
    done
    [ "${#APPS[@]}" -gt 0 ] || say_row Apps none
    if wants upgrade; then say_row System "upgraded first"; fi
    say ""
    show_space
    if [ "$ASSUME_YES" = yes ]; then
        for name in "${WHY_OFF[@]}"; do say_wrapped "$YELLOW" "Left out: $name."; done
        [ "${#WHY_OFF[@]}" -eq 0 ] || say "  To get them anyway, name what you want with --apps."
    fi
    mapfile -t names < <(for name in "${APPS_ASKED[@]}"; do [ "$name" = paru ] || app_possible "$name" || echo "$name"; done)
    [ "${#names[@]}" -eq 0 ] || say_wrapped "$YELLOW" "Left out: $(app_titles "${names[@]}"), not made for $ARCH processors."
    if [ "$PARU_ASKED" = yes ] && ! app_possible paru; then
        say_wrapped "$YELLOW" "Left out: paru, which is for normal users on Arch Linux and its relatives."
    fi
    if wants_wm hyprland && ! have Hyprland && ! offered hyprland && [ -n "$(hyprland_copr)" ]; then
        warn "$DISTRO_NAME has no Hyprland package. It will come from the community archive"
        warn "copr.fedorainfracloud.org/coprs/$(hyprland_copr), which Fedora doesn't check."
    fi
    for name in "${WMS[@]}"; do
        if ! wm_exists "$name"; then warn "$(wm_title "$name") will be left out: $(wm_missing "$name")."
        elif [ -n "$(wm_doubt "$name")" ]; then warn "$(wm_title "$name") will be $(wm_doubt "$name")."
        fi
    done
    if [ "$USER_NAME" = root ] && [ "${#WMS[@]}" -gt 0 ] && [ "$CONTAINER" = no ]; then
        warn "There is no normal user, only root, and login screens don't let root in."
        warn "Better stop here, run 'useradd -m NAME && passwd NAME', and start again with --user NAME."
    fi
    if [ "$LIVE_USB" = yes ]; then
        warn "This is a live system. Everything will be gone after a restart; install $DISTRO_NAME first."
    fi
}

# The package names behind the plan. They are read out of the functions
# themselves, so this list can't get out of date.
show_packages() {
    local key names
    local -a functions=(basics)
    for key in "${APPS[@]}"; do
        functions+=("get_$key")
        if from_flathub "$key"; then functions+=(setup_flatpak); fi
    done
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
    header "Packages"
    [ -s "$STATE/index" ] || info "There are no package lists on this computer yet, so the names are unchecked."
    # needed KEY..., helpers KEY..., extras KEY..., by_package TITLE COMMAND KEY... and app NAME pkg:KEY
    declare -f "${functions[@]}" |
        sed -nE 's/.*(needed|needed_by_config|helpers|extras|by_package [A-Za-z]+ [a-z0-9]+) ([a-z0-9 -]+).*/\2/p; s/.* pkg:([a-z0-9-]+).*/\1/p' |
        tr ' ' '\n' | grep '^[a-z]' | sort -u | while read -r key; do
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
    repair_packages
    enable_archives
    if refresh_lists; then ok "Package lists"; else problem "Package lists" "not all of them could be refreshed, see $LOG"; fi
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
    generate_language
}

# Some programs refuse to start if the system's language was set but never
# generated, as easily happens when Linux was installed by hand. The status bar
# of i3 is one of them, and Waybar loses its clock.
generate_language() {
    local language file
    [ "$LIBC" = glibc ] && [ "$PACKAGES" = yes ] && have locale || return 0
    language="$(cat /etc/locale.conf /etc/default/locale 2>/dev/null |
        sed -n 's/^ *LANG="*\([A-Za-z0-9_.@-]*\).*/\1/p' | tail -n 1)"
    case "${language,,}" in *.utf8 | *.utf-8) language="${language%.*}.UTF-8" ;; esac
    # It complains, or it is there already
    [ -n "$language" ] && [ -n "$(LC_ALL="$language" locale 2>&1 >/dev/null)" ] || return 0
    echo "+ the language $language was never generated"
    case "$PM" in
        apt) pm_install locales ;;
        dnf) pm_install "glibc-langpack-${language%%_*}" ;;
        zypper) pm_install glibc-locale ;;
        xbps) pm_install glibc-locales ;;
    esac
    for file in /etc/locale.gen /etc/default/libc-locales; do
        [ -f "$file" ] || continue
        sed -i "s/^#[[:space:]]*\(${language//./\\.}[[:space:]]\)/\1/" "$file"
        grep -q "^${language//./\\.}[[:space:]]" "$file" || echo "$language ${language##*.}" >>"$file"
    done
    if [ "$PM" = xbps ]; then xbps-reconfigure -f glibc-locales
    elif have locale-gen; then locale-gen
    fi
    [ -z "$(LC_ALL="$language" locale 2>&1 >/dev/null)" ] ||
        problem Language "$language is set as the system's language, but could not be generated"
}

# Now that the package lists are complete: what can't be had is reported
# once, instead of letting every step around it fail
drop_missing_wms() {
    local wm
    local -a found=() others=()
    for wm in "${WMS[@]}"; do
        if wm_exists "$wm"; then found+=("$wm"); else problem "$(wm_title "$wm")" "$(wm_missing "$wm")"; fi
    done
    if [ "${#WMS[@]}" -gt 0 ] && [ "${#found[@]}" -eq 0 ]; then
        for wm in "${WM_ALL[@]}"; do if wm_exists "$wm"; then others+=("$wm"); fi; done
        [ "${#others[@]}" -eq 0 ] ||
            remember "$DISTRO_NAME does have: $(comma_list "${others[@]}"). Run this again with --wm and one of these."
    fi
    WMS=("${found[@]}")
}

run_steps() {
    local name title
    if [ "$PACKAGES" = yes ]; then
        step "Package lists" prepare
        # Arch and its relatives only support fully upgraded systems
        if [ "$PM" = pacman ] || wants upgrade; then step "System upgrade" upgrade; fi
        step "Basics" basics
    fi
    drop_missing_wms
    if wants hardware; then
        if [ "${#WANT_GPUS[@]}" -gt 0 ]; then step "Graphics" setup_graphics; fi
        case "$WANT_SOUND" in pipewire | pulseaudio) step "Sound" setup_sound ;; esac
    fi
    if [ "${#WMS[@]}" -gt 0 ]; then
        if [ "$PACKAGES" = yes ] && [ "$(init_system)" != systemd ]; then step "Session services" seat_services; fi
        if wants_x11_wm || wants_wayland_wm; then step "Tools for the desktop" shared_tools; fi
        if wants_x11_wm; then step "Tools for X11" x11_tools; fi
        if wants_wayland_wm; then step "Tools for Wayland" wayland_tools; fi
        for name in "${WMS[@]}"; do
            title="$(wm_title "$name")"
            accounted_for "$title" step "$title" "wm_$name"
        done
    fi
    # After the desktop, whose programs these tray icons can share
    if wants hardware; then
        if [ "$WANT_BLUETOOTH" = yes ]; then step "Bluetooth" setup_bluetooth; fi
        if [ "$WANT_WIFI" = yes ]; then step "NetworkManager" setup_wifi; fi
    fi
    if [ "${#WMS[@]}" -gt 0 ] && [ "$PACKAGES" = yes ]; then step "Login screen" login_screen; fi
    if wants hardware && [ "$CONTAINER$WSL" = nono ] && { [ "$MACHINE" = laptop ] || wants_x11_wm || wants_wayland_wm; }; then
        step "Settings for a $MACHINE" "setup_$MACHINE"
    fi
    run_app_steps "${APP_GROUPS[@]}"
    # Last, because from here on the network may be a different one
    if wants hardware && [ "$WANT_WIFI" = yes ]; then step "Network" switch_network; fi
}

run_app_steps() {       # GROUP...
    local name
    for name; do
        if [ -n "$(group_apps "$name")" ]; then step "$(group_title "$name")" install_group "$name"; fi
    done
    if ! is_in shell "${SKIPPED[@]}" && { wants_app rust || wants_app node || wants_app java || wants_app fastfetch; }; then
        step "Startup files" startup_files
    fi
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
    : >"$STATE/report"
    trap clean_up EXIT
    trap interrupted INT TERM HUP
    cd / || exit 1

    detect_everything
    load_names
    header "Dev Environment Setup"
    info "$DISTRO_NAME ($ARCH)"
    show_specs
    explain_system
    if [ "$DRY_RUN" = no ] && [ "$(id -u)" -ne 0 ]; then die "This needs root rights. Start install.sh instead."; fi
    detect_user "$WANT_USER"
    load_choices
    decide_parts
    build_index cached
    first_index

    choose_machine
    choose_wms
    fill_defaults
    choose_apps
    show_plan
    if [ "$DRY_RUN" = yes ]; then
        show_packages
        say ""
        info "Nothing was changed. Leave out --dry-run to start."
        return 0
    fi
    while :; do
        ask "Start? (yes, no, change)" yes
        case "${REPLY,,}" in
            y | yes) break ;;
            n | no) say "Nothing was changed."; return 0 ;;
            c | change) change_plan; show_plan ;;
            *) say "  Please answer yes, no or change." ;;
        esac
    done

    open_log
    save_choices
    say ""
    say "This can take up to an hour, mostly for downloads. It won't ask anything else."
    {
        echo "$DISTRO_NAME, $ARCH, $LIBC, $PM, $(init_system), user $USER_NAME"
        echo "options: $*  (machine: ${machine:-not given} -> $MACHINE, wm: ${WMS[*]:-none}, apps: ${APPS[*]:-none})"
        echo "${CPU:-$ARCH}, $THREADS threads, $MEMORY MB, free: $FREE MB, needed: $NEED MB, screens: ${SCREENS[*]:-none}"
    } >>"$LOG"
    if [ "$PM" = nix ]; then run_nixos; else run_steps; fi
    print_report
}

main "$@"
exit $?
