defaults = {}

---@class DefaultPrototype
---@field proto AnyFPPrototype
---@field quality FPQualityPrototype?
---@field modules DefaultModule[]?
---@field beacon_amount integer?
---@field user_set boolean?  [Factory Planner Tweaks] chosen explicitly in the machine dialog
---@field candidates table<string, true>?  [Factory Planner Tweaks] machines marked in Preferred machines

---@class DefaultModule
---@field proto FPModulePrototype
---@field quality FPQualityPrototype
---@field amount integer

---@class DefaultData
---@field prototype string?
---@field quality string?
---@field modules DefaultModuleData[]?
---@field beacon_amount integer?

---@class DefaultModuleData
---@field prototype string
---@field quality string
---@field amount integer

---@alias PrototypeDefaultWithCategory table<integer, DefaultPrototype>
---@alias AnyPrototypeDefault DefaultPrototype | PrototypeDefaultWithCategory

-- Returns the default prototype for the given type, incorporating the category, if given
---@param player LuaPlayer
---@param data_type DataType
---@param category (integer | string)?
---@return DefaultPrototype
function defaults.get(player, data_type, category)
    local default = lib.globals.preferences(player).default_prototypes[data_type]
    local category_table = prototyper.util.find(data_type, nil, category)
    if category_table == nil then
        return default  ---@as DefaultPrototype
    else
        return default[category_table.id]  ---@as DefaultPrototype
    end
end

-- Unlike get(), this only returns entries with a usable prototype, never an empty
-- default or the category collection returned when a category is missing.
---@param player LuaPlayer
---@param data_type DataType
---@param category (integer | string)?
---@return DefaultPrototype?
function defaults.get_optional(player, data_type, category)
    local default = defaults.get(player, data_type, category)
    if not default or not default.proto then return nil end
    return default
end

-- Sets the default for the given type, incorporating the category if given
---@param player LuaPlayer
---@param data_type DataType
---@param data DefaultData
---@param category (integer | string)?
function defaults.set(player, data_type, data, category)
    local default = defaults.get(player, data_type, category)

    if data.prototype then
        default.proto = prototyper.util.find(data_type, data.prototype, category)  ---@as AnyFPPrototype
        -- [Factory Planner Tweaks] Explicit machine defaults take priority over automatic ones
        if data_type == "machines" then
            default.user_set = true
            default.candidates = nil  -- a single explicit default replaces any marked set
        end
    end
    if data.quality then
        default.quality = prototyper.util.find("qualities", data.quality, nil)  ---@as FPQualityPrototype
    end
    if data.modules then
        default.modules = {}
        for _, default_module in pairs(data.modules) do
            table.insert(default.modules, {
                proto = MODULE_NAME_MAP[default_module.prototype],
                quality = prototyper.util.find("qualities", default_module.quality, nil),
                amount = default_module.amount
            })
        end
        if #default.modules == 0 then default.modules = nil end
    end
    if data.beacon_amount then
        default.beacon_amount = data.beacon_amount
    end
end

-- [Factory Planner Tweaks] Returns the fastest researched machine for the given line, or nil
-- Machine categories are sorted by speed, so the search runs from the fastest down
---@param player LuaPlayer
---@param line Line
---@return FPMachinePrototype?
function defaults.get_researched_machine(player, line)
    local force = player.force  ---@as LuaForce
    local category = prototyper.util.find("machines", nil, line.recipe.proto.combined_category)
    if not category or not category.members then return nil end

    local members = category.members  ---@as FPMachinePrototype[]
    for index = #members, 1, -1 do
        local proto = members[index]
        if line:is_machine_compatible(proto) and lib.availability.is_machine_available(force, proto)
                and prototypes.entity[proto.name] and force.is_visible({type="entity", name=proto.name}) then
            return proto
        end
    end
    return nil
end

-- [Factory Planner Tweaks] Highest researched module of the same category, or the given one if none is
---@param force LuaForce
---@param proto FPModulePrototype
---@return FPModulePrototype
local function researched_module(force, proto)
    local category = prototyper.util.find("modules", nil, proto.category)
    if not category or not category.members then return proto end
    local members = category.members  ---@as FPModulePrototype[]
    for index = #members, 1, -1 do  -- sorted by tier
        local candidate = members[index]
        if prototypes.item[candidate.name] and force.is_visible({type="item", name=candidate.name}) then
            return candidate
        end
    end
    return proto
