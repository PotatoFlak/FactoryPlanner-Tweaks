-- [Factory Planner Tweaks] Builds production chains as nested subfloors
if helpers.stage ~= "runtime" then return {} end

local Line = require("backend.data.Line")
local tree = require("util.tree")

local _chain = {}

local MAX_DEPTH, MAX_LINES = 12, 200
local UNOBTAINABLE = 1e6  -- raw cost of an item no usable recipe makes

local wrap_line = tree.wrap_line

-- New subfloors follow the "Subfloor dropdowns start" preference: closed when set to closed, else open
---@param player LuaPlayer
---@return boolean
local function start_open(player)
    return lib.globals.preferences(player).dropdown_default_state ~= "collapsed"
end

local entry_key = tree.item_key  -- item key without fluid temperature

-- Whether the item is the recipe's main product (or its only product)
---@param recipe FPRecipePrototype
---@param item FPItemPrototype
---@return boolean
local function is_main_product(recipe, item)
    local main = recipe.main_product
    if main then return entry_key(main) == entry_key(item) end
    local products = recipe.products
    return #products == 1 and entry_key(products[1]) == entry_key(item)
end

-- The item prototypes an ingredient can be: for fluids every temperature in the ingredient's range,
-- since recipes produce a fluid at a temperature ("water|15") but ingredients ask for plain "water"
---@param ingredient Ingredient
---@return FPItemPrototype[]
local function ingredient_protos(ingredient)
    if ingredient.type == "fluid" then
        local variants = {}
        local min, max = ingredient.minimum_temperature, ingredient.maximum_temperature
        for _, proto in pairs(TEMPERATURE_MAP[ingredient.name] or {}) do
            if (not min or min <= proto.temperature) and (not max or max >= proto.temperature) then
                table.insert(variants, proto)
            end
        end
        if #variants > 0 then
            -- The fluid's default temperature first, the version a pump or basic recipe makes
            local fluid = prototypes.fluid[ingredient.name]
            local default = fluid and fluid.default_temperature
            table.sort(variants, function(a, b)
                if (a.temperature == default) ~= (b.temperature == default) then return a.temperature == default end
                return a.temperature < b.temperature
            end)
            return variants
        end
    end
    local proto = prototyper.util.find("items", ingredient.name, ingredient.type)  ---@as FPItemPrototype?
    return proto and {proto} or {}
end

-- The planet (or platform) the factory's district is on, or nil if unknown
---@param player LuaPlayer
---@return FPLocationPrototype?
local function current_location(player)
    local factory = lib.context.get(player, "Factory")  ---@as Factory?
    local district = factory and factory.parent
    local location = district and district.location_proto
    return (location and location.name) and location or nil  ---@as FPLocationPrototype?
end

-- Farming recipes: Factory Planner allows a plant everywhere when one of its soil items can be placed on
-- any tile, but in practice a plant only grows where the planet generates its soil, or a tile its soil
-- items can be placed on. Same tile data Factory Planner uses for offshore pumping.
local planet_tiles_cache = {}  ---@type table<string, table<string, boolean> | false>
local plant_soil_cache = {}  ---@type table<string, table<string, boolean> | false>

-- The tiles a planet's map generation places (cached)
---@param location_name string
---@return table<string, boolean>? tiles the planet generates (nil: no map generation, so no restriction)
local function planet_tiles(location_name)
    if planet_tiles_cache[location_name] == nil then
        local proto = prototypes.space_location[location_name]
        local settings = proto and proto.map_gen_settings and proto.map_gen_settings.autoplace_settings
        local tiles = settings and settings.tile and settings.tile.settings
        local set = false  ---@type table<string, boolean> | false
        if tiles and next(tiles) then
            set = {}
            for name, _ in pairs(tiles) do set[name] = true end
        end
        planet_tiles_cache[location_name] = set
    end
    return planet_tiles_cache[location_name] or nil
end

-- The tiles a plant can grow on, including tiles its artificial soil can be placed on (cached)
---@param plant LuaEntityPrototype
---@return table<string, boolean>? tiles the plant can end up growing on (nil: no restriction known)
local function plant_soil(plant)
    if plant_soil_cache[plant.name] == nil then
        local spec = plant.autoplace_specification
        local set = false  ---@type table<string, boolean> | false
        if spec and spec.tile_restriction and #spec.tile_restriction > 0 then
            set = {}
            local soils = {}
            for _, restriction in pairs(spec.tile_restriction) do
                if restriction.first then set[restriction.first] = true; table.insert(soils, restriction.first) end
            end
            -- Artificial soil: counts where the planet has a tile it can be placed on
            for _, soil in pairs(soils) do
                local tile = prototypes.tile[soil]
                for _, place in pairs(tile and tile.items_to_place_this or {}) do
                    local item = prototypes.item[place.name]
                    local result = item and item.place_as_tile_result
                    for _, condition in pairs(result and result.tile_condition or {}) do
                        set[condition.name] = true
                    end
                end
            end
            if not next(set) then set = false end
        end
        plant_soil_cache[plant.name] = set
    end
    return plant_soil_cache[plant.name] or nil
