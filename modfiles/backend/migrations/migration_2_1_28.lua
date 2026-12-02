---@diagnostic disable

-- [Factory Planner Tweaks] 2.1.28 removes the Tweaks solver and the Supply box: floors on the Tweaks solver
-- go back to Sequential, and supply items are dropped
local migration = {}

local function reset_floor_solvers(floor)
    if floor.solver == "tweaks" then floor.solver = "sequential" end
    for object in floor:iterator() do
        if object.class == "Floor" then reset_floor_solvers(object) end
    end
end

local function reset_packed_solvers(packed_floor)
    if packed_floor.solver == "tweaks" then packed_floor.solver = "sequential" end
    for _, packed_object in pairs(packed_floor.lines or {}) do
        if packed_object.class == "Floor" then reset_packed_solvers(packed_object) end
    end
end

function migration.player_table(player_table)
    local preferences = player_table.preferences
    if preferences and preferences.default_solver == "tweaks" then preferences.default_solver = "sequential" end

    for district in player_table.realm:iterator() do
        for factory in district:iterator() do
            local supplies = {}
            for item in factory:iterator() do
                if item.category == "supply" then table.insert(supplies, item) end
            end
            for _, item in pairs(supplies) do factory:remove(item) end
            reset_floor_solvers(factory.top_floor)
        end
    end
end

function migration.packed_factory(packed_factory)
    local items = {}
    for _, item in ipairs(packed_factory.items or {}) do
        if item.category ~= "supply" then table.insert(items, item) end
    end
    packed_factory.items = items
    if packed_factory.top_floor then reset_packed_solvers(packed_factory.top_floor) end
end

return migration
