hl.env("XCURSOR_SIZE", "24")

hl.on("hyprland.start", function()
    -- The password prompt needs the session's variables, so it waits for them
    hl.exec_cmd("dbus-update-activation-environment --systemd --all && systemctl --user start hyprpolkitagent")

    hl.exec_cmd("waybar")
    hl.exec_cmd("mako")
    hl.exec_cmd("hypridle")
    hl.exec_cmd("nm-applet --indicator")
    hl.exec_cmd("wl-paste --watch cliphist store")
    hl.exec_cmd("1password --silent")  -- in the background, so Zen can unlock through it
end)
