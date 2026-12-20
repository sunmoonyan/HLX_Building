-- The hammer's tools: the toolgun, inside the hammer. Choosing a tool in the
-- hammer's menu (C) puts the hammer in TOOL MODE: the weapon in hand stays the
-- hammer, and its clicks and R do what the toolgun's do (Wiremod, Advanced
-- Duplicator and every other addon's tools work as they do with the toolgun).
-- Choosing a prop in the menu puts it back to placing props.
--
-- The tools themselves live in the real toolgun (gmod_tool): a copy is given
-- to the player, hidden (it can't be chosen and doesn't think by itself), and
-- the hammer asks it for its tool objects, its trace, its effects. So
-- everything that looks for a toolgun (ply:GetTool(), the tools' panels...)
-- finds one.
--
-- What the players may use is chosen by the administrators (config.tools,
-- sh_hammer_admin.lua). The tools aim at the same grid as the props.

local PLUGIN = PLUGIN

ix.config.Add("buildingToolgun", true, "When enabled, the hammer's menu has a Tools page: the tools of the toolgun (Wiremod's included) that administrators allowed. Choosing one puts the hammer in tool mode: it works as the toolgun.", nil, {
	category = "Building"
})

ix.config.Add("buildingToolGrid", true, "When enabled, the point aimed at with a tool snaps to the building grid, the same as the props (E: fine grid, Shift: lock the grid). Disable it for the tools to aim exactly, as the toolgun does.", nil, {
	category = "Building"
})

ix.config.Add("buildingToolDurability", true, "When enabled, what the tools place (gadgets, Wiremod's entities, balloons...) has a durability and a stability like the props (see buildingDurability and buildingStability): it takes damage, is destroyed at 0, and collapses when nothing holds it up. The hammer can delete it. Disable it for tool-made entities to last for ever.", nil, {
	category = "Building"
})

ix.config.Add("buildingPaidTools", true, "When enabled, each use of a tool of the hammer that places something (one or more entities) costs money (see buildingToolPrice and buildingToolPrices).", nil, {
	category = "Building"
})

ix.config.Add("buildingToolPrice", 10, "What one use of a tool that places something costs, for the tools that have no price of their own (see buildingToolPrices). Only matters when buildingPaidTools is enabled.", nil, {
	data = {min = 0, max = 1000000},
	category = "Building"
})

ix.config.Add("buildingToolPrices", "", "The price of the tools that have their own, as tool=price separated by commas, e.g. wire_button=5,wire_gate=20,balloon=2. A price of 0 makes the tool free. Only matters when buildingPaidTools is enabled.", nil, {
	category = "Building"
})

ix.config.Add("buildingRefundTools", true, "With paid tools: deleting with the hammer something a tool placed gives back part of what it cost (see buildingRefundRatio). Only matters when buildingPaidTools is enabled.", nil, {
	category = "Building"
})

ix.config.Add("buildingToolReach", 500, "How far (units) a tool of the hammer reaches: nothing is placed or done beyond it, and the grid aims no further. 0: no limit (as the toolgun).", nil, {
	data = {min = 0, max = 5000},
	category = "Building"
})

ix.config.Add("buildingToolGridMin", 4, "The finest main cell (units) the grid of the tools shrinks to for small objects: the cell is halved (from buildingGridSize) while it is more than half the smallest side of what the tool places, down to this. 0 turns the shrinking off (the same cell as the props).", nil, {
	data = {min = 0, max = 64, decimals = 0},
	category = "Building"
})

ix.entityplacing.toolgun = ix.entityplacing.toolgun or {}

local tg = ix.entityplacing.toolgun
local admin = ix.entityplacing.admin

tg.ENGINE_KEY = "ixHammerEngine"

-- The limit a tool's entities count against (the sandbox's: "balloons",
-- "buttons", "wire_gates"...; `sbox_max<limit>` is how many a player can have,
-- and the player's count of them is `GetCount(limit)`). Which one a tool uses is
-- only known by the tool: the server notes it when the tool asks for it
-- (tg.limitOf, sent to the players), and until then the usual names are tried
-- ("balloon" - "balloons", "wire_button" - "wire_buttons").
tg.limitOf = tg.limitOf or {}

-- Wiremod's tools name theirs: `MaxLimitName` when they set one, else the limit
-- is made from their class, as WireLib.MakeWireEnt does it ("gmod_wire_button"
-- - "wire_buttons"; the tool itself is "wire_button", but not always: the
-- gates' tools are made of many modes for one class). Read from the tool, the
-- same on both sides, so it is known before the tool is used once.
local function ToolDefinedLimit(tool)
	local stored = weapons.GetStored("gmod_tool")
	local object = stored and istable(stored.Tool) and stored.Tool[tool]

	if (not istable(object)) then return end

	-- (Wiremod makes its "sbox_max" console variables on the server only: a
	-- client doesn't know them, and has to take the name on trust)
	local function Exists(limit) return CLIENT or ConVarExists("sbox_max" .. limit) end

	if (isstring(object.MaxLimitName) and Exists(object.MaxLimitName)) then
		return object.MaxLimitName
	end

	if (isstring(object.WireClass) and string.sub(object.WireClass, 1, 5) == "gmod_") then
		local limit = string.sub(object.WireClass, 6) .. "s"

		if (Exists(limit)) then return limit end
	end
end

-- The limits a client can't read (see above), as the server last said them.
tg.remoteMax = tg.remoteMax or {}

function tg.GetLimitType(tool)
	if (tg.limitOf[tool]) then return tg.limitOf[tool] end

	local defined = ToolDefinedLimit(tool)

	if (defined) then return defined end

	for _, limit in ipairs({tool, tool .. "s"}) do
		if (ConVarExists("sbox_max" .. limit)) then return limit end
	end
end

-- What this player has of a tool's limit, and the limit (-1: none): or nil
-- when the tool has none.
function tg.GetUsage(client, tool)
	local limit = tg.GetLimitType(tool)

	if (not limit or not IsValid(client)) then return end

	local cvar = GetConVar("sbox_max" .. limit)
	local max = cvar and cvar:GetInt() or tg.remoteMax[limit]

	-- A limit the client has no variable for: asked of the server, now and
	-- then (it can change while the game runs).
	if (CLIENT and not cvar and (tg.nextMaxAsk or 0) < SysTime()) then
		tg.nextMaxAsk = SysTime() + 3

		net.Start("ixToolMaxes")
		net.SendToServer()
	end

	return client:GetCount(limit), max or -1, limit
end

-- The toolgun given to carry the tools (and hidden).
function tg.IsEngine(weapon)
	return IsValid(weapon) and weapon:GetClass() == "gmod_tool" and weapon:GetNW2Bool(tg.ENGINE_KEY, false)
end

-- The tool the hammer in this player's hand is in tool mode with ("" when
-- none, or not the hammer), and that hammer.
function tg.GetActiveMode(client)
	local weapon = IsValid(client) and client:GetActiveWeapon()

	if (not IsValid(weapon) or weapon:GetClass() ~= "ix_hammer") then return "" end

	return weapon:GetToolMode() or "", weapon
end

-- The toolgun that carries the tools of this player. While the hammer is in
-- tool mode it does nothing of what a toolgun in hand does: no shot sound, no
-- animation (the animation of a weapon that is not in hand puts its model on
-- the player's hands: the hammer's would be replaced by the toolgun). Only
-- then: the toolgun stays the real one, untouched, for whoever takes it in
-- hand (a toolgun of the player's own is used as the carrier, so its effects
-- are only left out for the length of the hammer's tool mode).
function tg.GetEngine(client)
	local engine = IsValid(client) and client:GetWeapon("gmod_tool")

	if (IsValid(engine) and engine.GetToolObject) then
		if (not engine.ixSilenced) then
			engine.ixSilenced = true

			local shoot, animation = engine.DoShootEffect, engine.SendWeaponAnim

			function engine:DoShootEffect(...)
				if (tg.GetActiveMode(self:GetOwner()) ~= "") then return end

				return shoot(self, ...)
			end

			function engine:SendWeaponAnim(...)
				if (tg.GetActiveMode(self:GetOwner()) ~= "") then return end

				return animation(self, ...)
			end
		end

		return engine
	end
end

-- Whether this player may use this tool through the hammer.
function tg.CanUse(client, tool)
	if (not ix.config.Get("buildingToolgun", true)) then return false end

	if (IsValid(client) and client:IsAdmin()) then return true end

	-- (the server asks the permissions, the client knows what it was sent)
	if (SERVER and tg.AccessFor) then return tg.AccessFor(client, tool) end

	return admin.IsToolAllowed(tool)
end

-- The hammer's tool mode only works with the tools allowed.
function PLUGIN:CanTool(client, trace, tool)
	if (tg.GetActiveMode(client) == "") then return end

	if (client:IsAdmin()) then return end

	if (not tg.CanUse(client, tool)) then
		if (SERVER and (client.ixNextToolWarning or 0) < CurTime()) then
			client.ixNextToolWarning = CurTime() + 2
			client:NotifyLocalized("entToolForbidden")
		end

		return false
	end
end

-- ---------------------------------------------------------------------------
-- The grid of the tools: the very one the props are placed on (sh_grid.lua,
-- drawn by cl_grid_draw.lua). The point aimed at goes to the nearest crossing
-- of the lines of the surface aimed at (the world's, a wall's, a prop's own).
-- E held: the fine grid. Shift held: the grid is locked (its plane carried on,
-- the aim slides over it). Both sides work it out the same way from the aim;
-- E is only known by the client, which tells the server (ixToolFine).

-- How far the aim goes.
tg.AIM_REACH = 5000

-- The reach of the tools (the setting; the aim itself goes as far as it can).
function tg.GetReach()
	local reach = tonumber(ix.config.Get("buildingToolReach", 500)) or 0

	return reach > 0 and reach or tg.AIM_REACH * 4
end

-- What is aimed at: a line from the eyes, as the placing of props does it.
function tg.RawTrace(client)
	local eye = client:GetShootPos()

	return util.TraceLine({start = eye, endpos = eye + client:GetAimVector() * math.min(tg.AIM_REACH, tg.GetReach()), filter = client})
end

-- Whether a tool has a ghost: the see-through model of what it is about to
-- place (a prop, a gadget, a balloon...). Only then is there a grid: a tool
-- that places nothing (weld, rope...) aims freely.
function tg.ToolHasGhost(tool)
	if (not tool) then return false end

	if (IsValid(tool.GhostEntity)) then return true end

	if (istable(tool.GhostEntities)) then
		for _, ghost in pairs(tool.GhostEntities) do
			if (IsValid(ghost)) then return true end
		end
	end

	return false
end

-- Whether the grid is on for this player now: tool mode, the setting, and a
-- tool that is showing a ghost (the client tells the server: ixToolFine).
function tg.GridOn(client)
	if (not ix.config.Get("buildingToolGrid", true)) then return false end

	local mode, weapon = tg.GetActiveMode(client)

	return mode ~= "" and IsValid(weapon) and weapon.ToolHasGhost == true
end

-- The grid at the aimed point (what ix.grid.Resolve gives for a footprint of
-- `width` x `length`: the ghost's, or one cell), or nil. `weapon` holds E
-- (ToolFine) and the Shift lock (ToolLock, ToolLockHit). With `vertex` the
-- center of the footprint goes on a crossing of the lines (a ghost-less point);
-- without it the footprint's edges are on the lines, as a prop's are.
-- The main cell for something of this size: the props' own, halved while it is
-- more than half the smallest side, down to buildingToolGridMin (so a small
-- gadget isn't lost in a big cell).
function tg.GetCellFor(width, length)
	local cell = ix.grid.GetCellSize()
	local floor = tonumber(ix.config.Get("buildingToolGridMin", 4)) or 0

	if (floor <= 0 or not width or not length) then return cell end

	local smallest = math.min(width, length)

	while (cell / 2 >= floor and cell > smallest / 2) do
		cell = cell / 2
	end

	return cell
end

function tg.Resolve(weapon, trace, width, length, vertex)
	local sized = width ~= nil and length ~= nil
	local size = sized and tg.GetCellFor(width, length) or ix.grid.GetCellSize()
	width, length = width or size, length or size

	local modes = {fine = weapon.ToolFine == true, vertex = vertex == true}
	local lock = weapon.ToolLock

	-- (the finer cell is only for this one resolve)
	ix.grid.cellOverride = size

	local result

	if (lock and weapon.ToolLockHit) then
		result = ix.grid.ResolveOnFrame(lock.frame, weapon.ToolLockHit, lock.normal, lock.localZ, width, length, modes)
	elseif (trace and trace.Hit and not trace.HitSky) then
		local entity = trace.Entity

		if (not (IsValid(entity) and (entity:IsPlayer() or entity:IsNPC()))) then
			result = ix.grid.Resolve(entity, trace.HitPos, trace.HitNormal, width, length, modes)
		end
	end

	ix.grid.cellOverride = nil

	if (result) then return result, modes end
end

-- What the hammer's tool shows as a ghost, kept on the weapon: whether there is
-- one (ToolHasGhost) and the single model ghost (ToolGhost).
function tg.UpdateGhostState(weapon)
	local engine = weapon:GetToolEngine()
	local tool = engine and engine:GetToolObject(weapon:GetToolMode())

	weapon.ToolHasGhost = tg.ToolHasGhost(tool)
	weapon.ToolGhost = (tool and IsValid(tool.GhostEntity)) and tool.GhostEntity or nil
end

-- Once a tick, by the hammer in tool mode: takes hold of the plane when Shift
-- goes down, lets go when it goes up, and keeps the result in
-- weapon.GridResult (what the grid drawing shows). The footprint is the ghost's
-- own (its size as it is turned on the surface): what the tool makes lands
-- with its edges on the lines, as the props the hammer places do. The server
-- has no ghost: it uses the size the client worked out (ToolFootW/L).
function tg.UpdateGrid(weapon, client)
	if (not tg.GridOn(client)) then
		weapon.GridResult, weapon.ToolLock, weapon.ToolLockHit = nil, nil, nil
		return
	end

	local locking = client:KeyDown(IN_SPEED)

	if (not locking) then weapon.ToolLock, weapon.ToolLockHit = nil, nil end

	local current = weapon.GridResult

	if (locking and not weapon.ToolLock and current) then
		weapon.ToolLock = {frame = ix.grid.UnboundedFrame(current.frame), normal = current.normal, localZ = current.localZ}
		weapon.ToolLockHit = ix.grid.FrameToWorld(current.frame, current.centerX, current.centerY, current.localZ)
	end

	local lock = weapon.ToolLock

	if (lock) then
		weapon.ToolLockHit = ix.grid.TracePlane(lock.frame, lock.localZ, lock.normal, client:GetShootPos(), client:GetAimVector(), math.min(tg.AIM_REACH, tg.GetReach())) or weapon.ToolLockHit
	end

	local trace = tg.RawTrace(client)
	local ghost = weapon.ToolGhost
	local width, length

	if (IsValid(ghost)) then
		-- The ghost's size on the grid it is over, as it is turned.
		local first = tg.Resolve(weapon, trace)

		if (first) then
			-- (the orientation it is gliding to, not where it is on the way)
			local turned = weapon.ToolGhostTurned
			local angles = (turned and turned.ghost == ghost and turned.targetAngles) or ghost:GetAngles()
			local _, relative = WorldToLocal(vector_origin, angles, vector_origin, first.frame.angles)

			width, length = ix.grid.GetOrientedExtent(ghost, relative)
			weapon.ToolFootW, weapon.ToolFootL = width, length

			-- Where the middle of the ghost is from its origin, on the grid: the
			-- tool puts the ORIGIN on the point it is given (a screen's is at
			-- its bottom edge), so the point is shifted for the middle to be
			-- on the footprint's.
			local middle = (ghost:OBBMins() + ghost:OBBMaxs()) * 0.5

			middle:Rotate(angles)

			-- (the ghost was turned by the wheel: the tool puts its entity
			-- unturned, the turn comes after, so it's the shift without it)
			local axis = tg.GetAxisVector(weapon, first)

			if ((weapon.ToolAppliedYaw or 0) ~= 0 and axis) then
				middle = tg.RotateVector(middle, axis, -weapon.ToolAppliedYaw)
			end

			local zeroX, zeroY = ix.grid.FrameToLocal(first.frame, first.frame.origin)
			local middleX, middleY = ix.grid.FrameToLocal(first.frame, first.frame.origin + middle)

			weapon.ToolShiftX, weapon.ToolShiftY = middleX - zeroX, middleY - zeroY
		end
	elseif (CLIENT) then
		weapon.ToolFootW, weapon.ToolFootL, weapon.ToolShiftX, weapon.ToolShiftY = nil, nil, nil, nil
	else
		width, length = weapon.ToolFootW, weapon.ToolFootL
	end

	local result, modes = tg.Resolve(weapon, trace, width, length, not (width and length))

	if (result) then
		result.modes = modes
		result.locked = lock ~= nil
	end

	weapon.GridResult = result
end

-- The tool's ghost put where the grid says: the middle of its model on the
-- middle of the footprint drawn (on the surface's plane; how deep it sits is
-- the tool's). The tools place their ghost from the point they are given, but
-- by their own rules; this makes what is shown match the green rectangle.
local function SameAngles(a, b)
	return math.abs(math.AngleDifference(a.p, b.p)) < 0.01 and math.abs(math.AngleDifference(a.y, b.y)) < 0.01
		and math.abs(math.AngleDifference(a.r, b.r)) < 0.01
end

function tg.AlignGhost(weapon)
	local ghost, result = weapon.ToolGhost, weapon.GridResult

	if (not IsValid(ghost) or ghost:GetNoDraw() or not result) then
		weapon.ToolAppliedYaw = 0
		weapon.ToolSmooth = nil
		return
	end

	-- A ghost the tool didn't touch this tick is still as we turned it: it goes
	-- back to how the tool had put it before it is turned again.
	local turned = weapon.ToolGhostTurned

	if (turned and SameAngles(ghost:GetAngles(), turned.angles) and ghost:GetPos():DistToSqr(turned.pos) < 0.01) then
		ghost:SetPos(turned.basePos)
		ghost:SetAngles(turned.baseAngles)
	end

	local frame = result.frame
	local middle = ghost:LocalToWorld((ghost:OBBMins() + ghost:OBBMaxs()) * 0.5)
	local x, y = ix.grid.FrameToLocal(frame, middle)
	local deltaX, deltaY = result.centerX - x, result.centerY - y

	if (math.abs(deltaX) + math.abs(deltaY) >= 0.01) then
		local shift = ix.grid.FrameToWorld(frame, deltaX, deltaY, 0) - ix.grid.FrameToWorld(frame, 0, 0, 0)

		ghost:SetPos(ghost:GetPos() + shift)
		middle = middle + shift
	end

	local yaw = weapon.ToolYaw or 0

	weapon.ToolAppliedYaw = yaw

	-- Where it is, as the tool put it and the grid moved it.
	local basePos, baseAngles = ghost:GetPos(), ghost:GetAngles()
	local targetPos, targetAngles = basePos, baseAngles

	-- Turned about its middle, around the axis chosen (the surface's normal
	-- unless Shift + R picked another).
	local axis = tg.GetAxisVector(weapon, result)

	if (yaw ~= 0 and axis) then
		targetPos = middle + tg.RotateVector(basePos - middle, axis, yaw)
		targetAngles = Angle(baseAngles.p, baseAngles.y, baseAngles.r)
		targetAngles:RotateAroundAxis(axis, yaw)
	end

	-- What is shown glides to it instead of jumping from cell to cell (as the
	-- props' ghost does); a new ghost, or a far jump, starts there.
	local smooth = weapon.ToolSmooth

	if (not smooth or smooth.ghost ~= ghost or smooth.pos:DistToSqr(targetPos) > 512 * 512) then
		smooth = {ghost = ghost, pos = Vector(targetPos.x, targetPos.y, targetPos.z), angles = Angle(targetAngles.p, targetAngles.y, targetAngles.r)}
		weapon.ToolSmooth = smooth
	else
		local fraction = math.Clamp(FrameTime() * tg.SMOOTH_SPEED, 0, 1)

		smooth.pos = LerpVector(fraction, smooth.pos, targetPos)
		smooth.angles = LerpAngle(fraction, smooth.angles, targetAngles)
	end

	ghost:SetPos(smooth.pos)
	ghost:SetAngles(smooth.angles)

	weapon.ToolGhostTurned = {ghost = ghost, basePos = basePos, baseAngles = baseAngles, pos = ghost:GetPos(), angles = ghost:GetAngles(),
		targetAngles = targetAngles}
end

-- ---------------------------------------------------------------------------
-- The price of a use of a tool (known by both sides: the Tools page shows it).

local pricesRaw, pricesParsed

local function Prices()
	local raw = tostring(ix.config.Get("buildingToolPrices", "") or "")

	if (raw ~= pricesRaw) then
		pricesRaw, pricesParsed = raw, {}

		for name, value in string.gmatch(raw, "([%w_%-%.]+)%s*=%s*([%d%.]+)") do
			pricesParsed[name] = math.max(math.floor(tonumber(value) or 0), 0)
		end
	end

	return pricesParsed
end

-- What one use of this tool costs (0 when tools are free): the price set in the
-- administrators' editor, else the one in buildingToolPrices, else the default.
function tg.GetPrice(tool)
	if (not ix.config.Get("buildingPaidTools", true)) then return 0 end

	local own = admin.GetToolPrice(tool)

	if (own ~= nil) then return own end

	own = Prices()[tool]

	if (own ~= nil) then return own end

	return math.max(math.floor(tonumber(ix.config.Get("buildingToolPrice", 10)) or 0), 0)
end

-- ---------------------------------------------------------------------------
-- Turning what the tool places: the wheel turns the ghost about the surface's
-- normal (5 degrees a notch, Shift: 45), and what the tool really places is
-- turned the same, on the server, once the tool has done its work.

-- How fast the ghost glides to its place: the fraction of the way it goes each
-- second-ish (as the props' ghost: SWEP.SmoothSpeed).
tg.SMOOTH_SPEED = 18

tg.YAW_STEP = 5
tg.YAW_SNAP = 45

-- `vector` turned by `degrees` about the unit `axis` (right hand), as new numbers.
function tg.RotateVector(vector, axis, degrees)
	local rad = math.rad(degrees)
	local cos, sin = math.cos(rad), math.sin(rad)
	local dot = vector.x * axis.x + vector.y * axis.y + vector.z * axis.z
	local crossX = axis.y * vector.z - axis.z * vector.y
	local crossY = axis.z * vector.x - axis.x * vector.z
	local crossZ = axis.x * vector.y - axis.y * vector.x

	return Vector(
		vector.x * cos + crossX * sin + axis.x * dot * (1 - cos),
		vector.y * cos + crossY * sin + axis.y * dot * (1 - cos),
		vector.z * cos + crossZ * sin + axis.z * dot * (1 - cos)
	)
end

-- One notch of the wheel: the angle goes up or down by a step, or on to the
-- next multiple of the snap step (with `snap`).
function tg.ScrollYaw(weapon, direction, snap)
	local yaw = weapon.ToolYaw or 0

	if (snap) then
		local steps = yaw / tg.YAW_SNAP

		if (direction > 0) then
			yaw = (math.floor(steps + 1e-6) + 1) * tg.YAW_SNAP
		else
			yaw = (math.ceil(steps - 1e-6) - 1) * tg.YAW_SNAP
		end
	else
		yaw = yaw + direction * tg.YAW_STEP
	end

	weapon.ToolYaw = yaw % 360
end

-- The axes the wheel can turn a tool's ghost about (Shift + R picks the next):
-- the surface's normal ("z", the usual one), then the two directions along it.
tg.AXES = {"z", "x", "y"}

function tg.AxisIndex(axis)
	for index, name in ipairs(tg.AXES) do
		if (name == axis) then return index end
	end

	return 1
end

-- The unit vector of the axis the ghost turns about, on this grid result.
function tg.GetAxisVector(weapon, result)
	local frame = result and result.frame

	if (frame and frame.angles) then
		if (weapon.ToolAxis == "x") then return frame.angles:Forward() end
		if (weapon.ToolAxis == "y") then return frame.angles:Right() end
	end

	return result and result.normal
end

-- The point of the grid the aim is on, or nil.
function tg.GetPoint(weapon)
	local result = weapon.GridResult

	if (result) then
		return ix.grid.FrameToWorld(result.frame, result.centerX - (weapon.ToolShiftX or 0), result.centerY - (weapon.ToolShiftY or 0), result.localZ)
	end
end

-- A trace with its HitPos on the grid (a copy: the original is untouched,
-- its point kept as RawHitPos).
function tg.SnapTrace(client, trace)
	if (not trace or not trace.Hit or not tg.GridOn(client)) then return trace end

	local _, weapon = tg.GetActiveMode(client)
	local point = IsValid(weapon) and tg.GetPoint(weapon)

	if (not point) then return trace end

	local copy = {}

	for key, value in pairs(trace) do copy[key] = value end

	copy.RawHitPos = trace.HitPos
	copy.HitPos = point

	return copy
end

-- The tools that ask the player where they aim (ghosts, previews) get the
-- snapped point too, while the hammer is in tool mode.
local PLAYER = FindMetaTable("Player")

if (PLAYER and not PLAYER.ixRawGetEyeTrace) then
	PLAYER.ixRawGetEyeTrace = PLAYER.GetEyeTrace

	function PLAYER:GetEyeTrace()
		local trace = self:ixRawGetEyeTrace()

		if (tg.GridOn(self)) then return tg.SnapTrace(self, trace) end

		return trace
	end
end

-- ---------------------------------------------------------------------------
-- The toolgun that carries the tools does nothing by itself: the hammer in
-- tool mode calls EngineThink (a weapon that is not in hand does not think on
-- the client, and the ghosts of the tools are made by their Think).

-- Wiremod finds the tool of the weapon in hand by its class (gmod_tool): with
-- the hammer in tool mode it is the hidden toolgun's.
local function PatchWire()
	if (not istable(WireToolHelpers) or WireToolHelpers.ixPatched) then return end

	WireToolHelpers.ixPatched = true

	local original = WireToolHelpers.GetActiveTOOL

	function WireToolHelpers.GetActiveTOOL(mode, client)
		if (CLIENT) then client = LocalPlayer() end

		if (IsValid(client) and mode ~= nil and tg.GetActiveMode(client) == mode) then
			local engine = tg.GetEngine(client)

			if (engine) then return engine:GetToolObject(mode) end
		end

		return original(mode, client)
	end
end

PatchWire()
hook.Add("InitPostEntity", "ixHammerWireCompat", PatchWire)

-- The toolgun that carries the tools only does something for the hammer: its
-- Think is the tool's, with the tool the hammer is in mode with.

-- One think of the tool: the same as the toolgun's own (gmod_tool/shared.lua),
-- except the tool is the hammer's, not the console variable's.
function tg.EngineThink(engine)
	local owner = engine:GetOwner()

	if (not IsValid(owner) or not owner:IsPlayer()) then return end

	local mode = tg.GetActiveMode(owner)
	local last = engine.current_mode

	-- Not in tool mode: the last tool lets go of what it had.
	if (mode == "") then
		if (last) then
			local object = engine:GetToolObject(last)

			if (object) then
				object:ReleaseGhostEntity()
				object:Holster(true)
			end

			engine.current_mode = nil
		end

		return
	end

	local tool = engine:GetToolObject(mode)

	if (not tool) then return end

	engine.Mode = mode
	tool:CheckObjects()
	engine.last_mode = last
	engine.current_mode = mode

	if (not tool:Allowed()) then
		local object = last and engine:GetToolObject(last)

		if (object) then
			object:ReleaseGhostEntity()
			object:Holster(true)
		end

		return
	end

	if (last ~= mode) then
		local object = last and engine:GetToolObject(last)

		if (object) then
			object:ReleaseGhostEntity()
			object:Holster(true)
		end

		tool:UpdateData()
		tool:Deploy(true)
	end

	engine.Primary.Automatic = tool.LeftClickAutomatic or false
	engine.Secondary.Automatic = tool.RightClickAutomatic or false

	tool:Think()
end

local stored = weapons.GetStored("gmod_tool")

if (stored and not stored.ixEnginePatched) then
	stored.ixEnginePatched = true

	local think = stored.Think

	function stored:Think(...)
		-- (the hammer makes it think: hammer's Think)
		if (tg.IsEngine(self)) then return end

		return think(self, ...)
	end
end
