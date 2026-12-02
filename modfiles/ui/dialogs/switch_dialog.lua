-- [Factory Planner Tweaks] Picks another recipe for a row that 'Build full chain' added

---@class SwitchDialogModalData: ModalData
---@field line_id ObjectID

-- One button per recipe that can make the row's item, best first, the current one disabled
---@param player LuaPlayer
---@param modal_data SwitchDialogModalData
local function open_switch_dialog(player, modal_data)
    local content_frame = modal_data.modal_elements.content_frame
    local object = OBJECT_INDEX[modal_data.line_id]  ---@as LineObject?
    local recipes = object and lib.chain.switch_options(player, object)
    if not recipes then
        content_frame.add{type="label", caption={"fp.chain_switch_none"}}
        return
    end
    local current = (object.class == "Floor") and object.first.recipe.proto or object.recipe.proto

    local table = content_frame.add{type="table", column_count=8}
    table.style.horizontal_spacing = 4
    table.style.vertical_spacing = 4
    for index, recipe in ipairs(recipes) do
        local is_current = (recipe.name == current.name)
        local note = (index == 1) and {"fp.chain_switch_best"} or ""
        local tooltip = {"", {"fp.tt_title", recipe.localised_name}, note,
            is_current and {"fp.chain_switch_current"} or ""}
        table.add{type="sprite-button", sprite=recipe.sprite, tooltip=tooltip,
            style=(is_current) and "fflib_slot_button_green" or "fflib_slot_button_default",
            enabled=not is_current, mouse_button_filter={"left"},
            tags={mod="fp", on_gui_click="pick_switch_recipe", recipe_id=recipe.id}}
    end
end


-- ** EVENTS **
local listeners = {}  ---@type ListenerDefinitions

listeners.gui = {
    on_gui_click = {
        {
            name = "pick_switch_recipe",
            handler = function(player, tags, _)
                local modal_data = lib.globals.modal_data(player)  ---@as SwitchDialogModalData
                local object = OBJECT_INDEX[modal_data.line_id]  ---@as LineObject?
                local recipe = prototyper.util.find("recipes", tags.recipe_id, nil)  ---@as FPRecipePrototype?
                lib.gui.close_dialog(player, "cancel")
                if object and recipe then lib.chain.switch(player, object, recipe) end
            end
        }
    }
}

listeners.dialog = {
    dialog = "switch_recipe",
    -- Dialog frame: no submit button, a recipe button switches right away
    metadata = function(_)
        return {
            caption = {"fp.chain_switch_caption"},
            subheader_text = {"fp.chain_switch_description"},
            show_submit_button = false
        }  ---@as ModalDialogSettings
    end,
    open = open_switch_dialog
}

return { listeners }
