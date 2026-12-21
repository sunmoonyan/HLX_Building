-- Durability and stability of placed props, the server's side (the settings,
-- the material and the numbers are in sh_durability.lua).

local PLUGIN = PLUGIN

-- How a prop is held up (the shared geometry, sh_durability.lua).
local REST_GAP = ix.entityplacing.REST_GAP
local OVERLAP_MIN = ix.entityplacing.OVERLAP_MIN
local Holds = ix.entityplacing.BoxHolds
local Stuck = ix.entityplacing.BoxStuck
-- The size of a cell of the grid that finds the props near one another.
local CELL_SIZE = 128
-- Stability is worked out this long after something changed (what was placed
-- in the meantime is worked out together).
local STABILITY_DELAY = 0.1

-- Whether a prop is one placed with the construction system and still there.
local function IsPlaced(entity)
	if (not IsValid(entity) or entity.ixBroken or entity:IsMarkedForDeletion()) then return false end

	if (entity:GetClass() == "prop_physics") then return entity:GetNWBool("constructed", false) end

	-- (what a tool of the hammer placed, when it has a durability: sv_toolplace.lua)
	return entity.ixToolBuilt == true
end

ix.entityplacing.IsPlacedProp = IsPlaced

-- The online player whose character placed the prop, if any.
local function FindOwner(entity)
	local id = ix.entityplacing.GetOwnerID(entity)

	if (id == 0) then return end

	for _, client in ipairs(player.GetAll()) do
		local character = client:GetCharacter()

		if (character and character:GetID() == id) then return client end
	end
end

-- A prop has just been placed: it gets its durability (when props have one)
-- and its stability is worked out.
function ix.entityplacing.InitPlaced(entity)
	if (not IsValid(entity)) then return end

	if (ix.entityplacing.DurabilityEnabled() and not entity.ixNoDurability) then
		local max = ix.entityplacing.GetDurability(entity:GetModel())

		entity.ixDur = max
		entity:SetNWInt("ixDurMax", max)
		entity:SetNWInt("ixDur", max)
	end

	ix.entityplacing.QueueStability()
end

-- Destroys a placed prop: the break sound and effect, the owner told. `reason`
-- is "damage" (its durability ran out) or "unstable" (nothing held it up; an
-- item's prop goes back to its owner then, it wasn't an attack).
function ix.entityplacing.BreakProp(entity, reason)
	if (not IsPlaced(entity)) then return end

	entity.ixBroken = true

	local owner = FindOwner(entity)
	local item = ix.item.Get(entity:GetNWString("item", ""))
	local name = string.StripExtension(string.GetFileFromFilename(entity:GetModel() or ""))

	if (item) then
		name = item:GetName()

		if (reason == "unstable" and IsValid(owner) and owner:GetCharacter()) then
			ix.entityplacing.ReturnItem(owner, item)
		end
	end

	ix.entityplacing.PlayDeleteSound(entity)
	ix.entityplacing.PlayDeleteEffect(entity)

	if (IsValid(owner)) then
		owner:NotifyLocalized(reason == "unstable" and "entCollapsed" or "entDestroyed", name)
	end

	timer.Remove("ixEntCollapse" .. entity:EntIndex())
	ix.entityplacing.RemoveProp(entity)
end

