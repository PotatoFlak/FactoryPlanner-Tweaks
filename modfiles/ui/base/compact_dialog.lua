-- ** UTIL **
---@param player LuaPlayer
---@return integer width
---@return integer maximal_height
local function get_compact_frame_dimensions(player)
    local scaled_resolution = lib.gui.get_layout_resolution(player)
    local compact_width_percentage = lib.globals.preferences(player).compact_width_percentage
    local width = scaled_resolution.width * (compact_width_percentage / 100)  ---@as integer
    local maximal_height = scaled_resolution.height * 0.8  ---@as integer
    return width, maximal_height
end

---@param player LuaPlayer
---@param frame LuaGuiElement
local function set_compact_frame_location(player, frame)
    local scale = player.display_scale  ---@as integer
    frame.location = {x = 10 * scale, y = 63 * scale}
end


---@alias CompactLineEntry VisibleLine

-- How many item buttons fit next to the recipe and machine columns
---@param entries CompactLineEntry[]
---@param frame_width int32
---@return integer
local function determine_available_columns(entries, frame_width)
    local frame_border_size = 12
    local table_padding, table_spacing = 8, 12
    local recipe_and_check_width = 62 + 22 + 14  -- includes the subfloor dropdown toggle and sum marker
    local button_width, button_spacing = 40, 4

    local max_module_count, max_indent = 0, 0
    for _, entry in ipairs(entries) do
        local line = entry.data
        max_indent = math.max(max_indent, entry.indent)
        if line.class == "Line" then
            local module_kinds = line.machine.module_set:count()
            max_module_count = math.max(max_module_count, module_kinds)  ---@as integer
        end
        if line.beacon ~= nil then
            local module_kinds = line.beacon.module_set:count()
            max_module_count = math.max(max_module_count, module_kinds)  ---@as integer
        end
    end

    local used_width = 0
    used_width = used_width + (frame_border_size * 2)  -- border on both sides
    used_width = used_width + (table_padding * 2)  -- padding on both sides
    used_width = used_width + (table_spacing * 3)  -- 4 columns -> 3 spaces
    used_width = used_width + recipe_and_check_width + (max_indent * 32)
    -- Add up machines button, module buttons, and spacing for them
    used_width = used_width + button_width + (max_module_count * button_width) + (max_module_count * button_spacing)

    -- Calculate the remaining width and divide by the amount a button takes up
    local available_columns = (frame_width - used_width + button_spacing) / (button_width + button_spacing)
    return math.floor(available_columns)  -- amount is floored as to not cause a horizontal scrollbar
end

---@alias CompactRowCounts {ingredients: integer, products: integer, machines: integer}

---@param row_counts CompactRowCounts[]
---@param column_counts CompactColumnCounts
---@return number
local function determine_table_height(row_counts, column_counts)
    local total_height = 0
    for _, counts in ipairs(row_counts) do
        total_height = total_height + math.max(counts.machines,
            math.ceil(counts.products / column_counts.products),
            math.ceil(counts.ingredients / column_counts.ingredients))
    end
    return total_height
end

---@alias CompactColumnCounts {ingredients: integer, products: integer}

-- Splits the item columns between products and ingredients for the least table height
---@param entries CompactLineEntry[]
---@param available_columns integer
---@return CompactColumnCounts
local function determine_column_counts(entries, available_columns)
    local row_counts = {}  ---@type CompactRowCounts[]
    for _, entry in ipairs(entries) do
        local line = entry.data
        local counts = {products = 0, ingredients = 0,
            machines = (line.beacon ~= nil) and 2 or 1}
        for _, category in ipairs{"products", "ingredients"} do
            for _, item in pairs(line[category]) do
                if not item.proto.special then
                    counts[category] = counts[category] + 1
                    if (item.target_amount or 0) > 0 and item:get_remaining_amount() > 0 then
                        counts[category] = counts[category] + 1
                    end
                end
            end
        end
        if line.class == "Line" then
            if line.machine.fuel then counts.ingredients = counts.ingredients + 1 end
            for category, catalysts in pairs(line.recipe.catalysts) do
                counts[category] = counts[category] + table_size(catalysts)
            end
        end
        table.insert(row_counts, counts)
    end

    local column_counts = {ingredients = 1, products = 1}  -- ordered by priority
    local remaining_columns = available_columns - 2  -- two buttons are already assigned

    local previous_height, increment = 2^53, 1
    while remaining_columns > 0 do
        local table_heights, minimal_height = {}, 2^53

        for column, count in pairs(column_counts) do
            local potential_column_counts = lib.flib.shallow_copy(column_counts)
            potential_column_counts[column] = count + increment
            local new_height = determine_table_height(row_counts, potential_column_counts)
            table_heights[column] = new_height
            minimal_height = math.min(minimal_height, new_height)  ---@as integer
        end

        -- If increasing any column by 1 doesn't change the height, try incrementing by more
        --   until height is decreased, or no columns are available anymore
        if not (minimal_height < previous_height) and increment < remaining_columns then
            increment = increment + 1
        else
            for column, height in pairs(table_heights) do
                if remaining_columns > 0 and height == minimal_height then
                    column_counts[column] = column_counts[column] + 1
                    remaining_columns = remaining_columns - 1
                    break
                end
            end

            previous_height, increment = minimal_height, 1  -- reset these
        end
    end

    return column_counts
end

---@param parent_flow LuaGuiElement
---@param line LineObject
---@param relevant_line Line
local function add_checkmark_button(parent_flow, line, relevant_line)
    ---@class CheckmarkCompactLineTags
    ---@field line_id ObjectID
    local tags = {mod="fp", on_gui_checked_state_changed="checkmark_compact_line", line_id=line.id}
    local checkbox = parent_flow.add{type="checkbox", tags=tags, state=relevant_line.done, mouse_button_filter={"left"}}
    checkbox.style.left_margin = 8
end

---@param line Line
---@return number
local function sprite_opacity(line)
    return line.done and 0.5 or 1
end

---@param parent_flow LuaGuiElement
---@param line LineObject
---@param relevant_line Line
---@param metadata CompactMetadata
local function add_recipe_button(parent_flow, line, relevant_line, metadata)
    local recipe_proto = relevant_line.recipe.proto
    local flags = {
        subfloor = (line.class == "Floor"),
        dropdown = lib.globals.preferences(metadata.player).fold_out_subfloors,
        factoriopedia = (lib.get_factoriopedia_proto(recipe_proto) ~= nil)
    }
    local style = (flags.subfloor) and lib.slot_style(metadata.player, "subfloor") or "fflib_slot_button_default"

    local note = ""  ---@type LocalisedString
    local opacity = sprite_opacity(relevant_line)
    if relevant_line.done then
        if flags.subfloor and line--[[@as Floor]]:any_lines_not_marked_done() then
            style = lib.slot_style(metadata.player, "subfloor_warning")
            opacity = 1
            note = {"fp.lines_not_marked_done"}
        else
            style = "fflib_slot_button_default"
        end
    end

    local tooltip = {"", {"fp.tt_title", recipe_proto.localised_name}, note}

    ---@class ActOnCompactRecipeTags
    ---@field line_id ObjectID
    ---@field context "compact_dialog"
    ---@field flags GUIActionFlags
    local tags = {mod="fp", on_gui_click="act_on_compact_recipe", line_id=line.id, on_gui_hover="set_tooltip",
        context="compact_dialog", flags=flags}
    local button = parent_flow.add{type="sprite-button", tags=tags, sprite=recipe_proto.sprite, style=style,
        opacity=opacity, mouse_button_filter={"left-and-right"}, raise_hover_events=true}
    lib.add_recipe_badge(button, recipe_proto)  -- [Factory Planner Tweaks]
    metadata.tooltips[button.index] = tooltip
