-- ================================================================
--  Hyprland Config — Black & Purple Theme  (Hyprland 0.55 and newer)
--  Deps: waybar, swaybg, hypridle, hyprlock, rofi, alacritty,
--        grim, slurp, jq, mako, pactl, playerctl, brightnessctl
--
--  Hyprland switched from hyprland.conf to Lua in 0.55 and dropped the
--  old format in 0.57. install.sh deploys this file or hyprland.conf,
--  whichever the installed version reads.
--  Blocks marked [laptop], [desktop], [weak] and so on are kept or dropped
--  by install.sh
-- ================================================================

local session = "$HOME/.config/dev-setup/session"
local run     = hl.dsp.exec_cmd

-- ── Monitor ──────────────────────────────────────────────────────
-- Everything too small or too large? Change the scale, for example to 1.5
-- [normal-screen]
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })
-- [/normal-screen]
-- [sharp-screen]
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
-- [/sharp-screen]

-- ── Wayland environment variables ────────────────────────────────
hl.env("XCURSOR_SIZE", "24")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "qt5ct")
hl.env("MOZ_ENABLE_WAYLAND", "1")
hl.env("SDL_VIDEODRIVER", "wayland,x11")
hl.env("GDK_BACKEND", "wayland,x11")

-- ── Autostart ────────────────────────────────────────────────────
-- The session helper starts notifications, tray applets and wallpaper
-- (~/.config/hypr/wallpaper.jpg or .png, plain black without one).
hl.on("hyprland.start", function()
    hl.exec_cmd(session .. " start hypr")
    hl.exec_cmd(session .. " bar -c $HOME/.config/waybar/hyprland.jsonc")
    hl.exec_cmd("hypridle")
end)

hl.config({
    -- ── Input ────────────────────────────────────────────────────
    input = {
        kb_layout     = "us",
        follow_mouse  = 1,
        sensitivity   = 0,
        accel_profile = "flat",
        -- [desktop]
        numlock_by_default = true,
        -- [/desktop]
        -- [laptop]
        touchpad = {
            natural_scroll       = true,
            tap_to_click         = true,
            disable_while_typing = true,
            scroll_factor        = 0.5,
        },
        -- [/laptop]
    },

    -- ── General ──────────────────────────────────────────────────
    general = {
        gaps_in     = 5,
        gaps_out    = 8,
        border_size = 2,
        col = {
            active_border   = { colors = { "rgba(9b30ffee)", "rgba(4b0082ee)" }, angle = 45 },
            inactive_border = "rgba(1e1e2eaa)",
        },
        layout        = "dwindle",
        allow_tearing = false,
    },

    -- ── Decoration ───────────────────────────────────────────────
    decoration = {
        rounding = 4,
        blur = {
            -- [no-blur]
            enabled  = false, -- looks nice, but costs battery and needs a strong graphics card
            -- [/no-blur]
            -- [blur]
            enabled  = true,
            -- [/blur]
            size     = 6,
            passes   = 2,
            vibrancy = 0.17,
        },
        shadow = {
            -- [weak]
            enabled        = false,
            -- [/weak]
            -- [strong]
            enabled        = true,
            -- [/strong]
            range          = 12,
            render_power   = 3,
            color          = "rgba(4b0082cc)",
            color_inactive = "rgba(0a0a0a99)",
        },
    },

    -- [weak]
    animations = { enabled = false },
    -- [/weak]
    -- [strong]
    animations = { enabled = true },
    -- [/strong]

    -- ── Layouts ──────────────────────────────────────────────────
    dwindle = { preserve_split = true },
    master  = { new_status = "master" },

    -- ── Misc ─────────────────────────────────────────────────────
    misc = {
        force_default_wallpaper  = 0,
        disable_hyprland_logo    = true,
        disable_splash_rendering = true,
        vrr                      = 0,
    },
})

-- ── Animations ───────────────────────────────────────────────────
hl.curve("easeOutQuint",   { type = "bezier", points = { { 0.23, 1 },    { 0.32, 1 } } })
hl.curve("easeInOutCubic", { type = "bezier", points = { { 0.65, 0.05 }, { 0.35, 0.95 } } })
hl.curve("snap",           { type = "bezier", points = { { 0.8, 0 },     { 0.2, 1 } } })

hl.animation({ leaf = "windows",    enabled = true, speed = 6,  bezier = "easeOutQuint",   style = "slide" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 4,  bezier = "easeInOutCubic", style = "slide" })
hl.animation({ leaf = "border",     enabled = true, speed = 10, bezier = "easeOutQuint" })
hl.animation({ leaf = "fade",       enabled = true, speed = 6,  bezier = "easeOutQuint" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 5,  bezier = "snap",           style = "slide" })

-- [laptop]
-- ── Gestures (touchpad) ──────────────────────────────────────────
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

