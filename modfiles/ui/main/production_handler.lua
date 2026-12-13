local Floor = require("backend.data.Floor")
local Line = require("backend.data.Line")
local Beacon = require("backend.data.Beacon")
local SimpleItem = require("backend.data.SimpleItem")

-- ** LOCAL UTIL **
---@param player LuaPlayer
---@param tags PlaceLineTags
local function place_line(player, tags, _)
    local ui_state = lib.globals.ui_state(player)
    local held_line = OBJECT_INDEX[ui_state.held_object_id]  ---@as LineObject
    local relative_line = OBJECT_INDEX[tags.line_id]  ---@as LineObject
    local floor = relative_line.parent  ---@as Floor

    floor:move(held_line, relative_line, tags.direction)
    ui_state.held_object_id = nil  -- consume the held object

    solver.update(player)
    lib.gui.run_refresh(player, "production")
end

---@param player LuaPlayer
---@param event PlayerEventData
local function move_held_line(player, event)
    if not main_dialog.is_in_focus(player) then return end

    local line = lib.gui.held_object(player, "production_table")  ---@as LineObject?
    if not line then return end

    local direction = (event.input_name == "fp_move_up") and "previous" or "next"
    local floor = line.parent  ---@as Floor
    floor:shift(line, direction, 1)

    solver.update(player)
    lib.gui.run_refresh(player, "production")
end

---@param line Line
---@return Floor
local function convert_line_to_subfloor(line)
    local subfloor = Floor.init(line.parent.level + 1, line.parent.solver)
    line.parent:replace(line, subfloor)
    line.next, line.previous = nil, nil
    subfloor:insert(line)
    return subfloor
end


-- ** [Factory Planner Tweaks] TREE EDITING **

-- Copies a row (and its subfloor) right below itself
---@param player LuaPlayer
---@param line LineObject
local function duplicate_line(player, line)
    local packed = line:pack(true)
    local clone = (line.class == "Floor") and Floor.unpack(packed) or Line.unpack(packed)  ---@as LineObject
    clone:validate(player)
    line.parent:insert(clone, line, "next")
end

-- [Factory Planner Tweaks] With dropdowns, subfloors aren't entered, so recipes added from an item on
-- a row go into that row's own floor (or into the subfloor itself for a collapsed subfloor row)
---@param player LuaPlayer
---@param line LineObject
---@return ObjectID?
local function dropdown_target_floor_id(player, line)
    if not lib.globals.preferences(player).fold_out_subfloors then return nil end
    local floor = (line.class == "Floor") and line or line.parent
    return floor.id
end

-- [Factory Planner Tweaks] Where 'Add recipe to subfloor' puts the new recipe: into the subfloor this row
-- represents, or, for a plain recipe row, into a new subfloor wrapped around it once a recipe is picked
---@param line LineObject
---@return ObjectID? add_to_floor_id
---@return ObjectID? wrap_line_id
local function subfloor_target(line)
    if line.class == "Floor" then return line.id, nil end
    if line.parent.level > 1 and line.previous == nil then return line.parent.id, nil end  -- defining line
    return nil, line.id
end

