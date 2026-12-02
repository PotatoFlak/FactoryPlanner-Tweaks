-- [Factory Planner Tweaks] In-game guide for Informatron (optional dependency)
-- One page with a collapsible bar per feature: the bar shows a one-line summary,
-- expanding it shows an image and the full explanation.

local PAGE = script.mod_name  -- Informatron reads menu_<page> and title_<page> from the [<interface>] locale section

-- Section ids, in display order. Each has locale keys fp.guide_<id>_title, _short and _long;
-- sections with an image use the sprite fp_guide_<id>.
local SECTIONS = {
    {id="dropdowns", image=true},
    {id="collapsed", image=true},
    {id="compact", image=true},
    {id="chain", image=true},
    {id="switch", image=true},
    {id="whole_factory", image=true},
    {id="merge", image=true},
    {id="split", image=true},
    {id="tree_editing", image=true},
    {id="graph", image=true},
    {id="machines", image=true},
    {id="preferences", image=true},
    {id="migration", image=false}
}

local CONTENT_WIDTH = 760

-- One guide section: a clickable bar with title and one-liner that unfolds the image and full text
---@param parent LuaGuiElement
---@param section table
local function add_section(parent, section)
    local frame = parent.add{type="frame", direction="vertical", style="inside_shallow_frame"}
    frame.style.horizontally_stretchable = true
    frame.style.maximal_width = CONTENT_WIDTH + 24
    frame.style.bottom_margin = 4

    local bar = frame.add{type="button", style="list_box_item",
        tags={mod="fp", on_gui_click="toggle_guide_section"}, mouse_button_filter={"left"}}
    bar.style.horizontally_stretchable = true
    bar.style.height = 36
    local bar_flow = bar.add{type="flow", direction="horizontal", ignored_by_interaction=true}
    bar_flow.style.vertical_align = "center"
    bar_flow.style.horizontal_spacing = 8
    local arrow = bar_flow.add{type="sprite", name="arrow", sprite="fp_arrow_right"}
    arrow.style.size = 16
    arrow.style.stretch_image_to_widget_size = true
    bar_flow.add{type="label", caption={"fp.guide_" .. section.id .. "_title"}, style="caption_label"}
    local short = bar_flow.add{type="label", caption={"fp.guide_" .. section.id .. "_short"}}
    short.style.font_color = {0.75, 0.75, 0.75}

    local content = frame.add{type="flow", name="content", direction="vertical", visible=false}
    content.style.padding = {8, 12, 12, 12}
    content.style.vertical_spacing = 10
    if section.image then
        content.add{type="sprite", sprite="fp_guide_" .. section.id}
    end
    local text = content.add{type="label", caption={"fp.guide_" .. section.id .. "_long"}}
    text.style.single_line = false
    text.style.maximal_width = CONTENT_WIDTH
end

-- Builds the Tweaks guide page when Informatron opens it
---@param page_name string
---@param element LuaGuiElement
local function page_content(page_name, element)
    if page_name ~= PAGE then return end
    local intro = element.add{type="label", caption={"fp.guide_intro"}}
    intro.style.single_line = false
    intro.style.maximal_width = CONTENT_WIDTH
    intro.style.bottom_margin = 8
    for _, section in ipairs(SECTIONS) do add_section(element, section) end
end

remote.add_interface(PAGE, {
    -- One page without sub-pages
    informatron_menu = function(_) return {} end,
    informatron_page_content = function(data) page_content(data.page_name, data.element) end
})


-- ** EVENTS **
local listeners = {}  ---@type ListenerDefinitions

listeners.gui = {
    on_gui_click = {
        {
            name = "toggle_guide_section",
            handler = function(_, _, event)
                local bar = event.element  ---@as LuaGuiElement
                local content = bar.parent.content
                if not content then return end
                content.visible = not content.visible
                local arrow = bar.children[1].arrow
                if arrow then arrow.sprite = content.visible and "fp_arrow_down" or "fp_arrow_right" end
            end
        }
    }
}

return { listeners }
