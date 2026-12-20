-- Durability and stability of the props placed with the construction system
-- (shared: the server decides, the clients show and price it the same way).
--
--  - Durability: a placed prop has hit points, from its size and from the
--    material it looks to be made of. It loses them when it is attacked and
--    is destroyed at 0. With the option on, the price of a prop follows its
--    durability instead of its size alone.
--  - Stability: a prop must be held up: standing on the ground or resting on a
--    prop that is (100%, however tall the stack), or at least stuck to one
--    (a little less). One nothing holds collapses after a short delay.

ix.entityplacing = ix.entityplacing or {}

ix.config.Add("buildingDurability", true, "When enabled, placed props have a durability (from their size and their material): they lose it when attacked and are destroyed at 0, and the price of a prop (see buildingPaidProps) follows its durability instead of its size alone.", nil, {
    category = "Building"
})

-- What the multiplier's 1 stands for: the durability a prop gets from its size
-- and its material (GetBaseDurability) is divided by 16 before the
-- multiplier, so the setting reads 1 for the usual durability.
ix.entityplacing.DURABILITY_SCALE = 0.0625

ix.config.Add("buildingDurabilityMultiplier", 1, "Multiplier applied to the durability of the props placed from now on (1 = the usual durability, 0.5 = half of it, 2 = twice as resistant). It doesn't change their price. Only matters when buildingDurability is enabled.", nil, {
    data = {min = 0.001, max = 100, decimals = 4},
    category = "Building"
})

ix.config.Add("buildingDurabilityMax", 1000, "The most durability a prop can have, whatever its size and material (after the multiplier). Only matters when buildingDurability is enabled.", nil, {
    data = {min = 1, max = 100000, decimals = 0},
    category = "Building"
})

ix.config.Add("buildingDurabilityRegen", true, "When enabled, a prop that lost durability gets it back little by little once it has not been damaged for buildingDurabilityRegenDelay seconds (a prop that nothing holds up keeps wearing down instead). Only matters when buildingDurability is enabled.", nil, {
    category = "Building"
})

ix.config.Add("buildingDurabilityRegenDelay", 30, "Seconds without damage before a prop starts to regain its durability. Only matters when buildingDurabilityRegen is enabled.", nil, {
    data = {min = 1, max = 3600},
    category = "Building"
})

ix.config.Add("buildingDurabilityRegenRate", 0.01, "The part of its maximum durability a prop regains every second once it regenerates, from 0.001 to 1: 0.01 = 1%, so it takes about 100 seconds to be whole again. Only matters when buildingDurabilityRegen is enabled.", nil, {
    data = {min = 0.001, max = 1, decimals = 3},
    category = "Building"
})

ix.config.Add("buildingDurabilityHud", true, "Shows the durability of the placed prop under the crosshair when looking at it. Only matters when buildingDurability is enabled.", nil, {
    category = "Building"
})

ix.config.Add("buildingStabilityHud", true, "Shows the stability of the placed prop under the crosshair when looking at it. Only matters when buildingStability is enabled.", nil, {
    category = "Building"
})

ix.config.Add("buildingHudOnChange", false, "When enabled, the durability and stability under the crosshair only show when something happens: for buildingHudChangeSeconds after the prop's durability or stability changed (it was hit, repaired, lost its support...), and for as long as a prop is not fully stable (under 100%). A prop that is whole and held up shows nothing. Disabled by default: the indicator is always shown. Only matters when buildingDurabilityHud or buildingStabilityHud is enabled.", nil, {
    category = "Building"
})

ix.config.Add("buildingHudChangeSeconds", 4, "How long (seconds) the durability and stability stay on screen after a change. Only matters when buildingHudOnChange is enabled.", nil, {
    data = {min = 1, max = 60},
    category = "Building"
})

ix.config.Add("buildingStability", true, "When enabled, a placed prop must be held up: standing on the ground, or resting on a prop that is held up itself (how high the stack is doesn't matter: 100%). One that is only stuck to a prop (beside it, or hanging from it) with nothing under it holds, but less well (see buildingStabilityLoss). One with nothing at all, or whose support is gone, collapses after buildingStabilityDelay seconds.", nil, {
    category = "Building"
})

