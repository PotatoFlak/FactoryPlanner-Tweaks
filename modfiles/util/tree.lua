-- [Factory Planner Tweaks] Editing the production tree: wrapping lines into subfloors, merging duplicate
-- recipes, splitting shared rows, solver ordering, removing idle rows, and copying modules or beacons
-- down a subfloor
if helpers.stage ~= "runtime" then return {} end

local Floor = require("backend.data.Floor")
local Line = require("backend.data.Line")

local _tree = {}

local MAX_LINES = 200  -- upper bound on merge and split passes

-- Fluids are stored per temperature ("water|15"); ingredients name the plain fluid, so keys drop it
local function entry_key(entry)
    return entry.type .. "/" .. (entry.base_name or string.match(entry.name, "^[^|]+") or entry.name)
end

_tree.item_key = entry_key

-- Wraps a plain line into a new subfloor in its place and returns that subfloor
---@param line Line
---@return Floor
local function wrap_line(line)
    local parent = line.parent  ---@as Floor
    local subfloor = Floor.init(parent.level + 1, parent.solver)
    parent:replace(line, subfloor)
    line.next, line.previous = nil, nil
    subfloor:insert(line)
    return subfloor
end

_tree.wrap_line = wrap_line

-- Sets a moved subfloor's level, and those of the subfloors inside it
---@param floor Floor
---@param level integer
local function set_floor_levels(floor, level)
    floor.level = level
    for subfloor in floor:iterator({class="Floor"}) do set_floor_levels(subfloor--[[@as Floor]], level + 1) end
end
_tree.set_floor_levels = set_floor_levels

-- ** MOVING ROWS IN AND OUT OF SUBFLOORS **