end

-- Farming recipes only: whether the plant's surface conditions and soil exist on the planet
---@param recipe FPRecipePrototype
---@param location FPLocationPrototype
---@return boolean ok
---@return string? reason
local function plant_grows_at(recipe, location)
    local id = recipe.factoriopedia_id
    if not (recipe.categories and recipe.categories["agricultural-tower"] and id and id.type == "entity") then return true end
    local plant = prototypes.entity[id.name]
    if not plant then return true end

    local properties = location.surface_properties
    for _, condition in pairs(plant.surface_conditions or {}) do
        local value = properties and properties[condition.property]
        if value and (value < condition.min or value > condition.max) then return false, "surface conditions" end
    end

    local soil, tiles = plant_soil(plant), planet_tiles(location.name)
    if soil and tiles then
        for tile, _ in pairs(soil) do if tiles[tile] then return true end end
        return false, "no soil on this planet"
    end
    return true
end

-- Whether the recipe works there: its surface conditions allow it, and a mining, pumping or farming recipe
-- needs the resource, fluid tile or soil to actually exist on that planet
---@param recipe FPRecipePrototype
---@param location FPLocationPrototype?
---@return boolean ok
---@return string? reason
local function works_at(recipe, location)
    if not location then return true end
    if recipe.compatible_locations and recipe.compatible_locations[location.name] == false then
        return false, "Factory Planner: not on this planet" end
    if recipe.location_restricted and location.resource_recipes
            and not location.resource_recipes[recipe.name] then return false, "resource not on this planet" end
    return plant_grows_at(recipe, location)
end

-- Why the chain can't use a recipe here, or nil if it can: hidden, barrel filling or emptying, not on the
-- district's planet, not available, or recycling while the player ignores recycling recipes. Planning
-- ahead is normal, so unresearched recipes are usable.
---@param player LuaPlayer
---@param recipe FPRecipePrototype
---@param location FPLocationPrototype?
---@return string? reason
local function unusable_reason(player, recipe, location)
    if recipe.hidden then return "hidden" end
    if recipe.barreling then return "barreling" end
    local ok, why = works_at(recipe, location)
    if not ok then return why or "not on this planet" end
    if not recipe.custom then
        local available, overwrite = lib.availability.is_recipe_available(player.force, recipe)
        if not available then return "not available" end
        if overwrite == nil and recipe.recycling and lib.globals.preferences(player).ignore_recycling_recipes then
            return "recycling ignored"
        end
    end
    return nil
end

-- The usable recipes in a recipe map entry (RECIPE_MAPS.produce or .consume), sorted by name
---@param player LuaPlayer
---@param map table<integer, boolean>?
---@return FPRecipePrototype[]
local function usable_in(player, map)
    local recipes = {}  ---@type FPRecipePrototype[]
    if not map then return recipes end
    local location = current_location(player)
    for recipe_id, _ in pairs(map) do
        local recipe = prototyper.util.find("recipes", recipe_id, nil)  ---@as FPRecipePrototype
        if not unusable_reason(player, recipe, location) then table.insert(recipes, recipe) end
    end
    table.sort(recipes, function(a, b) return a.name < b.name end)
    return recipes
end

-- Every usable recipe that makes the item
---@param player LuaPlayer
---@param item FPItemPrototype
---@return FPRecipePrototype[]
local function usable_recipes(player, item)
    local category_map = RECIPE_MAPS.produce[item.category_id]
    return usable_in(player, category_map and category_map[item.id])
end

-- How much of the item one craft gives net: its output minus what the recipe consumes of it
---@param recipe FPRecipePrototype
---@param item_key string
---@return number
local function net_output(recipe, item_key)
    local net = 0
    for _, product in pairs(recipe.products) do
        if entry_key(product) == item_key then net = net + (product.amount or 0) end
    end
    for _, ingredient in pairs(recipe.ingredients) do
        if entry_key(ingredient) == item_key then net = net - (ingredient.amount or 0) end
    end
    return net
end

-- Raw resource recipes (mining, pumping) are custom recipes fed by a resource entity
---@param recipe FPRecipePrototype
---@return boolean
local function is_raw(recipe)
    if not recipe.custom then return false end
    for _, ingredient in pairs(recipe.ingredients) do
        if ingredient.type == "entity" then return true end
    end
    return false
end

