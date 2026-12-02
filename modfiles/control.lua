DEVELOPER_MODE = (debugadapter and debugadapter.tags) and (debugadapter.tags["FP_DEBUG"] == true) or false

MAGIC_NUMBERS = {
    margin_of_error = 1e-6,  -- the margin of error for floating point calculations
    factory_solver_update_delay = 10,  -- ticks between factories being re-solved in the background
    effect_precision = 10000,  -- The multiplier to turn module effects into integers (and back)
    formatting_precision = 4,  -- precision of decimal formatting in tooltips

    -- Shared main interface layout dimensions
    frame_spacing = 12,  -- Spacing between the base frames in the main dialog
    subheader_height = 36,  -- Height of the factory list and production subheaders
    list_width = 300,  -- Width of the factory list
    item_button_size = 40,  -- Size of item box buttons

    -- Shared dialog settings
    blueprint_limit = 8,  -- Maximum number of blueprints allowed per factory
    module_dialog_element_width = 460  -- Width of machine and beacon dialog elements
}

-- Handlers saved in a central location for access via name
GUI_HANDLERS = {}  ---@type table<string, RegisteredGUIHandler>
GLOBAL_HANDLERS = {}  ---@type table<string, function>

lib = require('util.lib')
llog = require("util.llog")

require("ui.event_handler")

commands.add_command("fpt-machines", {"fp.command_machines"}, function(command)
    local player = game.get_player(command.player_index or 0)
    if not player then return end
    local filter = command.parameter and command.parameter:match("^%s*(.-)%s*$") or ""
    local defaults_table = lib.globals.preferences(player).default_prototypes.machines
    for category_id, category in ipairs(storage.prototypes.machines) do
        if filter == "" or string.find(category.name, filter, 1, true) then
            local default = defaults_table[category_id] or {}
            local members, marked = {}, {}
            for _, machine in ipairs(category.members) do table.insert(members, machine.name) end
            for name, _ in pairs(default.candidates or {}) do table.insert(marked, name) end
            local line = string.format("%s: default=%s user_set=%s marked=[%s] machines=[%s]", category.name,
                default.proto and default.proto.name or "-", tostring(default.user_set), table.concat(marked, ","),
                table.concat(members, ","))
            player.print(line); log(line)
        end
    end
end)

commands.add_command("fpt-why", {"fp.command_why"}, function(command)
    local player = game.get_player(command.player_index or 0)
    if not player then return end
    local name = command.parameter and command.parameter:match("^%s*(.-)%s*$") or ""
    if name == "" then player.print("Usage: /fpt-why <item or fluid name>, e.g. /fpt-why sulfur"); return end
    for _, line in ipairs(lib.chain.explain(player, name)) do player.print(line); log(line) end
end)

---@alias PlayerIndex uint32
---@alias ForceIndex uint8
---@alias VersionString string
---@alias ModToVersion table<string, VersionString>
---@alias AllowedEffects table<string, boolean>
---@alias ItemType string
---@alias ItemName string
---@alias ExportString string


-- Import screenshotter code if its scenario is active
if remote.interfaces["fp_screenshotter"] then
    DEVELOPER_MODE = false
    ---@diagnostic disable-next-line: unresolved-require
    require("scenarios.screenshotter.script")
end
