# shellcheck shell=bash
# ================================================================
#  NixOS: programs and services come from a module instead of a
#  package manager, /etc/nixos/dev-setup.nix. The configs in the home
#  folder are the same as on every other distro.
# ================================================================

NIXOS_DIR=/etc/nixos

nixos_module() {
    local name
    local -a packages=() groups=(networkmanager video)
    cat <<EOF
# Written by Dev-Setup-Script, which replaces it when it runs again.
# mkDefault means: whatever configuration.nix says about it wins.
{ config, lib, pkgs, ... }:
let
  on = lib.mkDefault true;
in
{
EOF
    if wants_app vscode || wants_app discord || wants_app spotify || wants_app obsidian ||
        { wants hardware && is_in nvidia "${WANT_GPUS[@]}"; }; then
        echo "  nixpkgs.config.allowUnfree = true; # VS Code, Discord, Spotify, Obsidian, NVIDIA"
    fi
    if wants hardware; then
        case "$WANT_SOUND" in
            pipewire) echo "  security.rtkit.enable = on;
  services.pipewire = { enable = on; alsa.enable = on; pulse.enable = on; };" ;;
            pulseaudio) echo "  services.pulseaudio.enable = on;" ;;
        esac
        if [ "$WANT_BLUETOOTH" = yes ]; then echo "  hardware.bluetooth.enable = on;
  services.blueman.enable = on;"; fi
        if [ "$WANT_WIFI" = yes ]; then echo "  networking.networkmanager.enable = on;"; fi
        if [ "${#WANT_GPUS[@]}" -gt 0 ]; then echo "  hardware.graphics.enable = on;"; fi
        if [[ " ${WANT_GPUS[*]} " == *" nvidia "* ]] && [ "$(nvidia_generation)" != old ]; then
            echo "  services.xserver.videoDrivers = lib.mkDefault [ $([ "${#WANT_GPUS[@]}" -eq 1 ] || echo '"modesetting" ')\"nvidia\" ];
  hardware.nvidia.modesetting.enable = on;
  hardware.nvidia.open = lib.mkDefault $(if [ "$(nvidia_generation)" = open ]; then echo true; else echo false; fi);"
            if [ "$(nvidia_generation)" = 580 ]; then
                echo "  hardware.nvidia.package = lib.mkDefault config.boot.kernelPackages.nvidiaPackages.legacy_580;"
            fi
        fi
        if [ "$MACHINE" = laptop ]; then
            echo "  # Saves power, unless the desktop brings a service of its own for that
  services.tlp.enable = lib.mkDefault (!config.services.power-profiles-daemon.enable && !(config.services.tuned.enable or false));"
            if grep -qsm1 GenuineIntel "$PROC/cpuinfo"; then echo "  services.thermald.enable = on;"; fi
        fi
        if wants_x11_wm; then
            echo "  services.libinput.mouse.accelProfile = lib.mkDefault \"flat\";"
            if [ "$MACHINE" = laptop ]; then
                echo "  services.libinput.touchpad = {
    tapping = on;
    naturalScrolling = on;
    disableWhileTyping = on;
  };"
            fi
        fi
    fi

    if [ "${#WMS[@]}" -gt 0 ]; then
        if wants_x11_wm || wants_any xfce cinnamon; then echo "  services.xserver.enable = on;"; fi
        if wants_any sway hyprland kde; then
            echo "  services.displayManager.sddm = { enable = on; wayland.enable = on; };"
        else
            echo "  services.xserver.displayManager.lightdm.enable = on;"
        fi
        if wants_x11_wm || wants_wayland_wm; then
            echo "  security.polkit.enable = on;
  environment.pathsToLink = [ \"/libexec\" ]; # the polkit dialog
  fonts.packages = with pkgs; [ dejavu_fonts font-awesome nerd-fonts.symbols-only noto-fonts-color-emoji ];"
            packages+=(alacritty rofi dunst libnotify playerctl pavucontrol pulseaudio brightnessctl
                lxappearance mate-polkit networkmanagerapplet jq)
        fi
        if wants_x11_wm; then
            echo "  programs.i3lock.enable = on;"
            packages+=(picom feh maim xdotool xss-lock numlockx)
        fi
        if wants_wayland_wm; then packages+=(waybar swaybg grim slurp mako); fi
        if wants_wm i3; then echo "  services.xserver.windowManager.i3.enable = on;"; packages+=(i3status); fi
        if wants_wm bspwm; then echo "  services.xserver.windowManager.bspwm.enable = on;"; packages+=(polybar thunar); fi
        if wants_wm awesome; then echo "  services.xserver.windowManager.awesome.enable = on;"; fi
        if wants_wm qtile; then echo "  services.xserver.windowManager.qtile.enable = on;"; fi
        if wants_wm fluxbox; then echo "  services.xserver.windowManager.fluxbox.enable = on;"; fi
        if wants_wm sway; then echo "  programs.sway.enable = on;"; packages+=(swaylock swayidle); fi
        if wants_wm hyprland; then
            echo "  programs.hyprland.enable = on;
  programs.hyprlock.enable = on;"
            packages+=(hypridle)
        fi
        if wants_wm kde; then echo "  services.desktopManager.plasma6.enable = on;"; fi
        if wants_wm xfce; then echo "  services.xserver.desktopManager.xfce.enable = on;"; fi
        if wants_wm cinnamon; then echo "  services.xserver.desktopManager.cinnamon.enable = on;"; fi
    fi

    for name in "${APPS[@]}"; do
        case "$name" in
            firefox) echo "  programs.firefox.enable = on;" ;;
            docker) echo "  virtualisation.docker.enable = on;"; groups+=(docker) ;;
            beekeeper) echo "  services.flatpak.enable = on; # Beekeeper Studio is not in nixpkgs
  xdg.portal = { enable = on; extraPortals = [ pkgs.xdg-desktop-portal-gtk ]; config.common.default = lib.mkDefault \"*\"; };" ;;
            telegram) packages+=(telegram-desktop) ;;
            obs) packages+=(obs-studio) ;;
            tools) packages+=(git git-lfs tmux gcc gnumake pkg-config jq httpie curl wget unzip zip) ;;
            python) packages+=(python3) ;;
            node) packages+=(nodejs) ;;
            rust) packages+=(rustup gcc) ;;
            java) packages+=(jdk21) ;;
            psql) packages+=(postgresql) ;;
            *) packages+=("$name") ;;
        esac
    done
    [ "$USER_NAME" = root ] ||
        echo "  users.users.\"$USER_NAME\".extraGroups = [ $(printf '"%s" ' "${groups[@]}")];"
    echo "  environment.systemPackages = with pkgs; ["
    printf '    %s\n' "${packages[@]}" | sort -u
    echo "  ];"
    echo "}"
}