end

---@param parent_flow LuaGuiElement
---@param line Line
---@param module_set ModuleSet
---@param metadata CompactMetadata
local function add_modules_flow(parent_flow, line, module_set, metadata)
    for module in module_set:iterator() do
        local quality_proto = module.quality_proto
        local title_line = (not quality_proto.always_show) and {"fp.tt_title", module.proto.localised_name}
            or {"fp.tt_title_with_note", module.proto.localised_name, quality_proto.rich_text}
        local number_line = {"", "\n", module.amount, " ", {"fp.pl_module", module.amount}}
        local tooltip = {"", title_line, number_line}

        ---@class ActOnCompactModuleTags
        ---@field module_id ObjectID
        ---@field context "compact_dialog"
        local tags = {mod="fp", on_gui_click="act_on_compact_module", module_id=module.id,
            on_gui_hover="set_tooltip", context="compact_dialog"}
        local button = parent_flow.add{type="sprite-button", tags=tags, sprite=module.proto.sprite,
            style="fflib_slot_button_default", opacity=sprite_opacity(line),
            quality=quality_proto.name, number=module.amount, mouse_button_filter={"left-and-right"},
            raise_hover_events=true}
        metadata.tooltips[button.index] = tooltip
    end
end

---@param parent_flow LuaGuiElement
---@param line LineObject
---@param metadata CompactMetadata
local function add_machine_flow(parent_flow, line, metadata)
    if line.class == "Line" then  ---@cast line Line
        local machine_flow = parent_flow.add{type="flow", direction="horizontal"}
        local machine, machine_proto = line.machine, line.machine.proto
        local quality_proto = machine.quality_proto

        local title_line = (not quality_proto.always_show) and {"fp.tt_title", machine_proto.localised_name}
            or {"fp.tt_title_with_note", machine_proto.localised_name, quality_proto.rich_text}
        local amount, tooltip_line = lib.format.machine_amount(machine.amount, true)
        local color = "default"
        if line.machine_requirement then
            color = "blue"
            local count = line.machine_requirement.count
            tooltip_line = {"", "\n", {"fp.machine_requirement", lib.format.number(count, 4), {"fp.pl_machine", count}}}
        end
        local tooltip = {"", title_line, tooltip_line}
        local style = "fflib_slot_button_" .. color

        local flags = {cursor=lib.cursor.can_set_entity(machine_proto--[[@as FPMachinePrototype]])}
        ---@class ActOnCompactMachineTags
        ---@field line_id ObjectID
        ---@field context "compact_dialog"
        ---@field flags GUIActionFlags
        local tags = {mod="fp", on_gui_click="act_on_compact_machine", line_id=line.id,
            on_gui_hover="set_tooltip", context="compact_dialog", flags=flags}
        local button = machine_flow.add{type="sprite-button", tags=tags, sprite=machine_proto.sprite, number=amount,
            style=style, quality=quality_proto.name, opacity=sprite_opacity(line),
            mouse_button_filter={"left-and-right"}, raise_hover_events=true}
        metadata.tooltips[button.index] = tooltip

        add_modules_flow(machine_flow, line, machine.module_set, metadata)
    end
end

---@param parent_flow LuaGuiElement
---@param line LineObject
---@param metadata CompactMetadata
local function add_beacon_flow(parent_flow, line, metadata)
    if line.class == "Line" and line.beacon ~= nil then  ---@cast line Line
        local beacon_flow = parent_flow.add{type="flow", direction="horizontal"}
        local beacon, beacon_proto = line.beacon, line.beacon.proto
        local quality_proto = beacon.quality_proto

        local title_line = (not quality_proto.always_show) and {"fp.tt_title", beacon_proto.localised_name}
            or {"fp.tt_title_with_note", beacon_proto.localised_name, quality_proto.rich_text}
        local number_line = {"", "\n", beacon.amount, " ", {"fp.pl_beacon", beacon.amount}}
        local tooltip = {"", title_line, number_line}

        local flags = {cursor=lib.cursor.can_set_entity(beacon_proto--[[@as FPBeaconPrototype]])}
        ---@class ActOnCompactBeaconTags
        ---@field line_id ObjectID
        ---@field context "compact_dialog"
        ---@field flags GUIActionFlags
        local tags = {mod="fp", on_gui_click="act_on_compact_beacon", line_id=line.id,
            on_gui_hover="set_tooltip", context="compact_dialog", flags=flags}
        local button = beacon_flow.add{type="sprite-button", tags=tags, sprite=beacon_proto.sprite,
            style="fflib_slot_button_default", opacity=sprite_opacity(line),
            number=beacon.amount, quality=quality_proto.name, mouse_button_filter={"left-and-right"},
            raise_hover_events=true}
        metadata.tooltips[button.index] = tooltip

        add_modules_flow(beacon_flow, line, beacon.module_set, metadata)
    end
end