end

-- [Factory Planner Tweaks] Returns the default for the given type with modules (and for beacons the
-- beacon itself) upgraded to the best researched equivalent, if 'Pick by research' is enabled.
-- The stored default is never modified; a shallow copy is returned instead.
---@param player LuaPlayer
---@param data_type "machines" | "beacons"
---@param category (integer | string)?
---@return DefaultPrototype
function defaults.get_effective(player, data_type, category)
    local default = defaults.get(player, data_type, category)
    if not lib.globals.preferences(player).auto_default_machines then return default end

    local force = player.force  ---@as LuaForce
    local effective = lib.flib.shallow_copy(default)
    if default.modules then
        effective.modules = {}
        for _, module in pairs(default.modules) do
            table.insert(effective.modules, {proto=researched_module(force, module.proto),
                quality=module.quality, amount=module.amount})
        end
    end
    if data_type == "beacons" and default.proto then
        local beacons = storage.prototypes.beacons  ---@as FPBeaconPrototype[]
        for index = #beacons, 1, -1 do
            local candidate = beacons[index]
            if prototypes.entity[candidate.name] and force.is_visible({type="entity", name=candidate.name}) then
                effective.proto = candidate
                break
            end
        end
    end
    return effective
end

-- [Factory Planner Tweaks] Clears the explicit flag from all machine defaults, handing them back to automatic choice
---@param player LuaPlayer
function defaults.clear_user_set_machines(player)
    for _, default in pairs(lib.globals.preferences(player).default_prototypes.machines) do
        default.user_set = nil
    end
end

-- [Factory Planner Tweaks] The machines marked for a category in Preferred machines, in category order
-- (slowest first). Without marked machines, just the default.
---@param player LuaPlayer
---@param category integer | string
---@return FPMachinePrototype[]
function defaults.get_machine_candidates(player, category)
    local default = defaults.get(player, "machines", category)
    -- Looked up by name, find() returns the name-keyed map; the ordered list lives in storage by id
    local category_table = prototyper.util.find("machines", nil, category)
    local indexed = category_table and storage.prototypes.machines[category_table.id]
    local list = {}
    if default.candidates and indexed then
        for _, proto in ipairs(indexed.members) do
            if default.candidates[proto.name] then table.insert(list, proto) end
        end
    end
    if #list == 0 and default.proto then list = {default.proto} end
    return list
end

-- [Factory Planner Tweaks] Among the marked machines, the one needing the fewest buildings (rounded up),
-- then the least power, for the machine count the line currently needs
---@param player LuaPlayer
---@param line Line
---@return FPMachinePrototype?
local function pick_marked_machine(player, line)
    local machine = line.machine
    local amount = machine and machine.amount or 0
    if amount <= 0 or not machine.proto.speed or machine.proto.speed <= 0 then return nil end
    local force = player.force  ---@as LuaForce

    local best, best_count, best_power = nil, nil, nil
    for _, proto in ipairs(defaults.get_machine_candidates(player, line.recipe.proto.combined_category)) do
        if proto.speed and proto.speed > 0 and line:is_machine_compatible(proto)
                and lib.availability.is_machine_available(force, proto) then
            local needed = amount * machine.proto.speed / proto.speed
            local count = math.ceil(needed - 1e-6)
            local power = needed * ((proto.energy_usage or 0) + (proto.energy_drain or 0))
            if not best or count < best_count or (count == best_count and power < best_power - 1e-9) then
                best, best_count, best_power = proto, count, power
            end
        end
    end
    return best
end

-- [Factory Planner Tweaks] Lines added with several marked machines get their machine picked once the
-- solver knows how many they need. Returns whether any machine changed.
---@param player LuaPlayer
---@param factory Factory
---@return boolean changed
function defaults.pick_flagged_machines(player, factory)
    local changed = false
    -- Re-picks the machine of every flagged line on the floor and below
    ---@param floor Floor
    local function walk(floor)
        for object in floor:iterator() do
            if object.class == "Floor" then walk(object--[[@as Floor]])
            elseif object.pick_machine_by_power then
                object.pick_machine_by_power = nil
                local proto = pick_marked_machine(player, object--[[@as Line]])
                if proto and proto.name ~= object.machine.proto.name then
                    local quality = object.machine.quality_proto
                    object:change_machine_to_proto(player, proto)
                    object.machine.quality_proto = quality
                    changed = true
                end
            end
        end
    end
    walk(factory.top_floor)
    return changed