---@class ChainContext
---@field needed table<string, boolean> items used as an ingredient somewhere in the factory or the chain
---@field choice table<string, FPRecipePrototype | false> the recipe picked per item
---@field cost table<string, number> estimated raw resources per item
---@field supplied table<string, boolean> items set as factory ingredients, which the chain doesn't build

---@class ChainOptions
---@field include_raw boolean
---@field merge_shared boolean
---@field ctx ChainContext?

-- Whether every byproduct of the recipe is needed somewhere (or fed back into the recipe itself)
---@param recipe FPRecipePrototype
---@param item FPItemPrototype
---@param ctx ChainContext
---@return boolean
local function byproducts_used(recipe, item, ctx)
    local item_key = entry_key(item)
    local inputs = {}
    for _, ingredient in pairs(recipe.ingredients) do inputs[entry_key(ingredient)] = true end
    for _, product in pairs(recipe.products) do
        local key = entry_key(product)
        if key ~= item_key and not inputs[key] and not ctx.needed[key] then return false end
    end
    return true
end

local raw_cost  -- forward declaration, recipe_cost and raw_cost call each other

---@class CostStack
---@field path table<string, boolean> items being costed right now
---@field temp table<string, number> costs that depended on a loop, only valid for this query
---@field looped boolean whether the current computation ran into a loop

-- Raw resources one unit of output costs: all inputs, shared across the item and the byproducts in use.
-- The item counts by net output, so recipes that hand back less than they take (recycling an item into
-- itself) never win, and an item feeding its own recipe (coal liquefaction) isn't costed against itself
---@param player LuaPlayer
---@param recipe FPRecipePrototype
---@param item FPItemPrototype
---@param ctx ChainContext
---@param stack CostStack
---@return number
local function recipe_cost(player, recipe, item, ctx, stack)
    local item_key = entry_key(item)
    local net = net_output(recipe, item_key)
    if net <= 0 then return math.huge end
    local byproducts = 0
    for _, product in pairs(recipe.products) do
        local key = entry_key(product)
        if key ~= item_key and ctx.needed[key] then byproducts = byproducts + (product.amount or 0) end
    end

    local input = 0
    for _, ingredient in pairs(recipe.ingredients) do
        if (ingredient.type == "item" or ingredient.type == "fluid") and entry_key(ingredient) ~= item_key then
            local cost = nil
            for _, proto in ipairs(ingredient_protos(ingredient)) do
                local variant = raw_cost(player, proto, ctx, stack)
                if not cost or variant < cost then cost = variant end
            end
            cost = cost or 1
            if cost >= UNOBTAINABLE then return math.huge end  -- needs something that can't be made here
            input = input + (ingredient.amount or 0) * cost
        end
    end
    return input / (net + byproducts)
end

-- A fresh loop-tracking state for one cost query
---@return CostStack
local function new_stack() return {path={}, temp={}, looped=false} end

-- Raw resources one unit of the item costs via its cheapest usable recipe; raw resources cost 1, items
-- nothing here can make cost UNOBTAINABLE
---@param player LuaPlayer
---@param item FPItemPrototype
---@param ctx ChainContext
---@param stack CostStack
---@return number
raw_cost = function(player, item, ctx, stack)
    local key = entry_key(item)
    if ctx.cost[key] then return ctx.cost[key] end
    if stack.temp[key] then return stack.temp[key] end
    -- A loop back to an item still being costed can't supply it: other recipes have to
    if stack.path[key] then stack.looped = true; return UNOBTAINABLE end

    local recipes = usable_recipes(player, item)
    local best = UNOBTAINABLE  -- nothing can make it here, so recipes needing it should lose
    local outer_looped = stack.looped
    stack.looped = false
    if #recipes > 0 then
        local raw = false
        for _, recipe in ipairs(recipes) do if is_raw(recipe) then raw = true; break end end
        if not raw then
            stack.path[key] = true
            best = math.huge
            for _, recipe in ipairs(recipes) do best = math.min(best, recipe_cost(player, recipe, item, ctx, stack)) end
            stack.path[key] = nil
            if best >= UNOBTAINABLE then best = UNOBTAINABLE end
        else
            best = 1
        end
    end
    -- A cost that hit a loop depends on where the query started, so it's only kept for this query
    if stack.looped then stack.temp[key] = best else ctx.cost[key] = best end
    stack.looped = outer_looped or stack.looped
    return best
end

-- Machine time per unit of the item: crafting time over net output, at the speed of the machine the recipe
-- would get. Used when the 'fewest buildings' preference is on; unobtainable inputs still lose.
---@param player LuaPlayer
---@param recipe FPRecipePrototype
---@param item FPItemPrototype
---@return number
local function building_cost(player, recipe, item)
    local net = net_output(recipe, entry_key(item))
    if net <= 0 then return math.huge end
    local default = defaults.get(player, "machines", recipe.combined_category)
    local speed = (default and default.proto and default.proto.speed) or 1
    if speed <= 0 then speed = 1 end
    return (recipe.energy or 1) / speed / net
