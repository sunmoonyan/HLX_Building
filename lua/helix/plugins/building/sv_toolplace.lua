-- What the hammer's tools place, the server's side: it is taken as the player's
-- own (they can delete it, and the owner is kept), it can be turned the way the
-- ghost was turned with the wheel, it has a durability and a stability like the
-- props, and each use of a tool that places something can cost money.

local PLUGIN = PLUGIN
local tg = ix.entityplacing.toolgun

-- What a tool placed and that is held up (or not): its stability is worked out
-- with the props'. Weak: gone with the entity.
ix.entityplacing.toolBuilt = ix.entityplacing.toolBuilt or setmetatable({}, {__mode = "k"})

local NOT_ENTITIES = {
	keyframe_rope = true, move_rope = true, phys_constraint = true, phys_constraintsystem = true, phys_lengthconstraint = true,
	phys_hinge = true, phys_ragdollconstraint = true, phys_slideconstraint = true, phys_ballsocket = true, phys_spring = true,
	phys_pulleyconstraint = true, predicted_viewmodel = true, gmod_hands = true, env_spark = true, info_target = true
}

-- What a click can make without it being a use of the tool.
local USELESS = {predicted_viewmodel = true, gmod_hands = true, env_spark = true, info_target = true, env_sprite = true}

-- Whether this is something the tool made to stand there (not a rope, a
-- constraint, an effect, a weapon...).
function tg.IsPlaceable(entity)
	if (not IsValid(entity)) then return false end

	local class = entity:GetClass()

	if (NOT_ENTITIES[class] or string.StartWith(class, "phys_") or string.StartWith(class, "logic_") or string.StartWith(class, "env_")
	or string.StartWith(class, "info_") or string.StartWith(class, "point_")) then
		return false
	end

	if (entity:IsPlayer() or entity:IsNPC() or entity:IsWeapon() or entity:IsWorld()) then return false end

	local model = entity:GetModel()

	return isstring(model) and model ~= ""
end

-- ---- the capture of what a click makes

local created

local function OnCreated(entity)
	if (created) then created[#created + 1] = entity end
end

-- Runs the tool's click and returns what it said and what it made.
function tg.RunCapturing(click)
	created = {}

	hook.Add("OnEntityCreated", "ixToolCapture", OnCreated)

	local ok, worked = pcall(click)
	local list = created

	created = nil
	hook.Remove("OnEntityCreated", "ixToolCapture")

	if (not ok) then
		ErrorNoHalt("[hlx_building] tool click: " .. tostring(worked) .. "\n")
		worked = false
	end

	return worked, list
end

-- ---- turning

-- The welds a moved entity had, so they can be made again where it ends up (a
-- weld keeps the way two things were set against each other).
local function TakeWelds(entity, welds, seen)
	for _, info in ipairs(constraint.FindConstraints(entity, "Weld") or {}) do
		local key = tostring(info.Ent1) .. tostring(info.Ent2)

		if (not seen[key]) then
			seen[key] = true
			welds[#welds + 1] = {info.Ent1, info.Ent2, info.Bone1 or 0, info.Bone2 or 0, info.forcelimit or 0}
		end
	end

	constraint.RemoveConstraints(entity, "Weld")
end

function tg.TurnEntities(list, pivot, axis, yaw)
	local welds, seen, moved = {}, {}, {}

	for _, entity in ipairs(list) do
		if (IsValid(entity) and not IsValid(entity:GetParent())) then moved[#moved + 1] = entity end
	end

	for _, entity in ipairs(moved) do
		TakeWelds(entity, welds, seen)

		local angles = entity:GetAngles()

		angles:RotateAroundAxis(axis, yaw)

		local position = pivot + tg.RotateVector(entity:GetPos() - pivot, axis, yaw)
		local physics = entity:GetPhysicsObject()
		local frozen = IsValid(physics) and not physics:IsMotionEnabled()

		entity:SetPos(position)
		entity:SetAngles(angles)

		if (IsValid(physics)) then
			physics:SetPos(position)
			physics:SetAngles(angles)

			if (frozen) then physics:EnableMotion(false) end
		end
	end

	for _, weld in ipairs(welds) do
		if (IsValid(weld[1]) and (IsValid(weld[2]) or weld[2] == game.GetWorld())) then
			constraint.Weld(weld[1], weld[2], weld[3], weld[4], weld[5], false, false)
		end
	end
end

-- ---- what was placed

-- Something a tool placed (or a duplication pasted) becomes the player's build:
-- marked, owned, with its durability and stability, and what it cost kept to
-- give part of it back.
function tg.RegisterPlaced(entity, client, tool, paid)
	entity.ixToolDone = true
	entity.ixToolName = tool
	entity:SetNWBool("ixToolMade", true)
	ix.entityplacing.SetOwner(entity, client)

	if (paid and paid > 0) then entity.ixPaidPrice = paid end

	if (ix.config.Get("buildingToolDurability", true)) then
		entity.ixToolBuilt = true
		ix.entityplacing.toolBuilt[entity] = true
		ix.entityplacing.InitPlaced(entity)
	end
end

-- Called by the hammer after a tool's click on the server, with what it made.
-- Returns false when it was taken back (not enough money).
function tg.Process(client, weapon, tool, list)
	local made = {}

	for _, entity in ipairs(list or {}) do
		if (tg.IsPlaceable(entity) and not entity.ixToolDone) then made[#made + 1] = entity end
	end

	-- What the click made at all (a rope or a constraint counts: a use that
	-- makes something is paid for, even when nothing stands there after).
	local used = false

	for _, entity in ipairs(list or {}) do
		if (IsValid(entity) and not USELESS[entity:GetClass()] and not entity:IsPlayer() and not entity:IsWeapon()) then
			used = true

			break
		end
	end

	if (not used) then return true end

	local character = client:GetCharacter()
	local price = tg.GetPrice(tool)

	if (price > 0) then
		if (not character or not character:HasMoney(price)) then
			for _, entity in ipairs(list) do
				if (IsValid(entity)) then entity:Remove() end
			end

			client:NotifyLocalized("entNoMoney", ix.entityplacing.FormatPrice(price))

			return false
		end

		character:TakeMoney(price)
		client:NotifyLocalized("entPaid", ix.entityplacing.FormatPrice(price))
	end

	if (#made == 0) then return true end

	-- Turned the way the ghost was (a tool with no ghost isn't).
	local yaw = tonumber(weapon.ToolYaw) or 0
	local result = weapon.GridResult

	local axis = result and tg.GetAxisVector(weapon, result)

	if (yaw ~= 0 and weapon.ToolHasGhost and axis) then
		local pivot = ix.grid.FrameToWorld(result.frame, result.centerX, result.centerY, result.localZ)

		tg.TurnEntities(made, pivot, axis, yaw)
	end

	local share = price > 0 and math.max(math.floor(price / #made), 0) or 0

	for _, entity in ipairs(made) do
		tg.RegisterPlaced(entity, client, tool, share)
	end

	-- What was placed sounds as it is made of, as a prop does (a few at most,
	-- when a tool makes many at once).
	if (ix.entityplacing.PlayPlacementSound) then
		for index = 1, math.min(#made, 3) do
			if (IsValid(made[index])) then ix.entityplacing.PlayPlacementSound(made[index]) end
		end

		weapon.ixToolPlacedAt = CurTime()
	end

	return true
end
