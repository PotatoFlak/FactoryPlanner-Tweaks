---@class FPLib
local _lib = {
    flib = require("util.flib"),
    translator = require("util.dictionary"),
    search = require("util.search"),
    globals = require("util.globals"),
    context = require("util.context"),
    clipboard = require("util.clipboard"),
    cursor = require("util.cursor"),
    gui = require("util.gui"),
    format = require("util.format"),
    nth_tick = require("util.nth_tick"),
    porter = require("util.porter"),
    actions = require("util.actions"),
    availability = require("util.availability"),
    effects = require("util.effects"),
    temperature = require("util.temperature"),
    preferences = require("util.preferences"),
    chain = require("util.chain"),  -- [Factory Planner Tweaks] Build full chain, switching recipes
    tree = require("util.tree")  -- [Factory Planner Tweaks] merge, split, ordering, copying down a subfloor
}


-- Still can't believe this is not a thing in Lua
-- This has the added feature of turning any number strings into actual numbers
---@param str string
---@param separator string
---@return string[]
function _lib.split_string(str, separator)
    local result = {}
    for token in string.gmatch(str, "[^" .. separator .. "]+") do
        table.insert(result, (tonumber(token) or token))
    end
    return result
end


---@alias FactoriopediaIDType "item" | "fluid" | "recipe" | "entity" | "tile" | "space-location" | "ammo-category" | "space-connection" | "asteroid-chunk" | "virtual-signal" | "surface"
---@alias FPFactoriopediaID {type: FactoriopediaIDType, name: string}

-- Custom items and recipes need an explicit mapping; normal entries use their own prototype.
---@param proto FPPrototype | FPPackedPrototype
---@return FactoriopediaID?
function _lib.get_factoriopedia_proto(proto)
    if proto.simplified then return nil end
    ---@cast proto FPPrototype
    local fp_id = proto.factoriopedia_id
    if fp_id then return prototypes[fp_id.type][fp_id.name] end

    if proto.data_type == "items" then
        ---@cast proto FPItemPrototype
        if proto.type == "entity" then return nil end
        return prototypes[proto.type][proto.base_name or proto.name]
    elseif proto.data_type == "recipes" then
        ---@cast proto FPRecipePrototype
        if proto.custom then return nil end
        return prototypes.recipe[proto.name]
    elseif proto.data_type == "fuels" then
        ---@cast proto FPFuelPrototype
        return prototypes[proto.type][proto.name]
    elseif proto.data_type == "modules" then
        return prototypes.item[proto.name]
    elseif proto.data_type == "machines" or proto.data_type == "beacons" then
        return prototypes.entity[proto.name]
    end
    return nil
end


---@param player LuaPlayer
---@param proto FPPrototype | FPPackedPrototype
---@param action string
function _lib.open_prototype_gui(player, proto, action)
    local prototype = _lib.get_factoriopedia_proto(proto)
    if action == "prototype_explorer" then
        if prototype then player.open_prototype_explorer_gui(prototype--[[@as LuaPrototypeBase]]) end
    else
        player.open_factoriopedia_gui(prototype)
    end
end


---@param name string
---@return boolean
function _lib.is_special_power_item(name)
    return (name == "custom-electric-power" or name == "custom-heat-power" or name == "custom-heating-power")
end

-- [Factory Planner Tweaks] Slot button style for what a button means, following the Display preferences.
-- Simplified colours keep four meanings: green target, yellow warning, red problem, blue set by hand.
-- The colourblind palette swaps green for blue and blue for purple, away from red/green pairs.
local full_styles = {target="green", warning="yellow", problem="red", manual="blue", special="blue",
    catalyst="purple", no_temperature="orange", subfloor="blue", subfloor_warning="orange",
    district_production="blue", district_production_partial="cyan",
    district_consumption="red", district_consumption_partial="yellow"}
local simple_styles = {target="green", warning="yellow", problem="red", manual="blue",
    no_temperature="yellow", subfloor_warning="yellow"}
---@param player LuaPlayer
---@param meaning string
---@return string style
function _lib.slot_style(player, meaning)
    local preferences = storage.players[player.index].preferences
    local color = (preferences.simple_colours == false) and full_styles[meaning]
        or simple_styles[meaning] or "default"
    if preferences.colourblind_colours then
        if color == "green" then color = "blue" elseif color == "blue" then color = "purple" end
    end
    return "fflib_slot_button_" .. color
end

-- [Factory Planner Tweaks] Farming recipes: since Factory Planner 2.1.23 each agricultural tower has its own
-- category, "agricultural-tower-<name>"
---@param recipe FPRecipePrototype
---@return boolean
function _lib.is_farming_recipe(recipe)
    for category in pairs(recipe.categories or {}) do
        if category:find("^agricultural%-tower") then return true end
    end
    return false
end

-- [Factory Planner Tweaks] Badge for recipes Factory Planner generates (pumping, boiling, launching, farming),
-- so they don't look like their product. Mining recipes have Factory Planner's own icon since 2.1.23.
-- Worked out from the recipe, cached per recipe name.
local badge_cache = {}  ---@type table<string, string|false>
---@param proto FPRecipePrototype
---@return string? sprite
function _lib.recipe_badge(proto)
    if not proto.custom or not proto.name then return nil end
    local cached = badge_cache[proto.name]
    if cached ~= nil then return cached or nil end

    local name, kind = proto.name, nil
    if _lib.is_farming_recipe(proto) then kind = "agricultural_tower"
    elseif name:find("^impostor%-launch%-") or name:find("^impostor%-rocket") then kind = "rocket"
    elseif name:find("^impostor%-boil") then kind = "boiler"
    elseif name:find("%-pumped$") or name:find("%-tile$") then kind = "offshore_pump" end

    local sprite = kind and ("fp_badge_" .. kind) or nil
    if sprite and not helpers.is_valid_sprite_path(sprite) then sprite = nil end
    badge_cache[name] = sprite or false
    return sprite
end

-- Puts the recipe's badge, if it has one, into the top left corner of its button
---@param button LuaGuiElement
---@param proto FPRecipePrototype
function _lib.add_recipe_badge(button, proto)
    local sprite = _lib.recipe_badge(proto)
    if not sprite then return end
    local badge = button.add{type="sprite", sprite=sprite, ignored_by_interaction=true}
    badge.style.size = {14, 14}
    badge.style.stretch_image_to_widget_size = true
    badge.style.margin = {-2, 0, 0, -2}
end

-- [Factory Planner Tweaks] Whether a fluid ingredient of this line still needs its temperature chosen
---@param line LineObject
---@param proto FPItemPrototype
---@return boolean
function _lib.needs_temperature(line, proto)
    return proto.type == "fluid" and line.class == "Line" and line.recipe:get_temperature(proto) == nil
end

-- [Factory Planner Tweaks] Whether this item is power consumption the player chose to hide (display only)
---@param player LuaPlayer
---@param proto FPItemPrototype
---@return boolean
function _lib.hides_power(player, proto)
    return proto.type == "entity" and _lib.is_special_power_item(proto.name)
        and storage.players[player.index].preferences.hide_power_consumption == true
end


---@param object Object
---@param ancestor_class "Factory" | "District"
---@return (Factory | District)?
function _lib.get_ancestor(object, ancestor_class)
    local obj = object  ---@type Object?
    while obj and obj.class ~= ancestor_class do obj = obj.parent end
    return obj
end

return _lib