-- Handles any line recipe, with or without subfloor
---@param player LuaPlayer
---@param tags ActOnLineObjectRecipe
---@param action string
local function handle_line_recipe_click(player, tags, action)
    local line = OBJECT_INDEX[tags.line_id]  ---@as Line
    local relevant_line = (line.class == "Floor") and line.first or line

    if action == "toggle_dropdown" then
        local floor = line  ---@as Floor
        lib.globals.set_subfloor_expanded(player, floor, not lib.globals.is_subfloor_expanded(player, floor))
        lib.gui.run_refresh(player, "production_table")

    elseif action == "open_subfloor" or action == "enter_subfloor" then
        local new_context = line  ---@as LineObject
        if line.class == "Line" then
            new_context = convert_line_to_subfloor(line)
            solver.update(player)
        end

        lib.context.set(player, new_context--[[@as ContextObject]])
        lib.gui.run_refresh(player, "production")

    elseif action == "move_into_subfloor" or action == "move_out_of_subfloor" then
        local success = (action == "move_into_subfloor") and lib.tree.indent(player, line) or lib.tree.outdent(line)
        if success then
            solver.update(player)
            lib.gui.run_refresh(player, "production")
        end

    elseif action == "build_full_chain" then
        lib.chain.request(player, {mode="line", line_id=line.id})

    elseif action == "switch_recipe" then
        lib.gui.open_dialog(player, {dialog="switch_recipe", modal_data={line_id=line.id}})

    elseif action == "merge_duplicates" then
        lib.tree.merge_floor(player, line--[[@as Floor]])

    elseif action == "split_to_users" then
        lib.tree.split(player, line)

    elseif action == "duplicate" then
        duplicate_line(player, line)
        solver.update(player, nil, true)
        lib.gui.run_refresh(player, "production")

    elseif action == "copy" then
        lib.clipboard.copy(player, line)  -- use actual line

    elseif action == "paste" then
        if line.class == "Line" then
            local subfloor = convert_line_to_subfloor(line)
            if not lib.clipboard.paste(player, subfloor) then
                subfloor.parent:replace(subfloor, line)
            end
        else
            lib.clipboard.paste(player, line)
        end

    elseif action == "toggle" then
        relevant_line.active = not relevant_line.active
        solver.update(player)
        lib.gui.run_refresh(player, "production")

    elseif action == "delete" or action == "cut" then
        if action == "cut" then lib.clipboard.copy(player, line, true) end

        local floor = line.parent
        floor:remove(line, true)

        local selected_floor = lib.context.get(player, "Floor")  ---@as Floor
        if floor.level > selected_floor.level and floor:count() == 1 then
            floor.parent:replace(floor, floor.first--[[@cast -nil]])
        end

        solver.update(player)
        lib.gui.run_refresh(player, "production")

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        local proto = relevant_line.recipe.proto  ---@as FPRecipePrototype
        lib.open_prototype_gui(player, proto, action)
    end
end

---@param player LuaPlayer
---@param tags ActOnLineMachineTags
---@param action string
local function handle_machine_click(player, tags, action)
    local machine = OBJECT_INDEX[tags.machine_id]  ---@as Machine
    local line = machine.parent

    if action == "pipette" then
        local success = lib.cursor.set_entity(player, line, machine)
        if success then main_dialog.toggle(player) end

    elseif action == "edit" then
        lib.gui.open_dialog(player, {dialog="machine", modal_data={machine_id=machine.id}})

    elseif action == "copy" then
        lib.clipboard.copy(player, machine)

    elseif action == "paste" then
        lib.clipboard.paste(player, machine)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, machine.proto, action)
    end
end

---@param player LuaPlayer
---@param tags AddModuleTags
---@param event EventData.on_gui_click
local function handle_module_add(player, tags, event)
    local object = OBJECT_INDEX[tags.object_id]  ---@as Machine | Beacon

    if event.shift then  -- paste
        lib.clipboard.paste(player, object)
    else
        if object.class == "Machine" then
            lib.gui.open_dialog(player, {dialog="machine", modal_data={machine_id=object.id}})
        else  -- "Beacon"
            lib.gui.open_dialog(player, {dialog="beacon", modal_data={line_id=object.parent.id}})
        end
    end
end

