# shellcheck shell=bash
# ================================================================
#  Window managers, desktops and the login screen
#
#  One wm_NAME function each. Package names come from packages.list,
#  the config files from configs/.
# ================================================================

# In the order of the menu
WM_ALL=(i3 sway hyprland bspwm awesome qtile fluxbox dwm kde xfce cinnamon)

wm_title() {
    case "$1" in
        i3) echo "i3" ;;
        sway) echo "Sway" ;;
        hyprland) echo "Hyprland" ;;
        bspwm) echo "bspwm" ;;
        awesome) echo "AwesomeWM" ;;
        qtile) echo "Qtile" ;;
        fluxbox) echo "Fluxbox" ;;
        dwm) echo "dwm" ;;
        kde) echo "KDE Plasma" ;;
        xfce) echo "XFCE" ;;
        cinnamon) echo "Cinnamon" ;;
        none) echo "none" ;;
    esac
}

wm_about() {
    case "$1" in
        i3) echo "X11 tiling WM, i3bar + i3status, purple themed" ;;
        sway) echo "Wayland tiling WM, waybar, purple themed" ;;
        hyprland) echo "Wayland compositor, waybar, purple themed" ;;
        bspwm) echo "X11 tiling WM, polybar, purple themed" ;;
        awesome) echo "X11 dynamic WM, wibox, purple themed" ;;
        qtile) echo "X11 tiling WM, built-in bar, purple themed" ;;
        fluxbox) echo "X11 stacking WM, built-in toolbar, purple themed" ;;
        dwm) echo "X11 minimal WM, compiled from source, purple themed" ;;
        kde) echo "full desktop" ;;
        xfce) echo "light full desktop" ;;
        cinnamon) echo "full desktop, Windows-like" ;;
    esac
}

wants_any() {
    local wm
    for wm; do if wants_wm "$wm"; then return 0; fi; done
    return 1
}
X11_WMS=(i3 bspwm awesome qtile fluxbox dwm)
wants_x11_wm() { wants_any "${X11_WMS[@]}"; }
wants_wayland_wm() { wants_any sway hyprland; }

# RHEL 10 and its relatives have dropped the X11 server
have_xorg() { have Xorg || [ -x /usr/libexec/Xorg ] || [ -x /usr/lib/xorg/Xorg ]; }
x11_possible() {
    ! have_xorg || return 0
    if needs_epel && [ "${DISTRO_VERSION%%.*}" -ge 10 ] 2>/dev/null; then return 1; fi
    offered xserver
}

# ── Versions ─────────────────────────────────────────────────────
first_version() { grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n 1; }

# at_least VERSION WANTED
at_least() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]; }

# newer_than COMMAND VERSION TAG [OLD_TAG]   prints the tag for this version
tag_for() {
    local version
    version="$("$1" --version 2>/dev/null | first_version)"
    if [ -n "$version" ] && at_least "$version" "$2"; then echo "$3"; else echo "${4:-}"; fi
}

package_version() {
    local name
    name="$(resolve "$1")" || return 1
    case "$PM" in
        apt) dpkg-query -W -f='${Version}' "${name%% *}" ;;
        dnf | zypper) rpm -q --qf '%{VERSION}' "${name%% *}" ;;
        pacman) pacman -Q "${name%% *}" ;;
        xbps) xbps-query -p pkgver "${name%% *}" ;;
        apk) apk list --installed "${name%% *}" ;;
        *) return 1 ;;
    esac 2>/dev/null | first_version
}

# ── Shared tools ─────────────────────────────────────────────────
icon_font() {
    local dir=/usr/local/share/fonts/nerd-symbols
    needed font-mono font-emoji
    extras font-awesome font-nerd-symbols
    if ! fc-list 2>/dev/null | grep -qi 'symbols nerd font'; then
        # Most distros don't have it, and the bars draw all icons with it
        if fetch https://github.com/ryanoasis/nerd-fonts/releases/latest/download/NerdFontsSymbolsOnly.tar.xz \
            "$STATE/nerd.tar.xz"; then
            mkdir -p "$dir"
            tar -xJf "$STATE/nerd.tar.xz" -C "$dir"
            chmod -R a+rX "$dir"
        fi
    fi
    fc-cache -f >/dev/null 2>&1
    if fc-list | grep -qi 'symbols nerd font'; then ok "Icon font" "Symbols Nerd Font"
    elif fc-list | grep -qi 'font *awesome'; then ok "Icon font" "Font Awesome, a few icons may be missing"
    else problem "Icon font" "could not be installed, the bars will show boxes instead of icons"
    fi
}

