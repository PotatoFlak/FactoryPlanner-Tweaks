-- ** LOCAL UTIL **
---@class ProductionTableMetadata
---@field archive_open boolean
---@field simplex boolean
---@field floor Floor
---@field fold_out_subfloors boolean
---@field header_floor Floor?
---@field player LuaPlayer
---@field tooltips table
---@field district District
---@field held_line LineObject?
---@field passed_held boolean

---@param player LuaPlayer
---@param factory Factory
---@return ProductionTableMetadata
local function generate_metadata(player, factory)
    local preferences = lib.globals.preferences(player)
    local ui_state = lib.globals.ui_state(player)
    local tooltips = ui_state.tooltips
    tooltips.production_table = {}

    local held_line = lib.gui.held_object(player, "production_table")  ---@as LineObject?
    local floor = lib.context.get(player, "Floor")  ---@as Floor

    local metadata = {
        archive_open = factory.archived,
        simplex = (floor.solver == "simplex"),
        floor = floor,
        fold_out_subfloors = preferences.fold_out_subfloors,
        player = player,
        tooltips = tooltips.production_table,
        district = factory.parent,
        held_line = held_line,
        passed_held = false,
        -- [Factory Planner Tweaks] Display preferences
        tiny_threshold = preferences.tiny_amount_threshold or 0,  -- per second, 0 = off
        sum_only = preferences.fold_out_subfloors and preferences.collapsed_sum_only ~= false,
        stacked = preferences.fold_out_subfloors and preferences.stacked_subfloors ~= false,
        framed = preferences.fold_out_subfloors and preferences.subfloor_frames ~= false
    }
    return metadata
end

---@param tooltip LocalisedString
---@return LocalisedString
local function format_effects_tooltip(tooltip)
    if #tooltip > 1 then return {"", "\n\n", tooltip}
    else return "" end
end

---@param line LineObject
---@return SolverName
local function get_priority_solver(line)
    local floor = line.parent  ---@as Floor
    -- A defining recipe's priority applies when its subfloor is scaled by the parent
    if floor.level > 1 and floor.first == line then
        floor = floor.parent  ---@as Floor
    end
    return floor.solver
end

-- ** BUILDERS **
local builders = {}

---@param line LineObject
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
function builders.move(line, parent_flow, metadata)
    local held_line = metadata.held_line
    if line == held_line then metadata.passed_held = true end
    local button_width = 18
    -- The line defining a subfloor can't be moved itself, and the spot below it
    -- is covered by the following line's place-above button
    local first_subfloor_line = (line.parent.level > 1 and line.previous == nil)
    -- Only a line held on this very floor can be placed relative to this one
    local placeable = (held_line ~= nil and held_line.parent == line.parent
        and held_line ~= line and not first_subfloor_line)

    parent_flow.style.vertical_align = "center"
    local button  ---@type LuaGuiElement

    if placeable then
        -- Buttons above the held line place it above their row, ones below place below
        local passed_held = metadata.passed_held
        ---@class PlaceLineTags
        ---@field direction "previous" | "next"
        ---@field line_id ObjectID
        local tags = {mod="fp", on_gui_click="place_line",
            direction=(passed_held) and "next" or "previous", line_id=line.id}
        button = parent_flow.add{type="sprite-button", tags=tags, style="fp_sprite-button_move",
            tooltip={"fp.place_object_" .. ((passed_held) and "below" or "above"), {"fp.pl_recipe", 1}},
            sprite=(passed_held) and "fp_arrow_down" or "fp_arrow_up",
            mouse_button_filter={"left"}}
        button.style.size = {button_width, button_width}  -- square, to set it apart
        button.style.padding = 1
    else
        ---@class PickUpLineTags
        ---@field line_id ObjectID
        local tags = {mod="fp", on_gui_click="pick_up_line", line_id=line.id}
        local enabled = not (first_subfloor_line or metadata.archive_open)
        -- [Factory Planner Tweaks] Explain the keyboard moves available once a recipe is picked up
        local tooltip = (enabled) and {"", {"fp.pick_up_object", {"fp.pl_recipe", 1}}, "\n", {"fp.move_keys_tt"}} or nil
        button = parent_flow.add{type="sprite-button", tags=tags, style="fp_sprite-button_move",
            tooltip=tooltip, enabled=enabled, toggled=(held_line == line), sprite="fp_pick_up",
            mouse_button_filter={"left"}}
        button.style.size = {button_width, 22}
        button.style.padding = -1
    end
end

---@param line LineObject
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
function builders.done(line, parent_flow, metadata)
    local first_subfloor_line = (line.parent.level > 1 and line.previous == nil)
    if first_subfloor_line and line.parent ~= metadata.floor then return end

    local relevant_line = (line.class == "Floor") and line.first or line
    ---@class CheckmarkLineTags
    ---@field line_id ObjectID
    local tags = {mod="fp", on_gui_checked_state_changed="checkmark_line", line_id=line.id}
    parent_flow.add{type="checkbox", tags=tags, state=relevant_line.done, mouse_button_filter={"left"}}
end

---@param line_object LineObject
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
---@param indent integer
function builders.recipe(line_object, parent_flow, metadata, indent)
    local relevant_line = (line_object.class == "Floor") and line_object.first or line_object
    ---@cast relevant_line Line

    parent_flow.style.vertical_align = "center"
    parent_flow.style.horizontal_spacing = 3
    -- [Factory Planner Tweaks] With subfloor frames, the frames step in per level instead
    if not metadata.framed then parent_flow.style.left_margin = indent * lib.globals.indent_width(metadata.player) end

    -- Dropdown toggle for subfloors, spacer for regular lines to keep icons aligned
    local dropdowns = metadata.fold_out_subfloors
    local expanded = (line_object.class == "Floor") and lib.globals.is_subfloor_expanded(metadata.player, line_object)
    if not dropdowns then
        -- Original layout: no toggle, no spacer
    elseif line_object.class == "Floor" then
        local recipe_count = lib.globals.count_subfloor_recipes(line_object)
        local toggle = parent_flow.add{type="sprite-button", style="fp_sprite-button_move",
            tags={mod="fp", on_gui_click="toggle_subfloor_dropdown", floor_id=line_object.id},
            sprite=(expanded) and "fp_arrow_down" or "fp_arrow_right",
            tooltip={(expanded) and "fp.collapse_subfloor" or "fp.expand_subfloor", recipe_count},
            mouse_button_filter={"left", "right"}}
        toggle.style.size = {18, 18}
        toggle.style.padding = 1
    else
        local spacer = parent_flow.add{type="empty-widget"}
        spacer.style.width = 18
    end

    local first_subfloor_line = (line_object.parent.level > 1 and line_object.previous == nil)
    local color, note = "default", nil  ---@type string, LocalisedString?
    if line_object.class == "Floor" then
        color, note = "blue", {"fp.recipe_subfloor_attached"}
    elseif first_subfloor_line then
        note = {"fp.floor_recipe"}
    end

    local status = line_object:get_status()
    local status_line = (status ~= nil) and {"fp.line_status", {"fp.line_status_" .. status}} or ""
    if status == "disabled" then
        color = "red"
    elseif status and status ~= "no_demand" then
        color = line_object.class == "Floor" and "orange" or "yellow"
    end

    local recipe_proto = relevant_line.recipe.proto
    local first_line = (note == nil) and {"fp.tt_title", recipe_proto.localised_name}
        or {"fp.tt_title_with_note", recipe_proto.localised_name, note}
    local effects_section = (line_object.class == "Line") and format_effects_tooltip(relevant_line.effects_tooltip) or ""
    local tooltip = {"", first_line, status_line, effects_section}
    if expanded then  -- the row shows the defining recipe, so the subfloor totals move into the tooltip
        local machine_amount = line_object.machine_amount
        tooltip = {"", tooltip, "\n", {"fp.subfloor_total_tt",
            {"fp.subfloor_machine_amount", machine_amount, {"fp.pl_machine", machine_amount}}}}
    end
    -- [Factory Planner Tweaks] Colour by meaning, following the Display preferences
    local meanings = {blue="subfloor", red="problem", orange="subfloor_warning", yellow="warning"}
    local style = meanings[color] and lib.slot_style(metadata.player, meanings[color]) or "fflib_slot_button_default"

    local flags = {
        defining_recipe = first_subfloor_line,
        archived = metadata.archive_open,
        subfloor = (line_object.class == "Floor"),
        dropdown = dropdowns,
        -- [Factory Planner Tweaks] Moving rows into and out of subfloors
        can_indent = lib.tree.can_indent(line_object),
        can_outdent = lib.tree.can_outdent(line_object),
        can_split = (not first_subfloor_line and lib.tree.can_split(line_object)),
        can_switch = lib.chain.can_switch(metadata.player, line_object),
        factoriopedia = (lib.get_factoriopedia_proto(recipe_proto) ~= nil)
    }
    ---@class ActOnLineObjectRecipe
    ---@field line_id ObjectID
    ---@field context "production_table"
    ---@field flags GUIActionFlags
    local tags = {mod="fp", on_gui_click="act_on_line_recipe", line_id=line_object.id, on_gui_hover="set_tooltip",
        context="production_table", flags=flags}
    local button = parent_flow.add{type="sprite-button", tags = tags, sprite=recipe_proto.sprite, style=style,
        mouse_button_filter={"left-and-right"}, raise_hover_events=true}
    lib.add_recipe_badge(button, recipe_proto)  -- [Factory Planner Tweaks]
    metadata.tooltips[button.index] = tooltip
    -- [Factory Planner Tweaks] A closed subfloor dropdown hides its rows, so search matches inside it light it up
    if line_object.class == "Floor" and not (metadata.fold_out_subfloors and expanded) then
        item_highlights.register_floor(metadata.player, button, line_object)
    else
        item_highlights.register_button(metadata.player, button, "recipe", recipe_proto.name)
    end
