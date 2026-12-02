-- [Factory Planner Tweaks] Options asked before building a full production chain

---@class ChainDialogModalData: ModalData
---@field request ChainRequest

-- The Build full chain options, preset from the last choice
---@param player LuaPlayer
---@param modal_data ChainDialogModalData
local function open_chain_dialog(player, modal_data)
    local preferences = lib.globals.preferences(player)
    local content_frame = modal_data.modal_elements.content_frame

    local flow = content_frame.add{type="flow", direction="vertical"}
    flow.style.vertical_spacing = 8

    modal_data.modal_elements["include_raw"] = flow.add{type="checkbox",
        state=(preferences.chain_include_raw ~= false), caption={"fp.chain_include_raw"},
        tooltip={"fp.chain_include_raw_tt"}}
    modal_data.modal_elements["merge_shared"] = flow.add{type="checkbox",
        state=(preferences.chain_merge_shared ~= false), caption={"fp.chain_merge_shared"},
        tooltip={"fp.chain_merge_shared_tt"}}
    modal_data.modal_elements["dont_ask"] = flow.add{type="checkbox", state=false,
        caption={"fp.chain_dont_ask"}, tooltip={"fp.chain_dont_ask_tt"}}
end

-- On submit: remembers the choice (and Don't ask again) and runs the chain
---@param player LuaPlayer
---@param action GUICloseAction
local function close_chain_dialog(player, action)
    if action ~= "submit" then return end
    local modal_data = lib.globals.modal_data(player)  ---@as ChainDialogModalData
    local preferences = lib.globals.preferences(player)

    local include_raw = modal_data.modal_elements.include_raw.state
    local merge_shared = modal_data.modal_elements.merge_shared.state
    preferences.chain_include_raw = include_raw  -- remembered as the next default
    preferences.chain_merge_shared = merge_shared
    if modal_data.modal_elements.dont_ask.state then preferences.chain_ask = false end

    lib.chain.run(player, modal_data.request, {include_raw=include_raw, merge_shared=merge_shared})
end


-- ** EVENTS **
local listeners = {}  ---@type ListenerDefinitions

listeners.dialog = {
    dialog = "chain",
    -- Caption and description depend on whether the whole factory is built
    metadata = function(modal_data)
        local factory_mode = modal_data and modal_data.request and modal_data.request.mode == "factory"
        local keep = factory_mode and modal_data.keep_existing
        return {
            caption = factory_mode and {"fp.build_factory_caption"} or {"fp.chain_dialog_caption"},
            subheader_text = factory_mode and {keep and "fp.build_factory_description_keep"
                or "fp.build_factory_description"} or {"fp.chain_dialog_description"},
            show_submit_button = true
        }  ---@as ModalDialogSettings
    end,
    open = open_chain_dialog,
    close = close_chain_dialog
}

return { listeners }
