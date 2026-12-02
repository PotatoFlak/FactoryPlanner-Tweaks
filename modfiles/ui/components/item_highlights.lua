item_highlights = {}

---@alias ItemHighlightGroups table<string, {button: LuaGuiElement, proper_style: string}[]>
---@alias ItemHighlightContext "compact_dialog" | "production_table" | "item_boxes"
---@class ItemHighlightState
---@field groups table<ItemHighlightContext, ItemHighlightGroups>
---@field rows table<ItemHighlightContext, ItemHighlightRow[]>?
---@field active_key string?
---@field active_category string?
---@field hovered_button LuaGuiElement?

-- [Factory Planner Tweaks] A production table row, for the spotlight and the producer arrow
---@class ItemHighlightRow
---@field cells LuaGuiElement[] the row's cell frames
---@field styles string[] each cell frame's normal style
---@field arrow LuaGuiElement? hidden marker in the recipe cell
---@field products table<string, boolean> item keys the row makes
---@field ingredients table<string, boolean> item keys the row uses
---@field spotlight boolean
---@field show_arrow boolean

---@class ItemHighlightTags
---@field context ItemHighlightContext
---@field highlight_key string
---@field highlight_category string? "products" or "ingredients" for production table items
---@field on_gui_hover string
---@field on_gui_leave string

---@param player LuaPlayer
---@param context ItemHighlightContext
---@return ItemHighlightState
local function get_state(player, context)
    local ui_state = lib.globals.ui_state(player)
    local elements = (context == "compact_dialog") and ui_state.compact_elements or ui_state.main_elements
    elements.item_highlights = elements.item_highlights or {groups={}}
    return elements.item_highlights
end

---@param state ItemHighlightState
---@param key string
---@param highlighted boolean
---@param category string?
local function set_highlight(state, key, highlighted, category)
    for _, groups in pairs(state.groups) do
        for _, data in ipairs(groups[key] or {}) do
            if data.button.valid then
                data.button.style = highlighted and "fflib_slot_button_pink" or data.proper_style
            end
        end
    end
    -- [Factory Planner Tweaks] Rows using or making the item light up; while an ingredient is hovered,
    -- the rows making it get an arrow
    for _, rows in pairs(state.rows or {}) do
        for _, row in ipairs(rows) do
            local related = highlighted and (row.products[key] or row.ingredients[key])
            if row.spotlight then
                for index, cell in ipairs(row.cells) do
                    if cell.valid then cell.style = (related) and (row.styles[index] .. "_lit") or row.styles[index] end
                end
            end
            if row.show_arrow and row.arrow and row.arrow.valid then
                -- The arrow keeps its space while hidden, so showing it doesn't shift the row
                local show = highlighted and category ~= "products" and row.products[key]
                row.arrow.sprite = (show) and "fp_play" or ""
            end
        end
    end
end

---@param state ItemHighlightState
local function clear_highlight(state)
    if not state.active_key then return end
    set_highlight(state, state.active_key, false)
    state.active_key, state.active_category, state.hovered_button = nil, nil, nil
end

---@param player LuaPlayer
---@param context ItemHighlightContext
function item_highlights.reset(player, context)
    local state = get_state(player, context)
    -- A partial refresh can destroy the hovered button before its leave event
    clear_highlight(state)
    state.groups[context] = {}
    state.rows = state.rows or {}
    state.rows[context] = {}
end

-- [Factory Planner Tweaks] Forgets the registered rows of a context, for redraws of just the table
---@param player LuaPlayer
---@param context ItemHighlightContext
function item_highlights.reset_rows(player, context)
    local state = get_state(player, context)
    state.rows = state.rows or {}
    state.rows[context] = {}
end