ix.config.Add("buildingStabilityLoss", 0.1, "Stability a prop loses for each prop it is only stuck to (beside it or hanging from it, with nothing under it), from 0 to 0.5: 0.1 = 10%, so a prop stuck to the side of a stable one is at 90%, the next one stuck to that at 80%, and so on; a prop at 0% collapses. Resting on a prop costs nothing. Only matters when buildingStability is enabled.", nil, {
    data = {min = 0, max = 0.5, decimals = 2},
    category = "Building"
})

ix.config.Add("buildingStabilityDelay", 3, "Without durability (buildingDurability off): seconds a prop that nothing holds up (0% stability) stays before it collapses, time to build a support under it. With durability on, it loses durability instead (see buildingStabilityDecay). Only matters when buildingStability is enabled.", nil, {
    data = {min = 0, max = 60, decimals = 1},
    category = "Building"
})

ix.config.Add("buildingStabilityDecay", 0.1, "With durability on (buildingDurability): the part of its maximum durability a prop that nothing holds up (0% stability) loses every second, from 0.01 to 1: 0.1 = 10%, so it is destroyed after 10 seconds unless it is held up again (the durability it lost stays lost). Only matters when buildingStability and buildingDurability are enabled.", nil, {
    data = {min = 0.01, max = 1, decimals = 2},
    category = "Building"
})

-- Hit points per unit of a model's diagonal (before the material).
ix.entityplacing.DURABILITY_PER_UNIT = 5
ix.entityplacing.DURABILITY_MIN = 10
-- The durability (size x material, without the multiplier) at which the price
-- is the lowest and at which it is the highest; between, a log scale.
ix.entityplacing.PRICE_LOW_DURABILITY = 50
ix.entityplacing.PRICE_HIGH_DURABILITY = 5000
function ix.entityplacing.DurabilityEnabled()
    return ix.config.Get("buildingDurability", true) == true
end

function ix.entityplacing.StabilityEnabled()
    return ix.config.Get("buildingStability", true) == true
end