terminal_app() {
    local name
    extras alacritty
    if ! have alacritty; then
        for name in kitty foot xterm; do
            [ "$name" != foot ] || ! wants_x11_wm || continue
            extras "$name"
            if have "$name"; then
                remember "$DISTRO_NAME has no Alacritty package, so the configs use $name."
                break
            fi
        done
    fi
    if have alacritty; then
        # 0.13 switched its config from YAML to TOML
        if [ "$(tag_for alacritty 0.13 toml)" = toml ]; then
            put alacritty/alacritty.toml .config/alacritty/alacritty.toml
        else
            put alacritty/alacritty.yml .config/alacritty/alacritty.yml
        fi
        if have update-alternatives && [ "$PM" = apt ]; then
            update-alternatives --install /usr/bin/x-terminal-emulator x-terminal-emulator "$(command -v alacritty)" 50
            update-alternatives --set x-terminal-emulator "$(command -v alacritty)"
        fi
    elif have kitty; then
        put kitty/kitty.conf .config/kitty/kitty.conf
    fi
    name="$(terminal "$(wants_x11_wm || echo wayland)")"
    if have "$name"; then ok Terminal "$name"; else problem Terminal "none could be installed"; fi
}

# On a screen with very small pixels X11 programs are unreadable unless they
# are told. Wayland works it out by itself.
larger_x11() {
    local scale
    if grep -qs '^Xft\.dpi:' "$USER_HOME/.Xresources"; then return; fi
    scale="$(x11_scale)"
    [ "$scale" -gt 100 ] || return 0
    extras xrdb
    # shellcheck disable=SC2016  # expanded by the inner shell
    printf '%s\n' "! From Dev-Setup-Script, because of the high resolution of the screen: $scale %" \
        "Xft.dpi: $((96 * scale / 100))" "Xcursor.size: $((24 * scale / 100))" |
        as_user sh -c 'cat >>"$1"' sh "$USER_HOME/.Xresources" &&
        remember "X11 programs are drawn at $scale % because of the screen's high resolution. To change that, edit Xft.dpi in ~/.Xresources."
}

# Hands out the screen, keyboard and mouse where there is no systemd
seat_services() {
    needed dbus polkit
    extras elogind
    # Alpine starts out with a device manager that X11 and Wayland don't
    # understand, so they would find neither keyboard nor mouse
    if have setup-devd; then setup-devd udev; fi
    service_enable dbus
    # D-Bus starts elogind as soon as someone asks for it. Where runit has to do
    # it as well, it fails and tries again every second, forever.
    if [ "$(init_system)" != runit ] ||
        ! grep -qs '^Exec=.*elogind' /usr/share/dbus-1/system-services/org.freedesktop.login1.service; then
        service_enable logind elogind || service_enable seatd
    fi
    service_enable polkit polkitd
    ok "Session services"
}

# What every window manager here needs, whatever the display server
shared_tools() {
    needed dbus polkit
    helpers polkit-agent pavucontrol playerctl notify-send pactl portal portal-gtk
    extras rofi lxappearance xdg-user-dirs
    if ! have rofi; then
        extras dmenu
        if have dmenu_run; then remember "$DISTRO_NAME has no rofi, so dmenu is the app launcher."
        else problem "App launcher" "$DISTRO_NAME has neither rofi nor dmenu, so its key does nothing"
        fi
    fi
    if [ "$MACHINE" = laptop ]; then needed brightnessctl; else extras brightnessctl; fi
    icon_font
    terminal_app
    put session/session.sh "$OURS/session" 755
    put session/notifications.service .local/share/dbus-1/services/org.freedesktop.Notifications.service
    put rofi/launcher.rasi .config/rofi/launcher.rasi
    user_dir "$USER_HOME/Pictures"          # screenshots go here
}

x11_tools() {
    local new_picom=""
    if ! needed xserver xinit x11-libinput; then have_xorg || return; fi
    needed xrandr xset xsetroot setxkbmap i3lock
    # Since version 10 picom starts in every session of every desktop. XFCE and
    # Cinnamon have effects of their own, and their window managers can crash
    # when both meet. The configs here start it themselves.
    have picom || new_picom=yes
    [ -z "$new_picom" ] || no_autostart picom   # first of all, in case something interrupts this
    helpers picom feh dunst maim xdotool
    [ -z "$new_picom" ] || no_autostart picom
    extras xss-lock xprop nitrogen xterm        # the session helper can lock without xss-lock
    if [ "$MACHINE" = desktop ]; then extras numlockx; else extras cbatticon; fi
    larger_x11
    put picom.conf .config/picom/picom.conf
    ok "X11 tools"
}

