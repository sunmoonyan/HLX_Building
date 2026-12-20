
-- Graffiti, server side: the history of the dots, what is sent to the clients,
-- the drips, the drops from a ceiling and the puddles they make, the rag that
-- wipes them. See sh_graffiti.lua for what this is and its credits.

local G = ix.entityplacing.graffiti

util.AddNetworkString("ixGraffitiDots")
util.AddNetworkString("ixGraffitiWipe")
util.AddNetworkString("ixGraffitiClear")
util.AddNetworkString("ixGraffitiErase")
util.AddNetworkString("ixGraffitiDrop")

-- The files of the spray can, sent to the players.
for _, path in ipairs({
	"models/props/graffiti-swep-1.mdl", "models/props/graffiti-swep-1.vvd", "models/props/graffiti-swep-1.phy",
	"models/props/graffiti-swep-1.dx80.vtx", "models/props/graffiti-swep-1.dx90.vtx",
	"models/props/graffiti-swep-2.mdl", "models/props/graffiti-swep-2.vvd", "models/props/graffiti-swep-2.phy",
	"models/props/graffiti-swep-2.dx80.vtx", "models/props/graffiti-swep-2.dx90.vtx",
	"models/props/graffiti-swep-3.mdl", "models/props/graffiti-swep-3.vvd", "models/props/graffiti-swep-3.phy",
	"models/props/graffiti-swep-3.dx80.vtx", "models/props/graffiti-swep-3.dx90.vtx",
	"models/weapons/z_city/c_spraypaint.mdl", "models/weapons/z_city/c_spraypaint.vvd",
	"models/weapons/z_city/c_spraypaint.dx80.vtx", "models/weapons/z_city/c_spraypaint.dx90.vtx",
	"materials/models/zspray/rag.vmt", "materials/models/zspray/rag.vtf",
	"materials/effects/textures/white.vtf",
	"materials/models/props/graffiti-swep/box-1.vmt", "materials/models/props/graffiti-swep/box-1.vtf",
	"materials/models/props/graffiti-swep/box-2.vmt", "materials/models/props/graffiti-swep/box-2.vtf",
	"materials/models/props/graffiti-swep/box-3.vmt", "materials/models/props/graffiti-swep/box-3.vtf",
	"materials/models/props/graffiti-swep/cap.vmt", "materials/models/props/graffiti-swep/cap.vtf",
	"materials/models/props/graffiti-swep/color.vmt", "materials/models/props/graffiti-swep/color.vtf",
	"materials/models/props/graffiti-swep/metal.vmt", "materials/models/props/graffiti-swep/metal.vtf",
	"materials/models/props/graffiti-swep/soplo.vmt", "materials/models/props/graffiti-swep/soplo.vtf",
	"materials/hlx_building/graffiti/spot1.vtf", "materials/hlx_building/graffiti/spot2.vtf",
	"materials/hlx_building/graffiti/spot3.vtf", "materials/hlx_building/graffiti/spot4.vtf",
	"materials/hlx_building/graffiti/seg.vtf", "materials/hlx_building/graffiti/end.vtf",
	"materials/hlx_building/graffiti/pool.vtf",
	"sound/graffiti-swep/reloading.mp3", "sound/graffiti-swep/spraying.mp3", "sound/graffiti-swep/spraying_long.mp3"
}) do
	resource.AddFile(path)
end

local SEG, ENDK, POOL = G.SEG, G.END, G.POOL
local world = game.GetWorld

local queue = {}
local history = {}
local histStart, histEnd = 1, 0
local drips = {} -- [history index] = dot: the drip pieces, the only thing the rag wipes off
local pools = {} -- puddles: {pos, normal, col, count, size}
-- Bumped when everything is cleared: drops still in the air are forgotten.
local gen = 0

local CEILING_AMOUNT = 16 -- how much paint one ceiling spot needs before it drips (walls need WET_DRIP)

local function writeDot(dot)
	net.WriteUInt(dot[1], 3)
	net.WriteVector(dot[2])
	net.WriteNormal(dot[3])
	net.WriteUInt(dot[4].r, 8)
	net.WriteUInt(dot[4].g, 8)
	net.WriteUInt(dot[4].b, 8)
	net.WriteFloat(dot[5])
	net.WriteEntity(dot[6])