---@param line LineObject
---@param relevant_line Line
---@param item_category "products" | "ingredients"
---@param metadata CompactMetadata
local function add_item_flow(line, relevant_line, item_category, metadata)
    local column_count = metadata.column_counts[item_category]
    local item_table = metadata.parent.add{type="table", column_count=column_count}

    for _, target in ipairs{true, false} do
        for index, item in pairs(line[item_category]) do
            if item.proto.special then goto skip_item end
            local part_amount = target and (item.target_amount or 0) or item:get_remaining_amount()
            if part_amount <= 0 and (target or item.amount ~= 0) then goto skip_item end
            if not target and part_amount < metadata.tiny_threshold  -- [Factory Planner Tweaks] see production_table
                    and not (item_category == "ingredients" and lib.needs_temperature(relevant_line, item.proto)) then
                goto skip_item
            end

            local proto, type = item.proto, item.proto.type
            local flags = {
                target = target,
                entity = (type == "entity"),
                cursor = (type ~= "entity"),
                factoriopedia = (lib.get_factoriopedia_proto(proto) ~= nil)
            }

            local amount, number_tooltip, secondary_amount
            local part_meaning = (target) and "target" or nil  -- [Factory Planner Tweaks] colour by meaning
            local opacity = sprite_opacity(relevant_line)
            local title = target
                and {"fp.tt_title_with_note", proto.localised_name, {"fp.target"}}
                or {"fp.tt_title", proto.localised_name}
            local name_line = {"", title}
            local temperature_line = ""  ---@type LocalisedString

            ---@class ActOnCompactItemTags
            ---@field line_id ObjectID
            ---@field item_category "products" | "ingredients"
            ---@field item_index integer
            ---@field context "compact_dialog"
            ---@field flags GUIActionFlags
            local tags = {mod="fp", on_gui_click="act_on_compact_item", line_id=line.id,
                item_category=item_category, item_index=index, context="compact_dialog", flags=flags}

            -- items/s/machine does not make sense for lines with subfloors, show items/s instead
            local machine_amount = (line.class == "Line") and line--[[@as Line]].machine.amount or nil
            amount, number_tooltip, secondary_amount = item_views.process_item(metadata.player, proto,
                part_amount, machine_amount)
            if amount == -1 then goto skip_item end  -- an amount of -1 means it was below the margin of error

            if type == "fluid" and item_category == "ingredients" and line.class ~= "Floor" then  ---@cast line Line
                local temperature_data = line.recipe.temperature_data[proto.name]
                table.insert(name_line, temperature_data.annotation)

                local temperature = line.recipe:get_temperature(proto)
                if temperature == nil then
                    part_meaning = "no_temperature"
                    opacity = 1
                    temperature_line = {"fp.no_temperature_configured"}
                else
                    temperature_line = {"fp.configured_temperature", temperature}
                end
            end

            local number_line = (number_tooltip) and {"", "\n", number_tooltip} or ""  ---@type LocalisedString
            local tooltip = {"", name_line, temperature_line, number_line}
            local style = (part_meaning) and lib.slot_style(metadata.player, part_meaning) or "fflib_slot_button_default"

            local button = item_table.add{type="sprite-button", tags=tags, sprite=proto.sprite, number=amount,
                secondary_number=secondary_amount, style=style, opacity=opacity,
                mouse_button_filter={"left-and-right"}, raise_hover_events=true}
            metadata.tooltips[button.index] = tooltip

            item_highlights.register_line_item(metadata.player, button, line, proto, item_category)

            ::skip_item::
        end
    end

    if line.class == "Floor" then return end
    ---@cast line Line

    for index, item in pairs(line.recipe.catalysts[item_category]) do
        local proto = item.proto
        local flags = {
            catalyst=true,
            cursor=true,
            factoriopedia=(lib.get_factoriopedia_proto(proto) ~= nil)
        }
        ---@type ActOnCompactItemTags
        local tags = {mod="fp", on_gui_click="act_on_compact_item", line_id=line.id,
            item_category=item_category, item_index=index, context="compact_dialog", flags=flags}

        local amount, number_tooltip, secondary_amount = item_views.process_item(metadata.player, proto,
            (item.amount * line.production_ratio), line.machine.amount)

        ---@type LocalisedString, LocalisedString
        local name_line, temperature_line = {"", {"fp.tt_title_with_note",
            proto.localised_name, {"fp.catalyst"}}}, ""

        -- Ingredient catalysts carry the base fluid proto, so their temperature needs spelling out
        if item_category == "ingredients" and proto.type == "fluid" then
            local temperature_data = line.recipe.temperature_data[proto.name]
            table.insert(name_line--[[@as table]], temperature_data.annotation)
            temperature_line = {"fp.configured_temperature", line.recipe:get_temperature(proto)}  ---@as LocalisedString
        end

        local number_line = (number_tooltip) and {"", "\n", number_tooltip} or ""

        -- Keep catalysts before additional ingredients
        local button = item_table.add{type="sprite-button", sprite=proto.sprite, number=amount,
            secondary_number=secondary_amount, tags=tags, style=lib.slot_style(metadata.player, "catalyst"),
            opacity=sprite_opacity(relevant_line), mouse_button_filter={"left-and-right"}, raise_hover_events=true}
        metadata.tooltips[button.index] = {"", name_line, temperature_line, number_line}

        item_highlights.register_line_item(metadata.player, button, line, proto, item_category)
    end

    if item_category == "ingredients" and line.machine.fuel then
        local fuel = line.machine.fuel
        local amount, number_tooltip, secondary_amount = item_views.process_item(metadata.player,
            fuel.proto--[[@as FPFuelPrototype]], fuel.amount, line.machine.amount)
        if amount == -1 then return end  -- an amount of -1 means it was below the margin of error

        local style = lib.slot_style(metadata.player, "special")
        local name_line = {"fp.tt_title_with_note", fuel.proto.localised_name, {"fp.pu_fuel", 1}}  ---@as LocalisedString
        local temperature_line = ""  ---@type LocalisedString

        if fuel.proto.type == "fluid" then
            local temperature_data = fuel.temperature_data   -- exists for any fluid fuel
            table.insert(name_line--[[@as table]], temperature_data.annotation)

            if fuel.temperature == nil then
                style = lib.slot_style(metadata.player, "no_temperature")
                temperature_line = {"fp.no_temperature_configured"}
            else
                temperature_line = {"fp.configured_temperature", fuel.temperature}
            end
        end

        local number_line = (number_tooltip) and {"", "\n", number_tooltip} or ""
        local tooltip = {"", name_line, temperature_line, number_line}

        local flags = {cursor=true, factoriopedia=(lib.get_factoriopedia_proto(fuel.proto) ~= nil)}
        ---@class ActOnCompactFuelTags
        ---@field fuel_id ObjectID
        ---@field context "compact_dialog"
        ---@field flags GUIActionFlags
        local tags = {mod="fp", on_gui_click="act_on_compact_item", fuel_id=fuel.id, context="compact_dialog", flags=flags}

        local button = item_table.add{type="sprite-button", tags=tags, sprite=fuel.proto.sprite, style=style,
            number=amount, secondary_number=secondary_amount, opacity=sprite_opacity(relevant_line),
            mouse_button_filter={"left-and-right"}, raise_hover_events=true}
        metadata.tooltips[button.index] = tooltip

        item_highlights.register(metadata.player, button, fuel.proto--[[@as FPFuelPrototype]], fuel:get_name_with_temperature())
    end
end