# needed_by_config KEY...
# Debian and Ubuntu start these in every session of every desktop, so KDE
# would get a second bar and a foreign screen lock. The configs here start
# what they need themselves. What was installed before is left alone.
needed_by_config() {
    local key
    local -a new=()
    for key; do have "$key" || new+=("$key.service"); done
    needed "$@"
    if have systemctl; then
        for key in "${new[@]}"; do systemctl --global disable "$key" 2>/dev/null; done
    fi
}

wayland_tools() {
    needed xwayland
    helpers swaybg grim slurp jq
    needed_by_config waybar mako
    extras swaylock
    put waybar/style.css .config/waybar/style.css
    ok "Wayland tools"
}

# ── Login screen entries ─────────────────────────────────────────
# session_entry xsessions|wayland-sessions NAME TITLE COMMAND
# Most packages bring their own.
session_entry() {
    local dir="/usr/share/$1" file
    [ "$PM" != nix ] || return 0
    for file in "$dir/$2".desktop "$dir/$2"-*.desktop "$dir"/*[-_]"$2".desktop; do
        [ -e "$file" ] && return 0
    done
    mkdir -p "$dir"
    printf '[Desktop Entry]\nName=%s\nExec=%s\nType=Application\nDesktopNames=%s\n' \
        "$3" "$4" "$3" >"$dir/$2.desktop"
}

# accepts NAME COMMAND...    the program itself judges its new config
accepts() {
    local name="$1" output dir what="rejects its config"
    shift
    dir="$(as_user mktemp -d)"
    if output="$(as_user env XDG_RUNTIME_DIR="$dir" timeout 60 "$@" 2>&1)"; then
        ok "$name"
    else
        case $? in 126 | 127) what="cannot be started here" ;; esac
        printf '%s\n' "$output"
        problem "$name" "is installed but $what, see $LOG"
    fi
    as_user rm -rf "$dir"
}

# ── X11 window managers ──────────────────────────────────────────
wm_i3() {
    local status=""
    needed i3 i3status || have i3 || return
    if have i3status; then
        status=i3status
        put i3status/config .config/i3status/config
    elif have i3status-rs; then     # all that openSUSE Leap has
        status=i3status-rust
        put i3status-rust/config.toml .config/i3status-rust/config.toml
    fi
    put i3/config .config/i3/config 644 "$(tag_for i3 4.22 gaps)" "$status"
    session_entry xsessions i3 i3 i3
    accepts i3 i3 -C -c "$USER_HOME/.config/i3/config"
}

wm_bspwm() {
    needed bspwm sxhkd polybar thunar || have bspwm || return
    put bspwm/bspwmrc .config/bspwm/bspwmrc 755
    put sxhkd/sxhkdrc .config/sxhkd/sxhkdrc
    put polybar/config.ini .config/polybar/config.ini 644 "$(tag_for polybar 3.7 tray-module tray-legacy)"
    put polybar/launch.sh .config/polybar/launch.sh 755
    session_entry xsessions bspwm bspwm bspwm
    accepts bspwm bash -n "$USER_HOME/.config/bspwm/bspwmrc"
}

wm_awesome() {
    needed awesome || return
    put awesome/rc.lua .config/awesome/rc.lua
    session_entry xsessions awesome awesome awesome
    accepts AwesomeWM awesome -k -c "$USER_HOME/.config/awesome/rc.lua"
}

wm_qtile() {
    if offered qtile; then needed qtile python-psutil
    elif ! have qtile; then qtile_from_pypi
    fi
    have qtile || return
    put qtile/config.py .config/qtile/config.py
    session_entry xsessions qtile Qtile "$(command -v qtile) start"
    # The program itself, and the config in the Python that it uses
    accepts Qtile env PYTHONDONTWRITEBYTECODE=1 sh -c \
        'qtile --version && "$0" -c "import runpy, sys; runpy.run_path(sys.argv[1])" "$1"' \
        "$(sed -n '1s/^#! *//p' "$(readlink -f "$(command -v qtile)")")" "$USER_HOME/.config/qtile/config.py"
}