end

---@param parent_flow LuaGuiElement
---@param module_set ModuleSet
---@param metadata ProductionTableMetadata
local function add_module_flow(parent_flow, module_set, metadata)
    local module_flow = parent_flow.add{type="flow", direction="horizontal"}
    module_flow.style.horizontal_spacing = 1

    for module in module_set:iterator() do
        local quality_proto = module.quality_proto
        local title_line = (not quality_proto.always_show) and {"fp.tt_title", module.proto.localised_name}
            or {"fp.tt_title_with_note", module.proto.localised_name, quality_proto.rich_text}
        local number_line = {"", "\n", module.amount, " ", {"fp.pl_module", module.amount}}
        local tooltip = {"", title_line, number_line, format_effects_tooltip(module.effects_tooltip)}

        local flags = {archived=metadata.archive_open}
        ---@class ActOnLineModuleTags
        ---@field module_id ObjectID
        ---@field context "production_table"
        ---@field flags GUIActionFlags
        local tags = {mod="fp", on_gui_click="act_on_line_module", module_id=module.id, on_gui_hover="set_tooltip",
            context="production_table", flags=flags}
        local button = module_flow.add{type="sprite-button", tags=tags, sprite=module.proto.sprite,
            number=module.amount, quality=quality_proto.name, style="fflib_slot_button_default",
            mouse_button_filter={"left-and-right"}, raise_hover_events=true}
        metadata.tooltips[button.index] = tooltip
        item_highlights.register_button(metadata.player, button, "module", module.proto.name)
    end

    if module_set.module_count < module_set.module_limit then
        local module_tooltip = {"", {"fp.add_module"}, "\n", {"fp.shift_to_paste"}}
        ---@class AddModuleTags
        ---@field object_id ObjectID
        local tags = {mod="fp", on_gui_click="add_module", object_id=module_set.parent.id}
        local module_button = parent_flow.add{type="sprite-button", tags=tags, sprite="utility/add",
            tooltip=module_tooltip, style="fp_sprite-button_inset", mouse_button_filter={"left"},
            enabled=(not metadata.archive_open)}
        module_button.style.top_margin = 4
        module_button.style.padding = 4
    end
end

---@param line LineObject
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
function builders.machine(line, parent_flow, metadata)
    parent_flow.style.horizontal_spacing = 2

    if line.class == "Floor" and metadata.fold_out_subfloors then  ---@cast line Floor
        -- [Factory Planner Tweaks] A collapsed subfloor row shows the visible recipe's own machine, which behaves
        -- like on a plain recipe row; Σ of the machines nested below gets its own column after the beacons.
        -- With 'Σ only on collapsed rows', the machine column shows just the subfloor's total.
        if metadata.sum_only then builders.subfloor_sum(line, parent_flow, metadata); return end
        builders.machine(line.first, parent_flow, metadata)
    elseif line.class == "Floor" then  -- add a button that shows the total of all machines on the subfloor
        -- Machine count doesn't need any special formatting in this case because it'll always be an integer
        local machine_amount = line.machine_amount
        local tooltip = {"fp.subfloor_machine_amount", machine_amount, {"fp.pl_machine", machine_amount}}
        parent_flow.add{type="sprite-button", sprite="fp_generic_assembler", style="fflib_slot_button_disabled",
            number=machine_amount, tooltip=tooltip--[[@as LocalisedString]]}
    else  ---@cast line Line
        local machine = line.machine
        local machine_proto, quality_proto = machine.proto, machine.quality_proto
        local amount, tooltip_line = lib.format.machine_amount(machine.amount,
            lib.globals.preferences(metadata.player).ceil_machine_counts == true)

        local style = "fflib_slot_button_default"
        if line.machine_requirement then
            style = lib.slot_style(metadata.player, "manual")
            local count = line.machine_requirement.count
            tooltip_line = {"", "\n", {"fp.machine_requirement", lib.format.number(count, 4), {"fp.pl_machine", count}}}
        end

        local title_line = (not quality_proto.always_show) and {"fp.tt_title", machine_proto.localised_name}
            or {"fp.tt_title_with_note", machine_proto.localised_name, quality_proto.rich_text}
        local tooltip = {"", title_line, tooltip_line, format_effects_tooltip(machine.effects_tooltip)}

        local flags = {
            archived = metadata.archive_open,
            cursor = lib.cursor.can_set_entity(machine_proto--[[@as FPMachinePrototype]])
        }
        ---@class ActOnLineMachineTags
        ---@field machine_id ObjectID
        ---@field context "production_table"
        ---@field flags GUIActionFlags
        local tags = {mod="fp", on_gui_click="act_on_line_machine", machine_id=machine.id, on_gui_hover="set_tooltip",
            context="production_table", flags=flags}
        local button = parent_flow.add{type="sprite-button", tags=tags, sprite=machine_proto.sprite, number=amount,
            quality=quality_proto.name, style=style, mouse_button_filter={"left-and-right"}, raise_hover_events=true}
        metadata.tooltips[button.index] = tooltip
        item_highlights.register_button(metadata.player, button, "machine", machine_proto.name)

        if machine:uses_effects() then
            add_module_flow(parent_flow, machine.module_set, metadata)
        end
    end
end

-- [Factory Planner Tweaks] Σ of the machines nested below a collapsed subfloor's visible recipe
---@param line LineObject
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
function builders.subfloor_sum(line, parent_flow, metadata)
    if line.class ~= "Floor" or not metadata.fold_out_subfloors then return end  ---@cast line Floor
    -- With 'Σ only on collapsed rows' the count is the whole subfloor, since the row shows no machine of its own
    local amount = (metadata.sum_only) and line.machine_amount or lib.globals.nested_machine_amount(line)
    local tooltip = (metadata.sum_only) and {"fp.subfloor_machine_amount", amount, {"fp.pl_machine", amount}}
        or {"fp.subfloor_nested_machine_amount", amount, {"fp.pl_machine", amount}}
    parent_flow.style.vertical_align = "center"
    parent_flow.style.horizontal_spacing = 2
    if amount > 0 then
        if not metadata.sum_only then  -- in the machine column, the grey generic assembler says it's a total
            local label = parent_flow.add{type="label", caption="Σ"}
            label.style.font_color = {0.6, 0.6, 0.6}
        end
        parent_flow.add{type="sprite-button", sprite="fp_generic_assembler", style="fflib_slot_button_disabled",
            number=amount, tooltip=tooltip}
    end
    -- Stacked subfloors: how many recipes the collapsed row hides
    if metadata.stacked then
        local hidden = lib.globals.count_subfloor_recipes(line) - 1
        if hidden > 0 then
            local rows = parent_flow.add{type="label", name="fp_hidden_rows", caption={"fp.subfloor_hidden_rows", hidden}}
            rows.style.font_color = {0.6, 0.6, 0.6}
        end
    end
end