-- What a prop is made of, guessed from its model's name: the first material
-- (in this order, the most specific first) with one of its words in the path.
-- `mult` is how much more (or less) durable than wood it is.
local MATERIALS = {
    {name = "cardboard", mult = 0.4, words = {"cardboard", "carboard", "paper", "cloth", "pillow", "mattress", "sack"}},
    -- (the hunter blocks, plates and tubes of GMod's "Plastic" spawnlist)
    {name = "plastic", mult = 0.7, words = {"plastic", "hunter", "bucket", "cone", "jug", "television", "monitor", "computer", "keyboard", "phone", "trashbin", "cooler", "mannequin"}},
    {name = "glass", mult = 0.3, words = {"glass", "window", "bottle", "jar", "lightbulb", "mirror"}},
    {name = "rubber", mult = 0.8, words = {"tire", "tyre", "rubber"}},
    {name = "concrete", mult = 2, words = {"concrete", "cinder", "brick", "rock", "stone", "boulder", "rubble", "pillar", "curb", "barricade", "sandbag", "cement", "slab", "pavement"}},
    {name = "metal", mult = 2.5, words = {"metal", "steel", "iron", "chain", "pipe", "girder", "beam", "oildrum", "drum", "dumpster", "radiator", "locker", "gate", "ladder", "bars", "truck", "vehicle", "wheel", "engine", "tank", "canister", "gascan", "fence", "wire", "turbine", "generator", "sink", "toilet", "bathtub", "washer", "furnace", "stove", "fridge", "refrigerator", "vending", "hinge", "cable", "lamp"}},
    {name = "wood", mult = 1, words = {"wood", "plank", "crate", "pallet", "board", "chair", "table", "desk", "shelf", "drawer", "furniture", "door", "cabinet", "barrel", "bench", "couch", "sofa", "stump"}}
}

ix.entityplacing.DEFAULT_MATERIAL = {name = "generic", mult = 1}

-- To set the material of a model by hand: ix.entityplacing.materialOverrides["models/x.mdl"] = "metal".
ix.entityplacing.materialOverrides = ix.entityplacing.materialOverrides or {}

local materialCache = {}

local function FindMaterial(name)
    for _, material in ipairs(MATERIALS) do
        if (material.name == name) then return material end
    end
end

-- The material of a model: its name and how durable it is compared to wood.
function ix.entityplacing.GetMaterial(model)
    model = string.lower(string.Replace(tostring(model or ""), "\\", "/"))

    local override = FindMaterial(ix.entityplacing.materialOverrides[model])

    if (override) then return override.name, override.mult end

    local cached = materialCache[model]

    if (cached) then return cached.name, cached.mult end

    -- the words are looked for in the file name first (the most telling), then
    -- in the whole path
    local file = string.GetFileFromFilename(model)
    local found = ix.entityplacing.DEFAULT_MATERIAL

    for _, place in ipairs({file, model}) do
        local hit

        for _, material in ipairs(MATERIALS) do
            for _, word in ipairs(material.words) do
                if (string.find(place, word, 1, true)) then
                    hit = material
                    break
                end
            end

            if (hit) then break end
        end

        if (hit) then
            found = hit
            break
        end
    end

    materialCache[model] = found

    return found.name, found.mult
end

-- A prop's durability from its size and its material alone: its diagonal x
-- DURABILITY_PER_UNIT x the material's multiplier, rounded to 10. It's what
-- the price follows.
function ix.entityplacing.GetBaseDurability(model)
    local mins, maxs = ix.entityplacing.GetModelBounds(model)
    local _, mult = ix.entityplacing.GetMaterial(model)
    local size = math.max((maxs - mins):Length(), 1)
    local value = size * ix.entityplacing.DURABILITY_PER_UNIT * mult

    return math.max(math.Round(value / 10) * 10, ix.entityplacing.DURABILITY_MIN)
end

-- What a prop placed now gets: its base durability x DURABILITY_SCALE x the
-- multiplier setting,
-- at most the maximum setting, at least 1.
function ix.entityplacing.GetDurability(model)
    local multiplier = tonumber(ix.config.Get("buildingDurabilityMultiplier", 1)) or 1
    local maximum = math.max(math.floor(tonumber(ix.config.Get("buildingDurabilityMax", 1000)) or 1000), 1)

    return math.Clamp(math.Round(ix.entityplacing.GetBaseDurability(model) * ix.entityplacing.DURABILITY_SCALE * math.max(multiplier, 0)), 1, maximum)
end

-- Stability: 100 for a prop that is held up from below (on the ground, or on a
-- prop that is), `loss` less for each prop it is only stuck to, 0 for a prop
-- nothing holds. The loss, as a whole percentage.
function ix.entityplacing.GetStabilityLoss()
    return math.Round(math.Clamp(tonumber(ix.config.Get("buildingStabilityLoss", 0.1)) or 0, 0, 0.5) * 100)
end

function ix.entityplacing.GetStabilityDelay()
    return math.max(tonumber(ix.config.Get("buildingStabilityDelay", 3)) or 0, 0)
end

-- The part (0.01 to 1) of its maximum durability an unstable prop loses each second.
function ix.entityplacing.GetStabilityDecay()
    return math.Clamp(tonumber(ix.config.Get("buildingStabilityDecay", 0.1)) or 0.1, 0.01, 1)
end

-- Whether this is a placed prop of the construction system, or something a
-- tool of the hammer placed (marked by the server).
function ix.entityplacing.IsBuilt(entity)
    if (not IsValid(entity)) then return false end

    if (entity:GetClass() == "prop_physics") then
        return entity:GetNWBool("constructed", false)
    end

    return entity:GetNWBool("ixToolMade", false)
end

-- What the prop shows: durability (current, max) and stability, as networked
-- by the server; nil for each that isn't in use for that prop.
function ix.entityplacing.GetPropHealth(entity)
    if (not IsValid(entity)) then return end

    local max = entity:GetNWInt("ixDurMax", 0)
    local durability, stability

    if (max > 0 and ix.entityplacing.DurabilityEnabled()) then
        durability = {math.Clamp(entity:GetNWInt("ixDur", max), 0, max), max}
    end

    local stab = entity:GetNWInt("ixStab", -1)

    if (stab >= 0 and ix.entityplacing.StabilityEnabled()) then
        stability = stab
    end

    return durability, stability
end

-- ---------------------------------------------------------------------------
-- How props hold one another up: the geometry, shared by the server (which
-- works the stability of every placed prop out, sv_durability.lua) and by the
-- hammer, which asks before a prop is placed whether it would be held at all.
-- ---------------------------------------------------------------------------

-- The top of a prop under another can be this far below the other's bottom
-- (units) and still hold it, and the ground can be this far under a prop.
ix.entityplacing.REST_GAP = 3
-- A prop must overlap the one under it by at least this much on both
-- horizontal axes to rest on it (touching only by an edge is not resting).
ix.entityplacing.OVERLAP_MIN = 1

function ix.entityplacing.BoxOverlap(minA, maxA, minB, maxB)
    return math.min(maxA, maxB) - math.max(minA, minB)
end

-- Whether the prop with box `below` holds up the one with box `above` (a box
-- is {mins, maxs}): it starts under it, its top reaches the other's bottom
-- (within REST_GAP) without going past the other's top, and they overlap on
-- the ground plane.
function ix.entityplacing.BoxHolds(below, above)
    if (below[1].z >= above[1].z) then return false end
    if (below[2].z > above[2].z) then return false end
    if (below[2].z < above[1].z - ix.entityplacing.REST_GAP) then return false end

    return ix.entityplacing.BoxOverlap(below[1].x, below[2].x, above[1].x, above[2].x) >= ix.entityplacing.OVERLAP_MIN
        and ix.entityplacing.BoxOverlap(below[1].y, below[2].y, above[1].y, above[2].y) >= ix.entityplacing.OVERLAP_MIN
end

-- Whether two props are stuck together by a face (not only by an edge or a
-- corner): they overlap on two of the three axes, and on the third they touch
-- (or go into each other).
function ix.entityplacing.BoxStuck(a, b)
    local gap, minimum = ix.entityplacing.REST_GAP, ix.entityplacing.OVERLAP_MIN
    local along = 0

    for _, axis in ipairs({"x", "y", "z"}) do
        local overlap = ix.entityplacing.BoxOverlap(a[1][axis], a[2][axis], b[1][axis], b[2][axis])

        if (overlap < -gap) then return false end
        if (overlap >= minimum) then along = along + 1 end
    end

    return along >= 2
end

-- Whether a box stands on the ground: a thin box as wide as its bottom, just
-- under it, meets the map (or something that is part of it) - or it is already
-- in it. Only what is under the box counts, not a wall beside it.
function ix.entityplacing.BoxOnGround(mins, maxs)
    local center = Vector((mins.x + maxs.x) * 0.5, (mins.y + maxs.y) * 0.5, mins.z + 1)

    local trace = util.TraceHull({
        start = center,
        endpos = center - Vector(0, 0, ix.entityplacing.REST_GAP + 1),
        mins = Vector(mins.x - center.x, mins.y - center.y, -0.5),
        maxs = Vector(maxs.x - center.x, maxs.y - center.y, 0.5),
        mask = MASK_SOLID,
        filter = function(hit)
            if (not IsValid(hit)) then return false end
            if (hit:IsWorld()) then return true end

            local class = hit:GetClass()

            return class == "prop_static" or class == "prop_dynamic" or string.StartWith(class, "func_")
        end
    })

    return trace.Hit == true or trace.StartSolid == true
end

-- The box (world mins, maxs) a model takes up when put at `pos` turned by `ang`.
function ix.entityplacing.GetModelBox(model, pos, ang)
    local mins, maxs = ix.entityplacing.GetModelBounds(model)
    local low, high

    for _, x in ipairs({mins.x, maxs.x}) do
        for _, y in ipairs({mins.y, maxs.y}) do
            for _, z in ipairs({mins.z, maxs.z}) do
                local corner = LocalToWorld(Vector(x, y, z), angle_zero, pos, ang)

                if (not low) then
                    low, high = Vector(corner), Vector(corner)
                else
                    low = Vector(math.min(low.x, corner.x), math.min(low.y, corner.y), math.min(low.z, corner.z))
                    high = Vector(math.max(high.x, corner.x), math.max(high.y, corner.y), math.max(high.z, corner.z))
                end
            end
        end
    end

    return {low, high}
end

-- What the stability of props about to be placed (`boxes`, each {mins, maxs})
-- would be, from 0 to 100 each, given the props already there - the way the
-- server works it out: on the ground 100, on a prop its stability, only stuck
-- to one its stability less the loss; the new props can hold each other up.
-- `ignore` is an entity to leave out.
function ix.entityplacing.GetPlacementStability(boxes, ignore)
    local loss = ix.entityplacing.GetStabilityLoss()
    local gap = ix.entityplacing.REST_GAP
    local value, edges = {}, {}

    for index, box in ipairs(boxes) do
        value[index] = ix.entityplacing.BoxOnGround(box[1], box[2]) and 100 or 0

        -- the props already placed around it
        local pad = Vector(gap + 1, gap + 1, gap + 1)

        for _, entity in ipairs(ents.FindInBox(box[1] - pad, box[2] + pad)) do
            if (entity ~= ignore and ix.entityplacing.IsBuilt(entity)) then
                -- (what a tool placed has a stability only if it is worked out)
                local percent = entity:GetNWInt("ixStab", entity:GetClass() == "prop_physics" and 100 or -1)

                if (percent > 0) then
                    local mins, maxs = entity:WorldSpaceAABB()
                    local other = {mins, maxs}

                    if (ix.entityplacing.BoxHolds(other, box)) then
                        value[index] = math.max(value[index], percent)
                    elseif (ix.entityplacing.BoxHolds(box, other) or ix.entityplacing.BoxStuck(box, other)) then
                        value[index] = math.max(value[index], percent - loss)
                    end
                end
            end
        end
    end

    -- the new props among themselves
    for first = 1, #boxes - 1 do
        for second = first + 1, #boxes do
            local a, b = boxes[first], boxes[second]

            if (ix.entityplacing.BoxHolds(a, b)) then
                edges[#edges + 1] = {first, second, 0}
                edges[#edges + 1] = {second, first, loss}
            elseif (ix.entityplacing.BoxHolds(b, a)) then
                edges[#edges + 1] = {second, first, 0}
                edges[#edges + 1] = {first, second, loss}
            elseif (ix.entityplacing.BoxStuck(a, b)) then
                edges[#edges + 1] = {first, second, loss}
                edges[#edges + 1] = {second, first, loss}
            end
        end
    end

    local changed = #edges > 0

    for _ = 1, #boxes do
        if (not changed) then break end

        changed = false

        for _, edge in ipairs(edges) do
            local offered = value[edge[1]] - edge[3]

            if (offered > 0 and offered > value[edge[2]]) then
                value[edge[2]] = offered
                changed = true
            end
        end
    end

    return value
end

-- Whether props about to be placed would all be held up (with stability off,
-- everything can be placed). Returns false and the number of the first prop
-- that would not.
function ix.entityplacing.CanPlaceStably(boxes, ignore)
    if (not ix.entityplacing.StabilityEnabled()) then return true end

    for index, percent in ipairs(ix.entityplacing.GetPlacementStability(boxes, ignore)) do
        if (percent <= 0) then return false, index end
    end

    return true
end


-- ---------------------------------------------------------------- nothing placed under a player
-- Stops towers to the sky: a prop can't be placed where it would be under the
-- player (it would lift them), so they can't build a pillar to stand on while
-- they place it. A prop flush with the ground they stand on (its top at their
-- feet) is allowed.
local UNDER_MARGIN = 6
local UNDER_FLUSH = 1.5

function ix.entityplacing.UnderPlayerEnabled()
    return ix.config.Get("buildingBlockUnderPlayer", true)
end

-- Whether a box ({mins, maxs} in the world) is under `client` or in them.
function ix.entityplacing.BoxUnderPlayer(client, box)
    local mins, maxs = client:GetHull()
    local feet = client:GetPos()

    -- (horizontally over their footprint, a little wider)
    if (box[2].x < feet.x + mins.x - UNDER_MARGIN or box[1].x > feet.x + maxs.x + UNDER_MARGIN) then return false end
    if (box[2].y < feet.y + mins.y - UNDER_MARGIN or box[1].y > feet.y + maxs.y + UNDER_MARGIN) then return false end

    -- (rises above their feet, and starts below their head)
    return box[2].z > feet.z + UNDER_FLUSH and box[1].z < feet.z + maxs.z * 0.5
end

-- Whether any of the boxes is under the player.
function ix.entityplacing.AnyUnderPlayer(client, boxes)
    if (not ix.entityplacing.UnderPlayerEnabled() or not IsValid(client)) then return false end

    for _, box in ipairs(boxes) do
        if (ix.entityplacing.BoxUnderPlayer(client, box)) then return true end
    end

    return false
end