# For distros without a package. It gets a folder of its own, so that it
# can't disturb the Python programs of the system.
qtile_from_pypi() {
    needed python
    case "$PM" in
        apt) pm_install libcairo2 libpangocairo-1.0-0 libxcb-render0 libxcb-cursor0 ;;
        dnf) pm_install cairo pango libxcb xcb-util-cursor ;;
        zypper) pm_install libcairo2 libpango-1_0-0 libxcb-render0 libxcb-cursor0 python3-curses ;;
        *) ;;
    esac
    python3 -m venv /opt/qtile &&
        twice /opt/qtile/bin/pip install --disable-pip-version-check --upgrade qtile psutil dbus-fast ||
        { problem Qtile "is not packaged for $DISTRO_NAME and could not be installed from PyPI"; return; }
    mkdir -p /usr/local/bin
    ln -sf /opt/qtile/bin/qtile /usr/local/bin/qtile
}

wm_fluxbox() {
    local name
    local -a entries=()
    needed fluxbox || return
    put fluxbox/init .fluxbox/init
    put fluxbox/keys .fluxbox/keys
    for name in firefox brave vscode; do
        if wants_app "$name" || app_there "$name"; then entries+=("$name"); fi
    done
    put fluxbox/menu .fluxbox/menu 644 "${entries[@]}"
    put fluxbox/startup .fluxbox/startup 755
    put fluxbox/styles/Purple .fluxbox/styles/Purple
    session_entry xsessions fluxbox Fluxbox startfluxbox
    accepts Fluxbox sh -n "$USER_HOME/.fluxbox/startup"
}

wm_dwm() {
    needed compiler make x11-headers dmenu || return
    render "$SRC/configs/dwm/config.h" >"$STATE/config.h"
    bash "$SRC/configs/dwm/build.sh" "$STATE/config.h" ||
        { problem dwm "could not be downloaded or compiled, see $LOG"; return; }
    cat "$SRC/configs/dwm/dwm-session" >/usr/local/bin/dwm-session
    chmod 755 /usr/local/bin/dwm-session
    session_entry xsessions dwm dwm /usr/local/bin/dwm-session
    accepts dwm sh -c '/usr/local/bin/dwm -v 2>&1 | grep "^dwm-"'
}

# ── Wayland window managers ──────────────────────────────────────
waybar_config() {
    put waybar/config.jsonc ".config/waybar/$2" 644 "$1" "$(tag_for waybar 0.9.10 new-waybar old-waybar)"
}

wm_sway() {
    local swipe=""
    needed sway swayidle swaylock || have sway || return
    extras portal-wlr
    if [ "$MACHINE" = laptop ]; then swipe="$(tag_for sway 1.8 swipe)"; fi
    put sway/config .config/sway/config 644 "$swipe"
    waybar_config sway config.jsonc
    session_entry wayland-sessions sway Sway sway
    if [ -e /etc/modprobe.d/dev-setup-nvidia.conf ]; then
        # Sway refuses NVIDIA's own driver unless it is told otherwise
        printf '[Desktop Entry]\nName=Sway (NVIDIA)\nExec=sway --unsupported-gpu\nType=Application\nDesktopNames=sway\n' \
            >/usr/share/wayland-sessions/sway-nvidia.desktop
        remember "With the NVIDIA driver, pick 'Sway (NVIDIA)' at the login screen."
    fi
    # Without a screen of its own, because this one is in use
    accepts Sway env WLR_BACKENDS=headless WLR_RENDERER=pixman \
        sway --unsupported-gpu -C -c "$USER_HOME/.config/sway/config"
}

hyprland_version() {
    local dir version
    dir="$(as_user mktemp -d)"
    version="$(as_user env XDG_RUNTIME_DIR="$dir" Hyprland --version 2>/dev/null | first_version)"
    as_user rm -rf "$dir"
    echo "${version:-$(package_version hyprland)}"
}

# Fedora itself has no Hyprland. The plan says so before anything starts.
hyprland_copr() {
    if [ "$DISTRO" = fedora ] && [ "$PACKAGES" = yes ]; then echo lionheartp/Hyprland; fi
}

