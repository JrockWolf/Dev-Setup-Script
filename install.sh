#!/bin/sh
# ================================================================
#  Dev Environment Setup: one command for every Linux distro
#
#    curl -fsSL https://raw.githubusercontent.com/JrockWolf/Dev-Setup-Script/master/install.sh | sh
#
#  This file only needs a plain POSIX shell. It gets the rest of the
#  project, asks for root rights once, installs bash and curl where
#  they are missing and then starts setup.sh.
# ================================================================

set -u

REPO="${DEV_SETUP_REPO:-JrockWolf/Dev-Setup-Script}"
REF="${DEV_SETUP_REF:-master}"
TARBALL="${DEV_SETUP_TARBALL:-https://codeload.github.com/$REPO/tar.gz/$REF}"

WORK=""         # temporary folder, removed at the end
SRC=""          # where the project is

usage() {
    cat <<EOF
Dev Environment Setup for Linux

  curl -fsSL https://raw.githubusercontent.com/$REPO/$REF/install.sh | sh

Looks at the computer, suggests what suits it, and asks what you want. With
options it asks less:

  curl -fsSL https://raw.githubusercontent.com/$REPO/$REF/install.sh | sh -s -- --laptop --wm sway

  --laptop, --desktop   the kind of computer (default: has it a battery?)
      laptop            battery in the bar and warnings when it runs low,
                        brightness keys, touchpad gestures, power saving,
                        suspend when idle on battery
      desktop           full performance, never sleeps by itself, NumLock on
  --wm NAME,...         i3 sway hyprland bspwm awesome qtile fluxbox dwm
                        kde xfce cinnamon, or none (default: i3, or kde where
                        the distro has dropped X11)
  --apps NAME,...       only these apps and tools, or all, or none
                        (default: whatever suits memory, disk and processor)
      browsers          firefox brave librewolf
      editors           neovim helix vscode
      chat              discord telegram
      media             obs vlc spotify dopamine
      notes             obsidian
      dev               tools (compiler, make, git, git-lfs, tmux, jq, httpie)
                        python node rust go java docker psql opencode
                        beekeeper, and paru on Arch
      shell             fastfetch
  --skip NAME,...       leave out apps, whole groups of them, or these parts:
                        upgrade (of the system), hardware (drivers, power,
                        network), wm, apps
  --only NAME,...       do nothing but these apps, groups or parts
  --gpu NAME,...        nvidia amd intel none (default: what is built in)
  --sound NAME          pipewire pulseaudio keep none (default: keep what is
                        there, otherwise PipeWire)
  --bluetooth yes|no    default: yes on laptops and if there is an adapter
  --wifi yes|no         NetworkManager; default: yes on laptops and if there
                        is a Wi-Fi card
  --user NAME           who gets the configs (default: who starts this)
  -y, --yes             ask nothing and take the defaults
  --dry-run             only show the plan and the package names, change nothing
  -v, --verbose         show everything the commands print
  -h, --help            this text

Everything is logged to /var/log/dev-setup.log. Config files that exist
already are kept in ~/.config/dev-setup/backup. Running it again is safe: it
suggests what you chose the last time and only installs what is missing.
EOF
}

has() { command -v "$1" >/dev/null 2>&1; }
info() { printf '[INFO]  %s\n' "$*"; }
fail() { printf '[FAIL]  %s\n' "$*" >&2; exit 1; }

clean_up() { [ -z "$WORK" ] || rm -rf "$WORK"; }

download() {    # URL FILE
    if has curl; then curl -fsSL --retry 3 --connect-timeout 20 -o "$2" "$1"
    elif has wget; then wget -q -O "$2" "$1"
    elif has xbps-fetch; then xbps-fetch -o "$2" "$1" >&2       # a fresh Void has nothing else
    else return 1
    fi
}

# -- Root rights --------------------------------------------------
# Puts arguments into one string that a shell reads back unchanged
quoted() {
    for quoted_arg; do
        printf "'"
        printf '%s' "$quoted_arg" | sed "s/'/'\\\\''/g"
        printf "' "
    done
}

as_root() {
    if [ "$(id -u)" -eq 0 ]; then "$@"; return; fi
    # sudo cleans the environment, so what is needed is passed along by name
    set -- env DEV_SETUP_USER="$(id -un)" \
        DEV_SETUP_REPO="$REPO" DEV_SETUP_REF="$REF" DEV_SETUP_TARBALL="$TARBALL" \
        ${http_proxy:+http_proxy="$http_proxy"} ${https_proxy:+https_proxy="$https_proxy"} \
        ${HTTP_PROXY:+HTTP_PROXY="$HTTP_PROXY"} ${HTTPS_PROXY:+HTTPS_PROXY="$HTTPS_PROXY"} \
        ${no_proxy:+no_proxy="$no_proxy"} ${NO_PROXY:+NO_PROXY="$NO_PROXY"} \
        ${DEV_SETUP_SYSFS:+DEV_SETUP_SYSFS="$DEV_SETUP_SYSFS"} \
        ${DEV_SETUP_PROCFS:+DEV_SETUP_PROCFS="$DEV_SETUP_PROCFS"} \
        ${TERM:+TERM="$TERM"} ${NO_COLOR:+NO_COLOR="$NO_COLOR"} "$@"
    if has sudo && { sudo -n true 2>/dev/null || sudo -v; }; then sudo "$@"
    elif has doas && ! doas -n true 2>&1 | grep -q 'not permitted'; then doas "$@"
    elif has su; then
        info "Please enter the password of root."
        if ( : </dev/tty ) 2>/dev/null; then su -c "$(quoted "$@")" root </dev/tty
        else su -c "$(quoted "$@")" root
        fi
    else
        fail "This needs root rights, but there is no sudo, doas or su. Log in as root and start it again."
    fi
}