---@param player LuaPlayer
---@param factory Factory
local function refresh_compact_header(player, factory)
    local player_table = lib.globals.player_table(player)
    local compact_elements = player_table.ui_state.compact_elements
    local tooltips = player_table.ui_state.tooltips.compact_dialog

    local attach_factory_products = player_table.preferences.attach_factory_products
    local factory_names, factory_ids, selected_index = {}, {}, 0
    for candidate in factory.parent:iterator({archived=factory.archived, valid=true}) do
        table.insert(factory_names, (candidate:tostring(attach_factory_products, true)))
        table.insert(factory_ids, candidate.id)
        if candidate == factory then selected_index = #factory_ids end
    end

    local dropdown = compact_elements.factory_dropdown
    dropdown.items = factory_names
    dropdown.selected_index = selected_index
    dropdown.set_tag("factory_ids", factory_ids)

    local current_floor = lib.context.get(player, "Floor")  ---@as Floor
    compact_elements.level_label.caption = {"fp.bold_label", {"", {"fp.level"}, " ", current_floor.level}}
    compact_elements.floor_up_button.enabled = (current_floor.level > 1)
    compact_elements.floor_top_button.enabled = (current_floor.level > 1)

    local compact_ingredients = player_table.preferences.compact_ingredients
    compact_elements.ingredient_toggle.toggled = compact_ingredients
    compact_elements.ingredient_toggle.sprite = (compact_ingredients) and "fp_dropup" or "utility/dropdown"
    compact_elements.ingredients_frame.visible = compact_ingredients

    -- [Factory Planner Tweaks] Products list below the ingredients, on its own toggle
    local compact_products = (player_table.preferences.compact_products ~= false)
    compact_elements.product_toggle.toggled = compact_products
    compact_elements.products_frame.visible = compact_products

    local frame_width = compact_elements.compact_frame.style.maximal_width
    local available_space = frame_width - (2*12)  -- 12px padding on both sides
    local column_count = math.max(math.floor(available_space / 40), 1)
    local padding = (available_space - (column_count * 40)) / 2

    ---@param items_frame LuaGuiElement
    ---@param item_category "ingredients" | "products"
    local function build_item_list(items_frame, item_category)
        items_frame.clear()
        items_frame.style.padding = {0, padding}

        local item_frame = items_frame.add{type="frame", style="slot_button_deep_frame"}
        local table_items = item_frame.add{type="table", column_count=column_count, style="filter_slot_table"}

        ---@param index integer
        ---@param proto FPItemPrototype
        ---@param part_amount number
        ---@param byproduct boolean
        local function add_button(index, proto, part_amount, byproduct)
            local flags = {
                cursor = (proto.type ~= "entity"),
                factoriopedia = (lib.get_factoriopedia_proto(proto) ~= nil)
            }

            ---@class ActOnCompactIngredientTags
            ---@field floor_id ObjectID
            ---@field item_index integer
            ---@field item_category "ingredients" | "products"
            ---@field context "compact_dialog"
            ---@field flags GUIActionFlags
            local tags = {mod="fp", on_gui_click="act_on_compact_ingredient", floor_id=current_floor.id,
                item_index=index, item_category=item_category, context="compact_dialog", flags=flags}

            local amount, number_tooltip, secondary_amount = item_views.process_item(player, proto, part_amount, nil)
            if amount == -1 then return end  -- an amount of -1 means it was below the margin of error

            local style = (byproduct) and lib.slot_style(player, "problem") or "fflib_slot_button_default"
            local number_line = (number_tooltip) and {"", "\n", number_tooltip} or ""  ---@type LocalisedString
            local title = (byproduct) and {"fp.tt_title_with_note", proto.localised_name, {"fp.compact_byproduct"}}
                or {"fp.tt_title", proto.localised_name}
            local tooltip = {"", title, number_line}

            local button = table_items.add{type="sprite-button", tags=tags, sprite=proto.sprite, number=amount,
                secondary_number=secondary_amount, style=style, mouse_button_filter={"left-and-right"},
                raise_hover_events=true}
            tooltips[button.index] = tooltip

            item_highlights.register(player, button, proto)
        end

        for index, item in pairs(current_floor[item_category]) do
            if item.proto.special then goto skip_item end
            if item_category == "ingredients" then
                add_button(index, item.proto, item.amount, false)
            elseif current_floor.level == 1 then
                -- What the factory asks for, then any excess as a byproduct (red), as in the main view
                local target = item.required_amount or 0
                local tolerance = math.max(item.amount, target) * MAGIC_NUMBERS.margin_of_error
                if target > tolerance then add_button(index, item.proto, target, false) end
                if item.amount - target > tolerance then add_button(index, item.proto, item.amount - target, true) end
            else
                add_button(index, item.proto, item.amount, false)
            end
            ::skip_item::
        end
    end

    build_item_list(compact_elements.ingredients_frame, "ingredients")
    build_item_list(compact_elements.products_frame, "products")
end

