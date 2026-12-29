hl.window_rule({
    name  = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})

hl.window_rule({ match = { class = "^([Ss]potify)$" }, workspace = "10 silent" })
hl.window_rule({ match = { class = "^(discord)$" },    workspace = "9 silent" })