-- [/laptop]
-- ── Keybindings ──────────────────────────────────────────────────
-- Apps
hl.bind("SUPER + Return", run("alacritty"))
hl.bind("SUPER + D",      run("rofi -show drun -theme $HOME/.config/rofi/launcher.rasi"))
hl.bind("SUPER + Tab",    run("rofi -show window -theme $HOME/.config/rofi/launcher.rasi"))

-- Window controls
hl.bind("SUPER + SHIFT + Q", hl.dsp.window.close())
hl.bind("SUPER + SHIFT + E", hl.dsp.exit())
hl.bind("SUPER + SHIFT + R", hl.dsp.force_renderer_reload())

-- Lock screen
hl.bind("SUPER + CTRL + L", run(session .. " lock"))

-- Focus and move windows (vim-style + arrows)
for key, direction in pairs({
    H = "left", J = "down", K = "up", L = "right",
    left = "left", down = "down", up = "up", right = "right",
}) do
    hl.bind("SUPER + " .. key,         hl.dsp.focus({ direction = direction }))
    hl.bind("SUPER + SHIFT + " .. key, hl.dsp.window.move({ direction = direction }))
end

-- Resize mode
hl.bind("SUPER + R", hl.dsp.submap("resize"))
hl.define_submap("resize", function()
    hl.bind("H", hl.dsp.window.resize({ x = -30, y = 0,   relative = true }), { repeating = true })
    hl.bind("J", hl.dsp.window.resize({ x = 0,   y = 30,  relative = true }), { repeating = true })
    hl.bind("K", hl.dsp.window.resize({ x = 0,   y = -30, relative = true }), { repeating = true })
    hl.bind("L", hl.dsp.window.resize({ x = 30,  y = 0,   relative = true }), { repeating = true })
    hl.bind("Return", hl.dsp.submap("reset"))
    hl.bind("Escape", hl.dsp.submap("reset"))
end)

-- Layouts
hl.bind("SUPER + F",             hl.dsp.window.fullscreen({ mode = "fullscreen" }))
hl.bind("SUPER + SHIFT + SPACE", hl.dsp.window.float({ action = "toggle" }))
hl.bind("SUPER + P",             hl.dsp.window.pseudo())

-- Workspaces 1-10 (key 0 is workspace 10)
for i = 1, 10 do
    local key = tostring(i % 10)
    hl.bind("SUPER + " .. key,         hl.dsp.focus({ workspace = i }))
    hl.bind("SUPER + SHIFT + " .. key, hl.dsp.window.move({ workspace = i }))
end

-- Scroll through workspaces
hl.bind("SUPER + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind("SUPER + mouse_up",   hl.dsp.focus({ workspace = "e-1" }))

-- Mouse move / resize
hl.bind("SUPER + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind("SUPER + mouse:273", hl.dsp.window.resize(), { mouse = true })

-- Volume and media keys (also work on the lock screen)
hl.bind("XF86AudioRaiseVolume", run("pactl set-sink-volume @DEFAULT_SINK@ +5%"), { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", run("pactl set-sink-volume @DEFAULT_SINK@ -5%"), { locked = true, repeating = true })
hl.bind("XF86AudioMute",        run("pactl set-sink-mute @DEFAULT_SINK@ toggle"),     { locked = true })
hl.bind("XF86AudioMicMute",     run("pactl set-source-mute @DEFAULT_SOURCE@ toggle"), { locked = true })
hl.bind("XF86AudioPlay",        run("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioNext",        run("playerctl next"),       { locked = true })
hl.bind("XF86AudioPrev",        run("playerctl previous"),   { locked = true })

-- [laptop]
-- Brightness
hl.bind("XF86MonBrightnessUp",   run("brightnessctl set +5%"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", run("brightnessctl set 5%-"), { locked = true, repeating = true })

-- [/laptop]
-- Screenshots (grim + slurp): screen, active window, selected area
local shot = [["$HOME/Pictures/$(date +%Y%m%d_%H%M%S).png"]]
hl.bind("Print", run("grim " .. shot .. [[ && notify-send "Screenshot saved"]]))
hl.bind("SUPER + Print", run(
    [[grim -g "$(hyprctl activewindow -j | jq -r '"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"')" ]] .. shot))
hl.bind("SHIFT + Print", run([[grim -g "$(slurp)" ]] .. shot))

-- ── Window rules ─────────────────────────────────────────────────
hl.window_rule({ name = "pavucontrol",  match = { class = "(?i).*pavucontrol" },  float = true, size = "700 450" })
hl.window_rule({ name = "lxappearance", match = { class = "(?i)lxappearance" },   float = true, size = "600 400" })
hl.window_rule({ name = "pip", match = { title = "(?i)picture[- ]in[- ]picture" }, float = true, pin = true })