end

-- One dot of paint: `col` is a Color, `size` in units. On a prop it is kept
-- in the prop's own space (it follows it).
function G.Dot(kind, pos, normal, col, size, ent)
	if (not IsValid(ent) or ent == world()) then
		ent = world()
	else
		local localPos = ent:WorldToLocal(pos)

		normal = (ent:WorldToLocal(pos + normal) - localPos):GetNormalized()
		pos = localPos
	end

	local dot = {kind, pos, normal, Color(col.r, col.g, col.b), size, ent}

	queue[#queue + 1] = dot
	histEnd = histEnd + 1
	history[histEnd] = dot

	if (kind >= SEG and ent == world()) then drips[histEnd] = dot end

	if (histEnd - histStart + 1 > G.HISTORY_MAX) then
		history[histStart] = nil
		drips[histStart] = nil
		histStart = histStart + 1
	end
end

-- The rag: the drips within `radius` of `pos` are gone for everybody.
-- The tags on a prop, as plain numbers (kind, position and normal in the
-- prop's own space, color, size), for a duplication to keep: at most `limit`.
function G.GetDotsOf(entity, limit)
	local list = {}

	if (not IsValid(entity)) then return list end

	for index = histStart, histEnd do
		local dot = history[index]

		if (dot and dot[6] == entity and #list < (limit or 400)) then
			local pos, normal, col = dot[2], dot[3], dot[4]

			list[#list + 1] = {dot[1], pos.x, pos.y, pos.z, normal.x, normal.y, normal.z, col.r, col.g, col.b, dot[5]}
		end
	end

	return list
end

-- Puts back tags saved with G.GetDotsOf on a prop (the one a duplication made).
function G.RestoreDots(entity, list)
	if (not IsValid(entity) or not istable(list)) then return end

	for index, row in ipairs(list) do
		if (index > 400) then break end

		local kind, size = tonumber(row[1]), tonumber(row[11])

		if (kind and size and kind >= 1 and kind <= 7 and size > 0 and size <= 64) then
			local pos = entity:LocalToWorld(Vector(tonumber(row[2]) or 0, tonumber(row[3]) or 0, tonumber(row[4]) or 0))
			local normal = entity:LocalToWorld(Vector(tonumber(row[2]) or 0, tonumber(row[3]) or 0, tonumber(row[4]) or 0)
				+ Vector(tonumber(row[5]) or 0, tonumber(row[6]) or 0, tonumber(row[7]) or 1)) - pos

			G.Dot(math.floor(kind), pos, normal, Color(math.Clamp(tonumber(row[8]) or 0, 0, 255), math.Clamp(tonumber(row[9]) or 0, 0, 255), math.Clamp(tonumber(row[10]) or 0, 0, 255)), size, entity)
		end
	end
end

function G.WipeDrips(pos, radius)
	local radiusSqr = radius * radius
	local hit = false

	for index, dot in pairs(drips) do
		if (dot[2]:DistToSqr(pos) <= radiusSqr) then
			drips[index] = nil
			history[index] = nil
			dot.wiped = true
			hit = true
		end
	end

	if (not hit) then return false end

	for index = #queue, 1, -1 do
		if (queue[index].wiped) then table.remove(queue, index) end
	end

	net.Start("ixGraffitiWipe")
		net.WriteVector(pos)
		net.WriteFloat(radius)
	net.Broadcast()

	return true
end

-- Everything gathered during a tick goes out together.
hook.Add("Think", "ixGraffitiFlush", function()
	if (#queue == 0) then return end

	local index = 1

	while (index <= #queue) do
		local count = math.min(#queue - index + 1, 255)

		net.Start("ixGraffitiDots")
			net.WriteUInt(count, 8)

			for k = index, index + count - 1 do writeDot(queue[k]) end
		net.Broadcast()

		index = index + count
	end

	queue = {}
end)

-- A player who joins later gets everything painted so far, a bit every tick.
hook.Add("PlayerInitialSpawn", "ixGraffitiHistory", function(client)
	local index = histStart
	local name = "ixGraffitiHistory" .. client:EntIndex()

	timer.Create(name, 0.1, 0, function()
		index = math.max(index, histStart)

		if (not IsValid(client) or index > histEnd) then
			timer.Remove(name)
			return
		end

		local batch = {}

		while (index <= histEnd and #batch < 200) do
			local dot = history[index]

			index = index + 1

			if (dot and (dot[6] == world() or IsValid(dot[6]))) then batch[#batch + 1] = dot end
		end

		if (#batch == 0) then return end

		net.Start("ixGraffitiDots")
			net.WriteUInt(#batch, 8)

			for _, dot in ipairs(batch) do writeDot(dot) end
		net.Send(client)
	end)
end)

local wetSpots = {}
local activeDrips = {}

local WET_CELL = 8
local WET_DRIP = 10 -- layers before the first drip
local WET_LIFE = 20

function G.ClearAll()
	history, drips, queue = {}, {}, {}
	pools, gen = {}, gen + 1
	histStart, histEnd = 1, 0

	for drip in pairs(activeDrips) do drip.dead = true end

	activeDrips, wetSpots = {}, {}

	net.Start("ixGraffitiClear")
	net.Broadcast()
end

hook.Add("PostCleanupMap", "ixGraffitiClear", function()
	history, drips, queue = {}, {}, {}
	pools, gen = {}, gen + 1
	histStart, histEnd = 1, 0

	for drip in pairs(activeDrips) do drip.dead = true end

	activeDrips, wetSpots = {}, {}
end)

concommand.Add("ix_graffiti_clear", function(client)
	if (IsValid(client) and not client:IsAdmin()) then return end

	G.ClearAll()
end, nil, "Remove all the graffiti (administrators)")

-- A rag rubbed over a puddle: it is no longer there, the next drop starts a
-- new one.
local function forgetPools(pos, radius)
	for index = #pools, 1, -1 do
		local pool = pools[index]

		if (pool.pos:DistToSqr(pos) <= (radius + pool.size * 0.5 + 1) ^ 2) then
			table.remove(pools, index)
		end
	end
end

local function cellKey(pos)
	return math.floor(pos.x / WET_CELL) .. "_" .. math.floor(pos.y / WET_CELL) .. "_" .. math.floor(pos.z / WET_CELL)
end

-- The rag rubs a spot: finished drips go, running ones stop, the excess paint
-- is soaked up.
function G.WipeAt(pos, radius)
	local hit = G.WipeDrips(pos, radius)

	forgetPools(pos, radius)

	local radiusSqr = (radius + 1.5) ^ 2

	for drip in pairs(activeDrips) do
		if (drip.pos:DistToSqr(pos) <= radiusSqr) then
			drip.dead = true
			activeDrips[drip] = nil
			hit = true
		end
	end

	for dx = -1, 1, 2 do
		for dy = -1, 1, 2 do
			for dz = -1, 1, 2 do
				wetSpots[cellKey(pos + Vector(dx, dy, dz) * radius)] = nil
			end
		end
	end

	return hit
end

-- The rag that erases paint: ALL the paint within `radius` of `pos` goes, and
-- the running drips and wet spots there. With `only` (an entity, or the
-- world), only the paint on that one goes.
function G.EraseAt(pos, radius, only)
	local everything = only == nil or only == world()

	if (everything) then forgetPools(pos, radius) end

	local radiusSqr = radius * radius
	local worldEntity = world()
	local hit = false

	for index = histStart, histEnd do
		local dot = history[index]

		if (dot and (only == nil or dot[6] == only)) then
			local entity = dot[6]
			local where

			if (entity == worldEntity) then
				where = dot[2]
			elseif (IsValid(entity)) then
				where = entity:LocalToWorld(dot[2])
			end

			if (where and where:DistToSqr(pos) <= radiusSqr) then
				history[index] = nil
				drips[index] = nil
				dot.wiped = true
				hit = true
			end
		end
	end

	-- (the drips and wet spots are the world's)
	if (everything) then
		local dripRadiusSqr = (radius + 1.5) ^ 2

		for drip in pairs(activeDrips) do
			if (drip.pos:DistToSqr(pos) <= dripRadiusSqr) then
				drip.dead = true
				activeDrips[drip] = nil
			end
		end

		local offsets = {-radius, -radius / 2, 0, radius / 2, radius}

		for _, x in ipairs(offsets) do
			for _, y in ipairs(offsets) do
				for _, z in ipairs(offsets) do
					wetSpots[cellKey(pos + Vector(x, y, z))] = nil
				end
			end
		end
	end

	if (not hit) then return false end

	for index = #queue, 1, -1 do
		if (queue[index].wiped) then table.remove(queue, index) end
	end

	net.Start("ixGraffitiErase")
		net.WriteVector(pos)
		net.WriteFloat(radius)
		net.WriteBool(only ~= nil)

		if (only ~= nil) then net.WriteEntity(only) end
	net.Broadcast()

	return true
end

timer.Create("ixGraffitiWetSpots", 30, 0, function()
	for key, spot in pairs(wetSpots) do
		if (spot.time < CurTime()) then wetSpots[key] = nil end
	end
end)

-- A drip: the drop crawls down in small steps, fast at first and slower and
-- slower.
local function startDrip(pos, normal, col, small)
	local length = math.Rand(4, 14) * (small and 0.8 or 1.2)
	local side = normal:Cross(vector_up):GetNormalized()
	local current = pos - vector_up * 1 + side * math.Rand(-1, 1)
	local ran, wander = 0, 0
	local speed = math.Rand(4, 8)
	local drip = {pos = current}

	activeDrips[drip] = true

	local function step()
		if (drip.dead) then return end

		local trace = util.TraceLine({start = current + normal * 3, endpos = current - normal * 4, mask = MASK_SOLID_BRUSHONLY})

		if (not trace.Hit or math.abs(trace.HitNormal.z) > 0.7 or ran >= length) then
			activeDrips[drip] = nil

			if (ran > 1) then G.Dot(ENDK, current + vector_up * 0.5, normal, col, 1.9) end

			return
		end

		G.Dot(SEG, trace.HitPos, trace.HitNormal, col, 1.6)

		local dz = 0.4

		ran = ran + dz
		wander = math.Clamp(wander + math.Rand(-0.04, 0.04), -0.08, 0.08)
		current = trace.HitPos - vector_up * dz + side * wander
		drip.pos = current

		timer.Simple(dz / (speed * (1 - ran / length * 0.85)), step)
	end

	timer.Simple(math.Rand(0.5, 1.5), step)
end

-- Ceiling: drops fall and make a puddle.
local DROP_GRAVITY = 600 -- units/s^2
local POOL_MIN, POOL_MAX = 2.2, 13

-- A drop has landed: it joins the puddle under it (or starts one); every drop
-- makes the puddle a bit bigger.
local function landDrop(trace, col)
	local entity = trace.Entity

	-- (nobody is painted by a drop)
	if (IsValid(entity) and (entity:IsPlayer() or entity:IsNPC() or entity:IsNextBot())) then return end

	sound.Play("ambient/water/drip" .. math.random(1, 4) .. ".wav", trace.HitPos, 50, math.random(105, 135), 0.35)

	local normal = trace.HitNormal

	-- Only on floors and flat tops.
	if (normal.z < 0.5) then return end

	-- On a prop: a splat only.
	if (not trace.HitWorld) then
		G.Dot(POOL, trace.HitPos, normal, col, 2, entity)
		return
	end

	local pool

	for index = #pools, 1, -1 do
		local known = pools[index]

		if (known.pos:DistToSqr(trace.HitPos) <= (known.size * 0.5 + 2.5) ^ 2) then
			pool = known
			break
		end
	end

	if (not pool) then
		pool = {pos = trace.HitPos, normal = normal, col = col, count = 0, size = POOL_MIN}
		pools[#pools + 1] = pool

		if (#pools > 300) then table.remove(pools, 1) end
	end

	pool.count = pool.count + 1
	pool.col = col

	-- The puddle is as big as it gets.
	if (pool.count > 16) then return end

	pool.size = math.min(POOL_MIN + pool.count * 0.8, POOL_MAX)

	local angles = pool.normal:Angle()
	local jitter = pool.size * 0.3
	local at = pool.pos + angles:Right() * math.Rand(-jitter, jitter) + angles:Up() * math.Rand(-jitter, jitter)

	G.Dot(POOL, at, pool.normal, col, pool.size * math.Rand(0.75, 1), world())
end

-- One drop leaves the ceiling: the clients see it fall, the puddle grows when
-- it lands.
local function releaseDrop(source, normal, col)
	local from = source.pos + normal * 0.8
	local trace = util.TraceLine({start = from, endpos = from - vector_up * 2500, mask = MASK_SOLID})

	if (not trace.Hit or trace.HitSky) then return end

	local duration = math.Clamp(math.sqrt(2 * (from.z - trace.HitPos.z) / DROP_GRAVITY), 0.05, 4)

	net.Start("ixGraffitiDrop")
		net.WriteVector(from)
		net.WriteVector(trace.HitPos)
		net.WriteFloat(duration)
		net.WriteUInt(col.r, 8)
		net.WriteUInt(col.g, 8)
		net.WriteUInt(col.b, 8)
	net.Broadcast()

	timer.Simple(duration, function()
		if (source.gen ~= gen) then return end

		-- Look again: somebody may have walked into (or out of) the way of
		-- the drop while it fell.
		local now = util.TraceLine({start = from, endpos = from - vector_up * 2500, mask = MASK_SOLID})

		landDrop(now.Hit and not now.HitSky and now or trace, col)
	end)
end

-- A lot of paint on one spot of the ceiling: a bead of paint hangs there and
-- lets go of a few drops.
local function startCeilingDrip(pos, normal, col)
	-- Already dripping here: it just gets more paint.
	for other in pairs(activeDrips) do
		if (other.ceiling and other.pos:DistToSqr(pos) < 36) then
			other.left = math.min(other.left + 2, 14)
			other.col = col
			return
		end
	end

	local source = {pos = pos, ceiling = true, left = math.random(5, 9), col = col, gen = gen}

	activeDrips[source] = true

	-- The bead.
	G.Dot(ENDK, pos, normal, col, 2.3, world())

	local function release()
		if (source.dead or source.gen ~= gen) then return end

		releaseDrop(source, normal, source.col)
		source.left = source.left - 1

		if (source.left > 0) then
			timer.Simple(math.Rand(0.7, 1.8), release)
		else
			activeDrips[source] = nil
		end
	end

	timer.Simple(math.Rand(1.2, 2.5), release)
end

local SIZES = {s = 5, n = 9, l = 16}

-- `state`: a table kept by the can (gap filling between dots); `dist`: how far
-- the surface is; `dotDelay`: seconds between two dots.
function G.PaintSurface(state, trace, col, dist, dotDelay)
	-- Close: a small dense dot; far: a wide cloud.
	local size = dist < 35 and "s" or (dist < 75 and "n" or "l")
	local spacing = SIZES[size] * 0.12
	local hitEntity = trace.Entity

	local function put(pos, normal)
		G.Dot(math.random(4), pos, normal, col, SIZES[size] * math.Rand(0.96, 1.04), hitEntity)
	end

	-- Fill the gap from the previous dot so the stroke is continuous.
	local last = state.last
	local gap = last and trace.HitPos:Distance(last.pos)

	if (last and last.time > CurTime() - dotDelay * 3 and last.normal:Dot(trace.HitNormal) > 0.9 and gap > spacing and gap < 40) then
		local count = math.min(math.floor(gap / spacing), 32)

		for k = 1, count do
			put(LerpVector(k / (count + 1), last.pos, trace.HitPos), trace.HitNormal)
		end
	end

	state.last = {pos = trace.HitPos, normal = trace.HitNormal, time = CurTime()}
	put(trace.HitPos, trace.HitNormal)

	-- Drips only on walls (or ceilings: drops that fall) and only up close.
	local ceiling = trace.HitNormal.z < -0.7 and trace.HitWorld

	if (dist > 70) then return end

	if (not ceiling and (math.abs(trace.HitNormal.z) > 0.7 or IsValid(hitEntity))) then return end

	local key = cellKey(trace.HitPos)
	local spot = wetSpots[key]

	if (not spot or spot.time < CurTime()) then
		spot = {amount = 0}
		wetSpots[key] = spot
	end

	spot.time = CurTime() + WET_LIFE
	spot.amount = spot.amount + (dist < 35 and 1.5 or 1)

	if (spot.amount >= (ceiling and CEILING_AMOUNT or WET_DRIP)) then
		spot.amount = 0

		if (ceiling) then
			startCeilingDrip(trace.HitPos, trace.HitNormal, col)
		else
			startDrip(trace.HitPos, trace.HitNormal, col, size == "s")
		end
	end
end