---@param line LineObject
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
function builders.beacon(line, parent_flow, metadata)
    -- [Factory Planner Tweaks] A collapsed subfloor row shows the visible recipe's beacon
    if line.class == "Floor" and metadata.fold_out_subfloors then
        if metadata.sum_only then return end  -- 'Σ only on collapsed rows'
        line = line.first
    end
    if line.class == "Floor" or not line--[[@as Line]]:uses_beacon_effects() then return end
    parent_flow.style.horizontal_spacing = 2

    local beacon = line.beacon
    if beacon == nil then
        local tooltip = {"", {"fp.add_beacon"}, "\n", {"fp.shift_to_paste"}}
        ---@class AddLineBeaconTags
        ---@field line_id ObjectID
        local tags = {mod="fp", on_gui_click="add_line_beacon", line_id=line.id}
        local button = parent_flow.add{type="sprite-button", tags=tags, sprite="utility/add", tooltip=tooltip,
            style="fp_sprite-button_inset", mouse_button_filter={"left"}, enabled=(not metadata.archive_open)}
        button.style.margin = 4
        button.style.padding = 4
    else
        local quality_proto = beacon.quality_proto
        local title_line = (not quality_proto.always_show) and {"fp.tt_title", beacon.proto.localised_name}
            or {"fp.tt_title_with_note", beacon.proto.localised_name, quality_proto.rich_text}
        local coverage_line = {"", "\n", {"fp.beacon_coverage", beacon.amount, {"fp.pl_beacon", beacon.amount}}}
        local effectivity = ("%.2f"):format(beacon:overall_effectivity() * 100):gsub("%.?0+$", "")
        local effectivity_line = {"", "\n", {"fp.transmission_percentage", effectivity}}
        local tooltip = {"", title_line, coverage_line, effectivity_line}
        local style = "fflib_slot_button_default"
        if beacon.amount_per_machine ~= nil then
            style = lib.slot_style(metadata.player, "manual")
            table.insert(tooltip, {"", "\n", {"fp.beacon_build_ratio",
                lib.format.number(beacon.amount_per_machine, 4)}})
        end
        table.insert(tooltip, format_effects_tooltip(beacon.effects_tooltip))

        local flags = {
            archived = metadata.archive_open,
            cursor = lib.cursor.can_set_entity(beacon.proto--[[@as FPBeaconPrototype]])
        }
        ---@class ActOnLineBeaconTags
        ---@field beacon_id ObjectID
        ---@field context "production_table"
        ---@field flags GUIActionFlags
        local tags = {mod="fp", on_gui_click="act_on_line_beacon", beacon_id=beacon.id, on_gui_hover="set_tooltip",
            context="production_table", flags=flags}
        local button_beacon = parent_flow.add{type="sprite-button", tags=tags, sprite=beacon.proto.sprite,
            number=beacon.amount, quality=quality_proto.name, style=style,
            mouse_button_filter={"left-and-right"}, raise_hover_events=true}
        metadata.tooltips[button_beacon.index] = tooltip
        item_highlights.register_button(metadata.player, button_beacon, "beacon", beacon.proto.name)

        add_module_flow(parent_flow, beacon.module_set, metadata)
    end
end


---@class ActOnLineItem
---@field line_id ObjectID
---@field item_index integer
---@field context "production_table"
---@field item_category ItemCategory
---@field flags GUIActionFlags

