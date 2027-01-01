# shellcheck shell=bash
# ================================================================
#  Browsers, editors, chat, media and notes
#
#    app NAME COMMANDS METHOD...
#
#  Tries the methods in order until one works:
#    pkg:KEY              the distro's own package
#    flatpak:ID           from Flathub, the same on every distro
#    aur:NAME             Arch User Repository
#    anything else        a function below: vendor archive or download
# ================================================================

app() {
    local name="$1" commands="$2" command method from
    shift 2
    for command in ${commands//,/ }; do
        if have "$command" && ! only_a_stub "$command"; then ok "$name" "was already there"; return; fi
    done
    command="${commands%%,*}"
    for method; do
        echo "+ $name: trying $method"
        case "$method" in
            pkg:*)
                offered "${method#*:}" && add_packages extras "${method#*:}" || continue
                from="$DISTRO_NAME package"
                ;;
            flatpak:*) flatpak_install "${method#*:}" "$command" || continue; from=Flatpak ;;
            aur:*) aur_install "${method#*:}" || continue; from=AUR ;;
            *) "$method" || continue; from="${method//_/ }" ;;
        esac
        ! only_a_stub "$command" || continue
        ok "$name" "$from"
        return
    done
    problem "$name" "none of the ways to install it worked on $DISTRO_NAME ($ARCH)"
}

# Some of Ubuntu's commands do nothing but complain that their snap is missing
only_a_stub() { [ ! -x "/snap/bin/$1" ] && grep -qs "requires the $1 snap" "$(command -v "$1")"; }

only_x86_64() {
    [ "$ARCH" = x86_64 ] && return 0
    skipped "$1" "only made for x86_64 computers, this one is $ARCH"
    return 1
}

# ── Browsers ─────────────────────────────────────────────────────
# Ubuntu's "firefox" package only installs a snap
firefox_package() {
    if [ "$PM" = apt ] && apt-cache policy firefox-esr firefox | grep -q 'Candidate:.*snap'; then return 1; fi
    offered firefox && add_packages extras firefox
}

mozilla_repository() {
    [ "$PM" = apt ] || return 1
    apt_vendor mozilla https://packages.mozilla.org/apt/repo-signing-key.gpg \
        /etc/apt/keyrings/packages.mozilla.org.asc https://packages.mozilla.org/apt mozilla main || return 1
    # Without this, Ubuntu's shell package would win because of its version
    printf 'Package: *\nPin: origin packages.mozilla.org\nPin-Priority: 1000\n' >/etc/apt/preferences.d/mozilla
    pm_install --allow-downgrades firefox ||
        { rm -f /etc/apt/sources.list.d/mozilla.sources /etc/apt/preferences.d/mozilla; return 1; }
}

brave_repository() {
    case "$PM" in
        apt)
            apt_vendor brave-browser \
                https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg \
                /usr/share/keyrings/brave-browser-archive-keyring.gpg \
                https://brave-browser-apt-release.s3.brave.com stable main
            ;;
        dnf | zypper) rpm_vendor brave-browser https://brave-browser-rpm-release.s3.brave.com/brave-browser.repo ;;
        *) return 1 ;;
    esac && pm_install brave-browser
}

librewolf_repository() {
    case "$PM" in
        apt) pm_install extrepo && extrepo enable librewolf && apt_get update ;;
        dnf | zypper) rpm_vendor librewolf https://repo.librewolf.net/librewolf.repo ;;
        *) return 1 ;;
    esac && pm_install librewolf
}

install_browsers() {
    app Firefox firefox,firefox-esr firefox_package mozilla_repository flatpak:org.mozilla.firefox
    app Brave brave-browser,brave pkg:brave-browser brave_repository aur:brave-bin flatpak:com.brave.Browser
    app LibreWolf librewolf flatpak:io.gitlab.librewolf-community pkg:librewolf aur:librewolf-bin librewolf_repository
}

# ── Editors ──────────────────────────────────────────────────────
# release_tarball URL FOLDER PROGRAM COMMAND
# Unpacks a download to /opt and keeps it only if the program runs here.
release_tarball() {
    fetch "$1" "$STATE/release.tar" || return 1
    rm -rf "$2"
    mkdir -p "$2" /usr/local/bin
    if tar -xf "$STATE/release.tar" -C "$2" --strip-components=1 && "$2/$3" --version >/dev/null; then
        ln -sf "$2/$3" "/usr/local/bin/$4"
    else
        rm -rf "$2"
        return 1
    fi
}

neovim_release() {
    local arch="$ARCH"
    [ "$LIBC" = glibc ] || return 1
    [ "$arch" != aarch64 ] || arch=arm64
    release_tarball "https://github.com/neovim/neovim/releases/latest/download/nvim-linux-$arch.tar.gz" \
        /opt/nvim bin/nvim nvim
}