wm_hyprland() {
    local version tags="" file=hyprland.conf idle=hyprlang archive=""
    if ! offered hyprland && [ -n "$(hyprland_copr)" ]; then
        dnf copr --help >/dev/null 2>&1 || pm_install 'dnf5-command(copr)'
        dnf copr enable -y "$(hyprland_copr)" && build_index
        archive=" and nothing came from the community archive $(hyprland_copr)"
    fi
    if ! offered hyprland && ! have Hyprland; then
        problem Hyprland "$DISTRO_NAME has no package for it$archive. Sway is the closest one that is available."
        return
    fi
    needed hyprland || have Hyprland || return
    # Alpine has only Hyprland itself. The session helper can use Sway's programs, too.
    if offered hyprlock; then needed hyprlock; else needed swaylock; fi
    if offered hypridle; then needed_by_config hypridle; else needed swayidle; fi
    extras portal-hyprland
    version="$(hyprland_version)"
    echo "Hyprland version: ${version:-unknown}"
    version="${version:-0.40}"
    # Its config language changed a lot, so there is a file for each age
    if at_least "$version" 0.55; then file=hyprland.lua idle=lua; fi
    tags+=" $(at_least "$version" 0.45 && echo new-shadow || echo old-shadow)"
    tags+=" $(at_least "$version" 0.51 && echo new-gestures || echo old-gestures)"
    tags+=" $(at_least "$version" 0.53 && echo new-rules || echo old-rules)"
    # shellcheck disable=SC2086  # a list of tags
    put "hyprland/$file" ".config/hypr/$file" 644 $tags
    put hyprland/hypridle.conf .config/hypr/hypridle.conf 644 "$idle"
    put hyprland/hyprlock.conf .config/hypr/hyprlock.conf
    waybar_config hyprland hyprland.jsonc
    session_entry wayland-sessions hyprland Hyprland Hyprland
    if at_least "$version" 0.53; then
        accepts Hyprland Hyprland --verify-config -c "$USER_HOME/.config/hypr/$file"
    else
        ok Hyprland "$version"
    fi
}

# ── Full desktops ────────────────────────────────────────────────
wm_kde() {
    needed kde || return
    extras konsole dolphin plasma-nm plasma-pa powerdevil upower kscreen
    # Fedora adds the assistant that lets the first user of a new computer create
    # an account. It would take the place of the login screen at the next start.
    if service_file plasma-setup; then : >>/etc/plasma-setup-done; fi
    ok "KDE Plasma"
    remember "KDE Plasma: for the black and purple look use Breeze Dark with the accent colour #9b30ff (System Settings > Colors)."
}

wm_xfce() {
    needed xfce || return
    # Without its own notifications, XFCE would try to start those of Sway
    extras xfce4-screensaver xfce4-notifyd xfce4-pulseaudio-plugin
    if [ "$MACHINE" = laptop ]; then extras xfce4-power-manager; fi     # battery, brightness keys, lid
    ok XFCE
    remember "XFCE: for the black and purple look pick a dark purple GTK theme, such as Materia-Dark or Orchis-Purple (Settings > Appearance)."
}

wm_cinnamon() {
    needed cinnamon || return
    ok Cinnamon
    remember "Cinnamon: for the black and purple look pick a dark purple theme (System Settings > Themes)."
}

# ── Login screen ─────────────────────────────────────────────────
LOGIN_SCREENS=(gdm gdm3 sddm plasmalogin lightdm lxdm ly greetd cosmic-greeter xdm slim emptty)

login_screen_now() {
    local name
    # With systemd they all share this link, and only the one it points to starts
    name="$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null)"
    if [ -e "${name:-/nonexistent}" ]; then basename "$name" .service; return 0; fi
    for name in "${LOGIN_SCREENS[@]}"; do
        # "static" ones, such as Debian's lightdm, never start without that link
        if service_enabled "$name" && [ "$(systemctl is-enabled "$name.service" 2>/dev/null)" != static ]; then
            echo "$name"
            return 0
        fi
    done
    return 1
}

# Only one can start, but XFCE, Cinnamon and KDE often bring their own along
enable_login_screen() {
    local other dir
    if [ "$(init_system)" != systemd ]; then
        for other in "${LOGIN_SCREENS[@]}"; do
            if [ "$other" != "$1" ] && service_enabled "$other"; then service_disable "$other"; fi
        done
        service_enable "$1" display-manager
        return
    fi
    systemctl enable --force "$1.service"
    if [ "$(login_screen_now)" != "$1" ]; then      # Debian's lightdm can't be enabled like that
        for dir in /usr/lib/systemd/system /lib/systemd/system; do
            [ -e "$dir/$1.service" ] || continue
            ln -sfn "$dir/$1.service" /etc/systemd/system/display-manager.service
            break
        done
    fi
    [ "$(login_screen_now)" = "$1" ]
}