end

-- Picks the recipe to use for the item. Narrowing steps, each only applied while several candidates
-- remain: the item is the main product (not a byproduct), every byproduct is used somewhere in the
-- factory, the recipe is researched. Of what's left, the one needing the fewest raw resources wins.
---@param player LuaPlayer
---@param item FPItemPrototype
---@param ctx ChainContext
---@return FPRecipePrototype[] candidates best first
local function ranked_recipes(player, item, ctx)
    local candidates = usable_recipes(player, item)
    local force = player.force  ---@as LuaForce

    -- Keeps the candidates meeting the condition, unless that would leave none
    ---@param condition fun(recipe: FPRecipePrototype): boolean
    local function narrow(condition)
        if #candidates <= 1 then return end
        local kept = {}
        for _, recipe in ipairs(candidates) do
            if condition(recipe) then table.insert(kept, recipe) end
        end
        if #kept > 0 then candidates = kept end
    end
    -- Recipes with a different main product make the item on the side; multi-product recipes without a
    -- main product (like advanced oil processing) stay, and the byproduct check decides on them
    narrow(function(recipe) return recipe.main_product == nil or is_main_product(recipe, item) end)
    narrow(function(recipe) return byproducts_used(recipe, item, ctx) end)
    narrow(function(recipe) return lib.availability.is_recipe_unlocked(force, recipe) end)

    if #candidates > 1 then
        local costs, buildings = {}, {}
        local by_buildings = lib.globals.preferences(player).chain_fewest_buildings == true
        for _, recipe in ipairs(candidates) do
            costs[recipe] = recipe_cost(player, recipe, item, ctx, new_stack())
            if by_buildings then buildings[recipe] = building_cost(player, recipe, item) end
        end
        table.sort(candidates, function(a, b)
            -- [Factory Planner Tweaks] Preference: fewest buildings for this step first, raw resources break ties
            if by_buildings and buildings[a] ~= buildings[b] then return buildings[a] < buildings[b] end
            if costs[a] ~= costs[b] then return costs[a] < costs[b] end
            return a.name < b.name
        end)
    end
    return candidates
end

-- The best recipe for the item, cached per chain run
---@param player LuaPlayer
---@param item FPItemPrototype
---@param ctx ChainContext
---@return FPRecipePrototype?
local function choose_recipe(player, item, ctx)
    local key = entry_key(item)
    local cached = ctx.choice[key]
    if cached ~= nil then return cached or nil end
    local recipe = ranked_recipes(player, item, ctx)[1]
    ctx.choice[key] = recipe or false
    return recipe
end

-- The recipe the chain builds for the item, or nil if it isn't built: items defined as factory ingredients
-- come from outside, and raw resources are built only when the chain includes them
---@param player LuaPlayer
---@param item FPItemPrototype
---@param options ChainOptions
---@return FPRecipePrototype?
local function chain_recipe(player, item, options)
    local ctx = options.ctx
    local key = entry_key(item)
    if ctx and ctx.supplied and ctx.supplied[key] then return nil end
    local recipe = choose_recipe(player, item, options.ctx)
    if recipe and not options.include_raw and is_raw(recipe) then return nil end
    return recipe
end

-- The item prototypes of a recipe's item and fluid ingredients (fluids at their default temperature)
---@param ingredients Ingredient[]
---@return FPItemPrototype[]
local function items_of(ingredients)
    local items = {}
    for _, ingredient in pairs(ingredients) do
        if ingredient.type == "item" or ingredient.type == "fluid" then
            local proto = ingredient_protos(ingredient)[1]
            if proto then table.insert(items, proto) end
        end
    end
    return items
end

