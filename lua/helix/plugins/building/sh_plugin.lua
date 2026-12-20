local PLUGIN = PLUGIN

PLUGIN.name = "Building"
PLUGIN.author = "Sunshi"
PLUGIN.description = "Grid building system for helix roleplay schema."

-- This addon builds on hlx_entity (ownership, the limit of entities, the item
-- base and what is done when an item is placed: ix.entityplacing). Loaded in
-- any order, so nothing here may call hlx_entity at load: only when it runs.
ix.entityplacing = ix.entityplacing or {}

-- Every deployable item (hlx_entity) is now deployed with the construction
-- tool, the one with the grid, instead of the basic deploy tool.
ix.entityplacing.deployWeapon = "ix_building"
ix.entityplacing.deployTools = ix.entityplacing.deployTools or {}
ix.entityplacing.deployTools["ix_building"] = true

-- Whether `client` owns a prop: placed by them with the construction system
-- (a character id on the entity), or spawned under Helix's prop protection
-- (its "owner" net var).
function ix.entityplacing.OwnsProp(entity, client)
    if (not IsValid(entity) or not IsValid(client)) then return false end
    if (ix.entityplacing.IsOwner(entity, client)) then return true end

    -- What the player made with a tool (the entity's creator).
    if (entity.GetCreator and entity:GetCreator() == client) then return true end

    local character = client:GetCharacter()

    return character ~= nil and entity:GetNetVar("owner", 0) == character:GetID()
end

-- The most props one duplication can hold. Not a rule of the game: the
-- messages that carry a duplication count its props on 8 bits. What limits what
-- a player can have is their own total of props (and of entities), checked when
-- the duplication is placed.
ix.entityplacing.MAX_DUPE_PROPS = 255

-- The prop `client` is aiming at within `range`: what a line of sight hits
-- first, props attached to another prop included. A prop that's attached
-- (a child of the one it sits on) doesn't stop a trace, so the ray would go
-- through it to the prop under it; they're checked against their own box
-- instead and win when the ray reaches them before whatever the trace hit.
function ix.entityplacing.TraceProp(client, range)
    local start = client:GetShootPos()
    local delta = client:GetAimVector() * range
    local trace = util.TraceLine({start = start, endpos = start + delta, filter = client})
    local best = trace.Hit and trace.Entity or nil
    local bestFraction = trace.Hit and trace.Fraction or math.huge

    for _, entity in ipairs(ents.FindInSphere(start, range + 100)) do
        if (entity ~= best and entity:GetClass() == "prop_physics" and IsValid(entity:GetParent())
        and entity:GetNWBool("constructed", false)) then
            local _, _, fraction = util.IntersectRayWithOBB(start, delta, entity:GetPos(), entity:GetAngles(), entity:OBBMins(), entity:OBBMaxs())

            if (fraction and fraction < bestFraction) then
                best, bestFraction = entity, fraction
            end
        end
    end

    return best
end

-- The weapons that place props with the grid: the one-shot construction tool
-- and the hammer. They share the ghost, the grid, the keys and the server's
-- placing code.
local BUILDING_TOOLS = {ix_building = true, ix_hammer = true}

function ix.entityplacing.IsBuildingTool(weapon)
    return IsValid(weapon) and BUILDING_TOOLS[weapon:GetClass()] == true
end

ix.config.Add("buildingAttachProps", false, "When enabled, a prop placed on top of another prop is attached to it (the whole stack to its base prop) and follows it when it is moved. Disabled by default.", nil, {
    category = "Building"
})

ix.config.Add("buildingBlockUnderPlayer", true, "When enabled, a prop can't be placed under the player who places it (it is shown in red), so nobody can build a tower to climb up.", nil, {
    category = "Building"
})

ix.config.Add("buildingWallAdapt", true, "When enabled, a flat prop (a poster, a sign, a plate) placed on a wall is turned to lie flat against it, whatever way its model was made.", nil, {
    category = "Building"
})

ix.config.Add("buildingSilentNotices", true, "When enabled, the notifications of the building tools (placing, deleting, collapsing, prices...) are shown without Helix's notification sound. Other notifications keep theirs.", nil, {
    category = "Building"
})

-- The price of props from the hammer (and of duplications of them): nothing
-- by default. A prop's price comes from its size, between PRICE_MIN and
-- PRICE_MAX, times the multiplier.
ix.config.Add("buildingPaidProps", true, "When enabled, every prop placed with the hammer (and every prop of a duplication) costs money, according to its size. Props placed from inventory items are not charged.", nil, {
    category = "Building"
})

ix.config.Add("buildingPriceMultiplier", 1, "Multiplier applied to the price of props (their price goes from 1 to 10 according to their size, then is multiplied by this and rounded). 0 makes them free.", nil, {
    data = {min = 0, max = 1000, decimals = 2},
    category = "Building"
})

ix.config.Add("buildingKeepPaidProps", false, "With paid props: once a character has paid for a prop (a model), they can place it again for free, as many times as they want, for good. Each model is paid once, per character. Only matters when buildingPaidProps is enabled.", nil, {
    category = "Building"
})

ix.config.Add("buildingPropInventory", false, "With paid props: a prop bought and then deleted with the hammer goes back to the character's own stock (shown in the hammer's menu) instead of being lost, and placing a prop that is in stock doesn't cost anything: it takes one from the stock. Only matters when buildingPaidProps is enabled.", nil, {
    category = "Building"
})

ix.config.Add("buildingRefundProps", true, "With paid props: deleting a prop that was bought with the hammer gives back part of what it cost (see buildingRefundRatio). Not compatible with buildingPropInventory (the stock of props takes over: nothing is refunded while it is enabled) nor with buildingKeepPaidProps (a model paid for is free for good: refunding it would be a gain). Only matters when buildingPaidProps is enabled.", nil, {
    category = "Building"
})

ix.config.Add("buildingRefundRatio", 0.5, "Part of the price given back when a bought prop is deleted, from 0 (nothing) to 1 (everything), e.g. 0.5 = half. Only matters when buildingRefundProps is enabled.", nil, {
    data = {min = 0, max = 1, decimals = 2},
    category = "Building"
})

ix.entityplacing.PRICE_MIN = 1
ix.entityplacing.PRICE_MAX = 10
-- The character data the paid models are kept in: {[model] = true}.
ix.entityplacing.UNLOCKED_KEY = "entUnlockedProps"
ix.entityplacing.MAX_UNLOCKED = 3000
-- ...and the stock of props: {[model] = count}.
ix.entityplacing.STOCK_KEY = "entPropStock"
ix.entityplacing.MAX_STOCK_MODELS = 500
ix.entityplacing.MAX_STOCK_COUNT = 999
-- The diagonal of a model's box (units) at which the price is the lowest and
-- at which it is the highest; the sizes between are priced on a log scale (a
-- prop twice as big isn't twice the price, there are very many sizes).
ix.entityplacing.PRICE_SMALL_SIZE = 20
ix.entityplacing.PRICE_LARGE_SIZE = 400

local boundsCache = {}

-- The model's box (mins, maxs), measured once per model on a temporary
-- entity - the same on the server and the clients, so both get the same price.
-- Whether a model can be shown as a ghost. The game only knows a model as
-- valid once it has loaded it, so one that is on the disk (an addon's,
-- Workshop's, Steam's) is asked for first.
function ix.entityplacing.CanGhostModel(model)
	if (not isstring(model) or model == "" or string.GetExtensionFromFilename(model) ~= "mdl") then return false end

	if (util.IsValidModel(model)) then return true end

	if (not file.Exists(model, "GAME")) then return false end

	util.PrecacheModel(model)

	return util.IsValidModel(model) or true
end

function ix.entityplacing.GetModelBounds(model)
    model = string.lower(tostring(model or ""))

    local cached = boundsCache[model]

    if (cached) then return cached[1], cached[2] end

    local mins, maxs

    local entity = SERVER and ents.Create("prop_physics") or (CLIENT and ClientsideModel(model, RENDERGROUP_OTHER))

    if (IsValid(entity)) then
        if (SERVER) then
            entity:SetModel(model)
        else
            -- Never drawn: this runs for every model the menu lists, and a
            -- client model that is drawn shows up in the world for a moment.
            entity:SetNoDraw(true)
            entity:SetPos(Vector(0, 0, -16384))
        end

        mins, maxs = entity:GetModelBounds()
        entity:Remove()
    end

    -- A model that couldn't be measured is priced as a small one (and
    -- measured again next time).
    if (not mins or not maxs or (maxs - mins):Length() <= 0) then
        return Vector(-8, -8, -8), Vector(8, 8, 8)
    end

    boundsCache[model] = {mins, maxs}

    return mins, maxs
end

-- Whether props from the hammer cost anything.
function ix.entityplacing.IsPaid()
    return ix.config.Get("buildingPaidProps", true) == true
end

-- A prop's price before the multiplier: PRICE_MIN to PRICE_MAX by size, or by
-- durability (size and material together) when props have one.
function ix.entityplacing.GetBasePrice(model)
    local value, small, large

    if (ix.entityplacing.DurabilityEnabled()) then
        value = ix.entityplacing.GetBaseDurability(model)
        small, large = ix.entityplacing.PRICE_LOW_DURABILITY, ix.entityplacing.PRICE_HIGH_DURABILITY
    else
        local mins, maxs = ix.entityplacing.GetModelBounds(model)

        value = math.max((maxs - mins):Length(), 1)
        small, large = ix.entityplacing.PRICE_SMALL_SIZE, ix.entityplacing.PRICE_LARGE_SIZE
    end

    local fraction = math.Clamp(math.log(math.max(value, 1) / small) / math.log(large / small), 0, 1)

    return math.Round(ix.entityplacing.PRICE_MIN + (ix.entityplacing.PRICE_MAX - ix.entityplacing.PRICE_MIN) * fraction)
end

-- Whether paid models are kept once paid for.
function ix.entityplacing.KeepsPaidProps()
    return ix.config.Get("buildingKeepPaidProps", false) == true
end

-- Whether `character` has already paid for this model (and so, with the
-- option on, places it for free). The data is the character's: the server
-- has it, and so does the owning client.
function ix.entityplacing.IsUnlocked(character, model)
    if (not character or not ix.entityplacing.KeepsPaidProps()) then return false end

    local unlocked = character:GetData(ix.entityplacing.UNLOCKED_KEY, nil)

    return istable(unlocked) and unlocked[string.lower(tostring(model or ""))] == true
end

-- Whether the stock of props is in use (it only goes with paid props).
function ix.entityplacing.StockEnabled()
    return ix.entityplacing.IsPaid() and ix.config.Get("buildingPropInventory", false) == true
end

-- Whether deleting a bought prop gives money back. The stock of props and
-- paid-for-good models both take over from it.
function ix.entityplacing.RefundEnabled()
    return ix.entityplacing.IsPaid() and ix.config.Get("buildingRefundProps", true) == true
        and not ix.entityplacing.StockEnabled() and not ix.entityplacing.KeepsPaidProps()
end

-- What is given back for a prop that was bought for `paid`: the configured
-- part of it (from 0 to 1), rounded.
function ix.entityplacing.GetRefund(paid)
    if (not ix.entityplacing.RefundEnabled()) then return 0 end

    local ratio = math.Clamp(tonumber(ix.config.Get("buildingRefundRatio", 0.5)) or 0, 0, 1)

    return math.max(math.Round((tonumber(paid) or 0) * ratio), 0)
end

-- How many props of this model `character` has in stock. The data is the
-- character's: the server has it, and so does the owning client.
function ix.entityplacing.GetStock(character, model)
    if (not character or not ix.entityplacing.StockEnabled()) then return 0 end

    local stock = character:GetData(ix.entityplacing.STOCK_KEY, nil)

    return istable(stock) and math.max(math.floor(tonumber(stock[string.lower(tostring(model or ""))]) or 0), 0) or 0
end

-- What placing one prop of this model costs: 0 when props are free, or when
-- `character` (optional) won't pay for it: it was already paid for (and paid
-- models are kept) or one is in stock.
function ix.entityplacing.GetPrice(model, character)
    if (not ix.entityplacing.IsPaid()) then return 0 end

    if (character and (ix.entityplacing.IsUnlocked(character, model) or ix.entityplacing.GetStock(character, model) > 0)) then
        return 0
    end

    -- A price an administrator set for this prop: it is the price.
    local admin = ix.entityplacing.admin
    local fixed = admin and admin.GetPropPrice and admin.GetPropPrice(model)

    if (fixed ~= nil) then return fixed end

    local multiplier = tonumber(ix.config.Get("buildingPriceMultiplier", 1)) or 1

    return math.max(math.Round(ix.entityplacing.GetBasePrice(model) * multiplier), 0)