end

-- Sets the default prototype data for all categories of the given type
---@param player LuaPlayer
---@param data_type DataType
---@param data DefaultData
function defaults.set_all(player, data_type, data)
    -- Doesn't make sense for prototypes without categories, just use .set() instead
    if prototyper.data_types[data_type] == false then return end

    for _, category_data in pairs(storage.prototypes[data_type]) do
        local matched_prototype = prototyper.util.find(data_type, data.prototype, category_data.id)
        if matched_prototype then
            data.prototype = matched_prototype.name
            defaults.set(player, data_type, data, category_data.id)
        end
    end
end


---@param player LuaPlayer
---@param data_type DataType
---@param object Machine | Fuel | Beacon
---@param category (integer | string)?
---@return boolean equals
function defaults.equals_default(player, data_type, object, category)
    local default = defaults.get(player, data_type, category)
    local same_proto = (default.proto.name == object.proto.name)
    local same_quality, same_modules = true, true
    if object.quality_proto then same_quality = (default.quality--[[@cast -nil]].id == object.quality_proto.id) end
    if object.module_set then same_modules = object.module_set:equals_default(default.modules--[[@cast -nil]]) end
    return same_proto and same_quality and same_modules
end

---@param player LuaPlayer
---@param data_type DataType
---@param object Machine | Fuel
---@return boolean equals_all
function defaults.equals_all_defaults(player, data_type, object)
    for _, category_data in pairs(storage.prototypes[data_type]) do
        local in_category = (prototyper.util.find(data_type, object.proto.name, category_data.id) ~= nil)
        local equals_default = defaults.equals_default(player, data_type, object, category_data.id)
        if in_category and not equals_default then
            return false
        end
    end
    return true
end


local prototypes_with_quality = {machines=true, beacons=true, modules=true, pumps=true, silos=true, wagons=true}