---@param line LineObject
---@param proto FPItemPrototype
---@param category ItemCategory
---@param index integer
---@param metadata ProductionTableMetadata
---@param catalyst boolean?
---@return Tags
local function item_action_tags(line, proto, category, index, metadata, catalyst)
    local temperature_data = (line.class == "Line" and category == "ingredient" and proto.type == "fluid")
        and line--[[@as Line]].recipe.temperature_data[proto.name] or nil
    local recipe_item_proto = proto
    if temperature_data then
        local name = line--[[@as Line]].recipe:get_name_with_temperature(proto)
        recipe_item_proto = prototyper.util.find("items", name, "fluid")  ---@as FPItemPrototype
    end
    return {
        mod = "fp",
        on_gui_click = "act_on_line_item",
        on_gui_hover = "set_tooltip",
        context = "production_table",
        line_id = line.id,
        item_index = index,
        item_category = category,
        flags = {
            product = (category == "product"),
            ingredient = (category == "ingredient"),
            special = (proto.type == "entity" and proto.special),
            entity = (proto.type == "entity"),
            fluid = (proto.type == "fluid"),
            subfloor = (line.class == "Floor"),
            catalyst = catalyst,
            archived = metadata.archive_open,
            sequential = (get_priority_solver(line) == "sequential"),
            simplex = metadata.simplex,
            folded_out_subfloor = (line.parent ~= metadata.floor),
            can_produce = lib.availability.has_productive_recipe(recipe_item_proto, "produce"),
            can_consume = lib.availability.has_productive_recipe(recipe_item_proto, "consume"),
            consume = (category == "product"),
            dropdown = metadata.fold_out_subfloors,
            multiple_temperatures = (temperature_data ~= nil and #temperature_data.applicable_values > 1),
            cursor = (proto.type ~= "entity"),
            factoriopedia = (lib.get_factoriopedia_proto(proto) ~= nil)
        }
    }
end

---@param line LineObject
---@param parent_flow LuaGuiElement
---@param category "products" | "ingredients"
---@param metadata ProductionTableMetadata
local function add_catalysts(line, parent_flow, category, metadata)
    if line.class == "Floor" then return end  ---@cast line Line

    local item_category = string.sub(category, 1, -2)  ---@as ItemCategory

    for index, item in pairs(line.recipe.catalysts[category]) do
        local proto = item.proto

        local amount, number_tooltip, secondary_amount = item_views.process_item(metadata.player, proto,
            (item.amount * line.production_ratio), line.machine.amount)

        ---@type LocalisedString, LocalisedString
        local name_line, temperature_line = {"", {"fp.tt_title_with_note",
            proto.localised_name, {"fp.catalyst"}}}, ""

        -- Ingredient catalysts carry the base fluid proto, so their temperature needs spelling out.
        -- It is always configured, since an unconfigured one can't cancel out in the first place.
        if category == "ingredients" and proto.type == "fluid" then
            local temperature_data = line.recipe.temperature_data[proto.name]
            table.insert(name_line--[[@as table]], temperature_data.annotation)
            temperature_line = {"fp.configured_temperature", line.recipe:get_temperature(proto)}  ---@as LocalisedString
        end

        local number_line = (number_tooltip) and {"", "\n", number_tooltip} or ""
        local tooltip = {"", name_line, temperature_line, number_line}
        local tags = item_action_tags(line, proto, item_category, index, metadata, true)

        local button = parent_flow.add{type="sprite-button", sprite=proto.sprite, tags=tags,
            number=amount, secondary_number=secondary_amount, style=lib.slot_style(metadata.player, "catalyst"),
            mouse_button_filter={"left-and-right"}, raise_hover_events=true}
        metadata.tooltips[button.index] = tooltip
        item_highlights.register_line_item(metadata.player, button, line, proto, category)
    end
end

---@param line LineObject
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
function builders.products(line, parent_flow, metadata)
    local items_flow = parent_flow.add{type="flow", direction="horizontal"}
    local special_flow = parent_flow.add{type="flow", direction="horizontal"}

    for _, target in ipairs{true, false} do
        for index, product in pairs(line.products) do
            local part_amount = target and (product.target_amount or 0) or product:get_remaining_amount()
            if part_amount <= 0 and (target or product.amount ~= 0) then goto skip_product end
            if not target and part_amount < metadata.tiny_threshold and not product.proto.special then goto skip_product end  -- [Factory Planner Tweaks]

            local proto = product.proto

            local relevant_flow = nil
            local style = target and lib.slot_style(metadata.player, "target") or "fflib_slot_button_default"
            local priority_line = ""  ---@type LocalisedString
            local amount, number_tooltip, secondary_amount
            local tags = item_action_tags(line, proto, "product", index, metadata)
            tags.flags.target = target

            if proto.type == "entity" and proto.special then
                relevant_flow = special_flow

                amount, number_tooltip = lib.format.special_amount(proto.name, part_amount)
            else
                relevant_flow = items_flow

                if line.class ~= "Floor" and get_priority_solver(line) == "sequential"
                        and line.recipe.priority_item == proto then
                    priority_line = {"fp.item_prioritized"}
                end

                -- items/s/machine does not make sense for lines with subfloors, show items/s instead
                local machine_amount = (line.class ~= "Floor") and line.machine.amount or nil
                amount, number_tooltip, secondary_amount = item_views.process_item(metadata.player, proto,
                    part_amount, machine_amount)
                if amount == -1 then goto skip_product end  -- an amount of -1 means it was below the margin of error
            end

            local name_line = target and {"fp.tt_title_with_note", proto.localised_name, {"fp.target"}}
                or {"fp.tt_title", proto.localised_name}
            local number_line = (number_tooltip) and {"", "\n", number_tooltip} or ""  ---@type LocalisedString
            local tooltip = {"", name_line, priority_line, number_line}

            local button = relevant_flow.add{type="sprite-button", sprite=proto.sprite, style=style,
                tags=tags, number=amount, secondary_number=secondary_amount,
                mouse_button_filter={"left-and-right"}, raise_hover_events=true}
            metadata.tooltips[button.index] = tooltip
            item_highlights.register_line_item(metadata.player, button, line, proto, "products")

            ::skip_product::
        end
    end

    add_catalysts(line, items_flow, "products", metadata)

    items_flow.visible = #items_flow.children_names > 0
    special_flow.visible = #special_flow.children_names > 0
end

---@param line Line
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
local function add_fuel(line, parent_flow, metadata)
    local fuel = line.machine.fuel  ---@cast fuel -nil

    local amount, number_tooltip, secondary_amount = item_views.process_item(metadata.player,
        fuel.proto--[[@as FPFuelPrototype]], fuel.amount, line.machine.amount)
    if amount == -1 then return end  -- an amount of -1 means it was below the margin of error

    local name_line = {"fp.tt_title_with_note", fuel.proto.localised_name, {"fp.pu_fuel", 1}} ---@as LocalisedString
    local temperature_line = ""  ---@type LocalisedString
    local style = lib.slot_style(metadata.player, "special")

    if fuel.proto.type == "fluid" then
        local temperature_data = fuel.temperature_data  -- exists for any fluid fuel
        table.insert(name_line--[[@as table]], temperature_data.annotation)

        if fuel.temperature == nil then
            style = lib.slot_style(metadata.player, "no_temperature")
            temperature_line = {"fp.no_temperature_configured"}
        else
            temperature_line = {"fp.configured_temperature", fuel.temperature}
        end
    end

    -- Note when this fuel doesn't carry enough energy to run the machine at full speed,
    -- or so much of it that the machine can't use everything it takes in
    local fuel_performance, wasted_share = line.machine:get_fuel_performance()
    local performance_line = ""  ---@type LocalisedString
    if fuel_performance < 1 then
        performance_line = {"fp.fuel_limits_speed", math.floor(fuel_performance * 100)}
    elseif wasted_share >= 0.01 then
        performance_line = {"fp.fuel_energy_wasted", math.floor(wasted_share * 100)}
    end

    local number_line = (number_tooltip) and {"", "\n", number_tooltip} or ""
    local tooltip = {"", name_line, temperature_line, performance_line, number_line}

    local item_proto = prototyper.util.find("items", fuel:get_name_with_temperature(), fuel.proto.type)  ---@as FPItemPrototype
    local flags = {
        cursor = true,
        fluid = (fuel.proto.type == "fluid"),
        simplex = metadata.simplex,
        folded_out_subfloor = (line.parent ~= metadata.floor),
        archived = metadata.archive_open,
        can_produce = lib.availability.has_productive_recipe(item_proto, "produce"),
        dropdown = metadata.fold_out_subfloors,
        multiple_temperatures = (fuel.proto.type == "fluid" and #fuel.temperature_data.applicable_values > 1)
    }
    ---@class ActOnLineFuelTags
    ---@field fuel_id ObjectID
    ---@field flags GUIActionFlags
    ---@field context "production_table"
    local tags = {mod="fp", on_gui_click="act_on_line_fuel", fuel_id=fuel.id, on_gui_hover="set_tooltip",
        context="production_table", flags=flags}
    local button = parent_flow.add{type="sprite-button", tags=tags, sprite=fuel.proto.sprite, style=style,
        number=amount, secondary_number=secondary_amount, mouse_button_filter={"left-and-right"},
        raise_hover_events=true}
    metadata.tooltips[button.index] = tooltip
    item_highlights.register(metadata.player, button, fuel.proto--[[@as FPFuelPrototype]], fuel:get_name_with_temperature())
end

---@param line LineObject
---@param parent_flow LuaGuiElement
---@param metadata ProductionTableMetadata
function builders.ingredients(line, parent_flow, metadata)
    local items_flow = parent_flow.add{type="flow", direction="horizontal"}
    local fuel_flow = parent_flow.add{type="flow", direction="horizontal"}
    local special_flow = parent_flow.add{type="flow", direction="horizontal"}

    for _, target in ipairs{true, false} do
        for index, ingredient in pairs(line.ingredients) do
            local part_amount = target and (ingredient.target_amount or 0) or ingredient:get_remaining_amount()
            if part_amount <= 0 and (target or ingredient.amount ~= 0) then goto skip_ingredient end
            if lib.hides_power(metadata.player, ingredient.proto) then goto skip_ingredient end  -- [Factory Planner Tweaks]
            -- [Factory Planner Tweaks] Hide tiny amounts, but never a fluid still waiting for its temperature: until
            -- it's set, its amount is 0, and this button is the only way to set it
            if not target and part_amount < metadata.tiny_threshold and not ingredient.proto.special
                    and not lib.needs_temperature(line, ingredient.proto) then goto skip_ingredient end

            local proto = ingredient.proto
            local special = (proto.type == "entity" and proto.special)
            local relevant_flow = special and special_flow or items_flow
            local style = target and lib.slot_style(metadata.player, "target")
                or (special and lib.slot_style(metadata.player, "special") or "fflib_slot_button_default")
            local amount, number_tooltip, secondary_amount
            local priority_line, temperature_line = "", ""  ---@type LocalisedString, LocalisedString
            local title = target and {"fp.tt_title_with_note", proto.localised_name, {"fp.target"}}
                or {"fp.tt_title", proto.localised_name}
            local name_line = {"", title}

            if special then
                amount, number_tooltip = lib.format.special_amount(proto.name, part_amount)
            else
                -- items/s/machine does not make sense for lines with subfloors, show items/s instead
                local machine_amount = (line.class ~= "Floor") and line.machine.amount or nil
                amount, number_tooltip, secondary_amount = item_views.process_item(metadata.player, proto,
                    part_amount, machine_amount)
                if amount == -1 then goto skip_ingredient end  -- an amount of -1 means it was below the margin of error

                -- A prioritized ingredient paces the line by itself
                if line.class ~= "Floor" and get_priority_solver(line) == "sequential" and line.recipe.priority_item ~= nil
                        and line.recipe.priority_item.name == line.recipe:get_name_with_temperature(proto) then
                    priority_line = {"fp.item_prioritized"}
                end

                if proto.type == "fluid" and line.class ~= "Floor" then
                    local temperature_data = line.recipe.temperature_data[proto.name]   -- exists for any fluid ingredient
                    table.insert(name_line, temperature_data.annotation)

                    local temperature = line.recipe:get_temperature(proto)
                    if temperature == nil then
                        style = lib.slot_style(metadata.player, "no_temperature")
                        temperature_line = {"fp.no_temperature_configured"}
                    else
                        temperature_line = {"fp.configured_temperature", temperature}
                    end
                end
            end

            local number_line = (number_tooltip) and {"", "\n", number_tooltip} or ""  ---@type LocalisedString
            local tooltip = {"", name_line, temperature_line, priority_line, number_line}
            local tags = item_action_tags(line, proto, "ingredient", index, metadata)
            tags.flags.target = target

            local button = relevant_flow.add{type="sprite-button", sprite=proto.sprite, style=style,
                tags=tags, number=amount, secondary_number=secondary_amount,
                mouse_button_filter={"left-and-right"}, raise_hover_events=true}
            metadata.tooltips[button.index] = tooltip
            item_highlights.register_line_item(metadata.player, button, line, proto, "ingredients")

            ::skip_ingredient::
        end
    end

    add_catalysts(line, items_flow, "ingredients", metadata)

    if line.class ~= "Floor" then  ---@cast line Line
        if line.machine.fuel then
            add_fuel(line, fuel_flow, metadata)
        end
    end

    items_flow.visible = #items_flow.children_names > 0
    special_flow.visible = #special_flow.children_names > 0
    fuel_flow.visible = #fuel_flow.children_names > 0
end

---@param line LineObject
---@param parent_flow LuaGuiElement
function builders.line_comment(line, parent_flow, _)
    local relevant_line = (line.class == "Floor") and line.first or line

    ---@class LineCommentTags
    ---@field line_id ObjectID
    local tags = {mod="fp", on_gui_text_changed="line_comment", line_id=line.id}
    local textfield_comment = parent_flow.add{type="textfield", tags=tags, text=(relevant_line.comment or "")}
    textfield_comment.style.width = 250
    textfield_comment.lose_focus_on_confirm = true
end


local all_production_columns = {
    -- name, caption, tooltip, alignment
    {name="move", caption="", alignment="center"},
    {name="done", caption="", tooltip={"fp.column_done_tt"}, alignment="center"},
    {name="recipe", caption={"fp.pu_recipe", 1}, alignment="left"},
    {name="machine", caption={"fp.pu_machine", 1}, alignment="left"},
    {name="beacon", caption={"fp.pu_beacon", 1}, alignment="left"},
    {name="subfloor_sum", caption="", alignment="left"},  -- [Factory Planner Tweaks] dropdown mode only
    {name="products", caption={"fp.pu_product", 2}, alignment="left"},
    {name="ingredients", caption={"fp.pu_ingredient", 2}, alignment="left"},
    {name="line_comment", caption={"fp.column_comment"}, alignment="left"}
}

-- ** [Factory Planner Tweaks] PRODUCTION GRAPH **
-- The graph is drawn with the rendering API onto a hidden surface and shown through a camera element.
-- Each player gets their own region of that surface. A clickable node list sits beside the camera.
local GRAPH_SURFACE = "fp-tweaks-graph"
local NODE_W, NODE_H = 3.4, 2.2
local LAYER_GAP, ROW_GAP = 6.5, 3.0
local REGION_SIZE = 4000
local LIST_WIDTH = 340

-- The hidden surface the graph is drawn on, created on first use
---@return LuaSurface
local function get_graph_surface()
    local surface = game.surfaces[GRAPH_SURFACE]
    if not surface then
        surface = game.create_surface(GRAPH_SURFACE, {width=2, height=2})
        surface.always_day = true
        pcall(function() surface.show_clouds = false end)
        for _, force in pairs(game.forces) do pcall(force.set_surface_hidden, surface, true) end
    end
    return surface
end

-- Destroys this player's graph drawing. Looks up the objects through the rendering API instead of a
-- stored list, as the storage table can be reset on configuration changes, which would orphan them.
---@param player LuaPlayer
local function clear_graph_render(player)
    if not game.surfaces[GRAPH_SURFACE] then return end
    for _, object in pairs(rendering.get_all_objects(script.mod_name)) do
        if object.valid and object.surface.name == GRAPH_SURFACE then
            local players = object.players
            if not players or #players == 0 then
                object.destroy()
            else
                for _, viewer in pairs(players) do
                    if viewer.index == player.index then object.destroy(); break end
                end
            end
        end
    end
end

-- A row's products or ingredients as graph items, without special items and zero amounts
---@param object LineObject
---@param category "products" | "ingredients"
local function graph_items(object, category)
    local items = {}
    for _, item in pairs(object[category] or {}) do
        local proto = item.proto
        if not proto.special and (item.amount or 0) > 1e-9 then
            table.insert(items, {key=proto.type .. "/" .. proto.name, proto=proto, amount=item.amount})
        end
    end
    return items
end

-- The visible rows as graph nodes, following the dropdown state like the table does
---@param player LuaPlayer
---@param floor Floor
local function collect_graph_nodes(player, floor)
    local nodes = {}
    for _, entry in ipairs(lib.globals.visible_lines(player, floor)) do
        table.insert(nodes, {kind="line", line=entry.line, data=entry.data, depth=entry.indent})
    end
    return nodes
end

-- Connects producers to consumers per item, splitting amounts proportionally, and adds input/output nodes
local function build_graph_model(nodes)
    local producers, consumers, item_order, seen = {}, {}, {}, {}
    local edges = {}

    -- Starts a node's edge lists
    local function init_node(node) node.suppliers, node.receivers = {}, {} end
    -- Records that the node makes or uses the item
    local function register(map, item, node)
        local entry = map[item.key]
        if not entry then
            entry = {proto=item.proto, list={}, total=0}
            map[item.key] = entry
        end
        table.insert(entry.list, {node=node, amount=item.amount})
        entry.total = entry.total + item.amount
        if not seen[item.key] then seen[item.key] = true; table.insert(item_order, item.key) end
    end
    -- Connects two nodes with an item flow
    local function add_edge(from, to, proto, amount)
        if amount <= 1e-9 or from == to then return end
        table.insert(edges, {from=from, to=to, proto=proto, amount=amount})
        table.insert(from.receivers, to)
        table.insert(to.suppliers, from)
    end

    for _, node in ipairs(nodes) do
        init_node(node)
        for _, item in ipairs(graph_items(node.data, "products")) do register(producers, item, node) end
        for _, item in ipairs(graph_items(node.data, "ingredients")) do register(consumers, item, node) end
    end

    for _, key in ipairs(item_order) do
        local prod, cons = producers[key], consumers[key]
        local produced = prod and prod.total or 0
        local consumed = cons and cons.total or 0
        local proto = (prod or cons).proto

        local suppliers = {}
        for _, entry in ipairs(prod and prod.list or {}) do table.insert(suppliers, entry) end
        local deficit = consumed - produced
        if deficit > 1e-6 then
            local input = {kind="input", proto=proto, amount=deficit}
            init_node(input)
            table.insert(nodes, input)
            table.insert(suppliers, {node=input, amount=deficit})
        end

        local total_supply = produced + math.max(deficit, 0)
        if cons and total_supply > 0 then
            for _, consumer in ipairs(cons.list) do
                for _, supplier in ipairs(suppliers) do
                    add_edge(supplier.node, consumer.node, proto, supplier.amount / total_supply * consumer.amount)
                end
            end
        end

        local surplus = produced - consumed
        if surplus > 1e-6 then
            local output = {kind="output", proto=proto, amount=surplus}
            init_node(output)
            table.insert(nodes, output)
            for _, producer in ipairs(prod.list) do
                add_edge(producer.node, output, proto, producer.amount / produced * surplus)
            end
        end
    end

    -- Layers: sources on the left, each node one step right of its furthest supplier; outputs last
    local layer, visiting = {}, {}
    -- Layer = longest supplier chain below the node (cycles count as 0)
    local function get_layer(node)
        if layer[node] then return layer[node] end
        if visiting[node] then return 0 end  -- cycle, e.g. catalysts
        visiting[node] = true
        local value = 0
        for _, supplier in ipairs(node.suppliers) do value = math.max(value, get_layer(supplier) + 1) end
        visiting[node] = nil
        layer[node] = value
        return value
    end
    local top = 0
    for _, node in ipairs(nodes) do
        if node.kind ~= "output" then top = math.max(top, get_layer(node)) end
    end
    top = top + 1

    local layers = {}
    for l = 0, top do layers[l] = {} end
    for _, node in ipairs(nodes) do
        node.layer = (node.kind == "output") and top or layer[node]
        node.up, node.down = {}, {}
        table.insert(layers[node.layer], node)
    end

    -- Edges spanning several layers get invisible waypoints in each layer in between,
    -- so they bend around the boxes there instead of cutting straight across
    for _, edge in ipairs(edges) do
        edge.path = {}
        local previous = edge.from
        if edge.to.layer > edge.from.layer then
            for l = edge.from.layer + 1, edge.to.layer - 1 do
                local waypoint = {kind="waypoint", layer=l, up={previous}, down={}}
                table.insert(previous.down, waypoint)
                table.insert(layers[l], waypoint)
                table.insert(edge.path, waypoint)
                previous = waypoint
            end
            table.insert(previous.down, edge.to)
            table.insert(edge.to.up, previous)
        end
    end

    -- Centres a layer's nodes around 0
    local function reposition(list)
        for index, node in ipairs(list) do node.pos = index - (#list + 1) / 2 end
    end
    for l = 0, top do reposition(layers[l]) end

    -- Barycenter sweeps to reduce crossings
    local function sweep(l, neighbours)
        local list = layers[l]
        for _, node in ipairs(list) do
            local sum, count = 0, 0
            for _, other in ipairs(node[neighbours]) do sum = sum + other.pos; count = count + 1 end
            node.bary = (count > 0) and (sum / count) or node.pos
        end
        table.sort(list, function(a, b) return a.bary < b.bary end)
        reposition(list)
    end
    for _ = 1, 6 do
        for l = 1, top do sweep(l, "up") end
        for l = top - 1, 0, -1 do sweep(l, "down") end
    end

    return nodes, edges, layers
end

-- Draws the graph for the floor and adds the camera and its controls
---@param player LuaPlayer
---@param factory Factory
---@param floor Floor
---@param parent LuaGuiElement
local function build_production_graph(player, factory, floor, parent)
    local preferences = lib.globals.preferences(player)
    local ui_state = lib.globals.ui_state(player)
    local surface = get_graph_surface()
    clear_graph_render(player)
    local timescale = preferences.timescale or 60
    local origin = {x = player.index * REGION_SIZE, y = 0}

    local nodes, edges, layers = build_graph_model(collect_graph_nodes(player, floor))

    -- Explicit render layers keep the stacking order: background, edges, boxes, icons, text
    local function draw(kind, params, layer)
        params.surface = surface
        params.players = {player.index}
        params.render_layer = layer
        rendering["draw_" .. kind](params)
    end
    -- Icons are drawn as rich text, which renders reliably on the camera (draw_sprite did not)
    local rich_types = {item=true, fluid=true, recipe=true, entity=true}
    -- Rich text for an icon
    local function icon_tag(kind, name)
        if rich_types[kind] then return "[" .. kind .. "=" .. name .. "]" end
        return "[img=" .. name .. "]"
    end
    -- Draws an icon at a position
    local function sprite(tag, target, scale)
        draw("text", {text=tag, target=target, scale=scale, color={1, 1, 1}, alignment="center",
            vertical_alignment="middle", use_rich_text=true}, "higher-object-above")
    end
    -- Draws a label at a position
    local function text(caption, target, scale, color)
        draw("text", {text=caption, target=target, scale=scale, color=color or {0.9, 0.9, 0.9},
            alignment="center", vertical_alignment="middle", use_rich_text=true}, "entity-info-icon")
    end
    -- An amount in the chosen timescale
    local function rate(amount) return lib.format.number(amount * timescale, 3) end

    -- Node positions and bounds
    local min_x, max_x, min_y, max_y = math.huge, -math.huge, math.huge, -math.huge
    for _, list in pairs(layers) do
        for _, node in ipairs(list) do
            node.x = origin.x + node.layer * LAYER_GAP
            node.y = origin.y + node.pos * ROW_GAP
            min_x, max_x = math.min(min_x, node.x), math.max(max_x, node.x)
            min_y, max_y = math.min(min_y, node.y), math.max(max_y, node.y)
        end
    end
    if #nodes == 0 then min_x, max_x, min_y, max_y = origin.x, origin.x, origin.y, origin.y end
    local bounds = {left=min_x - NODE_W, right=max_x + NODE_W, top=min_y - NODE_H, bottom=max_y + NODE_H}

    -- Background covers the whole player region, so no black void shows when zoomed out or panned
    draw("rectangle", {color={0.141, 0.141, 0.141}, filled=true,
        left_top={origin.x - 500, origin.y - 1500}, right_bottom={origin.x + 1500, origin.y + 1500}}, "floor")

    -- Edges, drawn first so nodes sit on top
    local max_flow = 0
    for _, edge in ipairs(edges) do max_flow = math.max(max_flow, edge.amount) end
    local placed_labels = {}
    -- Moves a label up or down until it no longer overlaps an earlier one
    local function free_label_position(x, y)
        for attempt = 0, 8 do
            local offset = math.ceil(attempt / 2) * 0.65 * ((attempt % 2 == 0) and 1 or -1)
            local candidate_y = y + offset
            local clear = true
            for _, label in ipairs(placed_labels) do
                if math.abs(label[1] - x) < 2.4 and math.abs(label[2] - candidate_y) < 0.6 then
                    clear = false
                    break
                end
            end
            if clear then return {x, candidate_y} end
        end
        return {x, y}
    end

    for _, edge in ipairs(edges) do
        local points = {{edge.from.x + NODE_W / 2, edge.from.y}}
        for _, waypoint in ipairs(edge.path) do table.insert(points, {waypoint.x, waypoint.y}) end
        table.insert(points, {edge.to.x - NODE_W / 2, edge.to.y})

        local width = 1 + 5 * math.sqrt(edge.amount / max_flow)
        local color = {0.45, 0.55, 0.7, 0.9}
        for index = 1, #points - 1 do
            draw("line", {color=color, width=width, from=points[index], to=points[index + 1]}, "object")
        end
        local to = points[#points]
        draw("line", {color=color, width=width, from=to, to={to[1] - 0.4, to[2] - 0.25}}, "object")
        draw("line", {color=color, width=width, from=to, to={to[1] - 0.4, to[2] + 0.25}}, "object")

        -- Label on the first segment, where edges from different sources are still apart
        local proto = edge.proto
        local icon = (proto.type == "item" or proto.type == "fluid")
            and ("[" .. proto.type .. "=" .. (proto.base_name or proto.name) .. "] ") or ""
        local a, b = points[1], points[2]
        local position = free_label_position(a[1] + (b[1] - a[1]) * 0.5, a[2] + (b[2] - a[2]) * 0.5 - 0.35)
        table.insert(placed_labels, position)
        text(icon .. rate(edge.amount), position, 2.0, {0.8, 0.85, 0.95})
    end

    -- Nodes
    for _, node in ipairs(nodes) do
        local left_top = {node.x - NODE_W / 2, node.y - NODE_H / 2}
        local right_bottom = {node.x + NODE_W / 2, node.y + NODE_H / 2}
        local border = {0.55, 0.55, 0.55}
        if node.kind == "input" then border = {0.95, 0.6, 0.2}
        elseif node.kind == "output" then border = {0.35, 0.8, 0.35}
        elseif node.data.class == "Floor" then border = {0.35, 0.55, 0.95} end

        draw("rectangle", {color={0.22, 0.22, 0.22}, filled=true, left_top=left_top, right_bottom=right_bottom},
            "higher-object-under")
        draw("rectangle", {color=border, filled=false, width=3, left_top=left_top, right_bottom=right_bottom},
            "higher-object-under")

        if node.kind == "line" then
            local relevant_line = (node.line.class == "Floor") and node.line.first or node.line
            local recipe_proto = relevant_line.recipe.proto
            local recipe_icon = (recipe_proto.custom) and icon_tag("img", recipe_proto.sprite)
                or icon_tag("recipe", recipe_proto.name)
            sprite(recipe_icon, {node.x - 0.85, node.y}, 3.2)
            if node.data.class == "Floor" then
                sprite(icon_tag("img", "fp_generic_assembler"), {node.x + 0.85, node.y - 0.45}, 1.7)
                text("Σ " .. tostring(node.data.machine_amount), {node.x + 0.85, node.y + 0.55}, 2.0)
            else
                local machine = node.data.machine
                local machine_icon = prototypes.entity[machine.proto.name] and icon_tag("entity", machine.proto.name)
                    or icon_tag("img", machine.proto.sprite)
                sprite(machine_icon, {node.x + 0.85, node.y - 0.45}, 1.7)
                local count = (preferences.ceil_machine_counts) and math.ceil(machine.amount - 1e-9)
                    or lib.format.number(machine.amount, 3)
                text(tostring(count), {node.x + 0.85, node.y + 0.55}, 2.0)
            end
        else
            local proto = node.proto
            local item_icon = (proto.type == "item" or proto.type == "fluid")
                and icon_tag(proto.type, proto.base_name or proto.name)
                or icon_tag("img", proto.sprite)
            sprite(item_icon, {node.x - 0.85, node.y}, 3.2)
            text(rate(node.amount), {node.x + 0.8, node.y}, 2.2)
        end
    end

    -- Interface: camera with controls on the left, node list on the right
    local resolution, scale = player.display_resolution, player.display_scale
    local frame_width = resolution.width * (preferences.main_width_percentage / 100) / scale
    local frame_height = resolution.height * (preferences.main_height_percentage / 100) / scale
    local camera_width = math.max(300, math.floor(frame_width - 420 - LIST_WIDTH - 40))
    local camera_height = math.max(200, math.floor(frame_height - 470))

    local view = ui_state.graph_view_state
    if not view or view.floor_id ~= floor.id or view.node_count ~= #nodes then
        local graph_width = (bounds.right - bounds.left + 4) * 32
        local graph_height = (bounds.bottom - bounds.top + 4) * 32
        local zoom = math.min(camera_width / graph_width, camera_height / graph_height, 1.5)
        view = {floor_id=floor.id, node_count=#nodes, zoom=math.max(zoom, 0.05),
            x=(bounds.left + bounds.right) / 2, y=(bounds.top + bounds.bottom) / 2,
            fit_zoom=math.max(zoom, 0.05), fit_x=(bounds.left + bounds.right) / 2, fit_y=(bounds.top + bounds.bottom) / 2}
        ui_state.graph_view_state = view
    end

    local flow_main = parent.add{type="flow", direction="horizontal"}
    flow_main.style.horizontal_spacing = 12
    flow_main.style.padding = {6, 0, 0, 12}

    local flow_left = flow_main.add{type="flow", direction="vertical"}
    local flow_controls = flow_left.add{type="flow", direction="horizontal"}
    flow_controls.style.horizontal_spacing = 4
    -- Adds a graph control button
    local function control(sprite_path, tooltip, tags)
        tags.mod = "fp"
        flow_controls.add{type="sprite-button", sprite=sprite_path, tooltip=tooltip, tags=tags,
            style="tool_button", mouse_button_filter={"left"}}
    end
    control("fp_minus", {"fp.graph_zoom_out"}, {on_gui_click="graph_zoom", factor=0.75})
    control("fp_plus", {"fp.graph_zoom_in"}, {on_gui_click="graph_zoom", factor=1.333})
    control("fp_expand", {"fp.graph_fit"}, {on_gui_click="graph_fit"})
    control("fp_arrow_left", {"fp.graph_pan_key", "__CONTROL__fp_graph_pan_left__"}, {on_gui_click="graph_pan", dx=-1, dy=0})
    control("fp_arrow_up", {"fp.graph_pan_key", "__CONTROL__fp_move_up__"}, {on_gui_click="graph_pan", dx=0, dy=-1})
    control("fp_arrow_down", {"fp.graph_pan_key", "__CONTROL__fp_move_down__"}, {on_gui_click="graph_pan", dx=0, dy=1})
    control("fp_arrow_right", {"fp.graph_pan_key", "__CONTROL__fp_graph_pan_right__"}, {on_gui_click="graph_pan", dx=1, dy=0})

    local camera = flow_left.add{type="camera", position={view.x, view.y}, surface_index=surface.index,
        zoom=view.zoom}
    camera.style.size = {camera_width, camera_height}
    lib.globals.main_elements(player).production_box["graph_camera"] = camera

    -- Clickable node list, using the same buttons and actions as the table
    local scroll_list = flow_main.add{type="scroll-pane", direction="vertical"}
    scroll_list.style.width = LIST_WIDTH
    scroll_list.style.maximal_height = camera_height + 40
    local table_list = scroll_list.add{type="table", column_count=3}
    table_list.style.horizontal_spacing = 8
    table_list.style.vertical_spacing = 4

    local metadata = generate_metadata(player, factory)
    -- Same top-down order and indentation as the table
    for _, node in ipairs(nodes) do
        if node.kind ~= "line" then goto continue end
        table_list.add{type="sprite-button", sprite="fp_locate", style="tool_button", tooltip={"fp.graph_locate"},
            tags={mod="fp", on_gui_click="graph_locate", x=node.x, y=node.y}, mouse_button_filter={"left"}}
        local flow_recipe = table_list.add{type="flow", direction="horizontal"}
        builders.recipe(node.line, flow_recipe, metadata, node.depth)
        local flow_machine = table_list.add{type="flow", direction="horizontal"}
        builders.machine(node.data, flow_machine, metadata)
        ::continue::
    end
end

-- Moves the camera to the stored view
---@param player LuaPlayer
local function update_graph_camera(player)
    local view = lib.globals.ui_state(player).graph_view_state
    local camera = lib.globals.main_elements(player).production_box["graph_camera"]
    if not (view and camera and camera.valid) then return end
    camera.position = {view.x, view.y}
    camera.zoom = view.zoom
end

-- Zooms the graph view, within limits
---@param player LuaPlayer
---@param factor number
local function zoom_graph(player, factor)
    local view = lib.globals.ui_state(player).graph_view_state
    if not view then return end
    view.zoom = math.min(math.max(view.zoom * factor, 0.03), 4)
    update_graph_camera(player)
end

-- Pans the graph view by about a quarter screen
---@param player LuaPlayer
---@param dx integer
---@param dy integer
local function pan_graph(player, dx, dy)
    local view = lib.globals.ui_state(player).graph_view_state
    if not view then return end
    local step = 8 / view.zoom  -- roughly a quarter of the visible width, at any zoom
    view.x, view.y = view.x + dx * step, view.y + dy * step
    update_graph_camera(player)
end

-- Whether the graph keys (pan, zoom) act: graph shown and Factory Planner in focus
---@param player LuaPlayer
---@return boolean
local function graph_keys_active(player)
    return lib.globals.graph_view_enabled(player) and lib.globals.preferences(player).graph_view
        and main_dialog.is_in_focus(player)
        and lib.globals.ui_state(player).graph_view_state ~= nil
end

---@param player LuaPlayer
local function refresh_production_table(player)
    local main_elements = lib.globals.main_elements(player)
    if main_elements.main_frame == nil then return end
    item_highlights.reset(player, "production_table")

    -- Determine the column_count first, because not all columns are nessecarily shown
    local preferences = lib.globals.preferences(player)
    local factory = lib.context.get(player, "Factory")  ---@as Factory
    local floor = lib.context.get(player, "Floor")  ---@as Floor

    local factory_valid = (factory and factory.valid)
    local any_lines_present = (factory_valid) and (floor:count() > 0) or false

    local scroll_pane_production = main_elements.production_box.production_scroll_pane
    scroll_pane_production.visible = (factory_valid and any_lines_present) or false
    if not factory_valid then return end
    scroll_pane_production.clear()

    -- [Factory Planner Tweaks] Graph view replaces the table (experimental, opt-in through preferences)
    if preferences.graph_view and lib.globals.graph_view_enabled(player) then
        build_production_graph(player, factory, floor, scroll_pane_production)
        return
    end
    clear_graph_render(player)

    local visible = lib.globals.visible_lines(player, floor)

    -- [Factory Planner Tweaks] With 'Hide empty columns', the beacon column only shows when a visible machine
    -- can take beacons, and the Σ column only when a subfloor is collapsed
    local column_used = {beacon=true, subfloor_sum=true}
    if preferences.hide_empty_columns ~= false then
        local sum_only = preferences.fold_out_subfloors and preferences.collapsed_sum_only ~= false
        column_used = {beacon=false, subfloor_sum=false}
        for _, entry in ipairs(visible) do
            local line = entry.data
            if line.class == "Floor" then
                column_used.subfloor_sum = true
                local first = line.first
                if not sum_only and first and first.class == "Line" and first:uses_beacon_effects() then
                    column_used.beacon = true
                end
            elseif line:uses_beacon_effects() then
                column_used.beacon = true
            end
        end
    end

    local any_beacons = (next(storage.prototypes.beacons) ~= nil)
    local production_columns = {}
    for _, column_data in ipairs(all_production_columns) do
        -- Explicit preferences comparison needed here, as both true and nil columns should be shown
        -- Some mods might remove all beacons, in which case the column shouldn't be shown at all
        if preferences[column_data.name .. "_column"] ~= false and
                (column_data.name ~= "beacon" or any_beacons) and
                (column_data.name ~= "subfloor_sum" or (preferences.fold_out_subfloors
                    and preferences.collapsed_sum_only == false)) and  -- [Factory Planner Tweaks] Σ moves to the machine column
                column_used[column_data.name] ~= false then
            table.insert(production_columns, column_data)
        end
    end

    -- With shaded, rows are shaded by depth through cell frames; spacing then comes from cell padding.
    -- [Factory Planner Tweaks] With subfloor frames, open subfloors get a border instead of shading; both
    -- need cell frames, and so do stacked subfloors and the row spotlight.
    local framed = preferences.fold_out_subfloors and preferences.subfloor_frames ~= false
    local shaded = preferences.fold_out_subfloors and preferences.depth_shading ~= false and not framed
    local celled = shaded or framed
    local table_production = scroll_pane_production.add{type="table", column_count=(#production_columns+1),
        style=(celled) and "fp_table_production_shaded" or "fp_table_production"}
    if not celled then
        table_production.style.horizontal_spacing = 12
    else
        -- Rows keep their natural height; only the last (filler) column takes the remaining width
        table_production.style.vertically_stretchable = false
    end
    table_production.style.padding = {6, 0, 0, 12}

    -- Generates some data that is relevant to several different builders
    local metadata = generate_metadata(player, factory)

    -- Column headers
    for index, column_data in ipairs(production_columns) do
        local caption = (column_data.tooltip) and {"", column_data.caption, "[img=info]"} or column_data.caption
        local label_column = table_production.add{type="label", caption=caption, tooltip=column_data.tooltip,
            style="bold_label"}
        label_column.style.bottom_margin = 6
        if celled then label_column.style.left_margin, label_column.style.right_margin = 6, 6 end
        table_production.style.column_alignments[index] = column_data.alignment
    end

    -- Add pusher to make sure the table takes all available space
    table_production.add{type="empty-widget", style="fflib_horizontal_pusher"}

    -- Production lines

    -- Columns that act on the subfloor itself; the rest show the defining recipe when expanded
    local subfloor_columns = {move=true, done=true, recipe=true, line_comment=true}

    -- Cells need equal widths within a column for the backgrounds to line up, but stretchable
    -- cells would spread every column over the window. So each cell's content width is estimated from
    -- the elements it contains (generously), and every cell of a column gets that column's maximum.
    local column_frames, column_widths = {}, {}
    -- Header labels also need room; a column narrower than its header would leave gaps
    for index, column_data in ipairs(production_columns) do
        column_widths[index] = (column_data.caption == "") and 0 or 92
    end
    local estimate_width = lib.globals.estimate_width

    -- [Factory Planner Tweaks] Which open subfloors enclose each row, and where each frame starts and ends.
    -- A subfloor's frame holds the rows below its own (defining) row.
    local enclosures = {}  ---@type table<integer, {top: boolean, bottom: boolean}[]>
    if framed then
        local stack = {}  ---@type {index: integer, indent: integer}[]
        for index, entry in ipairs(visible) do
            while #stack > 0 and stack[#stack].indent >= entry.indent do table.remove(stack) end
            local levels = {}
            for level, header in ipairs(stack) do
                levels[level] = {header=header.index, top=(index == header.index + 1), bottom=false}
            end
            enclosures[index] = levels
            if entry.data ~= entry.line then table.insert(stack, {index=index, indent=entry.indent}) end
        end
        -- A frame ends at the last row it encloses
        for index, levels in pairs(enclosures) do
            local next_levels = enclosures[index + 1] or {}
            for level, data in ipairs(levels) do
                local continues = next_levels[level] and next_levels[level].header == data.header
                data.bottom = not continues
            end
        end
    end

    local frame_inset = math.max(lib.globals.indent_width(player), 8)
    -- Wraps a cell in its frames: row background, one frame per enclosing open subfloor, then the padded cell
    ---@return LuaGuiElement outer, LuaGuiElement inner, LuaGuiElement light
    local function add_cell(shade, levels, lined, stacked, alignment)
        local outer = table_production.add{type="frame", style=shade}
        local light = outer.add{type="frame", style="fp_frame_light"}  -- lit by the row spotlight
        local holder = light
        -- Each open subfloor draws one line down the left of its rows, stepped in per level, like a tree.
        -- Only the recipe cell carries them, so the lines sit right before the recipe icons.
        if lined then
            for _ = 1, #levels do
                holder = holder.add{type="frame", style="fp_frame_enclose_1"}
                holder.style.left_padding = frame_inset
            end
        end
        local inner_style = (stacked) and "fp_frame_cell_stacked" or "fp_frame_cell"
        local inner = holder.add{type="frame", style=inner_style}
        inner.style.vertical_align = "center"
        inner.style.horizontal_align = alignment
        return outer, inner, light
    end

    -- Adds one table row; an expanded subfloor's row shows its defining line
    ---@param line LineObject
    ---@param defining_line Line?
    ---@param indent integer
    ---@param row_index integer
    local function add_row(line, defining_line, indent, row_index)
        local shade = (shaded) and ("fp_frame_depth_" .. math.min(indent, 5)) or "fp_frame_depth_0"
        local levels = enclosures[row_index] or {}
        local stacked = metadata.stacked and celled and line.class == "Floor" and defining_line == nil
        local row = {cells={}, styles={}, arrow=nil}
        for index, column_data in ipairs(production_columns) do
            local flow, outer, inner, light  ---@type LuaGuiElement, LuaGuiElement?, LuaGuiElement?, LuaGuiElement?
            if celled then
                outer, inner, light = add_cell(shade, levels, column_data.name == "recipe", stacked,
                    column_data.alignment)
                outer.style.horizontally_stretchable = false
                flow = inner.add{type="flow", direction="horizontal"}
                table.insert(row.cells, light); table.insert(row.styles, "fp_frame_light")
            else
                flow = table_production.add{type="flow", direction="horizontal"}
            end
            local object = (defining_line and not subfloor_columns[column_data.name]) and defining_line or line
            builders[column_data.name](object, flow, metadata, indent)
            if column_data.name == "recipe" then
                -- Producer arrow: shown while one of this row's products is hovered as an ingredient elsewhere
                local arrow = flow.add{type="sprite", sprite=""}
                arrow.style.size = 16
                arrow.style.stretch_image_to_widget_size = true
                row.arrow = arrow
            end

            if outer then
                local width = estimate_width(flow) + 12  -- cell padding
                if column_data.name == "recipe" then  -- indent margin, room for the producer arrow
                    width = width + ((framed) and 0 or indent * lib.globals.indent_width(player)) + 22
                end
                if column_data.name == "recipe" then width = width + frame_inset * #levels end  -- line steps
                column_widths[index] = math.max(column_widths[index] or 0, width)
                column_frames[index] = column_frames[index] or {}
                table.insert(column_frames[index], outer)
            end
        end
        if celled then
            local _, _, light = add_cell(shade, levels, false, stacked, "left")
            table.insert(row.cells, light); table.insert(row.styles, "fp_frame_light")  -- stretches over the remaining width
        else
            table_production.add{type="empty-widget"}
        end

        local items_line = defining_line or line
        row.products = item_highlights.row_keys(items_line, "products")
        row.ingredients = item_highlights.row_keys(items_line, "ingredients")
        item_highlights.register_row(player, "production_table", row)
    end

    -- One row per visible line; an expanded subfloor's own row shows its defining line
    for row_index, entry in ipairs(visible) do
        if entry.data ~= entry.line then
            metadata.header_floor = entry.line
            add_row(entry.line, entry.data, entry.indent, row_index)
            metadata.header_floor = nil
        else
            add_row(entry.line, nil, entry.indent, row_index)
        end
    end

    for index, frames in pairs(column_frames) do
        for _, frame in ipairs(frames) do frame.style.width = column_widths[index] end
    end
    if main_elements.title_bar.search_term then item_highlights.apply_search(player, "production_table") end
end


-- ** EVENTS **
local listeners = {}  ---@type ListenerDefinitions

listeners.gui = {
    on_gui_click = {
        {
            name = "graph_zoom",
            handler = function(player, tags, _) zoom_graph(player, tags.factor) end
        },
        {
            name = "graph_pan",
            handler = function(player, tags, _) pan_graph(player, tags.dx, tags.dy) end
        },
        {
            name = "graph_fit",
            handler = function(player, _, _)
                local view = lib.globals.ui_state(player).graph_view_state
                if not view then return end
                view.zoom, view.x, view.y = view.fit_zoom, view.fit_x, view.fit_y
                update_graph_camera(player)
            end
        },
        {
            name = "graph_locate",
            handler = function(player, tags, _)
                local view = lib.globals.ui_state(player).graph_view_state
                if not view then return end
                view.x, view.y = tags.x, tags.y
                view.zoom = math.max(view.zoom, 0.6)
                update_graph_camera(player)
            end
        },
        {
            name = "toggle_subfloor_dropdown",
            handler = function(player, tags, event)
                local floor = OBJECT_INDEX[tags.floor_id]  ---@as Floor?
                if not floor then return end
                -- Right-click applies to all nested subfloors as well
                local recursive = (event.button == defines.mouse_button_type.right)
                local expanded = not lib.globals.is_subfloor_expanded(player, floor)
                lib.globals.set_subfloor_expanded(player, floor, expanded, recursive)
                lib.gui.run_refresh(player, "production_table")
            end
        }
    }
}

listeners.player = {
    -- [Factory Planner Tweaks] Arrow keys navigate the graph; up/down only while nothing is held
    fp_graph_pan_left = function(player, _)
        if graph_keys_active(player) and not lib.globals.ui_state(player).held_object_id then pan_graph(player, -1, 0) end
    end,
    fp_graph_pan_right = function(player, _)
        if graph_keys_active(player) and not lib.globals.ui_state(player).held_object_id then pan_graph(player, 1, 0) end
    end,
    fp_graph_zoom_in = function(player, _) if graph_keys_active(player) then zoom_graph(player, 1.333) end end,
    fp_graph_zoom_out = function(player, _) if graph_keys_active(player) then zoom_graph(player, 0.75) end end,
    fp_move_up = function(player, _)
        if graph_keys_active(player) and not lib.globals.ui_state(player).held_object_id then pan_graph(player, 0, -1) end
    end,
    fp_move_down = function(player, _)
        if graph_keys_active(player) and not lib.globals.ui_state(player).held_object_id then pan_graph(player, 0, 1) end
    end,

    build_gui_element = function(player, event)
        ---@cast event BuildGUIElementEventData
        if event.trigger == "main_dialog" then
            -- No building necessary as production_box sets everything up
            refresh_production_table(player)
        end
    end,
    refresh_gui_element = function(player, event)
        ---@cast event RefreshGUIElementEventData
        local triggers = {production_table=true, production=true, factory=true, all=true}
        if triggers[event.trigger] then refresh_production_table(player) end
    end
}

return { listeners }