-- Sets up recipe choices for a chain from the given items. Byproducts count as used when something in the
-- factory (outside the rows being replaced) or the chain itself needs them, which depends on the choices
-- made, so the choices are worked out again until the set of needed items stops growing.
---@param player LuaPlayer
---@param roots FPItemPrototype[]
---@param options ChainOptions
---@param existing Floor? rows whose ingredients count as needed
---@return ChainContext
local function make_context(player, roots, options, existing)
    local needed = {}
    -- Marks the ingredients of every row on the floor and below as needed
    ---@param floor Floor
    local function collect(floor)
        for object in floor:iterator() do
            if object.class == "Floor" then collect(object--[[@as Floor]]) else
                for _, ingredient in pairs(object.recipe.proto.ingredients) do needed[entry_key(ingredient)] = true end
            end
        end
    end
    if existing then collect(existing) end
    for _, item in ipairs(roots) do needed[entry_key(item)] = true end

    -- Items set as factory ingredients come from outside, so the chain doesn't build them
    local supplied = {}
    local factory = lib.context.get(player, "Factory")  ---@as Factory?
    if factory and factory.iterator then
        for item in factory:iterator({category="ingredient"}) do
            if item.proto.type == "item" or item.proto.type == "fluid" then supplied[entry_key(item.proto)] = true end
        end
    end
    local ctx = {needed=needed, choice={}, cost={}, supplied=supplied}  ---@type ChainContext
    options.ctx = ctx
    for _ = 1, 4 do
        ctx.choice, ctx.cost = {}, {}
        local before = table_size(needed)
        local queue, seen, index = {}, {}, 1
        for _, item in ipairs(roots) do table.insert(queue, item) end
        while index <= #queue and index <= 2000 do
            local item = queue[index]
            index = index + 1
            local key = entry_key(item)
            if not seen[key] then
                seen[key] = true
                local recipe = chain_recipe(player, item, options)
                if recipe then
                    for _, ingredient in ipairs(items_of(recipe.ingredients)) do
                        needed[entry_key(ingredient)] = true
                        table.insert(queue, ingredient)
                    end
                end
            end
        end
        if table_size(needed) == before then break end
    end
    return ctx
end

-- Finds the items needed by more than one recipe in the chain (or by a recipe and as a root item).
-- These get a single combined production line in the host floor instead of one per branch.
---@param player LuaPlayer
---@param roots FPItemPrototype[]
---@param visited table<string, boolean>
---@param options ChainOptions
---@return table<string, boolean> shared
---@return FPItemPrototype[] order shared items in breadth-first order (closer to the roots first)
local function plan_shared(player, roots, visited, options)
    local parents, protos, queue, expanded = {}, {}, {}, {}
    for _, item in ipairs(roots) do
        local key = entry_key(item)
        parents[key] = parents[key] or {}
        parents[key]["<root>"] = true
        protos[key] = item
        table.insert(queue, item)
    end

    local index = 1
    while index <= #queue and index <= 2000 do
        local item = queue[index]
        index = index + 1
        local key = entry_key(item)
        if not expanded[key] then
            expanded[key] = true
            local recipe = chain_recipe(player, item, options)
            if recipe then
                for _, ingredient in ipairs(items_of(recipe.ingredients)) do
                    local ingredient_key = entry_key(ingredient)
                    if not visited[ingredient_key] and chain_recipe(player, ingredient, options) then
                        parents[ingredient_key] = parents[ingredient_key] or {}
                        parents[ingredient_key][recipe.name] = true
                        protos[ingredient_key] = ingredient
                        table.insert(queue, ingredient)
                    end
                end
            end
        end
    end

    local shared, order, seen = {}, {}, {}
    for _, item in ipairs(queue) do
        local key = entry_key(item)
        if not seen[key] then
            seen[key] = true
            if table_size(parents[key]) >= 2 then
                shared[key] = true
                table.insert(order, protos[key])
            end
        end
    end
    return shared, order
end

-- Adds producing recipes for the given items into the host floor, recursing into each recipe's
-- ingredients. Each recipe with chainable ingredients becomes its own nested subfloor. With merging,
-- shared items are skipped inside branches and built once each, directly in the host floor.
---@param player LuaPlayer
---@param host Floor
---@param items FPItemPrototype[]
---@param visited table<string, boolean>
---@param options ChainOptions
---@param created table<Line, boolean> collects the lines this chain adds
---@return integer added
local function build_into(player, host, items, visited, options, created)
    local added = 0
    local shared, shared_order = {}, {}
    if options.merge_shared then shared, shared_order = plan_shared(player, items, visited, options) end
    local built = {}  ---@type table<string, boolean>

    -- Adds the item's recipe to the floor, then recipes for its ingredients in a subfloor around it
    ---@param floor Floor
    ---@param item FPItemPrototype
    ---@param depth integer
    local function add_producer(floor, item, depth)
        if added >= MAX_LINES then return end
        local recipe = chain_recipe(player, item, options)
        if not recipe then return end

        local line = Line.init(recipe)
        if line:change_machine_to_default(player) == false then return end
        floor:insert(line)
        line.recipe:apply_temperature_defaults(player, item)
        line.machine:reset(player)
        line:setup_beacon(player)
        added = added + 1
        created[line] = true
        line.chain_built = true  -- lets the player switch the recipe later
        line.chain_item = {type=item.type, name=item.name}
        built[entry_key(item)] = true

        if depth >= MAX_DEPTH then return end
        local subfloor = nil  ---@type Floor?
        for _, ingredient in ipairs(items_of(recipe.ingredients)) do
            local key = entry_key(ingredient)
            if not visited[key] and not shared[key] and chain_recipe(player, ingredient, options) then
                subfloor = subfloor or wrap_line(line)
                lib.globals.set_subfloor_expanded(player, subfloor, start_open(player))
                visited[key] = true
                add_producer(subfloor, ingredient, depth + 1)
                visited[key] = nil
            end
        end
    end

    for _, item in ipairs(items) do
        local key = entry_key(item)
        if not visited[key] and not built[key] then
            visited[key] = true
            add_producer(host, item, 1)
            visited[key] = nil
        end
    end
    -- Combined production lines for the shared items, next to the branches that use them
    for _, item in ipairs(shared_order) do
        local key = entry_key(item)
        if not visited[key] and not built[key] then
            visited[key] = true
            add_producer(host, item, 1)
            visited[key] = nil
        end
    end
    return added