---@param player LuaPlayer
local function refresh_compact_production(player)
    local ui_state = lib.globals.ui_state(player)
    local compact_elements = ui_state.compact_elements

    local floor = lib.context.get(player, "Floor")  ---@as Floor

    local production_table = compact_elements.production_table
    production_table.clear()
    item_highlights.reset_rows(player, "compact_dialog")  -- [Factory Planner Tweaks]

    -- [Factory Planner Tweaks] With dropdowns, the Display preferences apply as in the main view: tree lines in
    -- front of the recipes (or depth shading), stacked collapsed subfloors, totals only, and the row spotlight
    local compact_preferences = lib.globals.preferences(player)
    local dropdowns = compact_preferences.fold_out_subfloors
    local framed = dropdowns and compact_preferences.subfloor_frames ~= false
    local shaded = dropdowns and compact_preferences.depth_shading ~= false and not framed
    local celled = shaded or framed
    local stacked_rows = dropdowns and compact_preferences.stacked_subfloors ~= false
    local sum_only = dropdowns and compact_preferences.collapsed_sum_only ~= false
    local line_inset = math.max(lib.globals.indent_width(player), 8)
    production_table.style = (celled) and "fp_table_production_shaded" or "fp_table_production"
    production_table.style.horizontal_spacing = (celled) and 0 or 12
    production_table.style.vertical_spacing = (celled) and 0 or 8
    production_table.style.padding = {4, 0}

    -- Available columns for items only, as recipe and machines can't be 'compressed'
    local frame_width = compact_elements.compact_frame.style.maximal_width
    local entries = lib.globals.visible_lines(player, floor)
    local available_columns = determine_available_columns(entries, frame_width)
    if available_columns < 2 then available_columns = 2 end  -- fix for too many modules or too high of a GUI scale
    local column_counts = determine_column_counts(entries, available_columns)
    -- [Factory Planner Tweaks] With dropdowns, items stay on one line instead of wrapping; a too narrow
    -- window is fixed with the compact dialog width preference
    if compact_preferences.fold_out_subfloors then column_counts = {products=99, ingredients=99} end

    ---@class CompactMetadata
    ---@field player LuaPlayer
    ---@field parent LuaGuiElement
    ---@field column_counts CompactColumnCounts
    ---@field tooltips table
    local metadata = {
        player = player,
        parent = production_table,
        column_counts = column_counts,
        tooltips = ui_state.tooltips.compact_dialog,
        tiny_threshold = lib.globals.preferences(player).tiny_amount_threshold or 0  -- [Factory Planner Tweaks]
    }

    local column_cells = {}  ---@type table<integer, {outer: LuaGuiElement, flow: LuaGuiElement, lines: integer}[]>
    for _, entry in ipairs(entries) do -- build the individual lines
        local line, data, indent = entry.line, entry.data, entry.indent
        local relevant_line = (line.class == "Floor") and line.first or line  ---@cast relevant_line Line
        -- Lines that produce nothing have nothing to build, so they are left out entirely
        if relevant_line:get_status() ~= nil then goto skip_line end

        local shade = (shaded) and ("fp_frame_depth_" .. math.min(indent, 5)) or "fp_frame_depth_0"
        local stacked = stacked_rows and celled and line.class == "Floor" and data.class == "Floor"
        local row = {cells={}, styles={}, arrow=nil}
        local column = 0
        -- A table cell: a plain flow, or a frame stack (background, tree lines, padded cell) around one
        ---@param direction "horizontal" | "vertical"
        ---@param lined boolean? the recipe cell, which carries the tree lines
        ---@return LuaGuiElement container
        ---@return LuaGuiElement flow
        local function add_cell(direction, lined)
            if not celled then
                local flow = production_table.add{type="flow", direction=direction}
                return flow, flow
            end
            column = column + 1
            local outer = production_table.add{type="frame", style=shade}
            outer.style.horizontally_stretchable = false
            local light = outer.add{type="frame", style="fp_frame_light"}  -- lit by the row spotlight
            local holder = light
            if lined and framed then
                for _ = 1, indent do
                    holder = holder.add{type="frame", style="fp_frame_enclose_1"}
                    holder.style.left_padding = line_inset
                end
            end
            local inner = holder.add{type="frame", style=(stacked) and "fp_frame_cell_stacked" or "fp_frame_cell"}
            inner.style.vertical_align = "center"
            table.insert(row.cells, light); table.insert(row.styles, "fp_frame_light")
            local flow = inner.add{type="flow", direction=direction}
            -- Every cell of a column gets the column's widest width, so the backgrounds line up
            column_cells[column] = column_cells[column] or {}
            table.insert(column_cells[column], {outer=outer, flow=flow, lines=(lined and framed) and indent or 0})
            return outer, flow
        end

        -- Recipe, Checkmark and subfloor dropdown toggle
        local _, recipe_flow = add_cell("horizontal", true)
        recipe_flow.style.vertical_align = "center"
        if not framed then recipe_flow.style.left_margin = indent * lib.globals.indent_width(player) end
        -- The defining line of a folded out subfloor shares its checkmark with the subfloor row
        local defining_line = (indent > 0 and line.previous == nil)
        if defining_line then
            local spacer = recipe_flow.add{type="empty-widget"}
            spacer.style.width = 24  -- checkbox width plus margin
        else
            add_checkmark_button(recipe_flow, line, relevant_line)
        end

        if not dropdowns then
            -- Original layout: no toggle, no spacer
        elseif line.class == "Floor" then
            local expanded = lib.globals.is_subfloor_expanded(player, line)
            local toggle = recipe_flow.add{type="sprite-button", style="fp_sprite-button_move",
                tags={mod="fp", on_gui_click="toggle_compact_subfloor_dropdown", floor_id=line.id},
                sprite=(expanded) and "fp_arrow_down" or "fp_arrow_right",
                tooltip={(expanded) and "fp.collapse_subfloor" or "fp.expand_subfloor",
                    lib.globals.count_subfloor_recipes(line)},
                mouse_button_filter={"left", "right"}}
            toggle.style.size = {18, 18}
            toggle.style.padding = 1
        else
            local spacer = recipe_flow.add{type="empty-widget"}
            spacer.style.width = 18
        end

        add_recipe_button(recipe_flow, line, relevant_line, metadata)
        -- Producer arrow, shown while one of this row's products is hovered as an ingredient
        local arrow = recipe_flow.add{type="sprite", sprite=""}
        arrow.style.size = 16
        arrow.style.stretch_image_to_widget_size = true
        row.arrow = arrow

        -- Machine and Beacon
        local _, machines_cell = add_cell("horizontal")
        machines_cell.style.vertical_align = "center"
        local machines_flow = machines_cell.add{type="flow", direction="vertical"}
        if sum_only and data.class == "Floor" then
            -- The whole subfloor's machines, and how many recipes it holds, like the main view
            local amount = data.machine_amount
            if amount > 0 then
                machines_flow.add{type="sprite-button", sprite="fp_generic_assembler", style="fflib_slot_button_disabled",
                    number=amount, tooltip={"fp.subfloor_machine_amount", amount, {"fp.pl_machine", amount}}}
            end
            local hidden = lib.globals.count_subfloor_recipes(data) - 1
            if stacked_rows and hidden > 0 then
                local rows_label = machines_cell.add{type="label", name="fp_hidden_rows",
                    caption={"fp.subfloor_hidden_rows", hidden}}
                rows_label.style.font_color = {0.6, 0.6, 0.6}
                rows_label.style.left_margin = 4
            end
        elseif dropdowns and data.class == "Floor" then
            -- The visible recipe's own machine and beacon, then Σ of the machines nested below, matching
            -- the main view's column order
            add_machine_flow(machines_flow, data.first, metadata)
            add_beacon_flow(machines_flow, data.first, metadata)
            local nested = lib.globals.nested_machine_amount(data)
            if nested > 0 then
                local label = machines_cell.add{type="label", caption="Σ"}
                label.style.font_color = {0.6, 0.6, 0.6}
                label.style.left_margin = 4
                machines_cell.add{type="sprite-button", sprite="fp_generic_assembler", style="fflib_slot_button_disabled",
                    number=nested, tooltip={"fp.subfloor_nested_machine_amount", nested, {"fp.pl_machine", nested}}}
            end
        else
            add_machine_flow(machines_flow, data, metadata)
            add_beacon_flow(machines_flow, data, metadata)
        end

        -- Products and Ingredients
        local data_relevant = (data.class == "Floor") and data.first or data  ---@cast data_relevant Line
        for _, category in ipairs{"products", "ingredients"} do
            if celled then
                local _, items_flow = add_cell("vertical")  -- the item table goes into the cell's flow
                metadata.parent = items_flow
            else
                metadata.parent = production_table
            end
            add_item_flow(data, data_relevant, category, metadata)
        end
        metadata.parent = production_table

        if celled then
            add_cell("horizontal")  -- stretches over the remaining width
        else
            production_table.add{type="empty-widget", style="fflib_horizontal_pusher"}
        end

        row.products = item_highlights.row_keys(data, "products")
        row.ingredients = item_highlights.row_keys(data, "ingredients")
        item_highlights.register_row(player, "compact_dialog", row)

        ::skip_line::
    end

    -- [Factory Planner Tweaks] Equal widths per column; the last (filler) column takes what's left
    local last_column = #column_cells
    for index, cells in pairs(column_cells) do
        if index < last_column then
            local width = 0
            for _, cell in ipairs(cells) do
                width = math.max(width, lib.globals.estimate_width(cell.flow) + 12 + cell.lines * line_inset)
            end
            for _, cell in ipairs(cells) do cell.outer.style.width = width end
        else
            for _, cell in ipairs(cells) do cell.outer.style.horizontally_stretchable = true end
        end
    end
end

