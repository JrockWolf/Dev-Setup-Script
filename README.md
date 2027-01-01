# Linux Setup

My personal script for setting up a fresh Linux install the way I like it. One command in a terminal, a few questions, and everything is configured and ready to go.

For **laptops and desktops**, on any distro: Debian, Ubuntu, Fedora, Arch, openSUSE, everything based on them, and a good deal more ([list below](#distros)). Black & purple theme throughout.

## Usage

```bash
curl -fsSL https://raw.githubusercontent.com/JrockWolf/Dev-Setup-Script/master/install.sh | sh
```

No `curl`? This does the same:

```bash
wget -qO- https://raw.githubusercontent.com/JrockWolf/Dev-Setup-Script/master/install.sh | sh
```

And a fresh Void Linux, which has neither:

```bash
xbps-fetch -o install.sh https://raw.githubusercontent.com/JrockWolf/Dev-Setup-Script/master/install.sh && sh install.sh
```

Run it as your normal user. It asks for the password once (`sudo`, `doas` or `su`, whatever the system has), installs what it needs itself (even `bash`), and then

1. looks at the computer: processor, memory, free disk space, graphics card, screen, battery,
2. asks whether this is a laptop or a desktop, which window managers you want, and which apps,
3. shows the plan. **Nothing is changed before you say yes.**

Every single app and tool can be switched on or off:

```
What do you want to install?

  Browsers     1 [x] Firefox          2 [x] Brave            3 [x] LibreWolf
  Editors      4 [x] Neovim           5 [x] Helix            6 [ ] VS Code
  Chat         7 [x] Discord          8 [x] Telegram
  Media        9 [x] OBS Studio      10 [x] VLC             11 [x] Spotify
              12 [x] Dopamine
  Notes       13 [x] Obsidian
  Development 14 [x] Git, tmux, gcc  15 [x] Python          16 [x] Node.js
              17 [ ] Rust            18 [x] Go              19 [x] Java
              20 [x] Docker          21 [x] psql            22 [x] opencode
              23 [x] Beekeeper Studio
  Shell       24 [x] fastfetch
  System      25 [x] System upgrade  26 [x] Drivers, power

  [x] gets installed   [ ] doesn't
  Off at first: there is not enough disk space for VS Code, Rust.
  This takes about 9.9 GB, and 12 GB are free.
  Numbers switch something on or off, for example 3,14-16. Also: all, none.
Your choice, or Enter to go on [ok]:
```

Want to look around first? With `--dry-run` it asks the same questions and shows the plan with all package names, but changes nothing:

```bash
curl -fsSL https://raw.githubusercontent.com/JrockWolf/Dev-Setup-Script/master/install.sh | sh -s -- --dry-run
```

### Without questions

Everything can also be given as options, after `sh -s --`:

```bash
curl -fsSL https://raw.githubusercontent.com/JrockWolf/Dev-Setup-Script/master/install.sh | sh -s -- --laptop --wm i3,sway --yes
```

```bash
curl -fsSL https://raw.githubusercontent.com/JrockWolf/Dev-Setup-Script/master/install.sh | sh -s -- --desktop --wm hyprland --apps firefox,vscode,node --yes
```

| Option | |
|---|---|
| `--laptop`, `--desktop` | the kind of computer (default: does it have a battery?) |
| `--wm NAME,...` | `i3` `sway` `hyprland` `bspwm` `awesome` `qtile` `fluxbox` `dwm` `kde` `xfce` `cinnamon`, or `none` (default: `i3`, or `kde` where the distro has dropped X11) |
| `--apps NAME,...` | only these apps (`firefox`), groups (`dev`), or `all`, or `none` |
| `--skip NAME,...` | leave out apps, groups, or the parts `upgrade`, `hardware`, `wm` |
| `--only NAME,...` | do nothing but these |
| `--gpu`, `--sound`, `--bluetooth`, `--wifi` | if the detection gets one of them wrong |
| `--user NAME` | who gets the configs (default: who starts it) |
| `-y`, `--yes` | ask nothing, take the defaults |
| `--dry-run` | only show the plan |
| `-h`, `--help` | the full list |

From a checkout it works the same: `sh install.sh --laptop`.

Running it again is safe. It suggests what you chose the last time, skips what is there, retries what failed, and brings the configs up to date. To turn a laptop setup into a desktop one or back, just run it with the other option.

---

## Laptop or Desktop

| | Laptop | Desktop |
|---|---|---|
| Battery | in every bar, warnings at 15% and 5% | no battery widgets |
| Power | TLP (power-profiles-daemon with KDE), or what the distro already has on board; thermald on Intel | full performance |
| Screen lock | after 5 minutes, screen off after 10 | after 15 minutes, screen off after 20 |
| Suspend | Sway and Hyprland: after 20 minutes, only on battery | never by itself |
| Input | tap to click, natural scrolling, brightness keys, three-finger swipe between workspaces (Sway, Hyprland) | NumLock on |
| Blur | off, it costs battery | on, with a real graphics card |
| Bluetooth, Wi-Fi | set up | only with a matching adapter |

The battery display, lock and suspend times are those of the window managers. KDE, XFCE and Cinnamon have their own settings for that.

## What It Makes of the Computer

| | |
|---|---|
| **Memory** | With less than 3 GB, big apps (VS Code, Discord, OBS, Docker, ...) are off at first, and KDE and Cinnamon are marked as slow |
| **Disk** | Adds up what the selection takes. If it doesn't fit, the biggest apps are off at first |
| **Processor** | Apps that don't exist for it are left out, for example Discord and Spotify on a Raspberry Pi |
| **Graphics card** | Picks the driver: NVIDIA (the right branch for its age), AMD, Intel, or both for hybrid laptops. Without 3D there is no blur, no shadows and no animations |
| **Screen** | On high-resolution screens everything is drawn larger, 150% or 200% |

These are only suggestions. What you pick yourself gets installed.

---

## What Gets Installed

### Window Managers / Desktop Environments
Pick one or more:

| WM / DE | Type | Bar | Display Manager | Lock |
|---|---|---|---|---|
| **i3** | X11 tiling | i3status | LightDM | `Super+Ctrl+L` |
| **bspwm** | X11 tiling | Polybar | LightDM | `Super+Shift+X` |
| **AwesomeWM** | X11 dynamic | wibox | LightDM | `Super+Shift+X` |
| **Qtile** | X11 tiling | built-in | LightDM | `Super+Shift+X` |
| **Fluxbox** | X11 stacking | built-in toolbar | LightDM | `Super+Shift+X` |
| **dwm** | X11 minimal | built-in | LightDM | `Super+Shift+X` |
| **Sway** | Wayland tiling | Waybar | SDDM | `Super+Ctrl+L` |
| **Hyprland** | Wayland compositor | Waybar | SDDM | `Super+Ctrl+L` |
| **KDE Plasma** | Full DE | Plasma panel | SDDM | its own |
| **XFCE** | Full DE | XFCE panel | LightDM | its own |
| **Cinnamon** | Full DE | Cinnamon panel | LightDM | its own |

If a display manager is there already, it stays. If you pick some of both kinds, SDDM starts them all.

All WM configs are deployed automatically from the `configs/` directory to `~/.config/`. Files that were there before, or that you edited since, are kept in `~/.config/dev-setup/backup/`.

### Hardware
Found by itself, and part of the plan you get to see:
- GPU drivers: NVIDIA (proprietary), AMD, or Intel
- Bluetooth (bluez + blueman)
- WiFi / NetworkManager, which takes over the networks that are already set up
- PipeWire, unless there is a working sound server
- Mouse and touchpad settings (libinput)

### Apps and Tools

Each one comes from the first of these that works on the distro:

| Group | | How |
|---|---|---|
| `browsers` | **Firefox** | native package, Mozilla's repo on Ubuntu, Flatpak |
| | **Brave** | official repo, AUR, Flatpak |
| | **LibreWolf** | Flatpak, native package, AUR, official repo |
| `editors` | **Neovim** | latest stable release on Debian-based distros, otherwise native |
| | **Helix** | native package, latest release, Flatpak |
| | **VS Code** | official Microsoft repo, AUR, Flatpak |
| `chat` | **Discord** | native package, Flatpak, deb from discord.com |
| | **Telegram** | Flatpak, native package |
| `media` | **OBS Studio**, **VLC** | native package (RPM Fusion is added on Fedora), Flatpak |
| | **Spotify** | Flatpak, native package |
| | **Dopamine** | release from GitHub |
| `notes` | **Obsidian** | Flatpak, native package |
| `dev` | `tools`: compiler, make, git + Git LFS, tmux, jq, httpie | native |
| | `python`: Python 3 + pip + venv | native |
| | `node`: Node.js LTS | nvm |
| | `rust`: Rust + Cargo | rustup |
| | `go`: Go | go.dev on Debian-based distros, otherwise native |
| | `java`: Java 21 LTS | SDKMAN (Temurin), native |
| | `docker`: Docker + Compose | docker.com's repo, native |
| | `psql`: PostgreSQL client | native |
| | `opencode`: Opencode CLI | npm, opencode.ai |
| | `beekeeper`: Beekeeper Studio | Flatpak |
| | `paru`: AUR helper | only on Arch |
| `shell` | **fastfetch** with custom wolf ASCII art | native package, latest release |

Flatpak and Flathub are only set up if one of the chosen apps needs them. Those apps get a normal command as well, such as `spotify`.

---

## Distros

| Family | For example |
|---|---|
| Debian | Debian, Ubuntu, Linux Mint, Pop!_OS, Kali, Parrot, Devuan |
| Fedora / RHEL | Fedora, Rocky, AlmaLinux, CentOS Stream, Oracle, Mageia, OpenMandriva |
| Arch | Arch, Manjaro, EndeavourOS, CachyOS, Artix |
| SUSE | openSUSE Tumbleweed and Leap |
| Others | Void, Alpine, Chimera, Gentoo, Solus |
| NixOS | everything goes into `/etc/nixos/dev-setup.nix`, which is imported by your `configuration.nix`. All but dwm |
| Read-only systems | Silverblue, Bazzite, SteamOS, MicroOS: apps from Flathub, dev tools and configs. Add the window manager with their own tool (such as `rpm-ostree install sway`) and run the script again |

It works with systemd, OpenRC, runit, dinit, s6 and sysvinit. On a distro it has never heard of you still get the Flathub apps, the dev tools and the configs.

Not every distro packages everything. What is missing is skipped, and the summary at the end says so.

### What was tested

| | |
|---|---|
| Installed with the one-liner and booted in a virtual machine: login screen, sessions, network, notifications, lock and unlock | **Ubuntu** 24.04 and 26.04 (between them all eleven window managers and desktops), **Debian** 12 (Sway, AwesomeWM, Fluxbox, and KDE without its lock screen) and 13 (i3, Sway, KDE), **Fedora** 45 (i3, KDE), **Arch** (i3, Sway, Hyprland, XFCE), **Rocky** 9 (i3) and 10 (KDE), **openSUSE** Tumbleweed (i3, Sway, bspwm, Qtile, Hyprland, KDE, XFCE) and Leap 16.1 (i3, Sway, AwesomeWM, Qtile, Fluxbox, XFCE, Cinnamon), **Void** (i3, Sway, bspwm, Qtile, Fluxbox, XFCE), **Alpine** 3.25 (i3, Sway, Hyprland, XFCE) |
| The same on a computer that already has a desktop | i3 next to Cinnamon, on an Ubuntu 24.04 made to look like **Linux Mint** 22 |
| Installed with the one-liner in a container | **Ubuntu** 22.04, 26.10 and 27.04 |
| Plan, and every package name looked up in the distro's own lists | Debian testing, Linux Mint 22, Manjaro, Mageia 9, OpenMandriva, Gentoo |
| Module evaluated, not installed | NixOS 26.05 and 26.11 |
| Only the plan (`--dry-run`) | Devuan, Kali, Parrot, AlmaLinux, Oracle, Amazon Linux, CachyOS, Artix, Solus, Slackware |
| Never tried | Chimera beyond the first steps, the read-only systems, real graphics cards, suspend |

Where only the plan was tested, package names may be off here and there. The summary at the end names everything that could not be installed.

---

## Theme

Everything uses a black & purple palette:

| Role | Hex |
|---|---|
| Background | `#0a0a0a` |
| Panel / active bg | `#130020` |
| Accent / focused borders | `#9b30ff` |
| Highlights / icons | `#bf5fff` |
| Inactive borders | `#4b0082` |
| Text | `#e2d9f3` |

Config files are in `configs/` and deployed automatically by the installer. A wallpaper goes to `wallpaper.jpg` or `wallpaper.png` in the config folder of the window manager, for example `~/.config/i3/wallpaper.jpg`.

---

## Notes

**Reboot required for:** the window managers and drivers, Docker group membership, and a network that NetworkManager takes over. Node, Cargo and Java work in every new terminal.

**Log:** everything the commands print is in `/var/log/dev-setup.log`.

**Docker group:** its members can become root without a password. To leave that out: `sudo gpasswd -d $USER docker`.

**Hyprland:** only installed where the distro packages it: Arch, openSUSE Tumbleweed, NixOS, Ubuntu from 25.10 on, and so on. On Fedora it comes from a community repo ([Copr](https://copr.fedorainfracloud.org/)), which the plan tells you. Versions from 0.55 on get a Lua config, older ones the classic `hyprland.conf`.

**Sway:** Ctrl and Caps Lock are swapped (`ctrl:swapcaps` in `~/.config/sway/config`).

**dwm:** built from source. To change it, clone this repo, edit `configs/dwm/config.h` and run `sh install.sh --only wm --wm dwm`.
