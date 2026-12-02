---@diagnostic disable

-- [Factory Planner Tweaks] 2.1.29 turns item highlighting (H) on once, since the row spotlight and the
-- producer arrow work through it; players can still switch it off with H
local migration = {}

function migration.player_table(player_table)
    local preferences = player_table.preferences
    if preferences then preferences.highlight_items = true end
end

return migration