end

-- The floor a row's chain goes into: the subfloor it is or heads, otherwise a new one around it
---@param player LuaPlayer
---@param line LineObject
---@return Floor
local function host_for(player, line)
    local host  ---@type Floor
    if line.class == "Floor" then
        host = line  ---@as Floor
    elseif line.parent.level > 1 and line.previous == nil then
        host = line.parent  ---@as Floor
    else
        host = wrap_line(line--[[@as Line]])
    end
    lib.globals.set_subfloor_expanded(player, host, start_open(player))
    return host
end

-- Things the row makes, so the chain doesn't loop back into them
---@param line LineObject
---@return table<string, boolean>
local function row_products(line)
    local visited = {}
    local relevant_line = (line.class == "Floor") and line.first or line  ---@as Line
    for _, product in pairs(relevant_line.recipe.proto.products) do visited[entry_key(product)] = true end
    return visited
end

-- Wraps up a chain run: merges the new recipes with copies already in the factory (with merging on),
-- recalculates, removes the rows it added that end up idle, and reports what was added
---@param player LuaPlayer
---@param host Floor
---@param added integer
---@param created table<Line, boolean>
---@param options ChainOptions
local function finish(player, host, added, created, options)
    if options.merge_shared and added > 0 then
        tree.merge_duplicates(tree.top_floor_of(host), created, true)
        tree.keep_context_alive(player)
    end
    solver.update(player, nil, true)

    -- Rows that do nothing (the factory already has the item, e.g. as another row's leftover) go again
    for _ = 1, 4 do
        if tree.prune_idle(created) == 0 then break end
        tree.keep_context_alive(player)
        solver.update(player, nil, true)
    end

    local remaining = 0  -- merging and pruning remove some of the added lines again
    for line, _ in pairs(created) do
        if tree.reaches_factory(line) then remaining = remaining + 1 end
    end
    lib.cursor.create_flying_text(player, {"fp.chain_built", (added > 0) and remaining or 0})
    lib.gui.run_refresh(player, "production")
end

---@class ChainRequest
---@field mode "item" | "line" | "scratch"
---@field line_id ObjectID?
---@field item_category_id integer?
---@field item_id integer?

-- The item a chain request names, if any
---@param request ChainRequest
---@return FPItemPrototype?
local function request_item(request)
    if not request.item_id then return nil end
    return prototyper.util.find("items", request.item_id, request.item_category_id)  ---@as FPItemPrototype?
end

-- The factory's product targets that can be built (items and fluids)
---@param factory Factory
---@return FPItemPrototype[]
local function factory_products(factory)
    local items = {}
    for product in factory:iterator({category="product"}) do
        local proto = product.proto
        if (proto.type == "item" or proto.type == "fluid") and not proto.special then table.insert(items, proto) end
    end
    return items
end

-- Builds chains for every product of the factory at once, on its top floor. Products used by other
-- products' recipes are shared like any other ingredient. By default the top floor is cleared first.
---@param player LuaPlayer
---@param options ChainOptions
local function run_factory(player, options)
    local factory = lib.context.get(player, "Factory")  ---@as Factory?
    if not factory then return end
    local roots = factory_products(factory)
    if #roots == 0 then
        lib.cursor.create_flying_text(player, {"fp.chain_no_products"})
        return
    end
    local top = factory.top_floor
    local keep = lib.globals.preferences(player).whole_factory_keep == true
    if not keep then
        local objects = {}
        for object in top:iterator() do table.insert(objects, object) end
        for _, object in ipairs(objects) do top:remove(object) end
    end
    lib.context.set(player, top)

    make_context(player, roots, options, keep and top or nil)
    local created = {}
    finish(player, top, build_into(player, top, roots, {}, options, created), created, options)
end

-- Runs a chain request with the given options
---@param player LuaPlayer
---@param request ChainRequest
---@param options ChainOptions
function _chain.run(player, request, options)
    if request.mode == "factory" then run_factory(player, options) return end
    local line = request.line_id and OBJECT_INDEX[request.line_id]  ---@as LineObject?
    local item = request_item(request)
    local factory = lib.context.get(player, "Factory")  ---@as Factory?
    local existing = factory and factory.top_floor or nil

    if request.mode == "line" then
        if not line then return end
        local ingredients  ---@type FPItemPrototype[]
        if line.class == "Floor" then  -- the subfloor's own inputs, as calculated
            ingredients = {}
            for _, floor_item in pairs(line.ingredients) do
                local proto = floor_item.proto
                if (proto.type == "item" or proto.type == "fluid") and not proto.special then
                    table.insert(ingredients, proto)
                end
            end
        else
            ingredients = items_of(line.recipe.proto.ingredients)
        end

        make_context(player, ingredients, options, existing)
        local chainable = {}
        for _, ingredient in ipairs(ingredients) do
            if chain_recipe(player, ingredient, options) then table.insert(chainable, ingredient) end
        end
        if #chainable == 0 then
            lib.cursor.create_flying_text(player, {"fp.chain_no_ingredients"})
            return
        end
        local host, created = host_for(player, line), {}
        finish(player, host, build_into(player, host, chainable, row_products(line), options, created), created, options)

    elseif item then
        make_context(player, {item}, options, existing)
        if not chain_recipe(player, item, options) then
            lib.cursor.create_flying_text(player, {"fp.chain_no_single_recipe", item.localised_name})
            return
        end
        local host, visited, created  ---@type Floor, table<string, boolean>, table<Line, boolean>
        if request.mode == "item" and line then
            host, visited = host_for(player, line), row_products(line)
        else
            host, visited = lib.context.get(player, "Floor"), {}  ---@as Floor
        end
        created = {}
        finish(player, host, build_into(player, host, {item}, visited, options, created), created, options)
    end
end


-- ** SWITCHING RECIPES **

-- Chain options from the player's preferences, for chains built without the dialog
---@param player LuaPlayer
---@return ChainOptions
local function default_options(player)
    local preferences = lib.globals.preferences(player)
    return {include_raw=(preferences.chain_include_raw ~= false), merge_shared=(preferences.chain_merge_shared ~= false)}
end

-- The row a switch acts on: a subfloor's defining recipe stands for the whole subfloor
---@param object LineObject
---@return LineObject row
---@return Line line
local function switch_row(object)
    if object.class == "Floor" then return object, object--[[@as Floor]].first end
    local parent = object.parent  ---@as Floor
    if parent.level > 1 and parent.first == object then return parent, object--[[@as Line]] end
    return object, object--[[@as Line]]
end

-- The item a row is for: the one the chain built it for, else its recipe's main or only product
---@param line Line
---@return FPItemPrototype?
local function line_item(line)
    if line.chain_item then
        return prototyper.util.find("items", line.chain_item.name, line.chain_item.type)  ---@as FPItemPrototype?
    end
    local proto = line.recipe.proto
    local product = proto.main_product or (#proto.products == 1 and proto.products[1]) or nil
    if not product then return nil end
    return prototyper.util.find("items", product.name, product.type)  ---@as FPItemPrototype?
end

-- Switch recipe leaves recycling recipes out, unless nothing else can make the item
---@param recipes FPRecipePrototype[]
---@return FPRecipePrototype[]
local function without_recycling(recipes)
    local kept = {}
    for _, recipe in ipairs(recipes) do
        if not recipe.recycling then table.insert(kept, recipe) end
    end
    return (#kept > 0) and kept or recipes
end

-- The recipes a row could switch to, best first, or nil if it can't switch
---@param player LuaPlayer
---@param object LineObject
---@return FPRecipePrototype[]?
function _chain.switch_options(player, object)
    local _, line = switch_row(object)
    if not line then return nil end  -- any row can switch, not only ones the chain added
    local item = line_item(line)
    if not item then return nil end
    local factory = lib.context.get(player, "Factory")  ---@as Factory?
    local options = default_options(player)
    make_context(player, {item}, options, factory and factory.top_floor or nil)
    local recipes = without_recycling(ranked_recipes(player, item, options.ctx))
    if #recipes < 2 then return nil end
    return recipes
end

-- Whether Switch recipe applies: another usable, non-recycling recipe makes the row's item
---@param player LuaPlayer
---@param object LineObject
---@return boolean
function _chain.can_switch(player, object)
    local _, line = switch_row(object)
    if not line or line.class ~= "Line" then return false end
    local item = line_item(line)
    return item ~= nil and #without_recycling(usable_recipes(player, item)) >= 2
end

-- Replaces the row, and everything nested in it, with the given recipe and builds a new chain below it
---@param player LuaPlayer
---@param object LineObject
---@param recipe FPRecipePrototype
function _chain.switch(player, object, recipe)
    local row, old_line = switch_row(object)
    local item = line_item(old_line)
    local floor = row.parent  ---@as Floor
    local in_view = lib.context.get(player, "Floor")

    local line = Line.init(recipe)
    if line:change_machine_to_default(player) == false then
        lib.cursor.create_flying_text(player, {"fp.chain_switch_failed"})
        return
    end
    floor:replace(row, line)
    if item then line.recipe:apply_temperature_defaults(player, item) end
    line.machine:reset(player)
    line:setup_beacon(player)
    line.chain_built = true
    line.chain_item = item and {type=item.type, name=item.name} or nil
    if in_view == row then lib.context.set(player, floor) end

    local options = default_options(player)
    local ingredients = items_of(recipe.ingredients)
    local factory = lib.context.get(player, "Factory")  ---@as Factory?
    make_context(player, ingredients, options, factory and factory.top_floor or nil)
    local chainable = {}
    for _, ingredient in ipairs(ingredients) do
        if chain_recipe(player, ingredient, options) then table.insert(chainable, ingredient) end
    end
    local created = {[line]=true}
    local added = 0
    if #chainable > 0 then
        local host = host_for(player, line)
        added = build_into(player, host, chainable, row_products(line), options, created)
    end
    finish(player, floor, added + 1, created, options)
end

-- Asks for the chain options first, unless the player chose to skip that in preferences
---@param player LuaPlayer
---@param request ChainRequest
function _chain.request(player, request)
    local preferences = lib.globals.preferences(player)
    if preferences.chain_ask == false then
        _chain.run(player, request, default_options(player))
    else
        lib.gui.open_dialog(player, {dialog="chain", modal_data={request=request,
            keep_existing=(preferences.whole_factory_keep == true)}})
    end
end

-- A chain request for one item, building into the given row
---@param line LineObject
---@param item FPItemPrototype
---@return ChainRequest
function _chain.item_request(line, item)
    return {mode="item", line_id=line.id, item_category_id=item.category_id, item_id=item.id}
end

-- /fpt-why <item>: every recipe that makes the item, why it is excluded or what it costs, best first.
-- Follows unobtainable ingredients down so one run shows where a chain breaks.
---@param player LuaPlayer
---@param name string
---@return string[] lines
function _chain.explain(player, name)
    local first = prototyper.util.find("items", name, "item")
        or ingredient_protos({type = "fluid", name = name})[1]
    if not first then return {"Unknown item or fluid: " .. name} end
    local location = current_location(player)
    local lines = {"Planet: " .. (location and location.name or "none")}
    local options = {include_raw = true, merge_shared = true}
    make_context(player, {first}, options, nil)
    local ctx = options.ctx  ---@as ChainContext
    local seen = {}

    -- A cost as text
    local function show(cost)
        if cost == math.huge then return "none (makes none net)" end
        return (cost >= UNOBTAINABLE) and "unobtainable" or string.format("%.3g", cost)
    end

    -- Prints the item's recipes, then follows its unobtainable ingredients down
    local function explain(item, depth)
        local key = entry_key(item)
        if seen[key] or depth > 6 then return end
        seen[key] = true
        local pad = string.rep("  ", depth)
        table.insert(lines, pad .. item.name .. " (" .. item.type .. ")")

        local category_map = RECIPE_MAPS.produce[item.category_id]
        local map = category_map and category_map[item.id] or {}
        local any = false
        for recipe_id, _ in pairs(map) do
            any = true
            local recipe = prototyper.util.find("recipes", recipe_id, nil)  ---@as FPRecipePrototype
            local reason = unusable_reason(player, recipe, location)
            if reason then table.insert(lines, pad .. "  x " .. recipe.name .. ": " .. reason) end
        end
        if not any then table.insert(lines, pad .. "  no recipe makes it") end

        local broken = {}
        for _, recipe in ipairs(usable_recipes(player, item)) do
            local cost = recipe_cost(player, recipe, item, ctx, new_stack())
            local parts = {}
            for _, ingredient in pairs(recipe.ingredients) do
                local part = ingredient.name
                if ingredient.type == "item" or ingredient.type == "fluid" then
                    local proto, sub = nil, nil
                    for _, variant in ipairs(ingredient_protos(ingredient)) do
                        local cost = raw_cost(player, variant, ctx, new_stack())
                        if not sub or cost < sub then proto, sub = variant, cost end
                    end
                    sub = sub or 1
                    part = part .. "=" .. show(sub)
                    if proto and sub >= UNOBTAINABLE then table.insert(broken, proto) end
                else part = part .. "=" .. ingredient.type end
                table.insert(parts, part)
            end
            table.insert(lines, string.format("%s  %s: %s%s [%s]", pad, recipe.name, show(cost),
                is_raw(recipe) and " raw" or "", table.concat(parts, ", ")))
        end
        for _, proto in ipairs(broken) do explain(proto, depth + 1) end
    end

    explain(first, 0)
    return lines
end

return _chain
