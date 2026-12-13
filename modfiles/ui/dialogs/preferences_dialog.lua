-- ** LOCAL UTIL **
---@param content_frame LuaGuiElement
---@param box_type string
---@param show_tooltip boolean?
---@return LuaGuiElement
local function add_preference_box(content_frame, box_type, show_tooltip)
    local bordered_frame = content_frame.add{type="frame", direction="vertical", style="fp_frame_bordered_stretch"}
    local title_flow = bordered_frame.add{type="flow", direction="horizontal", name="title_flow"}
    title_flow.style.vertical_align = "center"

    local caption = {"fp.preference_" .. box_type .. "_title"}  ---@type LocalisedString
    if show_tooltip then caption = {"fp.info_label", caption} end
    local tooltip = show_tooltip and {"fp.preference_" .. box_type .. "_title_tt"} or nil
    title_flow.add{type="label", caption=caption, tooltip=tooltip, style="caption_label"}

    return bordered_frame
end

---@param player LuaPlayer
---@param modal_elements table
---@param data_type "belts"
---@param category_id integer?
---@return integer prototype_count
local function refresh_defaults_table(player, modal_elements, data_type, category_id)
    local gui_id = (category_id) and (data_type .. "-" .. category_id) or data_type
    local table_prototypes = modal_elements[gui_id]
    table_prototypes.clear()

    local prototypes = storage.prototypes[data_type]
    if category_id then prototypes = (prototypes[category_id]--[[@as IndexedCategory<FPPrototype>]]).members end
    local default = defaults.get(player, data_type, category_id)

    for prototype_id, prototype in ipairs(prototypes) do
        local selected = (default.proto.id == prototype_id)
        local style = (selected) and "fflib_slot_button_green" or "fflib_slot_button_default"
        local elem_type = (default.quality) and prototype.elem_type .. "-with-quality" or prototype.elem_type
        local quality = (default.quality) and default.quality.name or nil
        local tooltip = {type=elem_type, name=prototype.name, quality=quality}

        ---@class SelectPreferenceTableDefault
        ---@field data_type "belts"
        ---@field prototype_name string
        ---@field category_id integer?
        local tags = {mod="fp", on_gui_click="select_preference_table_default", data_type=data_type,
            prototype_name=prototype.name, category_id=category_id}
        table_prototypes.add{type="sprite-button", tags=tags, sprite=prototype.sprite, style=style,
            elem_tooltip=tooltip, quality=quality, mouse_button_filter={"left"}}
    end

    return #prototypes
end