end

-- "$10", the way prices and the money lost are shown.
function ix.entityplacing.FormatPrice(amount)
    return (ix.currency and ix.currency.symbol or "$") .. amount
end

-- What a list of models costs together, for `character`, who pays for each
-- prop except:
--  - a model already paid for, when paid models are kept (every prop of it is
--    free) - and then a model not paid for yet is paid once, by its first prop;
--  - the props in stock (the stock of each model is used first).
-- Returns the price, what is taken from the stock ({[model] = count}) and what
-- is paid for in each model ({[model] = price}).
function ix.entityplacing.GetModelsPrice(models, character)
    local total, uses, paid = 0, {}, {}

    if (not ix.entityplacing.IsPaid()) then return 0, uses, paid end

    local counts, order = {}, {}

    for _, model in ipairs(models) do
        model = string.lower(tostring(model))

        if (not counts[model]) then
            counts[model] = 0
            order[#order + 1] = model
        end

        counts[model] = counts[model] + 1
    end

    for _, model in ipairs(order) do
        local price = ix.entityplacing.GetPrice(model)

        if (price > 0 and not ix.entityplacing.IsUnlocked(character, model)) then
            local used = math.min(counts[model], ix.entityplacing.GetStock(character, model))
            local left = counts[model] - used

            if (used > 0) then uses[model] = used end

            if (left > 0) then
                local cost = ix.entityplacing.KeepsPaidProps() and price or price * left

                total = total + cost
                paid[model] = cost
            end
        end
    end

    return total, uses, paid
end

-- What the hammer's player pays for the next click: the prop being placed, or
-- all the props of the duplication (`dupeProps`, the duplication's props).
-- Only what the hammer places is charged, not items from the inventory.
function ix.entityplacing.GetPlacingPrice(furniture, dupeProps, character)
    if (not istable(furniture) or not furniture.free) then return 0 end

    if (furniture.dupe and istable(dupeProps)) then
        local models = {}

        for _, prop in ipairs(dupeProps) do
            models[#models + 1] = prop.model
        end

        return (ix.entityplacing.GetModelsPrice(models, character))
    end

    return (ix.entityplacing.GetModelsPrice({furniture.model}, character))
end

if (SERVER) then

    -- Paid models are kept: after paying, `models` are the character's for
    -- good (only the ones that cost something, and only with the option on).
    function ix.entityplacing.UnlockModels(character, models)
        if (not character or not ix.entityplacing.KeepsPaidProps()) then return end

        local current = character:GetData(ix.entityplacing.UNLOCKED_KEY, nil)
        local unlocked, count, changed = {}, 0, false

        if (istable(current)) then
            for model in pairs(current) do
                unlocked[model] = true
                count = count + 1
            end
        end

        for _, model in ipairs(models) do
            model = string.lower(tostring(model))

            if (not unlocked[model] and count < ix.entityplacing.MAX_UNLOCKED and ix.entityplacing.GetPrice(model) > 0) then
                unlocked[model] = true
                count = count + 1
                changed = true
            end
        end

        -- (a new table: that is what saves it and sends it to the player)
        if (changed) then
            character:SetData(ix.entityplacing.UNLOCKED_KEY, unlocked)
        end
    end

    -- Takes `uses` ({[model] = count}) out of the character's stock.
    function ix.entityplacing.UseStock(character, uses)
        if (not character or not next(uses)) then return end

        local stock = {}

        for model, count in pairs(character:GetData(ix.entityplacing.STOCK_KEY, nil) or {}) do
            stock[model] = count
        end

        for model, count in pairs(uses) do
            stock[model] = (stock[model] or 0) - count

            if (stock[model] <= 0) then stock[model] = nil end
        end

        character:SetData(ix.entityplacing.STOCK_KEY, stock)
    end

    -- A prop that was bought goes back to the character's stock (when the
    -- stock is in use): returns the new count, or nil when nothing was added
    -- (a model that is theirs for good anyway, or a full stock).
    function ix.entityplacing.AddStock(character, model, count)
        if (not character or not ix.entityplacing.StockEnabled()) then return end

        model = string.lower(tostring(model))

        if (ix.entityplacing.IsUnlocked(character, model)) then return end

        local stock, models = {}, 0

        for key, value in pairs(character:GetData(ix.entityplacing.STOCK_KEY, nil) or {}) do
            stock[key] = value
            models = models + 1
        end

        if (not stock[model] and models >= ix.entityplacing.MAX_STOCK_MODELS) then return end
        if ((stock[model] or 0) >= ix.entityplacing.MAX_STOCK_COUNT) then return end

        stock[model] = (stock[model] or 0) + (count or 1)
        character:SetData(ix.entityplacing.STOCK_KEY, stock)

        return stock[model]
    end
end

-- Grid-cell construction system: shared snapping math plus the client-side
-- drawing of the two placement grids (world grid + prop footprint grid).
-- Loaded before the rest since ix_building.lua (the construction tool) calls
-- into ix.grid as soon as it starts updating its ghost.
ix.util.Include("grid/sh_grid.lua")
ix.util.Include("grid/cl_grid_draw.lua")

-- Durability and stability of placed props (shared: configs, material,
-- durability and what the price follows), then the administrators' settings
-- of the hammer's menu.
ix.util.Include("sh_durability.lua")
ix.util.Include("sh_hammer_admin.lua")
ix.util.Include("sh_permissions.lua")

ix.util.Include("sv_hooks.lua")
ix.util.Include("sv_hammer.lua")
ix.util.Include("sv_durability.lua")
ix.util.Include("sv_hammer_admin.lua")
ix.util.Include("cl_hooks.lua")
ix.util.Include("cl_interface.lua")
ix.util.Include("cl_durability.lua")
ix.util.Include("cl_hammer_data.lua")
ix.util.Include("cl_hammer_admin.lua")
ix.util.Include("cl_duplicator_data.lua")
ix.util.Include("cl_duplicator.lua")
ix.util.Include("sh_buildplan.lua")
ix.util.Include("sh_paint.lua")
ix.util.Include("sh_graffiti.lua")
ix.util.Include("sh_toolgun.lua")
ix.util.Include("sh_dupefile.lua")
ix.util.Include("sv_dupefile.lua")
ix.util.Include("cl_dupefile.lua")
ix.util.Include("sv_toolgun.lua")
ix.util.Include("sv_toolaccess.lua")
ix.util.Include("sv_toolplace.lua")
ix.util.Include("cl_toolgun.lua")
-- (the categories of the props packs that fill their own tree)
if (SERVER) then
    AddCSLuaFile("cl_packs.lua")
else
    include("cl_packs.lua")
end
ix.util.Include("cl_hammer.lua")

-- hlx_entity is what places the items the construction tool is given: say so
-- once everything is loaded if it isn't there.
function PLUGIN:InitializedPlugins()
    if (SERVER and not ix.entityplacing.CompleteDeploy) then
        ErrorNoHalt("[hlx_building] hlx_entity is missing: items can't be deployed. Install hlx_entity next to hlx_building.\n")
    end

    if (CLIENT) then
        self:InstallSelectorWrapper()
    end
end
