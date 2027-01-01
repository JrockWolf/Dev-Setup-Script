# shellcheck shell=bash
# ================================================================
#  NixOS: programs and services come from a module instead of a
#  package manager, /etc/nixos/dev-setup.nix. The configs in the home
#  folder are the same as on every other distro.
# ================================================================

NIXOS_DIR=/etc/nixos

nixos_module() {
    local -a packages=() groups=(networkmanager video)
    cat <<EOF
# Written by Dev-Setup-Script, which replaces it when it runs again.
# mkDefault means: whatever configuration.nix says about it wins.
{ config, lib, pkgs, ... }:
let
  on = lib.mkDefault true;
in
{
  nixpkgs.config.allowUnfree = true; # VS Code, Discord, Spotify, Obsidian, ...
  services.flatpak.enable = on;
EOF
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
            if wants_wm kde; then echo "  services.power-profiles-daemon.enable = on;"
            else echo "  services.tlp.enable = on;"
            fi
            if grep -qsm1 GenuineIntel /proc/cpuinfo; then echo "  services.thermald.enable = on;"; fi
            echo "  services.libinput.touchpad = {
    tapping = on;
    naturalScrolling = on;
    disableWhileTyping = on;
  };"
        fi
        echo "  services.libinput.mouse.accelProfile = lib.mkDefault \"flat\";"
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

    if wants browsers; then echo "  programs.firefox.enable = on;"; packages+=(brave librewolf); fi
    if wants editors; then packages+=(neovim helix vscode); fi
    if wants chat; then packages+=(telegram-desktop); [ "$ARCH" != x86_64 ] || packages+=(discord); fi
    if wants media; then packages+=(obs-studio vlc); [ "$ARCH" != x86_64 ] || packages+=(spotify dopamine); fi
    if wants notes; then packages+=(obsidian); fi
    if wants dev; then
        echo "  virtualisation.docker.enable = on;"
        groups+=(docker)
        packages+=(git git-lfs tmux gcc gnumake pkg-config nodejs python3 rustup go jdk21 postgresql jq httpie
            curl wget unzip zip opencode)
    fi
    if wants shell; then packages+=(fastfetch); fi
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
    if wants dev; then
        step "Flatpak" setup_flatpak
        step "Beekeeper Studio" app "Beekeeper Studio" beekeeper-studio flatpak:io.beekeeperstudio.Studio
    fi
    if wants shell; then step "Shell" setup_shell; fi
    remember "Restart the computer, then pick your session at the login screen."
}
