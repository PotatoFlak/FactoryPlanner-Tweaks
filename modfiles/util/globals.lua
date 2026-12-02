local _globals = {}

---@param player LuaPlayer
---@return PlayerTable
function _globals.player_table(player) return storage.players[player.index] end

---@param player LuaPlayer
---@return PreferencesTable
function _globals.preferences(player)
    local preferences = storage.players[player.index].preferences
    -- [Factory Planner Tweaks] New preferences are only added on configuration changes; fill them in until then
    -- (lib.preferences is already loaded; require is only allowed while control.lua is being parsed)
    if preferences and preferences[lib.preferences.newest_tweak_default] == nil then
        lib.preferences.fill_tweak_defaults(preferences)
    end
    return preferences
end

---@param player LuaPlayer
---@return UIStateTable
function _globals.ui_state(player) return storage.players[player.index].ui_state end

---@param player LuaPlayer
---@return ModalData?
function _globals.modal_data(player) return storage.players[player.index].ui_state.modal_data end

---@param player LuaPlayer
---@return table
function _globals.main_elements(player) return storage.players[player.index].ui_state.main_elements end

---@param player LuaPlayer
---@return table
function _globals.modal_elements(player)
    return storage.players[player.index].ui_state.modal_data--[[@cast -nil]].modal_elements
end

-- [Factory Planner Tweaks] The graph view is experimental and opt-in through a preference
---@param player LuaPlayer
---@return boolean
function _globals.graph_view_enabled(player)
    return storage.players[player.index].preferences.experimental_graph_view == true
end

-- [Factory Planner Tweaks] Subfloor dropdown state, stored on the player table so it survives UI resets
---@param player LuaPlayer
---@return table<ObjectID, boolean>
function _globals.subfloor_states(player)
    local player_table = storage.players[player.index]
    player_table.subfloor_expanded = player_table.subfloor_expanded or {}
    return player_table.subfloor_expanded
end

-- [Factory Planner Tweaks] Whether a subfloor's dropdown is open: as last left, else the "Subfloor dropdowns start" preference
---@param player LuaPlayer
---@param floor Floor
---@return boolean
function _globals.is_subfloor_expanded(player, floor)
    -- Dropdowns only exist while fold out subfloors is enabled; otherwise subfloors behave as originally
    if not storage.players[player.index].preferences.fold_out_subfloors then return false end
    local state = _globals.subfloor_states(player)[floor.id]
    if state == nil then
        return storage.players[player.index].preferences.dropdown_default_state ~= "collapsed"
    end
    return state
end

-- [Factory Planner Tweaks] Indentation per subfloor level, in pixels
---@param player LuaPlayer
---@return integer
function _globals.indent_width(player)
    return storage.players[player.index].preferences.indent_width or 24
end

-- [Factory Planner Tweaks] Opens or closes a subfloor's dropdown, optionally every one nested inside it too
---@param player LuaPlayer
---@param floor Floor
---@param expanded boolean
---@param recursive boolean?
function _globals.set_subfloor_expanded(player, floor, expanded, recursive)
    _globals.subfloor_states(player)[floor.id] = expanded
    if recursive then
        for line in floor:iterator() do
            if line.class == "Floor" then _globals.set_subfloor_expanded(player, line, expanded, true) end
        end
    end
end

-- [Factory Planner Tweaks] Forgets every dropdown state, so all follow the start preference again
---@param player LuaPlayer
function _globals.reset_subfloor_states(player)
    storage.players[player.index].subfloor_expanded = {}
end

-- [Factory Planner Tweaks] The rows to show for a floor, descending into expanded subfloors. `data` is the
-- line whose machine and items the row shows: the defining line for an expanded subfloor's own row.
---@alias VisibleLine {line: LineObject, data: LineObject, indent: integer}
---@param player LuaPlayer
---@param floor Floor
---@return VisibleLine[]
function _globals.visible_lines(player, floor)
    local entries = {}  ---@type VisibleLine[]
    local function collect(render_floor, indent, skip_first)
        for line in render_floor:iterator() do
            if not (skip_first and line == render_floor.first) then
                if line.class == "Floor" and _globals.is_subfloor_expanded(player, line) then
                    table.insert(entries, {line=line, data=line.first, indent=indent})
                    collect(line, indent + 1, true)
                else
                    table.insert(entries, {line=line, data=line, indent=indent})
                end
            end
        end
    end
    collect(floor, 0, false)
    return entries
end

-- Counts the recipes on a floor, including those of nested subfloors
---@param floor Floor
---@return integer
function _globals.count_subfloor_recipes(floor)
    local count = 0
    for line in floor:iterator() do
        if line.class == "Floor" then
            count = count + _globals.count_subfloor_recipes(line)
        else
            count = count + 1
        end
    end
    return count
end

-- [Factory Planner Tweaks] Machines in a subfloor apart from its defining recipe's own, counted like the
-- subfloor total (each recipe rounded up)
---@param floor Floor
---@return integer
function _globals.nested_machine_amount(floor)
    local first = floor.first  ---@as Line?
    local own = 0
    if first and first.class == "Line" and first.machine then
        own = math.ceil(first.machine.amount - MAGIC_NUMBERS.margin_of_error)
    end
    return math.max(floor.machine_amount - own, 0)
end

-- [Factory Planner Tweaks] Rough pixel width of a table cell's contents (generously), so every cell of a
-- column can get the column's widest width and the cell backgrounds line up
---@param element LuaGuiElement
---@return number
function _globals.estimate_width(element)
    if not element.visible then return 0 end
    local element_type = element.type
    if element_type == "flow" or element_type == "frame" then
        local total, widest, count = 0, 0, 0
        for _, child in pairs(element.children) do
            local width = _globals.estimate_width(child)
            if width > 0 then total, widest, count = total + width, math.max(widest, width), count + 1 end
        end
        if element.direction == "vertical" then return widest end
        return total + math.max(count - 1, 0) * 6
    elseif element_type == "table" then
        local columns = math.min(#element.children, element.column_count)
        return columns * 44
    elseif element_type == "sprite-button" then
        return (element.style.name == "fp_sprite-button_move") and 22 or 42
    elseif element_type == "sprite" then return 16
    elseif element_type == "checkbox" then return 26
    elseif element_type == "label" then
        if element.name == "fp_hidden_rows" then return 64 end
        local caption = element.caption
        return (type(caption) == "string") and math.max(14, #caption * 8) or 14
    elseif element_type == "empty-widget" then return math.max(20, element.style.minimal_width or 0)
    elseif element_type == "textfield" then return 254
    end
    return 42
end

return _globals