---@param player LuaPlayer
local function refresh_compact_factory(player)
    local factory = lib.context.get(player, "Factory")  ---@as Factory?
    if not factory or not factory.valid then return end

    local ui_state = lib.globals.ui_state(player)
    ui_state.tooltips.compact_dialog = {}
    item_highlights.reset(player, "compact_dialog")

    refresh_compact_header(player, factory)
    refresh_compact_production(player)
end

---@param player LuaPlayer
local function build_compact_factory(player)
    local ui_state = lib.globals.ui_state(player)
    local compact_elements = ui_state.compact_elements
    local content_flow = compact_elements.content_flow

    -- Header frame
    local subheader = content_flow.add{type="frame", direction="vertical", style="inside_deep_frame"}
    subheader.style.padding = 4

    -- View state
    local container_views = subheader.add{type="flow", direction="horizontal"}
    container_views.style.padding = {4, 4, 0, 0}
    container_views.add{type="empty-widget", style="fflib_horizontal_pusher"}

    local flow_views = container_views.add{type="flow", direction="horizontal"}
    compact_elements["views_flow"] = flow_views

    local line = subheader.add{type="line", direction="horizontal"}
    line.style.padding = {2, 0, 6, 0}

    -- Flow navigation
    local flow_navigation = subheader.add{type="flow", direction="horizontal"}
    flow_navigation.style.vertical_align = "center"
    flow_navigation.style.margin = 4

    -- This is necessary to work around scrolling/squashing issues
    local width, _ = get_compact_frame_dimensions(player)
    flow_navigation.style.width = math.max(width - 40, 0)  -- [Factory Planner Tweaks] never negative

    local dropdown_factory = flow_navigation.add{type="drop-down", style="fp_drop-down_slim",
        tags={mod="fp", on_gui_selection_state_changed="select_compact_factory"}}
    dropdown_factory.style.horizontally_squashable = true
    compact_elements["factory_dropdown"] = dropdown_factory

    local label_level = flow_navigation.add{type="label"}
    label_level.style.margin = {0, 6}
    compact_elements["level_label"] = label_level

    ---@class ChangeCompactFloorTags
    ---@field destination FloorDestination
    local up_tags = {mod="fp", on_gui_click="change_compact_floor", destination="up"}
    local button_floor_up = flow_navigation.add{type="sprite-button", tags=up_tags, sprite="fp_arrow_line_up",
        tooltip={"fp.floor_up_tt"}, style="fp_sprite-button_rounded_icon", mouse_button_filter={"left"}}
    compact_elements["floor_up_button"] = button_floor_up

    local top_tags = {mod="fp", on_gui_click="change_compact_floor", destination="top"}  ---@type ChangeCompactFloorTags
    local button_floor_top = flow_navigation.add{type="sprite-button", tags=top_tags, sprite="fp_arrow_line_bar_up",
        tooltip={"fp.floor_top_tt"}, style="fp_sprite-button_rounded_icon", mouse_button_filter={"left"}}
    button_floor_top.style.padding = {3, 2, 1, 2}
    compact_elements["floor_top_button"] = button_floor_top

    flow_navigation.add{type="empty-widget", style="fflib_horizontal_pusher"}

    local button_ingredients = flow_navigation.add{type="sprite-button", auto_toggle=true,
        tooltip={"fp.compact_toggle_ingredients"}, tags={mod="fp", on_gui_click="toggle_compact_ingredients"},
        style="fp_sprite-button_rounded_icon", mouse_button_filter={"left"}}
    button_ingredients.style.padding = 0
    button_ingredients.style.left_margin = 8
    compact_elements["ingredient_toggle"] = button_ingredients

    -- [Factory Planner Tweaks] Products toggle
    local button_products = flow_navigation.add{type="sprite-button", auto_toggle=true, sprite="utility/export_slot",
        tooltip={"fp.compact_toggle_products"}, tags={mod="fp", on_gui_click="toggle_compact_products"},
        style="fp_sprite-button_rounded_icon", mouse_button_filter={"left"}}
    button_products.style.padding = 2
    button_products.style.left_margin = 4
    compact_elements["product_toggle"] = button_products

    -- Ingredients frame
    local ingredients_frame = content_flow.add{type="frame", direction="vertical",
        style="inside_deep_frame"}
    compact_elements["ingredients_frame"] = ingredients_frame

    -- [Factory Planner Tweaks] Products frame, below the ingredients
    local products_frame = content_flow.add{type="frame", direction="vertical", style="inside_deep_frame"}
    compact_elements["products_frame"] = products_frame

    -- Production table
    local production_frame = content_flow.add{type="frame", direction="vertical",
        style="inside_deep_frame"}
    local scroll_pane_production = production_frame.add{type="scroll-pane",
        style="fflib_naked_scroll_pane_no_padding"}
    scroll_pane_production.horizontal_scroll_policy = "never"
    scroll_pane_production.style.horizontally_stretchable = true
    scroll_pane_production.style.extra_right_padding_when_activated = -8

    local table_production = scroll_pane_production.add{type="table", column_count=5, style="fp_table_production"}
    table_production.vertical_centering = false
    table_production.style.horizontal_spacing = 12
    table_production.style.vertical_spacing = 8
    table_production.style.padding = {4, 0}
    compact_elements["production_table"] = table_production

    refresh_compact_factory(player)
end

---@param player any
---@param destination FloorDestination
local function change_floor(player, destination)
    if lib.context.ascend_floors(player, destination) then
        refresh_compact_factory(player)
    end
end

---@param player LuaPlayer
---@param tags ActOnCompactIngredientTags
---@param action string
local function handle_ingredient_click(player, tags, action)
    local floor = OBJECT_INDEX[tags.floor_id]  ---@as Floor
    local item = floor[tags.item_category or "ingredients"][tags.item_index]  ---@as SimpleItem

    if action == "pipette" then
        lib.cursor.pipette_item(player, item.proto)

    elseif action == "filter_entity" then
        lib.cursor.filter_entity(player, item.proto)

    elseif action == "put_into_combinator" then
        lib.cursor.put_into_combinator(player, item.proto, item.amount)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, item.proto, action)
    end
end

---@param player LuaPlayer
---@param tags ActOnCompactRecipeTags
---@param action string
local function handle_recipe_click(player, tags, action)
    local line = OBJECT_INDEX[tags.line_id]  ---@as LineObject
    local relevant_line = (line.class == "Floor") and line.first or line

    if action == "toggle_dropdown" then
        local floor = line  ---@as Floor
        lib.globals.set_subfloor_expanded(player, floor, not lib.globals.is_subfloor_expanded(player, floor))
        refresh_compact_production(player)
    elseif action == "open_subfloor" or action == "enter_subfloor" then
        lib.context.set(player, line--[[@as Floor]])
        refresh_compact_factory(player)
    elseif action == "factoriopedia" or action == "prototype_explorer" then
        local proto = relevant_line--[[@as Line]].recipe.proto  ---@as FPRecipePrototype
        lib.open_prototype_gui(player, proto, action)
    end
end