# -- Missing tools ------------------------------------------------
missing_tools() {
    for tool in bash tar gzip curl awk sed grep find cmp; do has "$tool" || printf '%s ' "$tool"; done
}

# Some small systems come without bash or curl
install_tools() {
    tools=""
    for tool in $(missing_tools); do
        case "$tool" in         # the package it comes in
            awk) tool=gawk ;;
            find) tool=findutils ;;
            cmp) tool=diffutils ;;
        esac
        tools="$tools $tool"
    done
    [ -n "$tools" ] || return 0
    info "Installing first:$tools"
    # shellcheck disable=SC2086  # a list of packages
    if has apt-get; then
        # The update check of a desktop may be at work at the same time
        apt-get -qq update || { sleep 20; apt-get -qq update; }
        DEBIAN_FRONTEND=noninteractive apt-get -y -qq -o DPkg::Lock::Timeout=600 install $tools ca-certificates
    elif has dnf; then dnf -y -q --setopt=skip_if_unavailable=1 install $tools
    elif has microdnf; then microdnf -y install $tools
    elif has yum; then yum -y -q install $tools
    elif has pacman; then pacman -Sy --needed --noconfirm $tools
    elif has zypper; then ZYPP_LOCK_TIMEOUT=600 zypper --non-interactive install $tools
    elif has xbps-install; then xbps-install -Suy xbps && xbps-install -Sy $tools
    elif has apk; then apk add --no-cache $tools
    elif has emerge; then emerge --quiet $tools
    elif has eopkg; then eopkg install -y $tools
    fi </dev/null >&2
}

# -- The project --------------------------------------------------
find_project() {
    # Started from a copy on the disk?
    case "$0" in
        install.sh | */install.sh)
            dir="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
            if [ -f "$dir/setup.sh" ] && [ -d "$dir/lib" ]; then SRC="$dir"; return; fi
            ;;
    esac
    for tool in tar gzip; do has "$tool" || fail "Please install $tool first, then start this again."; done
    info "Getting the setup from $(printf '%s' "$TARBALL" | sed 's|^[a-z]*://||; s|/tar.gz/| |')"
    download "$TARBALL" "$WORK/project.tar.gz" || fail "The download failed. Is the internet connection working?"
    mkdir -p "$WORK/project"
    # The archive has one top folder with an unknown name
    gzip -dc "$WORK/project.tar.gz" | ( cd "$WORK/project" && tar -xf - ) || fail "The download is damaged. Please try again."
    for dir in "$WORK"/project/*/; do
        if [ -f "$dir/setup.sh" ]; then SRC="${dir%/}"; return; fi
    done
    fail "The download has no setup.sh in it: $TARBALL"
}

main() {
    asks=yes
    dry=no
    for arg; do
        case "$arg" in
            -h | --help) usage; exit 0 ;;
            -y | --yes) asks=no ;;
            --dry-run) dry=yes ;;
        esac
    done
    # The sudo of openSUSE and the su of Debian leave some of these out
    for dir in /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin; do
        case ":$PATH:" in *":$dir:"*) ;; *) PATH="$PATH:$dir" ;; esac
    done
    export PATH
    [ "$(uname -s)" = Linux ] || fail "This is for Linux, and this computer runs $(uname -s)."
    case "${PREFIX:-}" in *com.termux*) fail "Termux on Android can't run Linux desktops, so this won't work here." ;; esac

    # With "curl ... | sh" the input is this script, so answers have to come
    # from the terminal itself
    if [ "$asks" = no ]; then exec 4</dev/null
    elif [ -t 0 ]; then exec 4<&0
    elif ( : </dev/tty ) 2>/dev/null; then exec 4</dev/tty
    elif [ "$dry" = yes ]; then exec 4</dev/null; set -- --yes "$@"
    else fail "There is no terminal to ask questions on. Add --yes to take the defaults, see --help."
    fi

    WORK="$(mktemp -d)" || fail "Cannot create a temporary folder. Is the disk full?"
    trap clean_up EXIT
    trap 'exit 130' INT TERM HUP

    if [ "$(id -u)" -eq 0 ]; then
        [ "$dry" = yes ] || install_tools
    elif [ "$dry" = no ]; then
        # Get everything first, so that root rights are asked for only once
        if has tar && has gzip; then
            find_project
        else
            SRC="$WORK"
            download "https://raw.githubusercontent.com/$REPO/$REF/install.sh" "$SRC/install.sh" ||
                fail "The download failed. Is the internet connection working?"
        fi
        as_root sh "$SRC/install.sh" "$@" <&4
        return
    fi
    for tool in bash awk sed grep; do has "$tool" || fail "Please install $tool first, then start this again."; done
    find_project
    bash "$SRC/setup.sh" "$@" <&4
}

# On the last line, so that a download that breaks off does nothing at all
main "$@"; exit $?
