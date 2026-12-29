-- Layout and behaviour. Colours are in theme.lua.
hl.config({
    general = {
        gaps_in = 4, gaps_out = 8, border_size = 2,
        layout = "dwindle",
    },
    decoration = {
        rounding = 6,
        blur   = { enabled = false },
        shadow = { enabled = false },
    },
    animations = { enabled = true },
    dwindle = { preserve_split = true },
    misc = { disable_hyprland_logo = true, disable_splash_rendering = true, force_default_wallpaper = 0 },
    input = { kb_layout = "us", follow_mouse = 1, sensitivity = 0 },
})