---@param player LuaPlayer
---@param tags ActOnLineBeaconTags
---@param action string
local function handle_beacon_click(player, tags, action)
    local beacon = OBJECT_INDEX[tags.beacon_id]  ---@as Beacon
    local line = beacon.parent

    if action == "pipette" then
        local success = lib.cursor.set_entity(player, line, beacon)
        if success then main_dialog.toggle(player) end

    elseif action == "edit" then
        lib.gui.open_dialog(player, {dialog="beacon", modal_data={line_id=line.id}})

    elseif action == "copy" then
        lib.clipboard.copy(player, beacon)

    elseif action == "paste" then
        lib.clipboard.paste(player, beacon)

    elseif action == "delete" or action == "cut" then
        if action == "cut" then lib.clipboard.copy(player, beacon, true) end

        line:set_beacon(nil)
        solver.update(player)
        lib.gui.run_refresh(player, "production")

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, beacon.proto, action)
    end
end

---@param player LuaPlayer
---@param tags AddLineBeaconTags
---@param event EventData.on_gui_click
local function handle_beacon_add(player, tags, event)
    local line = OBJECT_INDEX[tags.line_id]  ---@as Line

    if event.shift then  -- paste
        local dummy_beacon = Beacon.init(line)
        lib.clipboard.paste(player, dummy_beacon)
    else
        lib.gui.open_dialog(player, {dialog="beacon", modal_data={line_id=line.id}})
    end
end

---@param player LuaPlayer
---@param tags ActOnLineModuleTags
---@param action string
local function handle_module_click(player, tags, action)
    local module = OBJECT_INDEX[tags.module_id]  ---@as Module

    if action == "edit" then
        local line = module.parent.parent.parent
        if module.parent.parent.class == "Machine" then
            lib.gui.open_dialog(player, {dialog="machine", modal_data={machine_id=line.machine.id}})
        else
            lib.gui.open_dialog(player, {dialog="beacon", modal_data={line_id=line.id}})
        end

    elseif action == "copy" then
        lib.clipboard.copy(player, module)

    elseif action == "paste" then
        lib.clipboard.paste(player, module)

    elseif action == "delete" or action == "cut" then
        if action == "cut" then lib.clipboard.copy(player, module, true) end

        local module_set = module.parent
        module_set:remove(module)

        if module_set.parent.class == "Beacon" and module_set.module_count == 0 then
            module_set.parent.parent:set_beacon(nil)
        end

        module_set:normalize({effects=true})
        solver.update(player)
        lib.gui.run_refresh(player, "production")

    elseif action == "pipette" then
        player.pipette(prototypes.item[module.proto.name], module.quality_proto.name, true)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, module.proto, action)
    end
end