login_screen() {
    local name=lightdm other=sddm session wm
    if wants_any sway hyprland kde; then name=sddm other=lightdm; fi
    session="$(cat "$STATE/login-screen" 2>/dev/null)"
    if [ -n "$session" ]; then
        ok "Login screen" "$session was already there"
        name="$session"
    else
        extras xserver x11-libinput
        if ! { needed "$name" && have "$name"; }; then
            name="$other"
            needed "$name" || return
        fi
        release_services
        if [ "$PM" = apt ]; then
            mkdir -p /etc/X11
            command -v "$name" >/etc/X11/default-display-manager
        fi
        if [ "$PM" = zypper ] && [ -f /etc/sysconfig/displaymanager ]; then
            sed -i "s/^DISPLAYMANAGER=.*/DISPLAYMANAGER=\"$name\"/" /etc/sysconfig/displaymanager
        fi
        if [ "$PM" = emerge ] && ! service_file "$name"; then
            extras display-manager-init
            sed -i "s/^DISPLAYMANAGER=.*/DISPLAYMANAGER=\"$name\"/" /etc/conf.d/display-manager
        fi
        enable_login_screen "$name" ||
            { problem "Login screen" "$name was installed but could not be enabled"; return; }
        if [ "$(init_system)" = systemd ]; then systemctl set-default graphical.target; fi
        if [ "$name" = sddm ]; then sddm_settings; fi
        preselect_session "$name"
        ok "Login screen" "$name"
    fi
    # Some distros bring this along with XFCE. Without LightDM it locks the
    # screen for good, so that is left to xfce4-screensaver.
    if [ "$name" != lightdm ] && [ -e /etc/xdg/autostart/light-locker.desktop ]; then no_autostart light-locker; fi
    wm="$(for wm in "${WMS[@]}"; do if wm_installed "$wm"; then wm_title "$wm"; fi; done | paste -sd, - | sed 's/,/, /g')"
    [ -z "$wm" ] || remember "Restart the computer, then pick your session at the login screen: $wm."
}

sddm_settings() {
    mkdir -p /etc/sddm.conf.d
    {
        echo '[General]'
        echo "# KDE brings an on-screen keyboard along, and it would cover the password"
        echo 'InputMethod='
        if [ "$MACHINE" = desktop ]; then echo 'Numlock=on'; fi
    } >/etc/sddm.conf.d/10-dev-setup.conf
}

# no_autostart NAME    what a package starts in every desktop shall not start
no_autostart() {
    local file="/etc/xdg/autostart/$1.desktop"
    if [ -f "$file" ] && ! grep -q '^Hidden=' "$file"; then sed -i '/^\[Desktop Entry\]/a Hidden=true' "$file"; fi
    # An update of the package can bring that file back, so the user gets one, too
    file="$USER_HOME/.config/autostart/$1.desktop"
    user_dir "$(dirname "$file")"
    # shellcheck disable=SC2016  # expanded by the inner shell
    [ -e "$file" ] ||
        as_user sh -c 'printf "[Desktop Entry]\nType=Application\nName=%s\nHidden=true\n" "$2" >"$1"' sh "$file" "$1"
}

# The first choice is what you get without touching the session menu
preselect_session() {
    local wm="${WMS[0]}" file="" dir name
    case "$wm" in
        kde) name=plasma ;;
        *) name="$wm" ;;
    esac
    if [ "$wm" = sway ] && [ -e /usr/share/wayland-sessions/sway-nvidia.desktop ]; then name=sway-nvidia; fi
    for dir in /usr/share/wayland-sessions /usr/share/xsessions; do
        if [ -e "$dir/$name.desktop" ]; then file="$dir/$name.desktop"; break; fi
    done
    [ -n "$file" ] || return 0
    case "$1" in
        sddm)
            if [ ! -s /var/lib/sddm/state.conf ] && [ -d /var/lib/sddm ]; then
                printf '[Last]\nSession=%s\nUser=%s\n' "$file" "$USER_NAME" >/var/lib/sddm/state.conf
                chown sddm: /var/lib/sddm/state.conf
            fi
            ;;
        lightdm)
            mkdir -p /etc/lightdm/lightdm.conf.d
            {
                printf '[Seat:*]\nuser-session=%s\n' "$name"
                if [ "$MACHINE" = desktop ] && have numlockx; then
                    printf 'greeter-setup-script=%s on\n' "$(command -v numlockx)"
                fi
            } >/etc/lightdm/lightdm.conf.d/50-dev-setup.conf
            ;;
    esac
}
