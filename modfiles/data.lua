require("prototypes.flib")
require("prototypes.styles")
require("prototypes.sprites")
require("prototypes.hotkeys")
require("prototypes.shortcuts")

-- [Factory Planner Tweaks] Images for the Informatron guide, only needed when Informatron is installed
if mods["informatron"] then
    data:extend{{type="sprite", name="fp_guide_chain", filename="__factoryplanner-tweaks__/graphics/guide/chain.png", width=740, height=737, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_collapsed", filename="__factoryplanner-tweaks__/graphics/guide/collapsed.png", width=740, height=220, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_compact", filename="__factoryplanner-tweaks__/graphics/guide/compact.png", width=694, height=688, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_dropdowns", filename="__factoryplanner-tweaks__/graphics/guide/dropdowns.png", width=740, height=465, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_graph", filename="__factoryplanner-tweaks__/graphics/guide/graph.png", width=740, height=315, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_merge", filename="__factoryplanner-tweaks__/graphics/guide/merge.png", width=740, height=980, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_preferences", filename="__factoryplanner-tweaks__/graphics/guide/preferences.png", width=484, height=438, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_split", filename="__factoryplanner-tweaks__/graphics/guide/split.png", width=740, height=1131, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_tree_editing", filename="__factoryplanner-tweaks__/graphics/guide/tree_editing.png", width=740, height=439, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_switch", filename="__factoryplanner-tweaks__/graphics/guide/switch.png", width=740, height=1327, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_whole_factory", filename="__factoryplanner-tweaks__/graphics/guide/whole_factory.png", width=740, height=797, flags={"gui"}}}
    data:extend{{type="sprite", name="fp_guide_machines", filename="__factoryplanner-tweaks__/graphics/guide/machines.png", width=434, height=374, flags={"gui"}}}
end