---@param player LuaPlayer
local function refresh_views_table(player)
    local view_preferences = lib.globals.preferences(player).item_views
    local views_table = lib.globals.modal_elements(player).views_table  ---@as LuaGuiElement
    local view_data = lib.globals.ui_state(player).views_data

    ---@param parent LuaGuiElement
    ---@param index integer
    ---@param direction "up" | "down"
    ---@param enabled boolean
    local function add_move_button(parent, index, direction, enabled)
        ---@class MovePreferencesViewTags
        ---@field index integer
        ---@field direction "up" | "down"
        local tags = {mod="fp", on_gui_click="move_preferences_view", index=index, direction=direction}
        parent.add{type="sprite-button", tags=tags, sprite="fp_arrow_" .. direction,
            enabled=enabled, style="fp_sprite-button_move_small", mouse_button_filter={"left"}}
    end

    local active_view_count = 0
    for _, view_preference in ipairs(view_preferences.views) do
        if view_preference.enabled then active_view_count = active_view_count + 1 end
    end

    views_table.clear()
    for index, view_preference in ipairs(view_preferences.views) do
        local item_view_data = view_data--[[@cast -nil]].views[view_preference.name]

        ---@class TogglePreferencesViewTags
        ---@field name string
        local tags = {mod="fp", on_gui_checked_state_changed="toggle_preference_view", name=view_preference.name}
        local enabled = (active_view_count < 4 or view_preference.enabled) and
            (active_view_count > 1 or not view_preference.enabled) and not item_view_data.unavailable
        views_table.add{type="checkbox", tags=tags, state=view_preference.enabled, enabled=enabled,
            tooltip=item_view_data.unavailable and item_view_data.tooltip or nil}

        local flow_name = views_table.add{type="flow", direction="horizontal"}
        flow_name.add{type="label", caption=item_view_data.caption, tooltip=item_view_data.tooltip}
        flow_name.style.horizontally_stretchable = true

        local flow_move = views_table.add{type="flow", direction="horizontal"}
        flow_move.style.horizontal_spacing = 0
        add_move_button(flow_move, index, "up", (index > 1))
        add_move_button(flow_move, index, "down", (index < #view_preferences.views))
    end
end

---@alias CheckboxPreferenceDataType "general" | "solver" | "production"

---@param preferences PreferencesTable
---@param content_frame LuaGuiElement
---@param data_type CheckboxPreferenceDataType
---@param preference_names string[]
---@return LuaGuiElement
---@param box_type string? title of the box, if it differs from data_type
local function add_checkboxes_box(preferences, content_frame, data_type, preference_names, box_type)
    local preference_box = add_preference_box(content_frame, box_type or data_type)
    local flow_checkboxes = preference_box.add{type="flow", direction="vertical"}
    flow_checkboxes.style.right_padding = 16

    for _, pref_name in ipairs(preference_names) do
        local identifier = data_type .. "_" .. pref_name
        local caption = {"fp.info_label", {"fp.preference_" .. identifier}}
        local tooltip ={"fp.preference_" .. identifier .. "_tt"}

        ---@class TogglePreferenceTags
        ---@field data_type CheckboxPreferenceDataType
        ---@field name string
        local tags = {mod="fp", on_gui_checked_state_changed="toggle_preference", data_type=data_type, name=pref_name}
        flow_checkboxes.add{type="checkbox", tags=tags, state=preferences[pref_name], caption=caption, tooltip=tooltip}
    end

    return preference_box
end

---@param parent_flow LuaGuiElement
---@param name string
---@param items LocalisedString[]
---@param selected_index integer
local function add_dropdown(parent_flow, name, items, selected_index)
    local flow = parent_flow.add{type="flow", direction="horizontal"}
    flow.style.top_margin = 4

    flow.add{type="label", caption={"fp.info_label", {"fp.preference_dropdown_" .. name}},
        tooltip={"fp.preference_dropdown_" .. name .. "_tt"}}
    flow.add{type="empty-widget", style="fflib_horizontal_pusher"}

    ---@class ChoosePreferenceTags
    ---@field name string
    local tags = {mod="fp", on_gui_selection_state_changed="choose_preference", name=name}
    flow.add{type="drop-down", tags=tags, items=items, selected_index=selected_index,
        style="fp_drop-down_slim"}
end

---@param preferences PreferencesTable
---@param content_frame LuaGuiElement
local function add_solver_box(preferences, content_frame)
    local preference_names = {"per_floor_solver", "calculate_emissions"}
    local solver_box = add_checkboxes_box(preferences, content_frame, "solver", preference_names)

    local solver_items, solver_index = {}, nil  ---@type LocalisedString[], integer?
    for index, name in pairs(solver.choices) do
        solver_items[index] = {"fp.solver_" .. name}
        if name == preferences.default_solver then solver_index = index end
    end
    add_dropdown(solver_box, "default_solver", solver_items, solver_index--[[@cast -nil]])
end

---@param preferences PreferencesTable
---@param content_frame LuaGuiElement
local function add_dimensions_box(preferences, content_frame)
    local dimensions_box = add_preference_box(content_frame, "dimensions")

    for _, name in ipairs{"main_width_percentage", "main_height_percentage", "compact_width_percentage"} do
        local options = (name == "compact_width_percentage") and lib.preferences.compact_width_percentages
            or lib.preferences.main_dimension_percentages  ---@as integer[]
        local items, selected_index = {}, nil  ---@type LocalisedString[], integer?
        for index, value in ipairs(options) do
            items[index] = {"", value .. " %"}
            if value == preferences[name] then selected_index = index end
        end
        add_dropdown(dimensions_box, name, items, selected_index--[[@cast -nil]])
    end
end


---@param player LuaPlayer
---@param content_frame LuaGuiElement
---@param modal_elements table
local function add_views_box(player, content_frame, modal_elements)
    local preference_box = add_preference_box(content_frame, "views", true)

    local label = preference_box.add{type="label", caption={"fp.preference_pick_views"}}
    label.style.bottom_margin = 4

    local frame_views = preference_box.add{type="frame", style="deep_frame_in_shallow_frame"}
    local table_views = frame_views.add{type="table", style="table_with_selection", column_count=3}
    modal_elements["views_table"] = table_views

    refresh_views_table(player)
end


---@param player LuaPlayer
---@param content_frame LuaGuiElement
local function add_belts_proto_box(player, content_frame)
    local preferences = lib.globals.preferences(player)

    local modal_elements = lib.globals.modal_elements(player)
    local preference_box = add_preference_box(content_frame, "default_belts", true)

    local frame = preference_box.add{type="frame", direction="horizontal", style="fp_frame_light_slots"}
    modal_elements["belts"] = frame.add{type="table", column_count=6, style="filter_slot_table"}
    refresh_defaults_table(player, modal_elements, "belts", nil)

    local line = preference_box.add{type="line", direction="horizontal"}
    line.style.margin = {4, 0}
    local flow_additional = preference_box.add{type="flow", direction="horizontal"}
    flow_additional.style.margin = {0, 8}
    flow_additional.style.vertical_align = "center"

    local switch_state = (preferences.belts_or_lanes == "belts") and "left" or "right"
    flow_additional.add{type="switch", switch_state=switch_state, tooltip={"fp.preference_belts_or_lanes_tt"},
        tags={mod="fp", on_gui_switch_state_changed="choose_belts_or_lanes"},
        left_label_caption={"fp.pu_belt", 2}, right_label_caption={"fp.pu_lane", 2}}

    flow_additional.add{type="empty-widget", style="fflib_horizontal_pusher"}

    local label_stacks = flow_additional.add{type="label", caption={"fp.preference_belt_stack"}}
    label_stacks.style.right_margin = 8

    local dropdown = flow_additional.add{type="drop-down", items=lib.preferences.belt_stack_options,
        selected_index=preferences.belt_stack, style="fp_drop-down_slim",
        tags={mod="fp", on_gui_selection_state_changed="preferences_choose_belt_stack"}}
    dropdown.style.minimal_width = 0
end

-- [Factory Planner Tweaks] Preferred machines: one slot row per group of machines that overlap in what they
-- can make (e.g. assemblers, foundry, chemical plant). Clicking a machine marks or unmarks it for every recipe
-- type it can make. Categories Factory Planner invents for its own calculations are left out.
local INVENTED_CATEGORIES = {"^impostor", "^purposeful%-spoiling$", "^electricity$", "^boiler%-",
    "^launch%-rocket%-", "^offshore%-pump"}

-- Whether a machine category is one Factory Planner makes up (impostor recipes, power, rockets, ...)
---@param part string
---@return boolean
local function is_invented(part)
    for _, pattern in pairs(INVENTED_CATEGORIES) do
        if string.find(part, pattern) then return true end
    end
    return false
end

-- A readable name for a combined machine category, without the invented parts
---@param name string combined category, e.g. "crafting|crafting-with-fluid"
---@return string caption, empty if only invented categories
local function category_caption(name)
    local parts = {}
    for part in string.gmatch(name, "[^|]+") do
        if not is_invented(part) then
            local words = part:gsub("[-_]", " ")
            table.insert(parts, (words:gsub("^%l", string.upper)))
        end
    end
    return table.concat(parts, ", ")
end

---@class MachineGroup
---@field category_ids integer[]
---@field machines FPMachinePrototype[]

-- Preferred machines rows: machine categories with a choice, grouped when they share a machine
---@return MachineGroup[]
local function machine_groups()
    -- Categories with a choice, linked whenever they share a machine
    local categories, parent = {}, {}
    for category_id, category in ipairs(storage.prototypes.machines) do
        if #category.members >= 2 and category_caption(category.name) ~= "" then
            table.insert(categories, category_id)
            parent[category_id] = category_id
        end
    end
    -- Union-find: the group a category belongs to
    local function root(id)
        while parent[id] ~= id do parent[id] = parent[parent[id]]; id = parent[id] end
        return id
    end
    local first_with = {}  ---@type table<string, integer>
    for _, category_id in ipairs(categories) do
        for _, machine in ipairs(storage.prototypes.machines[category_id].members) do
            local other = first_with[machine.name]
            if other then parent[root(category_id)] = root(other) else first_with[machine.name] = category_id end
        end
    end

    local groups, by_root = {}, {}
    for _, category_id in ipairs(categories) do
        local r = root(category_id)
        local group = by_root[r]
        if not group then
            group = {category_ids = {}, machines = {}, seen = {}}
            by_root[r] = group
            table.insert(groups, group)
        end
        table.insert(group.category_ids, category_id)
        for _, machine in ipairs(storage.prototypes.machines[category_id].members) do
            if not group.seen[machine.name] then
                group.seen[machine.name] = true
                table.insert(group.machines, machine)
            end
        end
    end
    for _, group in ipairs(groups) do group.seen = nil end
    return groups
end

-- Whether the machine works in the category
---@param category_id integer
---@param name string
---@return boolean
local function works_in(category_id, name)
    for _, machine in ipairs(storage.prototypes.machines[category_id].members) do
        if machine.name == name then return true end
    end
    return false
end

-- Redraws one Preferred machines row: green where marked everywhere, yellow where marked only partly
---@param player LuaPlayer
---@param row LuaGuiElement
---@param group MachineGroup
local function refresh_machine_row(player, row, group)
    row.clear()
    -- Where each machine is marked right now, for highlighting and the tooltip
    local marked_in = {}  ---@type table<string, string[]>
    local quality = nil
    for _, category_id in ipairs(group.category_ids) do
        local caption = category_caption(storage.prototypes.machines[category_id].name)
        local default = defaults.get(player, "machines", category_id)
        for name, _ in pairs(default.candidates or {}) do
            local list = marked_in[name] or {}
            table.insert(list, caption)
            marked_in[name] = list
        end
        quality = quality or ((default.quality) and default.quality.name or nil)
    end

    for _, machine in ipairs(group.machines) do
        local list = marked_in[machine.name]
        -- Green: marked for every recipe type it can make. Yellow: only for some of them
        local works = 0
        for _, category_id in ipairs(group.category_ids) do
            if works_in(category_id, machine.name) then works = works + 1 end
        end
        local style = "fflib_slot_button_default"
        local tooltip = nil
        if list then
            local complete = (#list >= works)
            style = complete and "fflib_slot_button_green" or "fflib_slot_button_yellow"
            tooltip = {"", {"fp.preference_default_machines_row_tt", table.concat(list, "\n")},
                complete and "" or {"fp.preference_default_machines_partial"}}
        end
        local elem_type = (quality) and "entity-with-quality" or "entity"
        row.add{type="sprite-button", sprite=machine.sprite, style=style, quality=quality,
            elem_tooltip={type=elem_type, name=machine.name, quality=quality}, tooltip=tooltip,
            tags={mod="fp", on_gui_click="select_preference_machine_default", machine_name=machine.name,
                category_ids=group.category_ids}, mouse_button_filter={"left"}}
    end
end

-- The Preferred machines box, one slot row per machine group
---@param player LuaPlayer
---@param content_frame LuaGuiElement
local function add_machines_proto_box(player, content_frame)
    local groups = machine_groups()
    if #groups == 0 then return end
    local modal_elements = lib.globals.modal_elements(player)
    local preference_box = add_preference_box(content_frame, "default_machines", true)

    local scroll = preference_box.add{type="scroll-pane", direction="vertical", style="fflib_naked_scroll_pane_no_padding"}
    scroll.style.maximal_height = 320
    local rows = scroll.add{type="flow", direction="vertical"}
    rows.style.vertical_spacing = 4
    modal_elements["machine_rows"] = {}
    for index, group in ipairs(groups) do
        local frame = rows.add{type="frame", direction="horizontal", style="fp_frame_light_slots"}
        local row = frame.add{type="table", column_count=6, style="filter_slot_table"}
        modal_elements["machine_rows"][index] = row
        refresh_machine_row(player, row, group)
    end
end

-- Click on a Preferred machines slot
---@param player LuaPlayer
---@param tags {machine_name: string, category_ids: integer[]}
local function handle_machine_default_change(player, tags, _)
    -- Click marks or unmarks the machine in every machine category it works in. Categories without a marked
    -- machine keep using their normal default. With several marked, new recipes get the one needing the
    -- fewest buildings, then the least power.
    -- A machine marked for only some of its recipe types gets marked for all of them first
    local name = tags.machine_name
    local categories, marked = {}, true
    for _, category_id in pairs(tags.category_ids) do
        if works_in(category_id, name) then
            table.insert(categories, category_id)
            local candidates = defaults.get(player, "machines", category_id).candidates
            if not (candidates and candidates[name]) then marked = false end
        end
    end

    for _, category_id in ipairs(categories) do
        local default = defaults.get(player, "machines", category_id)
        local set = default.candidates or {}
        set[name] = (not marked) or nil
        if next(set) then
            default.candidates = set
            default.user_set = true
            -- Start new recipes on the fastest marked machine
            local members = storage.prototypes.machines[category_id].members
            for index = #members, 1, -1 do
                if set[members[index].name] then default.proto = members[index]; break end
            end
        else
            default.candidates = nil
        end
    end

    local modal_elements = lib.globals.modal_elements(player)
    for index, group in ipairs(machine_groups()) do
        local row = (modal_elements["machine_rows"] or {})[index]
        if row and row.valid then refresh_machine_row(player, row, group) end
    end
    lib.preferences.refresh_after_change(player, "prototype_default")
end

---@alias ProtoPreferenceDataType "pumps" | "silos" | "wagons"

---@param player LuaPlayer
---@param content_frame LuaGuiElement
---@param data_type ProtoPreferenceDataType
---@param category_id string?
---@param filter_type "pump" | "rocket-silo" | "cargo-wagon" | "fluid-wagon"
local function add_default_proto_box(player, content_frame, data_type, category_id, filter_type)
    local default = defaults.get_optional(player, data_type, category_id)
    local type_name = (category_id or data_type:sub(1, -2)):gsub("-", "_")

    local flow = content_frame.add{type="flow", direction="horizontal"}
    flow.style.vertical_align = "center"
    flow.style.horizontal_spacing = 8

    ---@class SelectPreferenceBoxDefaultTags
    ---@field data_type ProtoPreferenceDataType
    ---@field category_id string?
    local tags = {mod="fp", on_gui_elem_changed="select_preference_box_default", data_type=data_type,
        category_id=category_id}
    local filter = (data_type == "silos") and lib.gui.compile_elem_filter("silos")
        or {{filter="type", type=filter_type}, {filter="hidden", invert=true, mode="and"}}
    local button_module = flow.add{type="choose-elem-button", tags=tags--[[@as Tags]], elem_type="entity-with-quality",
        elem_filters=filter, style="fp_sprite-button_inset", mouse_button_filter={"left"}, enabled=(default ~= nil)}

    if default then
        button_module.elem_value = defaults.get_as_elem_value(player, data_type, category_id)
    else
        button_module.tooltip = {"fp.preference_no_default_prototype", {"fp.pl_" .. type_name, 2}}
    end
    flow.add{type="label", caption={"fp.pu_" .. type_name, 1}, enabled=(default ~= nil),
        tooltip=button_module.tooltip}
end

---@param modal_elements table
local function add_export_box(modal_elements)
    modal_elements.titlebar_flow.visible = true
    local export_toggle_button = modal_elements.titlebar_flow.add{type="sprite-button", sprite="fp_export",
        tooltip={"fp.preferences_export_tt"}, tags={mod="fp", on_gui_click="preferences_toggle_export"},
        style="fp_button_frame", auto_toggle=true, mouse_button_filter={"left"}}
    modal_elements.export_toggle_button = export_toggle_button

    local export_content_frame = modal_elements.auxiliary_flow.add{type="frame",
        direction="vertical", style="inside_shallow_frame"}
    export_content_frame.style.top_margin = 8
    export_content_frame.style.padding = 12
    export_content_frame.visible = false
    modal_elements.export_content_frame = export_content_frame

    local export_flow = export_content_frame.add{type="flow", direction="horizontal"}
    export_flow.style.horizontal_spacing = 16
    export_flow.style.vertical_align = "center"

    export_flow.add{type="label", caption={"fp.preferences_export_string"}, tooltip={"fp.preferences_export_string_tt"}}
    local export_textfield = export_flow.add{type="textfield"}
    export_textfield.style.width = 0  -- needs to be set to 0 so stretching works
    export_textfield.style.horizontally_stretchable = true
    modal_elements.export_textfield = export_textfield

    export_flow.add{type="button", caption={"fp.export"}, style="fp_button_green", mouse_button_filter={"left"},
        tags={mod="fp", on_gui_click="preferences_export"}}
    export_flow.add{type="button", caption={"fp.import"}, style="fp_button_green", mouse_button_filter={"left"},
        tags={mod="fp", on_gui_click="preferences_import"}}

    local export_label = modal_elements.export_content_frame.add{type="label", caption=""}
    export_label.style.top_margin = 8
    export_label.style.single_line = false
    export_label.visible = false
    modal_elements.export_label = export_label
end

---@param player LuaPlayer
---@param tags TogglePreferenceTags
---@param event EventData.on_gui_checked_state_changed
local function handle_checkbox_preference_change(player, tags, event)
    local preference_name = tags.name
    lib.globals.preferences(player)[preference_name] = event.element.state

    if preference_name == "show_gui_button" then
        lib.preferences.refresh_after_change(player, "mod_gui")

    elseif preference_name == "skip_factory_naming" or preference_name == "attach_factory_products"
            or preference_name == "factory_done_column" then  -- [Factory Planner Tweaks] factory_done_column
        lib.gui.run_refresh(player, "factory_list")

    elseif preference_name == "per_floor_solver" then
        lib.gui.run_refresh(player, "production_box")

    elseif preference_name == "experimental_graph_view" or preference_name == "depth_shading"
            or preference_name == "ceil_machine_counts" then
        lib.gui.run_refresh(player, "production")
        if preference_name ~= "experimental_graph_view" and lib.globals.ui_state(player).compact_view then
            lib.gui.run_refresh(player, "compact_factory")
        end

    elseif lib.preferences.display_preferences[preference_name] then  -- [Factory Planner Tweaks] Display tab
        lib.gui.run_refresh(player, "all")
        if lib.globals.ui_state(player).compact_view then lib.gui.run_refresh(player, "compact_factory") end

    elseif preference_name == "auto_default_machines" then
        -- Turning it on starts fresh: every category picks automatically until set again
        if event.element.state then defaults.clear_user_set_machines(player) end

    elseif preference_name == "calculate_emissions" then
        lib.preferences.refresh_after_change(player, "solver_config")

    elseif tags.data_type == "production" then
        lib.gui.run_refresh(player, "production")
    end
end

---@param player LuaPlayer
---@param tags ChoosePreferenceTags
---@param event EventData.on_gui_selection_state_changed
local function handle_dropdown_preference_change(player, tags, event)
    local selected_index = event.element.selected_index  ---@as integer
    local preferences = lib.globals.preferences(player)

    if tags.name == "default_solver" then
        preferences.default_solver = solver.choices[selected_index]
    elseif tags.name == "main_width_percentage" or tags.name == "main_height_percentage" then
        preferences[tags.name] = lib.preferences.main_dimension_percentages[selected_index]
        lib.preferences.refresh_after_change(player, "main_dimensions")
        lib.gui.open_dialog(player, {dialog="preferences"})
    elseif tags.name == "dropdown_default_state" then  -- [Factory Planner Tweaks]
        preferences.dropdown_default_state = lib.preferences.dropdown_default_states[selected_index]
    elseif tags.name == "tiny_amount_threshold" then  -- [Factory Planner Tweaks]
        preferences.tiny_amount_threshold = lib.preferences.tiny_amount_thresholds[selected_index]
        lib.gui.run_refresh(player, "all")
        if lib.globals.ui_state(player).compact_view then lib.gui.run_refresh(player, "compact_factory") end
    elseif tags.name == "indent_width" then  -- [Factory Planner Tweaks]
        preferences.indent_width = lib.preferences.indent_widths[selected_index]
        lib.gui.run_refresh(player, "production")
    elseif tags.name == "compact_width_percentage" then
        preferences.compact_width_percentage = lib.preferences.compact_width_percentages[selected_index]
        lib.preferences.refresh_after_change(player, "compact_dimensions")
    end
end

---@param player LuaPlayer
---@param tags TogglePreferencesViewTags
local function handle_view_toggle(player, tags, _)
    local view_preferences = lib.globals.preferences(player).item_views
    for _, view_preference in ipairs(view_preferences.views) do
        if view_preference.name == tags.name then
            view_preference.enabled = not view_preference.enabled
            break
        end
    end

    lib.preferences.refresh_after_change(player, "edit_views")
    refresh_views_table(player)
end

---@param player LuaPlayer
---@param tags MovePreferencesViewTags
local function handle_view_move(player, tags, _)
    local view_preferences = lib.globals.preferences(player).item_views
    local view_preference = table.remove(view_preferences.views, tags.index)
    local new_index = (tags.direction == "up") and (tags.index-1) or (tags.index+1)
    table.insert(view_preferences.views, new_index, view_preference)

    lib.preferences.refresh_after_change(player, "edit_views")
    refresh_views_table(player)
end

---@param player LuaPlayer
---@param event EventData.on_gui_switch_state_changed
local function handle_bol_change(player, _, event)
    local player_table = lib.globals.player_table(player)
    local belts_or_lanes = (event.element.switch_state == "left") and "belts" or "lanes"
    player_table.preferences.belts_or_lanes = belts_or_lanes

    lib.preferences.refresh_after_change(player, "belt_config")
    refresh_views_table(player)
end

---@param player LuaPlayer
---@param event EventData.on_gui_selection_state_changed
local function handle_belt_stack_change(player, _, event)
    local player_table = lib.globals.player_table(player)
    player_table.preferences.belt_stack = event.element.selected_index  ---@as integer

    lib.preferences.refresh_after_change(player, "belt_config")
    refresh_views_table(player)
end

---@param player LuaPlayer
---@param tags SelectPreferenceTableDefault
local function handle_table_default_change(player, tags, _)
    local data_type, category_id = tags.data_type, tags.category_id

    local current_default = defaults.get(player, data_type, category_id)
    local quality_name = (current_default.quality) and current_default.quality.name or nil
    local default_data = {prototype=tags.prototype_name,  quality=quality_name}
    defaults.set(player, data_type, default_data, category_id)

    local modal_elements = lib.globals.modal_elements(player)
    refresh_defaults_table(player, modal_elements, data_type, category_id)

    lib.preferences.refresh_after_change(player, "prototype_default")
    refresh_views_table(player)
end

---@param player LuaPlayer
---@param tags SelectPreferenceBoxDefaultTags
---@param event EventData.on_gui_elem_changed
local function handle_box_default_change(player, tags, event)
    local data_type, category_id = tags.data_type, tags.category_id

    local elem_value = event.element.elem_value  ---@as PrototypeWithQuality
    if not elem_value then
        event.element.elem_value = defaults.get_as_elem_value(player, data_type, category_id)
        lib.cursor.create_flying_text(player, {"fp.no_removal", {"fp.pu_" .. data_type:sub(1, -2), 1}})
        return  -- nothing changed
    end

    local machine_proto = prototyper.util.find(data_type, elem_value.name, category_id)  ---@as FPMachinePrototype
    local quality_proto = prototyper.util.find("qualities", elem_value.quality, nil)  ---@as FPQualityPrototype
    local default_data = {prototype=machine_proto.name, quality=quality_proto.name}
    defaults.set(player, data_type, default_data, category_id)

    lib.preferences.refresh_after_change(player, "prototype_default")
end

---@param player LuaPlayer
---@param modal_data ModalData
local function open_preferences_dialog(player, modal_data)
    local preferences = lib.globals.preferences(player)
    local modal_elements = modal_data.modal_elements

    -- [Factory Planner Tweaks] Tabs: General holds Factory Planner's two columns, Build full chain the chain options
    local tabbed_pane = modal_elements.content_frame.add{type="tabbed-pane"}
    local function add_tab(caption)
        local tab = tabbed_pane.add{type="tab", caption=caption}
        local content = tabbed_pane.add{type="flow", direction="horizontal"}
        content.style.horizontal_spacing = 12
        tabbed_pane.add_tab(tab, content)
        return content
    end
    local general_tab = add_tab({"fp.preferences_tab_general"})
    local chain_tab = add_tab({"fp.preferences_tab_chain"})
    local display_tab = add_tab({"fp.preferences_tab_display"})
    local function add_column(parent)
        local column = parent.add{type="flow", direction="vertical"}
        column.style.vertically_stretchable = true
        return column
    end

    -- Left side
    local left_content_frame = add_column(general_tab)

    local general_preference_names = {"show_gui_button", "skip_factory_naming", "attach_factory_products",
        "ignore_barreling_recipes", "ignore_recycling_recipes"}
    add_checkboxes_box(preferences, left_content_frame, "general", general_preference_names)

    add_solver_box(preferences, left_content_frame)
    add_dimensions_box(preferences, left_content_frame)

    local production_preference_names = {"done_column", "factory_done_column", "line_comment_column"}
    add_checkboxes_box(preferences, left_content_frame, "production", production_preference_names)

    -- [Factory Planner Tweaks] All preferences added by the fork in one box
    local tweaks_preference_names = {"auto_default_machines", "experimental_graph_view"}
    add_checkboxes_box(preferences, left_content_frame, "tweaks", tweaks_preference_names)

    -- [Factory Planner Tweaks] Display tab: colours in one column, the production table in the other
    local display_left, display_right = add_column(display_tab), add_column(display_tab)
    add_checkboxes_box(preferences, display_left, "tweaks", {"simple_colours", "colourblind_colours",
        "state_numbers"}, "display_colours")
    local table_box = add_checkboxes_box(preferences, display_right, "tweaks", {"hide_empty_columns",
        "collapsed_sum_only", "subfloor_frames", "stacked_subfloors", "depth_shading", "producer_arrow",
        "spotlight_rows", "ceil_machine_counts", "hide_power_consumption", "factory_list_rate"}, "display_table")
    local tiny_items, tiny_index = {}, 1  ---@type LocalisedString[], integer
    for index, threshold in ipairs(lib.preferences.tiny_amount_thresholds) do
        tiny_items[index] = (threshold == 0) and {"fp.tiny_amount_off"} or {"", threshold, "/s"}
        if threshold == preferences.tiny_amount_threshold then tiny_index = index end
    end
    add_dropdown(table_box, "tiny_amount_threshold", tiny_items, tiny_index)
    local tweaks_box = table_box
    local state_items, state_index = {}, 1  ---@type LocalisedString[], integer
    for index, state in ipairs(lib.preferences.dropdown_default_states) do
        state_items[index] = {"fp.dropdown_default_state_" .. state}
        if state == preferences.dropdown_default_state then state_index = index end
    end
    add_dropdown(tweaks_box, "dropdown_default_state", state_items, state_index)
    local indent_items, indent_index = {}, 2  ---@type LocalisedString[], integer
    for index, width in ipairs(lib.preferences.indent_widths) do
        indent_items[index] = {"", width, " px"}
        if width == preferences.indent_width then indent_index = index end
    end
    add_dropdown(tweaks_box, "indent_width", indent_items, indent_index)

    -- Right side
    local right_content_frame = add_column(general_tab)
    add_views_box(player, right_content_frame, modal_elements)
    right_content_frame.add{type="empty-widget", style="fflib_vertical_pusher"}
    add_belts_proto_box(player, right_content_frame)
    add_machines_proto_box(player, right_content_frame)  -- [Factory Planner Tweaks]
    right_content_frame.add{type="empty-widget", style="fflib_vertical_pusher"}

    local preference_box = add_preference_box(right_content_frame, "box_defaults", true)
    local default_boxes_table = preference_box.add{type="table", column_count=3}
    default_boxes_table.style.vertical_spacing = 8
    add_default_proto_box(player, default_boxes_table, "pumps", nil, "pump")
    default_boxes_table.add{type="empty-widget", style="fflib_horizontal_pusher"}
    add_default_proto_box(player, default_boxes_table, "wagons", "cargo-wagon", "cargo-wagon")
    add_default_proto_box(player, default_boxes_table, "silos", nil, "rocket-silo")
    default_boxes_table.add{type="empty-widget", style="fflib_horizontal_pusher"}
    add_default_proto_box(player, default_boxes_table, "wagons", "fluid-wagon", "fluid-wagon")

    -- [Factory Planner Tweaks] Build full chain tab
    local chain_preference_names = {"chain_ask", "chain_include_raw", "chain_merge_shared", "chain_fewest_buildings",
        "whole_factory_keep"}
    add_checkboxes_box(preferences, add_column(chain_tab), "tweaks", chain_preference_names, "chain")

    add_export_box(modal_elements)  -- export UI
end


-- ** EVENTS **
local listeners = {}  ---@type ListenerDefinitions

listeners.gui = {
    on_gui_click = {
        {
            name = "select_preference_table_default",
            handler = handle_table_default_change
        },
        {
            name = "select_preference_machine_default",  -- [Factory Planner Tweaks]
            handler = handle_machine_default_change
        },
        {
            name = "move_preferences_view",
            handler = handle_view_move
        },
        {
            name = "preferences_toggle_export",
            handler = function(player, _, _)
                local modal_elements = lib.globals.modal_elements(player)
                local state = modal_elements.export_toggle_button.toggled
                modal_elements.export_content_frame.visible = state
                modal_elements.export_label.visible = false
            end
        },
        {
            name = "preferences_export",
            handler = function(player, _, _)
                local modal_elements = lib.globals.modal_elements(player)
                modal_elements.export_textfield.text = lib.preferences.export(player)
                lib.gui.select_all(modal_elements.export_textfield)
                modal_elements.export_label.visible = false
            end
        },
        {
            name = "preferences_import",
            handler = function(player, _, _)
                local modal_elements = lib.globals.modal_elements(player)
                local error = lib.preferences.import(player, modal_elements.export_textfield.text)
                modal_elements.export_label.visible = (error ~= nil)

                if error ~= nil then  -- something went wrong
                    modal_elements.export_label.caption = {"fp.error_message", {"fp.preferences_" .. error}}
                else
                    lib.preferences.refresh_after_change(player, "all")
                    lib.gui.open_dialog(player, {dialog="preferences"})
                end
            end
        }
    },
    on_gui_elem_changed = {
        {
            name = "select_preference_box_default",
            handler = handle_box_default_change
        }
    },
    on_gui_checked_state_changed = {
        {
            name = "toggle_preference",
            handler = handle_checkbox_preference_change
        },
        {
            name = "toggle_preference_view",
            handler = handle_view_toggle
        }
    },
    on_gui_selection_state_changed = {
        {
            name = "choose_preference",
            handler = handle_dropdown_preference_change
        },
        {
            name = "preferences_choose_belt_stack",
            handler = handle_belt_stack_change
        }
    },
    on_gui_switch_state_changed = {
        {
            name = "choose_belts_or_lanes",
            handler = handle_bol_change
        }
    },
}  ---@as GUIListenerDefinition

listeners.dialog = {
    dialog = "preferences",
    metadata = function(_)
        return {
            caption = {"fp.preferences"},
            secondary_frame = false,  -- [Factory Planner Tweaks] both columns sit in the General tab
            reset_handler_name = "reset_preferences"
        }  ---@as ModalDialogSettings
    end,
    open = open_preferences_dialog
}

listeners.global = {
    reset_preferences = function(player)
        local player_table = lib.globals.player_table(player)
        player_table.preferences = nil
        lib.preferences.reload(player_table)

        lib.preferences.refresh_after_change(player, "all")
        lib.gui.open_dialog(player, {dialog="preferences"})
    end
}

return { listeners }