---@param player LuaPlayer
---@param tags ActOnCompactModuleTags
---@param action string
local function handle_module_click(player, tags, action)
    local module = OBJECT_INDEX[tags.module_id]  ---@as Module

    if action == "pipette" then
        player.pipette(prototypes.item[module.proto.name], module.quality_proto.name, true)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, module.proto, action)
    end
end

---@param player LuaPlayer
---@param tags ActOnCompactMachineTags
---@param action string
local function handle_machine_click(player, tags, action)
    local line = OBJECT_INDEX[tags.line_id]  ---@as Line
    -- We don't need to care about relevant lines here because this only gets called on lines without subfloor

    if action == "pipette" then
        lib.cursor.set_entity(player, line, line.machine)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, line.machine.proto, action)
    end
end

---@param player LuaPlayer
---@param tags ActOnCompactBeaconTags
---@param action string
local function handle_beacon_click(player, tags, action)
    local line = OBJECT_INDEX[tags.line_id]  ---@as Line
    ---@cast line.beacon -nil
    -- We don't need to care about relevant lines here because this only gets called on lines without subfloor

    if action == "pipette" then
        lib.cursor.set_entity(player, line, line.beacon)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, line.beacon.proto, action)
    end
end

---@param player LuaPlayer
---@param tags ActOnCompactItemTags | ActOnCompactFuelTags
---@param action string
local function handle_item_click(player, tags, action)
    local item  ---@type SimpleItem | Fuel
    local amount  ---@type number
    if tags.fuel_id then  ---@cast tags ActOnCompactFuelTags
        item = OBJECT_INDEX[tags.fuel_id]  ---@as Fuel
        amount = item.amount
        ---@cast item.proto FPFuelPrototype
    else  ---@cast tags ActOnCompactItemTags
        local line = OBJECT_INDEX[tags.line_id]  ---@as LineObject
        local item_list = (tags.flags.catalyst) and line--[[@as Line]].recipe.catalysts or line
        item = item_list[tags.item_category]--[[@cast -nil]][tags.item_index]  ---@as SimpleItem
        if tags.flags.catalyst then
            amount = item.amount * line--[[@as Line]].production_ratio
        elseif tags.flags.target then
            amount = item.target_amount or 0
        else
            amount = item:get_remaining_amount()
        end
        ---@cast item.proto FPItemPrototype
    end

    if action == "pipette" then
        lib.cursor.pipette_item(player, item.proto)

    elseif action == "filter_entity" then
        lib.cursor.filter_entity(player, item.proto)

    elseif action == "put_into_combinator" then
        lib.cursor.put_into_combinator(player, item.proto, amount)

    elseif action == "factoriopedia" or action == "prototype_explorer" then
        lib.open_prototype_gui(player, item.proto, action)
    end
end

-- ** EVENTS **
local factory_listeners = {}  ---@type ListenerDefinitions

---@param flags GUIActionFlags
---@return boolean?
local function has_subfloor(flags)
    return flags.subfloor
end

-- [Factory Planner Tweaks] A subfloor row in dropdown mode (left-click folds it)
---@param flags GUIActionFlags
---@return boolean?
local function has_dropdown(flags)
    return flags.subfloor and flags.dropdown
end

-- [Factory Planner Tweaks] A subfloor row without dropdowns (left-click opens it)
---@param flags GUIActionFlags
---@return boolean?
local function opens_subfloor_on_click(flags)
    return flags.subfloor and not flags.dropdown
end