helix_release() {
    local version
    version="$(latest_release helix-editor/helix)" || return 1
    release_tarball "https://github.com/helix-editor/helix/releases/download/$version/helix-$version-$ARCH-linux.tar.xz" \
        /opt/helix hx hx
}

vscode_repository() {
    case "$PM" in
        apt)
            # Same file and key as the package itself uses, which rewrites them
            apt_vendor vscode https://packages.microsoft.com/keys/microsoft.asc \
                /usr/share/keyrings/microsoft.gpg https://packages.microsoft.com/repos/code stable main
            ;;
        dnf | zypper)
            rpm --import https://packages.microsoft.com/keys/microsoft.asc
            rpm_vendor vscode - <<'REPO'
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
autorefresh=1
type=rpm-md
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc
REPO
            ;;
        *) return 1 ;;
    esac && pm_install code
}

install_editors() {
    # Debian and Ubuntu ship Neovim versions too old for most plugins
    if [ "$PM" = apt ]; then app Neovim nvim neovim_release pkg:neovim
    else app Neovim nvim pkg:neovim neovim_release
    fi
    app Helix hx,helix pkg:helix helix_release flatpak:com.helix_editor.Helix
    # Arch calls the command "helix", everyone else "hx"
    if have helix && ! have hx; then mkdir -p /usr/local/bin; ln -sf "$(command -v helix)" /usr/local/bin/hx; fi
    app "VS Code" code,code-oss vscode_repository aur:visual-studio-code-bin flatpak:com.visualstudio.code pkg:vscode
}

# ── Chat ─────────────────────────────────────────────────────────
discord_download() {
    [ "$PM" = apt ] || return 1
    fetch "https://discord.com/api/download?platform=linux&format=deb" "$STATE/discord.deb" || return 1
    chmod 644 "$STATE/discord.deb"
    pm_install_file "$STATE/discord.deb"
}

install_chat() {
    if only_x86_64 Discord; then
        app Discord discord,Discord pkg:discord flatpak:com.discordapp.Discord discord_download
    fi
    app Telegram telegram-desktop,Telegram flatpak:org.telegram.desktop pkg:telegram-desktop
}

# ── Media ────────────────────────────────────────────────────────
dopamine_release() {
    local version kind
    case "$PM" in apt) kind=deb ;; dnf | zypper) kind=rpm ;; *) return 1 ;; esac
    version="$(latest_release digimezzo/dopamine)" || return 1
    fetch "https://github.com/digimezzo/dopamine/releases/download/$version/Dopamine-${version#v}.$kind" \
        "$STATE/dopamine.$kind" || return 1
    chmod 644 "$STATE/dopamine.$kind"
    pm_install_file "$STATE/dopamine.$kind"
}

# For distros without deb or rpm. Unpacked, an AppImage needs no FUSE.
dopamine_appimage() {
    local version
    [ "$LIBC" = glibc ] || return 1
    version="$(latest_release digimezzo/dopamine)" || return 1
    mkdir -p "$STATE/dopamine"
    fetch "https://github.com/digimezzo/dopamine/releases/download/$version/Dopamine-${version#v}.AppImage" \
        "$STATE/dopamine/app" || return 1
    chmod +x "$STATE/dopamine/app"
    ( cd "$STATE/dopamine" && ./app --appimage-extract >/dev/null ) || return 1
    rm -rf /opt/dopamine
    mkdir -p /usr/local/bin /usr/local/share/applications
    cp -r "$STATE/dopamine/squashfs-root" /opt/dopamine || return 1
    chmod -R a+rX /opt/dopamine
    # Chromium's sandbox, set up the way it asks for
    [ ! -e /opt/dopamine/chrome-sandbox ] || chmod 4755 /opt/dopamine/chrome-sandbox
    ln -sf /opt/dopamine/AppRun /usr/local/bin/dopamine
    printf '[Desktop Entry]\nType=Application\nName=Dopamine\nExec=/usr/local/bin/dopamine\nIcon=%s\nCategories=AudioVideo;Audio;\n' \
        "$(find /opt/dopamine -maxdepth 1 -name '*.png' | head -n 1)" >/usr/local/share/applications/dopamine.desktop
}

install_media() {
    app "OBS Studio" obs pkg:obs-studio flatpak:com.obsproject.Studio
    app VLC vlc pkg:vlc flatpak:org.videolan.VLC
    if only_x86_64 Spotify; then
        app Spotify spotify,spotify-launcher flatpak:com.spotify.Client pkg:spotify
    fi
    if only_x86_64 Dopamine; then
        app Dopamine dopamine dopamine_release aur:dopamine-bin dopamine_appimage flatpak:io.github.digimezzo.dopamine
    fi
}

# ── Notes ────────────────────────────────────────────────────────
install_notes() {
    app Obsidian obsidian flatpak:md.obsidian.Obsidian pkg:obsidian
}
