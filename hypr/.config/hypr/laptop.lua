-- Everything tied to this machine. A different laptop should only need
-- changes here and in monitors.lua.
local internal = "eDP-1"  -- confirm with: hyprctl monitors
local scale    = 1.2      -- size of everything on the laptop screen. 1 = smaller, 1.25 = bigger

------------------ SCREEN --------------------
local function screen_on()
    hl.monitor({ output = internal, mode = "highrr", position = "auto", scale = scale, disabled = false })
end
local function screen_off()
    hl.monitor({ output = internal, disabled = true })
end
screen_on()

------------------ LID AND DOCK --------------
local function external_connected()
    for _, m in ipairs(hl.get_monitors()) do
        if m.name ~= internal then return true end
    end
    return false
end

local function lid_closed()
    for _, id in ipairs({ "LID0", "LID", "LID1" }) do
        local f = io.open("/proc/acpi/button/lid/" .. id .. "/state", "r")
        if f then
            local state = f:read("*a")
            f:close()
            return state:find("closed") ~= nil
        end
    end
    return false
end

-- The built-in screen only goes off when another screen can take over
local function sync()
    if not external_connected() then
        screen_on()
    elseif lid_closed() then
        screen_off()
    end
end

-- Switch name comes from: hyprctl devices
hl.bind("switch:on:Lid Switch", function()
    if external_connected() then
        screen_off()
    else
        hl.exec_cmd("loginctl lock-session")
    end
end, { locked = true })
hl.bind("switch:off:Lid Switch", screen_on, { locked = true })

-- Docking or logging in with the lid already shut
hl.on("hyprland.start", sync)
hl.on("config.reloaded", sync)
hl.on("monitor.added", function(m)
    if m.name ~= internal then sync() end
end)
-- Undocking
hl.on("monitor.removed", function(m)
    if m.name ~= internal then
        hl.timer(sync, { timeout = 500, type = "oneshot" })
    end
end)

------------------ TOUCHPAD ------------------
hl.config({
    input = {
        touchpad = {
            scroll_factor = 0.4,
            natural_scroll = false,        -- scrolls like a Mac or iPad
            tap_to_click = true,
            clickfinger_behavior = true,  -- two-finger press = right click
            disable_while_typing = true,
        },
    },
})
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

------------------ BRIGHTNESS ----------------
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%+"), { repeating = true, locked = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("brightnessctl -e4 -n2 set 5%-"), { repeating = true, locked = true })