factory_listeners.gui = {
    on_gui_selection_state_changed = {
        {
            name = "select_compact_factory",
            handler = function(player, tags, event)
                ---@cast event EventData.on_gui_selection_state_changed
                local factory = OBJECT_INDEX[tags.factory_ids[event.element.selected_index]]  ---@as Factory?
                if not factory or not factory.valid then return end

                lib.context.set(player, factory)
                lib.gui.run_refresh(player, "all")
                refresh_compact_factory(player)
            end
        }
    },
    on_gui_click = {
        {
            name = "toggle_compact_subfloor_dropdown",
            handler = function(player, tags, event)
                local floor = OBJECT_INDEX[tags.floor_id]  ---@as Floor?
                if not floor then return end
                local recursive = (event.button == defines.mouse_button_type.right)
                lib.globals.set_subfloor_expanded(player, floor, not lib.globals.is_subfloor_expanded(player, floor), recursive)
                refresh_compact_production(player)
            end
        },
        {
            name = "change_compact_floor",
            handler = function(player, tags, _)
                ---@cast tags ChangeCompactFloorTags
                change_floor(player, tags.destination)
            end
        },
        {
            name = "toggle_compact_ingredients",
            handler = function(player, _, _)
                local preferences = lib.globals.preferences(player)
                preferences.compact_ingredients = not preferences.compact_ingredients

                local compact_elements = lib.globals.ui_state(player).compact_elements
                local sprite = (preferences.compact_ingredients) and "fp_dropup" or "utility/dropdown"
                compact_elements.ingredient_toggle.sprite = sprite
                compact_elements.ingredients_frame.visible = preferences.compact_ingredients
            end
        },
        {  -- [Factory Planner Tweaks]
            name = "toggle_compact_products",
            handler = function(player, _, _)
                local preferences = lib.globals.preferences(player)
                preferences.compact_products = (preferences.compact_products == false)

                local compact_elements = lib.globals.ui_state(player).compact_elements
                compact_elements.product_toggle.toggled = preferences.compact_products
                compact_elements.products_frame.visible = preferences.compact_products
            end
        },
        {
            name = "act_on_compact_ingredient",
            actions_table = {
                filter_entity = {shortcut="left", core=true, enable=lib.actions.can_filter_entity},
                pipette = {input="pipette", enable=lib.actions.can_pipette},
                put_into_combinator = {input="put_into_combinator", enable=lib.actions.can_put_into_combinator},
                factoriopedia = {shortcut="alt-left", enable=lib.actions.can_open_factoriopedia},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_ingredient_click
        },
        {
            name = "act_on_compact_recipe",
            actions_table = {
                open_subfloor = {shortcut="left", show=opens_subfloor_on_click},
                toggle_dropdown = {shortcut="left", show=has_dropdown},
                enter_subfloor = {show=has_dropdown},
                factoriopedia = {shortcut="alt-left", enable=lib.actions.can_open_factoriopedia},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_recipe_click
        },
        {
            name = "act_on_compact_module",
            actions_table = {
                pipette = {input="pipette"},
                factoriopedia = {shortcut="alt-left"},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_module_click
        },
        {
            name = "act_on_compact_machine",
            actions_table = {
                pipette = {input="pipette", enable=lib.actions.can_pipette},
                factoriopedia = {shortcut="alt-left"},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_machine_click
        },
        {
            name = "act_on_compact_beacon",
            actions_table = {
                pipette = {input="pipette", enable=lib.actions.can_pipette},
                factoriopedia = {shortcut="alt-left"},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_beacon_click
        },
        {
            name = "act_on_compact_item",
            actions_table = {
                filter_entity = {shortcut="left", core=true, enable=lib.actions.can_filter_entity},
                pipette = {input="pipette", enable=lib.actions.can_pipette},
                put_into_combinator = {input="put_into_combinator", enable=lib.actions.can_put_into_combinator},
                factoriopedia = {shortcut="alt-left", enable=lib.actions.can_open_factoriopedia},
                prototype_explorer = {show=lib.actions.show_prototype_explorer}
            },
            handler = handle_item_click
        }
    },
    on_gui_checked_state_changed = {
        {
            name = "checkmark_compact_line",
            handler = function(player, tags, _)
                ---@cast tags CheckmarkCompactLineTags
                local line = OBJECT_INDEX[tags.line_id]  ---@as LineObject
                local relevant_line = (line.class == "Floor") and line.first or line
                relevant_line.done = not relevant_line.done
                refresh_compact_factory(player)
            end
        }
    }
}  ---@as GUIListenerDefinition

factory_listeners.player = {
    fp_up_floor = function(player, _)
        if compact_dialog.is_in_focus(player) then change_floor(player, "up") end
    end,
    fp_top_floor = function(player, _)
        if compact_dialog.is_in_focus(player) then change_floor(player, "top") end
    end,

    build_gui_element = function(player, event)
        ---@cast event BuildGUIElementEventData
        if event.trigger == "compact_factory" then
            build_compact_factory(player)
        end
    end,
    refresh_gui_element = function(player, event)
        ---@cast event RefreshGUIElementEventData
        if event.trigger == "compact_factory" then
            refresh_compact_factory(player)
        end
    end
}



-- ** TOP LEVEL **
compact_dialog = {}

---@param player LuaPlayer
---@param default_visibility boolean
---@return LuaGuiElement
function compact_dialog.rebuild(player, default_visibility)
    local ui_state = lib.globals.ui_state(player)

    local interface_visible = default_visibility
    local compact_frame = ui_state.compact_elements.compact_frame
    -- Delete the existing interface if there is one
    if compact_frame ~= nil then
        if compact_frame.valid then
            interface_visible = compact_frame.visible
            compact_frame.destroy()
        end

        ui_state.compact_elements = {}  -- reset all compact element references
    end

    local frame_compact_dialog = player.gui.screen.add{type="frame", direction="vertical",
        visible=interface_visible, name="fp_frame_compact_dialog"}
    ui_state.compact_elements["compact_frame"] = frame_compact_dialog

    local width, maximal_height = get_compact_frame_dimensions(player)
    frame_compact_dialog.style.width = width
    frame_compact_dialog.style.maximal_height = maximal_height
    set_compact_frame_location(player, frame_compact_dialog)

    -- Title bar
    local flow_title_bar = frame_compact_dialog.add{type="flow", direction="horizontal", style="frame_header_flow",
        tags={mod="fp", on_gui_click="place_compact_dialog"}}
    flow_title_bar.drag_target = frame_compact_dialog

    flow_title_bar.add{type="sprite-button", style="fp_button_frame", toggled=true,
        tags={mod="fp", on_gui_click="switch_to_main_view"}, tooltip={"fp.switch_to_main_view"},
        sprite="fp_pin", mouse_button_filter={"left"}}

    local button_calculator = flow_title_bar.add{type="sprite-button", sprite="fp_calculator",
        tooltip={"fp.open_calculator"}, style="fp_button_frame", mouse_button_filter={"left"},
        tags={mod="fp", on_gui_click="open_calculator_dialog"}}
    button_calculator.style.padding = -3

    flow_title_bar.add{type="empty-widget", style="fflib_titlebar_drag_handle",
        ignored_by_interaction=true}
    flow_title_bar.add{type="label", caption={"mod-name.factoryplanner-tweaks"}, style="fp_label_frame_title",
        ignored_by_interaction=true}
    flow_title_bar.add{type="empty-widget", style="fflib_titlebar_drag_handle",
        ignored_by_interaction=true}

    local button_close = flow_title_bar.add{type="sprite-button", tags={mod="fp", on_gui_click="close_compact_dialog"},
        sprite="utility/close", tooltip={"fp.close_interface"}, style="fp_button_frame", mouse_button_filter={"left"}}
    button_close.style.padding = 1

    local flow_content = frame_compact_dialog.add{type="flow", direction="vertical"}
    flow_content.style.vertical_spacing = 8
    ui_state.compact_elements["content_flow"] = flow_content

    item_views.rebuild_data(player)
    lib.gui.run_build(player, "compact_factory", nil)  -- tells all elements to build themselves
    item_views.rebuild_interface(player)

    return frame_compact_dialog
end

---@param player LuaPlayer
function compact_dialog.toggle(player)
    local frame_compact_dialog = lib.globals.ui_state(player).compact_elements.compact_frame
    -- Doesn't set player.opened so other GUIs like the inventory can be opened when building

    if frame_compact_dialog == nil or not frame_compact_dialog.valid then
        compact_dialog.rebuild(player, true)  -- refreshes on its own
    else
        local new_dialog_visibility = not frame_compact_dialog.visible
        frame_compact_dialog.visible = new_dialog_visibility

        if new_dialog_visibility then refresh_compact_factory(player) end
    end
end

---@param player LuaPlayer
---@return boolean
function compact_dialog.is_in_focus(player)
    local frame_compact_dialog = lib.globals.ui_state(player).compact_elements.compact_frame
    return (frame_compact_dialog ~= nil and frame_compact_dialog.valid and frame_compact_dialog.visible)
end


-- ** EVENTS **
local dialog_listeners = {}  ---@type ListenerDefinitions

dialog_listeners.gui = {
    on_gui_click = {
        {
            name = "switch_to_main_view",
            handler = function(player, _, _)
                lib.globals.ui_state(player).compact_view = false
                compact_dialog.toggle(player)

                main_dialog.toggle(player)
                lib.gui.run_refresh(player, "production")
            end
        },
        {
            name = "close_compact_dialog",
            handler = function(player, _, _)
                compact_dialog.toggle(player)
            end
        },
        {
            name = "place_compact_dialog",
            handler = function(player, _, event)
                ---@cast event EventData.on_gui_click
                if event.button == defines.mouse_button_type.middle then
                    local frame_compact_dialog = lib.globals.ui_state(player).compact_elements.compact_frame
                    set_compact_frame_location(player, frame_compact_dialog)
                end
            end
        }
    }
}  ---@as GUIListenerDefinition

dialog_listeners.player = {
    on_player_display_resolution_changed = function(player, _)
        compact_dialog.rebuild(player, false)
    end,

    on_player_display_scale_changed = function(player, _)
        compact_dialog.rebuild(player, false)
    end,

    on_lua_shortcut = function(player, event)
        ---@cast event EventData.on_lua_shortcut
        if event.prototype_name == "fp_open_interface" and lib.globals.ui_state(player).compact_view then
            compact_dialog.toggle(player)
        end
    end,

    fp_toggle_interface = function(player, _)
        if lib.globals.ui_state(player).compact_view then compact_dialog.toggle(player) end
    end
}

return { factory_listeners, dialog_listeners }