-- Whether a row can move into the row above it (not a subfloor's defining row, nor the row right below it)
---@param line LineObject
---@return boolean
function _tree.can_indent(line)
    local floor = line.parent  ---@as Floor
    local above = line.previous
    if not above then return false end
    if floor.level > 1 and (line == floor.first or above == floor.first) then return false end
    return true
end

-- Whether a row can move out of its subfloor (any row but the defining one)
---@param line LineObject
---@return boolean
function _tree.can_outdent(line)
    local floor = line.parent  ---@as Floor
    return floor.level > 1 and line ~= floor.first
end

-- Moves the line into the row above it: into that subfloor, or a new one wrapped around a plain recipe
---@param player LuaPlayer
---@param line LineObject
---@return boolean success
function _tree.indent(player, line)
    if not _tree.can_indent(line) then return false end
    local floor = line.parent  ---@as Floor
    local above = line.previous  ---@as LineObject

    floor:remove(line, true)
    local target = (above.class == "Floor") and above or wrap_line(above--[[@as Line]])  ---@cast target Floor
    target:insert(line)
    if line.class == "Floor" then set_floor_levels(line--[[@as Floor]], target.level + 1) end

    lib.globals.set_subfloor_expanded(player, target, true)
    floor:clear_solver_cache("top")
    target:clear_solver_cache("top")
    return true
end

-- Moves the line out of its subfloor, placing it right after that subfloor in the parent
---@param line LineObject
---@return boolean success
function _tree.outdent(line)
    if not _tree.can_outdent(line) then return false end
    local floor = line.parent  ---@as Floor
    local parent = floor.parent  ---@as Floor
    local defining_line = floor.first

    floor:remove(line)  -- dissolves the subfloor into its defining line if nothing else remains
    local relative = (floor.parent == nil) and defining_line or floor
    parent:insert(line, relative, "next")
    if line.class == "Floor" then set_floor_levels(line--[[@as Floor]], parent.level + 1) end

    -- A dissolved subfloor is detached from the tree, so only the parent needs clearing then
    if floor.parent ~= nil then floor:clear_solver_cache("top") end
    parent:clear_solver_cache("top")
    return true
end


-- ** MERGING DUPLICATES **


-- Number of recipe lines in a row, counting everything inside a subfloor
---@param object LineObject
---@return integer
local function line_count(object)
    if object.class ~= "Floor" then return 1 end
    local count = 0
    for line in object--[[@as Floor]]:iterator() do count = count + line_count(line) end
    return count
end

---@class ChainOccurrence
---@field object LineObject the recipe line, or the subfloor it defines
---@field line Line
---@field depth integer
---@field order integer

-- Every recipe row below the root, grouped by recipe. A subfloor counts as one row: its defining recipe.
---@param root Floor
---@return table<string, ChainOccurrence[]> groups
---@return string[] names recipe names in order of first appearance
local function collect_occurrences(root)
    local groups, names, order = {}, {}, 0

    -- Records every row on the floor and below, with its depth and position
    ---@param floor Floor
    ---@param depth integer
    local function walk(floor, depth)
        for object in floor:iterator() do
            local is_defining = (floor.level > 1 and object == floor.first)
            if not is_defining then
                local line = (object.class == "Floor") and object--[[@as Floor]].first or object  ---@as Line
                local name = line.recipe.proto.name
                order = order + 1
                if not groups[name] then groups[name] = {}; table.insert(names, name) end
                table.insert(groups[name], {object=object, line=line, depth=depth, order=order})
                if object.class == "Floor" then walk(object--[[@as Floor]], depth + 1) end
            end
        end
    end
    walk(root, 1)
    return groups, names
end

-- Every floor the row sits in, up to the top floor
---@param object LineObject
---@return table<LineObject, boolean>
local function ancestors_of(object)
    local ancestors = {}
    local current = object.parent
    while current and current.class == "Floor" do
        ancestors[current] = true
        current = current.parent
    end
    return ancestors
end

-- The deepest floor containing all occurrences, or nil if one of them contains another
---@param group ChainOccurrence[]
---@return Floor?
local function common_floor(group)
    local chains = {}
    for index, occurrence in ipairs(group) do chains[index] = ancestors_of(occurrence.object) end
    for i, occurrence in ipairs(group) do
        for j, chain in ipairs(chains) do
            if i ~= j and chain[occurrence.object] then return nil end
        end
    end

    local floor = group[1].object.parent  ---@as Floor?
    while floor and floor.class == "Floor" do
        local shared = true
        for index = 2, #group do
            if not chains[index][floor] then shared = false; break end
        end
        if shared then return floor end
        floor = floor.parent  ---@as Floor?
    end
    return nil
end

-- Replaces every copy of the group's recipe by one row at the end of the floor containing them all.
-- That row comes after every branch using it, which the sequential solver needs. The kept row is an
-- existing one if there is any, then the one with the most lines below it.
---@param group ChainOccurrence[]
---@param created table<Line, boolean>
---@return boolean merged
local function merge_group(group, created)
    local host = common_floor(group)
    if not host then return false end

    local keeper = group[1]
    for _, occurrence in ipairs(group) do
        local old, keeper_old = not created[occurrence.line], not created[keeper.line]
        if (old and not keeper_old) or (old == keeper_old
                and line_count(occurrence.object) > line_count(keeper.object)) then
            keeper = occurrence
        end
    end

    local object = keeper.object
    local source = object.parent  ---@as Floor
    source:remove(object, true)
    host:insert(object)
    if object.class == "Floor" then set_floor_levels(object--[[@as Floor]], host.level + 1) end
    if source ~= host and source.level > 1 and source.first.next == nil then
        source.parent:replace(source, source.first)  -- only its defining line remains
    end

    for _, occurrence in ipairs(group) do
        if occurrence ~= keeper then
            local parent = occurrence.object.parent  ---@as Floor?
            if parent then parent:remove(occurrence.object) end
        end
    end
    return true
end

-- ** PRUNING **

-- Whether a row is still attached to the factory (merging and pruning detach rows)
---@param object LineObject
---@return boolean
local function reaches_factory(object)
    local current = object.parent
    while current and current.class == "Floor" do current = current.parent end
    return current ~= nil
end


-- Whether a line runs no machines (machine-count targets never count as idle)
---@param line Line
---@return boolean
local function is_idle(line)
    return (line.production_ratio or 0) <= MAGIC_NUMBERS.margin_of_error and line.machine_requirement == nil
end

-- Whether every line in the subfloor, nested ones included, is idle
---@param floor Floor
---@return boolean
local function floor_idle(floor)
    for object in floor:iterator() do
        if object.class == "Floor" then
            if not floor_idle(object--[[@as Floor]]) then return false end
        elseif not is_idle(object--[[@as Line]]) then return false end
    end
    return true
end

-- Removes rows the chain added that run no machines; a subfloor goes when everything in it is idle
---@param created table<Line, boolean>
---@return integer removed
local function prune_idle(created)
    local removed = 0
    for line, _ in pairs(created) do
        if line.class == "Line" and reaches_factory(line) and is_idle(line) then
            local parent = line.parent  ---@as Floor
            if parent.level > 1 and parent.first == line then
                if floor_idle(parent) and reaches_factory(parent) then
                    parent.parent:remove(parent)
                    removed = removed + 1
                end
            else
                parent:remove(line)
                removed = removed + 1
            end
        end
    end
    return removed
end

-- ** ORDERING **

-- Adds the item keys of a recipe's items and fluids to a set
---@param list {type: string, name: string}[]
---@param into table<string, boolean>
local function add_keys(list, into)
    for _, entry in pairs(list) do
        if entry.type == "item" or entry.type == "fluid" then into[entry_key(entry)] = true end
    end
end

-- What a row makes, and what it needs from outside: for a subfloor, the ingredients of everything
-- inside that isn't also made inside
---@param object LineObject
---@return table<string, boolean> produces
---@return table<string, boolean> needs
local function row_io(object)
    if object.class ~= "Floor" then
        local proto = object--[[@as Line]].recipe.proto
        local produces, needs = {}, {}
        add_keys(proto.products, produces); add_keys(proto.ingredients, needs)
        return produces, needs
    end
    local made, used = {}, {}
    -- Collects what every recipe inside makes and uses
    local function walk(floor)
        for child in floor:iterator() do
            if child.class == "Floor" then walk(child) else
                local proto = child.recipe.proto
                add_keys(proto.products, made); add_keys(proto.ingredients, used)
            end
        end
    end
    walk(object)
    local produces = {}
    add_keys(object--[[@as Floor]].first.recipe.proto.products, produces)
    local needs = {}
    for key, _ in pairs(used) do if not made[key] then needs[key] = true end end
    return produces, needs
end

-- The sequential solver works top to bottom, so a row has to sit above the rows that supply it. Reorders
-- the floor's rows where that's broken, keeping the existing order everywhere else, then its subfloors.
---@param floor Floor
local function order_floor(floor)
    local fixed = (floor.level > 1) and floor.first or nil
    local rows, io = {}, {}
    for object in floor:iterator() do
        if object ~= fixed then
            table.insert(rows, object)
            local produces, needs = row_io(object)
            io[object] = {produces=produces, needs=needs}
        end
    end

    -- Row A must stay above row B when A uses something B makes
    local function must_precede(a, b)
        for key, _ in pairs(io[a].needs) do if io[b].produces[key] then return true end end
        return false
    end

    local placed, order = {}, {}
    while #order < #rows do
        local pick = nil
        for _, candidate in ipairs(rows) do
            if not placed[candidate] then
                local ready = true
                for _, other in ipairs(rows) do
                    if other ~= candidate and not placed[other] and must_precede(other, candidate)
                            and not must_precede(candidate, other) then
                        ready = false; break
                    end
                end
                if ready then pick = candidate; break end
            end
        end
        if not pick then  -- a cycle: keep the earliest remaining row where it is
            for _, candidate in ipairs(rows) do if not placed[candidate] then pick = candidate; break end end
        end
        placed[pick] = true
        table.insert(order, pick)
    end

    local changed = false
    for index, object in ipairs(rows) do if order[index] ~= object then changed = true; break end end
    if changed then
        for _, object in ipairs(rows) do floor:remove(object, true) end
        for _, object in ipairs(order) do floor:insert(object) end
    end
    for _, object in ipairs(order) do
        if object.class == "Floor" then order_floor(object--[[@as Floor]]) end
    end
end

-- Merges duplicate recipes below the root, shallowest first. With only_created set, only recipes the
-- chain just added are merged, with each other and with copies that were there before.
---@param root Floor
---@param created table<Line, boolean>
---@param only_created boolean
---@return integer merged number of rows removed
local function merge_duplicates(root, created, only_created)
    local removed, failed = 0, {}
    for _ = 1, MAX_LINES do
        local groups, names = collect_occurrences(root)
        local best, best_depth = nil, math.huge
        for _, name in ipairs(names) do
            local group = groups[name]
            if #group >= 2 and not failed[name] then
                local relevant = not only_created
                local depth = math.huge
                for _, occurrence in ipairs(group) do
                    relevant = relevant or created[occurrence.line] == true
                    depth = math.min(depth, occurrence.depth)
                end
                if relevant and depth < best_depth then best, best_depth = group, depth end
            end
        end
        if not best then break end

        local name = best[1].line.recipe.proto.name
        if merge_group(best, created) then removed = removed + #best - 1
        else failed[name] = true end
    end
    if removed > 0 then order_floor(root) end
    root:clear_solver_cache("bottom")
    root:clear_solver_cache("top")
    return removed
end

-- The top floor of the factory a floor belongs to
---@param floor Floor
---@return Floor
local function top_floor_of(floor)
    local current = floor
    while current.parent and current.parent.class == "Floor" do current = current.parent  ---@as Floor
    end
    return current
end

-- Moves the view to the top floor if merging removed the floor being viewed
---@param player LuaPlayer
local function keep_context_alive(player)
    local floor = lib.context.get(player, "Floor")  ---@as Floor?
    local factory = lib.context.get(player, "Factory")  ---@as Factory?
    if not floor or not factory then return end
    local current = floor  ---@type LineObject?
    while current and current.class == "Floor" do
        if current == factory.top_floor then return end
        current = current.parent  ---@as LineObject?
    end
    lib.context.set(player, factory.top_floor)
end

-- Merges every recipe that appears more than once on the given floor and below; without a floor,
-- the one in view. The right-click action on a subfloor row passes that subfloor.
---@param player LuaPlayer
---@param floor Floor?
function _tree.merge_floor(player, floor)
    floor = floor or lib.context.get(player, "Floor")  ---@as Floor?
    if not floor then return end
    local removed = merge_duplicates(floor, {}, false)
    keep_context_alive(player)
    lib.cursor.create_flying_text(player, (removed > 0) and {"fp.merge_done", removed} or {"fp.merge_none"})
    if removed > 0 then solver.update(player, nil, true) end
    lib.gui.run_refresh(player, "production")
end


-- ** SPLITTING **

-- The item a row makes: its recipe's main product, or its only product
---@param object LineObject
---@return {type: string, name: string}?
local function row_product(object)
    local line = (object.class == "Floor") and object--[[@as Floor]].first or object  ---@as Line
    local proto = line.recipe.proto
    if proto.main_product then return proto.main_product end
    if #proto.products == 1 then return proto.products[1] end
    return nil
end

-- Whether the row uses the item: a recipe by its ingredients, a subfloor by its calculated inputs
---@param object LineObject
---@param item {type: string, name: string}
---@return boolean
local function row_consumes(object, item)
    if object.class == "Floor" then
        for _, floor_item in pairs(object--[[@as Floor]].ingredients) do
            local proto = floor_item.proto
            if entry_key(proto) == entry_key(item) then return true end
        end
        return false
    end
    for _, ingredient in pairs(object--[[@as Line]].recipe.proto.ingredients) do
        if entry_key(ingredient) == entry_key(item) then return true end
    end
    return false
end

-- The rows next to this one that use what it makes, and whether the floor's own defining recipe does too
---@param object LineObject
---@return LineObject[] consumers
---@return boolean defining_consumes
local function split_targets(object)
    local floor = object.parent  ---@as Floor?
    local item = floor and floor.class == "Floor" and row_product(object)
    if not item then return {}, false end

    local consumers = {}
    local defining_consumes = false
    for sibling in floor:iterator() do
        if sibling ~= object then
            local is_defining = (floor.level > 1 and sibling == floor.first)
            if row_consumes(sibling, item) then
                if is_defining then defining_consumes = true
                else table.insert(consumers, sibling) end
            end
        end
    end
    return consumers, defining_consumes
end

-- A row can be split when at least two recipes on its floor use it, at least one of them a row of its own
---@param object LineObject
---@return boolean
function _tree.can_split(object)
    local floor = object.parent
    if not floor or floor.class ~= "Floor" then return false end
    if floor.level > 1 and object == floor.first then return false end
    local consumers, defining_consumes = split_targets(object)
    return #consumers + (defining_consumes and 1 or 0) >= 2 and #consumers >= 1
end

-- The reverse of merging: every row using this one gets its own copy, placed at the end of that row's
-- subfloor (a plain recipe is wrapped into one). Copies keep the nested rows and machine settings. The
-- original stays only if the floor's defining recipe uses it too.
---@param player LuaPlayer
---@param object LineObject
---@return integer copies
local function split_object(player, object)
    local floor = object.parent  ---@as Floor
    local root = top_floor_of(floor)  -- removing the original can dissolve its floor, so clear from the top
    local consumers, defining_consumes = split_targets(object)

    local packed = object:pack(true)
    for _, consumer in ipairs(consumers) do
        local target = (consumer.class == "Floor") and consumer or wrap_line(consumer--[[@as Line]])  ---@cast target Floor
        local clone = (object.class == "Floor") and Floor.unpack(packed) or Line.unpack(packed)  ---@as LineObject
        clone:validate(player)
        target:insert(clone)
        if clone.class == "Floor" then set_floor_levels(clone--[[@as Floor]], target.level + 1) end
    end
    if not defining_consumes then floor:remove(object) end

    order_floor(root)
    root:clear_solver_cache("bottom")
    return #consumers
end

-- Right-click 'Split into each user' on one row
---@param player LuaPlayer
---@param object LineObject
function _tree.split(player, object)
    if not _tree.can_split(object) then
        lib.cursor.create_flying_text(player, {"fp.split_none"})
        return
    end
    local copies = split_object(player, object)
    keep_context_alive(player)
    lib.cursor.create_flying_text(player, {"fp.split_done", copies})
    solver.update(player, nil, true)
    lib.gui.run_refresh(player, "production")
end

-- The first splittable row on the floor and below, shallowest first
---@param floor Floor
---@return LineObject?
local function find_splittable(floor)
    local level = {floor}
    while #level > 0 do
        local next_level = {}
        for _, current in ipairs(level) do
            for object in current:iterator() do
                if _tree.can_split(object) then return object end
                if object.class == "Floor" then table.insert(next_level, object) end
            end
        end
        level = next_level
    end
    return nil
end

-- Splits every shared row on the floor in view and below, shallowest first. Subfloors' inputs are
-- recalculated between splits because splitting changes what each branch needs from outside.
---@param player LuaPlayer
function _tree.split_floor(player)
    local floor = lib.context.get(player, "Floor")  ---@as Floor?
    if not floor then return end
    local rows, copies = 0, 0
    for _ = 1, MAX_LINES do
        local object = find_splittable(floor)
        if not object then break end
        copies = copies + split_object(player, object)
        rows = rows + 1
        solver.update(player, nil, true)
    end
    keep_context_alive(player)
    lib.cursor.create_flying_text(player, (rows > 0) and {"fp.split_all_done", rows} or {"fp.split_all_none"})
    if rows == 0 then return end
    lib.gui.run_refresh(player, "production")
end

-- ** COPYING DOWN A SUBFLOOR **

-- Module and beacon dialogs: every other line of the subfloor a defining line heads
---@param line Line
---@return Line[]? lines every other line of its subfloor, nested ones included; nil if not a defining line
function _tree.lines_below(line)
    local floor = line.parent
    if not (floor and floor.level > 1 and floor.first == line) then return nil end
    local lines = {}  ---@type Line[]
    -- Collects every line on the floor and below, except the defining one
    local function scan(scan_floor)
        for object in scan_floor:iterator() do
            if object.class == "Floor" then scan(object)
            elseif object ~= line then table.insert(lines, object) end
        end
    end
    scan(floor)
    return (#lines > 0) and lines or nil
end

-- Machine dialog 'Apply to the rows below': copies the modules to every line of the subfloor; modules a
-- machine can't take are left out
---@param player LuaPlayer
---@param line Line
---@param module_set ModuleSet
function _tree.apply_modules_below(player, line, module_set)
    local modules = {}
    for module in module_set:iterator() do
        table.insert(modules, {proto=module.proto, amount=module.amount, quality=module.quality_proto})
    end
    for _, other in ipairs(_tree.lines_below(line) or {}) do
        other.machine.module_set:clear()
        other.machine.module_set:ingest_default(modules)
    end
end

-- Beacon dialog 'Apply to the rows below': copies the beacon (or its removal) to every line of the subfloor
---@param player LuaPlayer
---@param line Line
---@param beacon Beacon?
function _tree.apply_beacon_below(player, line, beacon)
    for _, other in ipairs(_tree.lines_below(line) or {}) do
        other:set_beacon(beacon and beacon:clone(player) or nil)
    end
end

_tree.merge_duplicates = merge_duplicates
_tree.reaches_factory = reaches_factory
_tree.prune_idle = prune_idle
_tree.top_floor_of = top_floor_of
_tree.keep_context_alive = keep_context_alive

return _tree