---@param player LuaPlayer
---@param tags ActOnLineItem
---@param action string
local function handle_item_click(player, tags, action)
    local line = OBJECT_INDEX[tags.line_id]  ---@as LineObject
    local item_list = (tags.flags.catalyst) and line--[[@as Line]].recipe.catalysts or line
    local item = item_list[tags.item_category .. "s"][tags.item_index]
    local amount
    if tags.flags.catalyst then
        amount = item.amount * line--[[@as Line]].production_ratio
    elseif tags.flags.target then
        amount = item.target_amount or 0
    else
        amount = item:get_remaining_amount()
    end

    if action == "prioritize" then  ---@cast line Line
        local proto = item.proto
        -- Ingredients are kept under their base name, so the temperature needs adding back on
        if tags.flags.ingredient and proto.type == "fluid" then
            local item_name = line.recipe:get_name_with_temperature(proto)
            proto = prototyper.util.find("items", item_name, "fluid")  ---@as FPItemPrototype
        end

        -- Remove the priority_item if the already selected one is clicked
        line.recipe.priority_item = (line.recipe.priority_item ~= proto) and proto or nil

        solver.update(player)
        lib.gui.run_refresh(player, "production")

    elseif action == "add_producing_recipe" or action == "add_consuming_recipe" or action == "add_recipe_below"
            or action == "add_recipe_to_subfloor" then
        local production_type = tags.flags.consume and "consume" or "produce"
        local add_after_line_id = (action == "add_recipe_below") and line.id or nil
        local add_to_floor_id, wrap_line_id = dropdown_target_floor_id(player, line), nil
        if action == "add_recipe_to_subfloor" then add_to_floor_id, wrap_line_id = subfloor_target(line) end

        local proto, recipe_id = item.proto, nil
        if production_type == "produce" and proto.type == "fluid" and line.class == "Line" then
            local item_name = line.recipe:get_name_with_temperature(item.proto)
            proto = prototyper.util.find("items", item_name, "fluid")
            -- If a no-temperature fluid is passed, it'll show all compatible temperatures/recipes
            recipe_id = line.recipe.id
        end

        lib.gui.open_dialog(player, {dialog="recipe", modal_data={recipe_id=recipe_id,
            add_after_line_id=add_after_line_id, production_type=production_type,
            add_to_floor_id=add_to_floor_id, wrap_line_id=wrap_line_id,
            category_id=proto.category_id, product_id=proto.id}})

    elseif action == "build_full_chain" then
        lib.chain.request(player, lib.chain.item_request(line, item.proto))

    elseif action == "adjust_weight" then
        local proto = item.proto
        if proto.type == "fluid" and tags.item_category == "ingredient" and line.class == "Line" then
            local name = line--[[@as Line]].recipe:get_name_with_temperature(proto)
            proto = prototyper.util.find("items", name, "fluid")
        end
        solver_bar.add_item_weight(player, proto)

    elseif action == "edit_temperature" then  ---@cast line Line
        lib.gui.open_dialog(player, {dialog="item", modal_data={recipe_id=line.recipe.id,
            category_id=item.proto.category_id, name=item.proto.name}})

    elseif action == "copy" then
        local proto = item.proto
        if item.proto.type == "fluid" and line.class == "Line" then
            local item_name = line--[[@as Line]].recipe:get_name_with_temperature(item.proto)
            proto = prototyper.util.find("items", item_name, "fluid")
        end

        local copyable_item = SimpleItem.init(nil, proto, amount)
        lib.clipboard.copy(player, copyable_item)

    elseif action == "paste" then
        lib.clipboard.paste(player, item)

    elseif action == "pipette" then
        lib.cursor.pipette_item(player, item.proto)

    elseif action == "put_into_combinator" then
        lib.cursor.put_into_combinator(player, item.proto, amount)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, item.proto, action)
    end
end

---@param player LuaPlayer
---@param tags ActOnLineFuelTags
---@param action string
local function handle_fuel_click(player, tags, action)
    local fuel = OBJECT_INDEX[tags.fuel_id]  ---@as Fuel
    local line = fuel.parent.parent

    if action == "add_producing_recipe" or action == "add_recipe_below" or action == "add_recipe_to_subfloor" then
        local add_after_line_id = (action == "add_recipe_below") and line.id or nil
        local add_to_floor_id, wrap_line_id = dropdown_target_floor_id(player, line), nil
        if action == "add_recipe_to_subfloor" then add_to_floor_id, wrap_line_id = subfloor_target(line) end

        local proto = prototyper.util.find("items", fuel.proto.name, fuel.proto.type)
        if fuel.proto.type == "fluid" then
            proto = prototyper.util.find("items", fuel:get_name_with_temperature(), "fluid")
            -- If a no-temperature fluid is passed, it'll show all compatible temperatures/recipes
        end  ---@cast proto FPItemPrototype

        lib.gui.open_dialog(player, {dialog="recipe", modal_data={fuel_id=fuel.id,
            add_after_line_id=add_after_line_id, production_type="produce",
            add_to_floor_id=add_to_floor_id, wrap_line_id=wrap_line_id,
            category_id=proto.category_id, product_id=proto.id}})

    elseif action == "adjust_weight" then
        local proto = prototyper.util.find("items", fuel:get_name_with_temperature(), fuel.proto.type)
        solver_bar.add_item_weight(player, proto--[[@as FPItemPrototype]])

    elseif action == "edit_temperature" then
        lib.gui.open_dialog(player, {dialog="item", modal_data={fuel_id=fuel.id,
            category_id=fuel.proto.category_id, name=fuel.proto.name}})

    elseif action == "edit_fuel" then
        lib.gui.open_dialog(player, {dialog="machine", modal_data={machine_id=line.machine.id}})

    elseif action == "copy" then
        lib.clipboard.copy(player, fuel)

    elseif action == "paste" then
        lib.clipboard.paste(player, fuel)

    elseif action == "pipette" then
        lib.cursor.pipette_item(player, fuel.proto--[[@as FPFuelPrototype]])

    elseif action == "put_into_combinator" then
        lib.cursor.put_into_combinator(player, fuel.proto--[[@as FPFuelPrototype]], fuel.amount)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, fuel.proto, action)
    end