-- Returns the fallback default for the given type of prototype
---@param data_type DataType
---@return AnyPrototypeDefault
function defaults.get_fallback(data_type)
    local prototypes = storage.prototypes[data_type]  ---@type AnyIndexedPrototypes
    -- Normal quality will always exist, the game engine enforces it
    local default_quality = prototypes_with_quality[data_type] and PROTOTYPE_MAPS.qualities["normal"] or nil

    local fallback = nil
    if prototyper.data_types[data_type] == false then
        ---@cast prototypes IndexedPrototypes<FPPrototype>
        fallback = (#prototypes == 0) and {} or
            {proto=prototypes[1], quality=default_quality, modules=nil, beacon_amount=nil}
    else
        ---@cast prototypes IndexedPrototypesWithCategory<FPPrototypeWithCategory>
        fallback = {}
        for _, category in pairs(prototypes) do
            fallback[category.id] = (#category.members == 0) and {} or
                {proto=category.members[1], quality=default_quality, modules=nil, beacon_amount=nil}
        end
    end

    return fallback
end


---@param data_type DataType
---@param fallback DefaultPrototype
---@param default DefaultPrototype
---@param category string?
---@return DefaultPrototype migrated_default
local function migrate_prototype_default(data_type, fallback, default, category)
    if fallback.proto == nil or default.proto == nil then return fallback end

    local equivalent_proto = prototyper.util.find(data_type, default.proto.name, category)
    if not equivalent_proto then return fallback end  -- full reset if prototype went missing

    local migrated_default = {
        proto = equivalent_proto--[[@as AnyFPPrototype]],
        quality = nil,  -- only migrated if relevant for this data_type
        modules = nil,  -- only migrated to anything if previously present
        beacon_amount = default.beacon_amount or fallback.beacon_amount,  -- could be nil
        user_set = default.user_set,  -- [Factory Planner Tweaks]
        candidates = default.candidates  -- [Factory Planner Tweaks]
    }

    if prototypes_with_quality[data_type] then
        local equivalent_quality = prototyper.util.find("qualities", default.quality--[[@cast -nil]].name, nil)
        migrated_default.quality = equivalent_quality or fallback.quality
    end

    if default.modules then
        migrated_default.modules = {}
        for _, module in pairs(default.modules) do
            local equivalent_module = prototyper.util.find("modules", module.proto.name, module.proto.category)
            if equivalent_module then
                local equivalent_quality = prototyper.util.find("qualities", module.quality.name, nil)
                table.insert(migrated_default.modules, {
                    proto = equivalent_module,
                    quality = equivalent_quality or fallback.quality,  -- same quality as the base proto
                    amount = module.amount
                })
            end
        end
        if #migrated_default.modules == 0 then migrated_default.modules = nil end
    end

    return migrated_default
end


-- Kinda unclean that I have to do this, but it's better than storing it elsewhere
local category_designations = {machines="combined_category", fuels="combined_category",
    beacons="", belts="", pumps="", silos="", wagons="category"}

-- Migrates the default prototype preferences, trying to preserve the users choices
-- When this is called, the loader cache will already exist
---@param player_table PlayerTable
function defaults.migrate(player_table)
    local preference_defaults = player_table.preferences.default_prototypes

    for data_type, has_categories in pairs(prototyper.data_types) do
        local fallback = defaults.get_fallback(data_type)
        local default = preference_defaults[data_type]
        if default == nil then goto skip end

        if not has_categories then
            ---@cast fallback DefaultPrototype
            ---@cast default DefaultPrototype
            preference_defaults[data_type] = migrate_prototype_default(data_type, fallback, default, nil)
        else
            local default_map = {}  ---@type table<string, DefaultPrototype>
            for _, default_data in pairs(default) do
                if default_data.proto then
                    local category_name = default_data.proto[category_designations[data_type]]  ---@type string
                    default_map[category_name] = default_data
                end
            end

            local new_defaults = {}
            for _, category in pairs(storage.prototypes[data_type]) do
                local previous_default = default_map[category.name]
                local fallback_proto = fallback[category.id]  ---@as DefaultPrototype
                new_defaults[category.id] = (not previous_default) and fallback_proto
                    or migrate_prototype_default(data_type, fallback_proto, previous_default, category.name)
            end
            preference_defaults[data_type] = new_defaults
        end

        ::skip::
    end
end


---@param previous DefaultPrototypesTable
---@return DefaultPrototypesTable refreshed
function defaults.refresh_preferences(previous)
    local preference_defaults = {}
    for name, _ in pairs(category_designations) do
        preference_defaults[name] = previous and previous[name] or defaults.get_fallback(name)
    end
    return preference_defaults  ---@as DefaultPrototypesTable
end


---@param player LuaPlayer
---@param data_type DataType
---@param category (integer | string)?
---@return LocalisedString
function defaults.generate_tooltip(player, data_type, category)
    local default = defaults.get(player, data_type, category)
    local tooltip = {"", {"fp.current_default"}, "\n"}
    local quality = default.quality

    local name_line = {"", "[img=" .. default.proto.sprite .. "] ", default.proto.localised_name}
    local proto_line = (not quality or not quality.always_show) and {"fp.tt_title", name_line}
        or {"fp.tt_title_with_note", name_line, quality--[[@cast -nil]].rich_text}
    table.insert(tooltip, proto_line)
    if default.beacon_amount then table.insert(tooltip, " x" .. default.beacon_amount) end

    if default.modules then
        local modules = ""
        for _, module in pairs(default.modules) do
            for i = 1, module.amount, 1 do
                modules = modules .. "[img=" .. module.proto.sprite .. "]"
            end
        end
        table.insert(tooltip, {"", "\n", modules})
    end

    return tooltip
end

---@param player LuaPlayer
---@param data_type DataType
---@param category_id (integer | string)?
---@return {name: string, quality: string?}
function defaults.get_as_elem_value(player, data_type, category_id)
    local default = defaults.get(player, data_type, category_id)
    local quality_name = (default.quality) and default.quality.name or nil
    return {name=default.proto.name, quality=quality_name}
end
