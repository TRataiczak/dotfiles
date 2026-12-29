-- Desk monitors, matched by description so the dock can't shuffle them.
--
-- TO DO ONCE, WHILE DOCKED: run  hyprctl monitors
-- Copy each "description:" line, leave off the "(DP-5)" part at the end, and
-- paste it after "desc:" below. Until then both screens work, just unrotated.
--   example: local main = "desc:Dell Inc. DELL S2721DGF ABC1234"
local portrait = "DP-2"  -- left screen, rotated
local main     = "DP-1"  -- landscape, in front

-- Any screen without its own rule: a projector, a TV, or a desk monitor above
-- that hasn't been filled in yet.
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })

-- Portrait is 1440 wide once rotated, so the main screen starts at x = 1440.
-- If the portrait screen is upside down, change transform 1 to 3.
if portrait ~= "" then
    hl.monitor({ output = portrait, mode = "preferred", position = "0x0", scale = 1, transform = 1 })
end
if main ~= "" then
    hl.monitor({ output = main, mode = "preferred", position = "1440x560", scale = 1 })
end

-- Workspaces 1-5 on the main screen, 6-10 on the portrait one.
-- With no dock attached they all open on the laptop screen.
for i = 1, 10 do
    local screen = i <= 5 and main or portrait
    if screen ~= "" then
        hl.workspace_rule({ workspace = tostring(i), monitor = screen, default = (i == 1 or i == 6) })
    end
end