end


-- ** EVENTS **
local listeners = {}  ---@type ListenerDefinitions

---@param flags GUIActionFlags
---@return boolean
local function is_regular_recipe(flags)
    return not flags.defining_recipe
end

-- [Factory Planner Tweaks] With dropdowns enabled, left-clicking a subfloor toggles its dropdown
---@param flags GUIActionFlags
---@return boolean?
local function is_dropdown_subfloor(flags)
    return flags.subfloor and flags.dropdown
end

-- With dropdowns enabled, left-click never navigates; opening a subfloor moves to the context menu
---@param flags GUIActionFlags
---@return boolean?
local function opens_subfloor_on_click(flags)
    return is_regular_recipe(flags) and not flags.dropdown
end

-- [Factory Planner Tweaks] With dropdowns, a subfloor is opened from the menu instead of by left-click
---@param flags GUIActionFlags
---@return boolean?
local function opens_subfloor_from_menu(flags)
    return is_regular_recipe(flags) and flags.dropdown
end

---@param flags GUIActionFlags
---@return boolean?
local function show_add_item_recipe(flags)
    return not flags.catalyst
        and (not flags.entity or flags.special)
end

---@param flags GUIActionFlags
---@return boolean?
local function show_item_temperature(flags)
    return flags.fluid and flags.ingredient and not flags.subfloor
end

---@param flags GUIActionFlags
---@return boolean
local function show_prioritize_item(flags)
    return not (not flags.sequential or flags.entity or flags.catalyst or flags.subfloor)
end

---@param flags GUIActionFlags
---@return boolean?
local function is_fluid(flags)
    return flags.fluid
end

---@param flags GUIActionFlags
---@return boolean
---@return LocalisedString? warning
local function can_paste_recipe(flags)
    if flags.defining_recipe then return false, {"fp.subfloor_defining_recipe_paste"} end
    return lib.actions.can_edit_factory(flags)
end

---@param flags GUIActionFlags
---@return boolean
---@return LocalisedString? warning
local function can_cut_recipe(flags)
    if flags.defining_recipe then return false, {"fp.subfloor_defining_recipe_cut"} end
    return lib.actions.can_edit_factory(flags)
end

---@param flags GUIActionFlags
---@return boolean
---@return LocalisedString? warning
local function can_delete_recipe(flags)
    if flags.defining_recipe then return false, {"fp.subfloor_defining_recipe_delete"} end
    return lib.actions.can_edit_factory(flags)
end

---@param flags GUIActionFlags
---@return boolean
---@return LocalisedString? warning
local function can_open_subfloor(flags)
    if flags.archived and not flags.subfloor then return false, {"fp.subfloor_archived_factory"} end
    return true
end