-- Durability: what hits a placed prop takes away from its own points (the
-- engine's damage on it is ignored); at 0 it is destroyed.
function PLUGIN:EntityTakeDamage(entity, dmginfo)
	if (not ix.entityplacing.DurabilityEnabled()) then return end
	if (not IsValid(entity) or (entity:GetClass() ~= "prop_physics" and not entity.ixToolBuilt)) then return end

	local max = entity:GetNWInt("ixDurMax", 0)

	if (max <= 0 or entity.ixBroken) then return end

	local amount = dmginfo:GetDamage()

	if (amount <= 0) then return end

	local left = (entity.ixDur or entity:GetNWInt("ixDur", max)) - amount

	entity.ixDur = left
	entity:SetNWInt("ixDur", math.max(math.ceil(left), 0))
	ix.entityplacing.MarkDamaged(entity)

	if (left <= 0) then
		ix.entityplacing.BreakProp(entity, "damage")
	end

	return true
end

-- Regeneration: the props that lost durability, and when they last took
-- damage. Every second the ones left alone long enough regain some.
local damaged = {}

function ix.entityplacing.MarkDamaged(entity)
	entity.ixLastDamage = CurTime()
	damaged[entity] = true
end

timer.Create("ixEntDurabilityRegen", 1, 0, function()
	if (next(damaged) == nil) then return end

	local enabled = ix.entityplacing.DurabilityEnabled() and ix.config.Get("buildingDurabilityRegen", true)
	local delay = ix.config.Get("buildingDurabilityRegenDelay", 30)
	local rate = ix.config.Get("buildingDurabilityRegenRate", 0.01)
	local now = CurTime()

	for entity in pairs(damaged) do
		local max = IsValid(entity) and entity:GetNWInt("ixDurMax", 0) or 0

		if (max <= 0 or entity.ixBroken) then
			damaged[entity] = nil
		elseif (enabled and not entity.ixUnstable and now - (entity.ixLastDamage or 0) >= delay) then
			local current = (entity.ixDur or entity:GetNWInt("ixDur", max)) + math.max(max * rate, 1)

			if (current >= max) then
				current = max
				damaged[entity] = nil
			end

			entity.ixDur = current
			entity:SetNWInt("ixDur", math.ceil(current))
		end
	end
end)

-- Whether a prop stands on the ground (worked out once per prop).
local function StandsOnGround(entity, mins, maxs)
	if (entity.ixGrounded == nil) then
		entity.ixGrounded = ix.entityplacing.BoxOnGround(mins, maxs)
	end

	return entity.ixGrounded
end

local function CellKey(x, y, z)
	return ((x + 512) * 1024 + (y + 512)) * 1024 + (z + 512)
end

-- Works the stability of every placed prop out, from 0 to 100:
--  - a prop on the ground is at 100;
--  - a prop resting on a prop (its bottom on the other's top) has the other's
--    stability, whatever the height of the stack;
--  - a prop only stuck to another (beside it, or hanging from it, with nothing
--    under it) has the other's stability less `buildingStabilityLoss`, so it
--    holds, but less well, and the farther along such props it goes the
--    less;
--  - a prop nothing holds is at 0 and collapses after a delay, unless
--    something is built under it before. What was held by it is lowered, or
--    falls too, in turn.
-- It is the best of the ways a prop is held.
function ix.entityplacing.UpdateStability()
	if (not ix.entityplacing.StabilityEnabled()) then return end

	local props, boxes, cells = {}, {}, {}

	local candidates = ents.FindByClass("prop_physics")

	for entity in pairs(ix.entityplacing.toolBuilt or {}) do
		candidates[#candidates + 1] = entity
	end

	for _, entity in ipairs(candidates) do
		if (IsPlaced(entity) and not entity.ixNoStability) then
			local mins, maxs = entity:WorldSpaceAABB()

			props[#props + 1] = entity
			boxes[#props] = {mins, maxs}

			for x = math.floor((mins.x - REST_GAP) / CELL_SIZE), math.floor((maxs.x + REST_GAP) / CELL_SIZE) do
				for y = math.floor((mins.y - REST_GAP) / CELL_SIZE), math.floor((maxs.y + REST_GAP) / CELL_SIZE) do
					for z = math.floor((mins.z - REST_GAP) / CELL_SIZE), math.floor((maxs.z + REST_GAP) / CELL_SIZE) do
						local key = CellKey(x, y, z)

						cells[key] = cells[key] or {}
						cells[key][#cells[key] + 1] = #props
					end
				end
			end
		end
	end

	-- for each prop: what it holds up, and what it is only stuck to (found
	-- among the props that share a cell)
	local holds, stuck, seen = {}, {}, {}

	for index = 1, #props do
		holds[index] = {}
		stuck[index] = {}
		seen[index] = {}
	end

	for _, members in pairs(cells) do
		for first = 1, #members - 1 do
			local a = members[first]

			for second = first + 1, #members do
				local b = members[second]

				if (not seen[a][b]) then
					seen[a][b], seen[b][a] = true, true

					-- (what is under a prop also hangs from it: the prop above gives
					-- the one below a stability, less the loss)
					if (Holds(boxes[a], boxes[b])) then
						holds[a][#holds[a] + 1] = b
						stuck[a][#stuck[a] + 1] = b
						stuck[b][#stuck[b] + 1] = a
					elseif (Holds(boxes[b], boxes[a])) then
						holds[b][#holds[b] + 1] = a
						stuck[a][#stuck[a] + 1] = b
						stuck[b][#stuck[b] + 1] = a
					elseif (Stuck(boxes[a], boxes[b])) then
						stuck[a][#stuck[a] + 1] = b
						stuck[b][#stuck[b] + 1] = a
					end
				end
			end
		end
	end

	-- the best stability each prop gets: from the props on the ground, up
	-- through what rests on them (no loss) and what is stuck to them (loss)
	local value, queue = {}, {}
	local loss = ix.entityplacing.GetStabilityLoss()

	for index, entity in ipairs(props) do
		if (StandsOnGround(entity, boxes[index][1], boxes[index][2])) then
			value[index] = 100
			queue[#queue + 1] = index
		end
	end

	local head = 1

	local function Offer(index, percent)
		if (percent > 0 and percent > (value[index] or 0)) then
			value[index] = percent
			queue[#queue + 1] = index
		end
	end

	while (head <= #queue) do
		local current = queue[head]
		head = head + 1

		for _, above in ipairs(holds[current]) do
			Offer(above, value[current])
		end

		for _, other in ipairs(stuck[current]) do
			Offer(other, value[current] - loss)
		end
	end

	local delay = ix.entityplacing.GetStabilityDelay()
	local collapsing = {}
	local durable = ix.entityplacing.DurabilityEnabled()

	for index, entity in ipairs(props) do
		local percent = value[index] or 0

		if (entity.ixStabPercent ~= percent) then
			entity.ixStabPercent = percent
			entity:SetNWInt("ixStab", percent)
		end

		local name = "ixEntCollapse" .. entity:EntIndex()

		if (percent > 0) then
			-- held up (again): nothing to wait for
			if (entity.ixUnstable) then
				entity.ixUnstable = nil
				timer.Remove(name)
			end
		elseif (not entity.ixUnstable) then
			entity.ixUnstable = true

			if (durable and entity:GetNWInt("ixDurMax", 0) > 0) then
				-- It wears down instead of collapsing: durability is what
				-- stability costs (it is destroyed when it runs out).
				timer.Create(name, 1, 0, function()
					ix.entityplacing.WearUnstable(entity)
				end)
			elseif (delay <= 0) then
				collapsing[#collapsing + 1] = entity
			else
				timer.Create(name, delay, 1, function()
					if (IsValid(entity) and entity.ixUnstable and ix.entityplacing.StabilityEnabled()) then
						ix.entityplacing.BreakProp(entity, "unstable")
					end
				end)
			end
		end
	end

	for _, entity in ipairs(collapsing) do
		ix.entityplacing.BreakProp(entity, "unstable")
	end
end

-- Each second a prop wears down, there is this chance that it creaks: its
-- break sound plays, at this volume (the prop is giving way).
local WEAR_SOUND_CHANCE = 0.1
local WEAR_SOUND_VOLUME = 0.25

-- One second of a prop that nothing holds up: it loses part of its maximum
-- durability, and is destroyed (as a collapse) when none is left.
function ix.entityplacing.WearUnstable(entity)
	local name = "ixEntCollapse" .. (IsValid(entity) and entity:EntIndex() or 0)
	local max = IsValid(entity) and entity:GetNWInt("ixDurMax", 0) or 0

	if (not IsPlaced(entity) or not entity.ixUnstable or not ix.entityplacing.StabilityEnabled()) then
		timer.Remove(name)
		return
	end

	-- Durability turned off meanwhile: worked out again the other way.
	if (max <= 0 or not ix.entityplacing.DurabilityEnabled()) then
		entity.ixUnstable = nil
		timer.Remove(name)
		ix.entityplacing.QueueStability()
		return
	end

	local left = (entity.ixDur or entity:GetNWInt("ixDur", max)) - math.max(max * ix.entityplacing.GetStabilityDecay(), 1)

	entity.ixDur = left
	entity:SetNWInt("ixDur", math.max(math.ceil(left), 0))
	ix.entityplacing.MarkDamaged(entity)

	if (left <= 0) then
		ix.entityplacing.BreakProp(entity, "unstable")
	elseif (math.random() < WEAR_SOUND_CHANCE) then
		-- The break sound of what the model is made of (its own surface:
		-- wood, metal, glass...), the same as when it is destroyed, but quiet.
		ix.entityplacing.PlayDeleteSound(entity, WEAR_SOUND_VOLUME)
	end
end

-- Asks for the stability to be worked out soon: many changes at once (a
-- duplication, a series of props) ask once.
function ix.entityplacing.QueueStability()
	if (not ix.entityplacing.StabilityEnabled()) then return end
	if (timer.Exists("ixEntStability")) then return end

	timer.Create("ixEntStability", STABILITY_DELAY, 1, function()
		ix.entityplacing.UpdateStability()
	end)
end

-- A prop moved with the physics gun (or the gravity gun) is not where its
-- stability was worked out: whether it stands on the ground is forgotten, and
-- everything is worked out again from where it is put down. A prop that is
-- put down loose (not frozen) keeps moving a moment, so it is looked at again
-- a little later too.
local SETTLE_DELAY = 1

local function Moved(entity)
	if (not IsPlaced(entity)) then return end

	entity.ixGrounded = nil
	ix.entityplacing.QueueStability()

	timer.Simple(SETTLE_DELAY, function()
		if (IsValid(entity)) then
			entity.ixGrounded = nil
			ix.entityplacing.QueueStability()
		end
	end)
end

function PLUGIN:PhysgunDrop(client, entity)
	Moved(entity)
end

function PLUGIN:OnPhysgunFreeze(weapon, physObject, entity, client)
	Moved(entity)
end

function PLUGIN:GravGunOnDropped(client, entity)
	Moved(entity)
end