# Adds ./dev-setup.nix to the imports of configuration.nix
nixos_import() {
    awk '
        !done && /^[ \t]*imports[ \t]*=/ { found = 1 }
        found && !done && /\[/ { sub(/\[/, "[ ./dev-setup.nix"); done = 1 }
        { print }
        END { exit !done }' "$1"
}

nixos_rebuild() {
    local config="$NIXOS_DIR/configuration.nix"
    nixos_module >"$STATE/dev-setup.nix"
    if [ ! -f "$config" ] || [ -f "$NIXOS_DIR/flake.nix" ]; then
        cp "$STATE/dev-setup.nix" "$USER_HOME/dev-setup.nix" && chown "$USER_ID" "$USER_HOME/dev-setup.nix"
        problem "NixOS module" "your system is not built from $config, so import $USER_HOME/dev-setup.nix where you keep it, rebuild, and run this again"
        return
    fi
    mkdir -p /var/backups/dev-setup
    cp -p "$config" "/var/backups/dev-setup/configuration.nix.$RUN_DATE"
    cp "$STATE/dev-setup.nix" "$NIXOS_DIR/dev-setup.nix"
    if ! grep -q 'dev-setup\.nix' "$config"; then
        nixos_import "$config" >"$STATE/configuration.nix" &&
            nix-instantiate --parse "$STATE/configuration.nix" >/dev/null ||
            { problem "NixOS module" "add ./dev-setup.nix to the imports in $config yourself, then run this again"; return; }
        cat "$STATE/configuration.nix" >"$config"
    fi
    if nixos-rebuild switch; then
        ok "NixOS" "everything is in $NIXOS_DIR/dev-setup.nix"
    else
        cat "/var/backups/dev-setup/configuration.nix.$RUN_DATE" >"$config"
        problem "NixOS" "nixos-rebuild failed, so $config is back to what it was, see $LOG"
    fi
}

run_nixos() {
    local wm
    if wants_x11_wm && ! have picom; then no_autostart picom; fi       # see x11_tools
    step "NixOS" nixos_rebuild
    hash -r         # forget which commands were missing
    if wants_x11_wm || wants_wayland_wm; then step "Tools for the desktop" shared_tools; fi
    if wants_x11_wm; then step "Tools for X11" x11_tools; fi
    if wants_wayland_wm; then step "Tools for Wayland" wayland_tools; fi
    for wm in "${WMS[@]}"; do
        if wm_installed "$wm"; then step "$(wm_title "$wm")" "wm_$wm"
        else problem "$(wm_title "$wm")" "is not installed, so it got no config"
        fi
    done
    if wants_app beekeeper; then step "Beekeeper Studio" get_beekeeper; fi
    if wants_app fastfetch; then
        step "fastfetch" get_fastfetch
        is_in shell "${SKIPPED[@]}" || step "Startup files" startup_files
    fi
    remember "Restart the computer, then pick your session at the login screen."
}