listeners.gui = {
    on_gui_click = {
        {
            name = "place_line",
            timeout = 10,
            handler = place_line
        },
        {
            name = "pick_up_line",
            handler = function(player, tags, _)
                ---@cast tags PickUpLineTags
                local ui_state = lib.globals.ui_state(player)
                ui_state.held_object_id = (tags.line_id ~= ui_state.held_object_id)
                    and tags.line_id or nil
                lib.gui.run_refresh(player, "production_table")
            end
        },
        {
            name = "act_on_line_recipe",
            actions_table = {
                -- [Factory Planner Tweaks] Actions without a shortcut first, by likely intent, then the shortcut ones
                switch_recipe = {show=function(flags) return flags.can_switch end, enable=lib.actions.can_edit_factory},
                build_full_chain = {show=is_regular_recipe, enable=lib.actions.can_edit_factory},
                merge_duplicates = {show=function(flags) return flags.subfloor and is_regular_recipe(flags) end,
                    enable=lib.actions.can_edit_factory},
                split_to_users = {show=function(flags) return flags.can_split end, enable=lib.actions.can_edit_factory},
                duplicate = {show=is_regular_recipe, enable=lib.actions.can_edit_factory},
                enter_subfloor = {show=opens_subfloor_from_menu, enable=can_open_subfloor},
                open_subfloor = {shortcut="left", core=true, show=opens_subfloor_on_click, enable=can_open_subfloor},
                toggle_dropdown = {shortcut="left", core=true, show=is_dropdown_subfloor},
                move_into_subfloor = {show=function(flags) return flags.can_indent end, enable=lib.actions.can_edit_factory},
                move_out_of_subfloor = {show=function(flags) return flags.can_outdent end, enable=lib.actions.can_edit_factory},
                toggle = {shortcut="control-left", enable=lib.actions.can_edit_factory},
                delete = {input="delete", enable=can_delete_recipe},
                copy = {shortcut="shift-right"},
                paste = {shortcut="shift-left", enable=can_paste_recipe},
                cut = {shortcut="control-right", enable=can_cut_recipe},
                factoriopedia = {shortcut="alt-left", enable=lib.actions.can_open_factoriopedia},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_line_recipe_click
        },
        {
            name = "act_on_line_machine",
            actions_table = {
                edit = {shortcut="left", core=true, enable=lib.actions.can_edit_factory},
                copy = {shortcut="shift-right"},
                paste = {shortcut="shift-left", enable=lib.actions.can_edit_factory},
                pipette = {input="pipette", enable=lib.actions.can_pipette},
                factoriopedia = {shortcut="alt-left"},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_machine_click
        },
        {
            name = "add_module",
            handler = handle_module_add
        },
        {
            name = "act_on_line_beacon",
            actions_table = {
                edit = {shortcut="left", core=true, enable=lib.actions.can_edit_factory},
                delete = {input="delete", enable=lib.actions.can_edit_factory},
                copy = {shortcut="shift-right"},
                paste = {shortcut="shift-left", enable=lib.actions.can_edit_factory},
                cut = {shortcut="control-right", enable=lib.actions.can_edit_factory},
                pipette = {input="pipette", enable=lib.actions.can_pipette},
                factoriopedia = {shortcut="alt-left"},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_beacon_click
        },
        {
            name = "add_line_beacon",
            handler = handle_beacon_add
        },
        {
            name = "act_on_line_module",
            actions_table = {
                edit = {shortcut="left", core=true, enable=lib.actions.can_edit_factory},
                delete = {input="delete", enable=lib.actions.can_edit_factory},
                copy = {shortcut="shift-right"},
                paste = {shortcut="shift-left", enable=lib.actions.can_edit_factory},
                cut = {shortcut="control-right", enable=lib.actions.can_edit_factory},
                pipette = {input="pipette"},
                factoriopedia = {shortcut="alt-left"},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_module_click
        },
        {
            name = "act_on_line_item",
            actions_table = {
                add_producing_recipe = {shortcut="left", core=true, enable=lib.actions.can_add_recipe,
                    show=function(flags) return not flags.consume and show_add_item_recipe(flags) end},
                add_consuming_recipe = {shortcut="left", core=true, enable=lib.actions.can_add_recipe,
                    show=function(flags) return flags.consume and show_add_item_recipe(flags) end},
                add_recipe_below = {show=show_add_item_recipe, enable=lib.actions.can_add_recipe},
                add_recipe_to_subfloor = {enable=lib.actions.can_add_recipe,
                    show=function(flags) return flags.dropdown and not flags.consume and show_add_item_recipe(flags) end},
                build_full_chain = {enable=lib.actions.can_add_recipe,
                    show=function(flags) return not flags.consume and not flags.entity and not flags.catalyst end},
                edit_temperature = {shortcut="control-left", core=true, show=show_item_temperature, enable=lib.actions.can_edit_temperature},
                adjust_weight = {show=lib.actions.show_adjust_weight, enable=lib.actions.can_adjust_weight},
                prioritize = {show=show_prioritize_item, enable=lib.actions.can_edit_factory},
                copy = {shortcut="shift-right"},
                paste = {shortcut="shift-left", show=show_item_temperature, enable=lib.actions.can_edit_temperature},
                pipette = {input="pipette", enable=lib.actions.can_pipette},
                put_into_combinator = {input="put_into_combinator", enable=lib.actions.can_put_into_combinator},
                factoriopedia = {shortcut="alt-left", enable=lib.actions.can_open_factoriopedia},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_item_click
        },
        {
            name = "act_on_line_fuel",
            actions_table = {
                add_producing_recipe = {shortcut="left", core=true, enable=lib.actions.can_add_recipe},
                add_recipe_below = {enable=lib.actions.can_add_recipe},
                add_recipe_to_subfloor = {enable=lib.actions.can_add_recipe, show=function(flags) return flags.dropdown end},
                edit_temperature = {shortcut="control-left", core=true, show=is_fluid, enable=lib.actions.can_edit_temperature},
                edit_fuel = {enable=lib.actions.can_edit_factory},
                adjust_weight = {show=lib.actions.show_adjust_weight, enable=lib.actions.can_adjust_weight},
                copy = {shortcut="shift-right"},
                paste = {shortcut="shift-left", enable=lib.actions.can_edit_factory},
                pipette = {input="pipette", enable=lib.actions.can_pipette},
                put_into_combinator = {input="put_into_combinator", enable=lib.actions.can_put_into_combinator},
                factoriopedia = {shortcut="alt-left"},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_fuel_click
        }
    },
    on_gui_checked_state_changed = {
        {
            name = "checkmark_line",
            handler = function(_, tags, _)
                ---@cast tags CheckmarkLineTags
                local line = OBJECT_INDEX[tags.line_id]  ---@as Line
                local relevant_line = (line.class == "Floor") and line.first or line
                relevant_line.done = not relevant_line.done
            end
        }
    },
    on_gui_text_changed = {
        {
            name = "line_comment",
            handler = function(_, tags, event)
                ---@cast tags LineCommentTags
                ---@cast event EventData.on_gui_text_changed
                local line = OBJECT_INDEX[tags.line_id]  ---@as Line
                local relevant_line = (line.class == "Floor") and line.first or line
                relevant_line.comment = event.element.text
            end
        }
    }
}  ---@as GUIListenerDefinition

-- [Factory Planner Tweaks] Right/Left with a held row moves it into the row above or out of its subfloor
---@param player LuaPlayer
---@param event PlayerEventData
local function shift_held_line_level(player, event)
    if not main_dialog.is_in_focus(player) then return end
    local line = lib.gui.held_object(player, "production_table")  ---@as LineObject?
    if not line then return end

    local success = (event.input_name == "fp_move_into_subfloor") and lib.tree.indent(player, line) or lib.tree.outdent(line)
    if success then
        solver.update(player)
        lib.gui.run_refresh(player, "production")
    end
end

listeners.player = {
    fp_move_up = move_held_line,
    fp_move_down = move_held_line,
    fp_move_into_subfloor = shift_held_line_level,  -- [Factory Planner Tweaks]
    fp_move_out_of_subfloor = shift_held_line_level
}

return { listeners }