-- [Factory Planner Tweaks] Item keys a row makes or uses, matching the keys its buttons register with
---@param object LineObject
---@param category "products" | "ingredients"
---@return table<string, boolean>
function item_highlights.row_keys(object, category)
    local keys = {}
    for _, item in pairs(object[category]) do
        local name = item.proto.name
        if object.class == "Line" and category == "ingredients" then
            name = object.recipe:get_name_with_temperature(item.proto)
        end
        keys[item.proto.type .. "/" .. name] = true
    end
    if object.class == "Line" and category == "ingredients" and object.machine.fuel then
        local fuel = object.machine.fuel
        keys[fuel.proto.type .. "/" .. fuel:get_name_with_temperature()] = true
    end
    return keys
end

-- [Factory Planner Tweaks] Registers a production table row for the spotlight and the producer arrow
---@param player LuaPlayer
---@param context ItemHighlightContext
---@param row ItemHighlightRow
function item_highlights.register_row(player, context, row)
    local preferences = lib.globals.preferences(player)
    -- The compact view highlights items whatever the H setting, as Factory Planner does
    if not preferences.highlight_items and context ~= "compact_dialog" then return end
    row.spotlight = (preferences.spotlight_rows ~= false) and #row.cells > 0
    row.show_arrow = (preferences.producer_arrow ~= false)
    if not (row.spotlight or row.show_arrow) then return end
    local state = get_state(player, context)
    state.rows = state.rows or {}
    state.rows[context] = state.rows[context] or {}
    table.insert(state.rows[context], row)
end

---@param player LuaPlayer
---@param button LuaGuiElement
---@param proto FPItemPrototype | FPFuelPrototype
---@param name string?
function item_highlights.register(player, button, proto, name)
    local tags = button.tags  ---@as ItemHighlightTags
    if tags.context ~= "compact_dialog" and not lib.globals.preferences(player).highlight_items then return end

    local key = proto.type .. "/" .. (name or proto.name)
    tags.highlight_key = key
    tags.on_gui_hover = "hover_item"
    tags.on_gui_leave = "leave_item"
    button.tags = tags

    local groups = get_state(player, tags.context).groups[tags.context]
    groups[key] = groups[key] or {}
    table.insert(groups[key], {button=button, proper_style=button.style.name})
end

---@param player LuaPlayer
---@param button LuaGuiElement
---@param line LineObject
---@param proto FPItemPrototype
---@param category "products" | "ingredients"
function item_highlights.register_line_item(player, button, line, proto, category)
    local name = proto.name
    if line.class == "Line" and category == "ingredients" then
        name = line--[[@as Line]].recipe:get_name_with_temperature(proto)
    end
    item_highlights.register(player, button, proto, name)
    if button.tags.highlight_key then  -- [Factory Planner Tweaks] products or ingredients, for the producer arrow
        local tags = button.tags
        tags.highlight_category = category
        button.tags = tags
    end
end

---@param player LuaPlayer
---@param tags ItemHighlightTags
---@param event EventData.on_gui_hover | EventData.on_gui_leave
local function handle_hover_change(player, tags, event)
    local state = get_state(player, tags.context)
    if event.name == defines.events.on_gui_hover then
        if state.active_key ~= tags.highlight_key or state.active_category ~= tags.highlight_category then
            clear_highlight(state)
            set_highlight(state, tags.highlight_key, true, tags.highlight_category)
            state.active_key, state.active_category = tags.highlight_key, tags.highlight_category
        end
        state.hovered_button = event.element
    elseif state.hovered_button == event.element then
        clear_highlight(state)
    end
end

-- ** EVENTS **
local listeners = {}  ---@type ListenerDefinitions

listeners.gui = {
    on_gui_hover = {
        {
            name = "hover_item",
            handler = function(player, tags, event)
                ---@cast tags ItemHighlightTags
                ---@cast event EventData.on_gui_hover
                handle_hover_change(player, tags, event)
                main_dialog.set_tooltip(player, event.element)
            end
        }
    },
    on_gui_leave = {
        {
            name = "leave_item",
            handler = handle_hover_change
        }
    }
}  ---@as GUIListenerDefinition

return { listeners }
