local PLUGIN = PLUGIN

util.AddNetworkString("CreateFurniture")
util.AddNetworkString("CancelFurniture")
util.AddNetworkString("ixBuildingUsage")

-- The key icons of the construction tool's interface (cl_interface.lua),
-- sent to players when they join: this addon ships no workshop content.
-- Icons from the CC0 "Free Controller & Key Prompts" pack by Xelu.
for _, name in ipairs({"e", "r", "shift", "alt", "wheel", "c", "rmb", "lmb", "h"}) do
	resource.AddFile("materials/hlx_building/prompts/" .. name .. ".png")
end

-- The hammer's model and textures (the files of this addon).
for _, file in ipairs({
	"models/weapons/w_buzzhammer.mdl", "models/weapons/w_buzzhammer.vvd", "models/weapons/w_buzzhammer.phy",
	"models/weapons/w_buzzhammer.dx80.vtx", "models/weapons/w_buzzhammer.dx90.vtx", "models/weapons/w_buzzhammer.sw.vtx",
	"materials/models/weapons/hammer.vmt", "materials/models/weapons/hammer.vtf",
	"materials/models/weapons/hammer2.vmt", "materials/models/weapons/hammer2.vtf",
	"materials/models/weapons/cade_hammer.vmt", "materials/models/weapons/cade_hammer.vtf",
	-- drawn over the props that nothing holds up (cl_durability.lua)
	"materials/hlx_building/damage/cracks.vmt", "materials/hlx_building/damage/cracks.vtf"
}) do
	resource.AddFile(file)
end

-- R while placing: stop placing. The item stays in the inventory - only the
-- placing state goes away, and with it the one-shot building tool (the hammer
-- is kept: it's the player's own tool).
net.Receive("CancelFurniture", function(len, client)
	if (not IsValid(client) or not client:GetCharacter()) then return end
	if (not client:GetLocalVar("furniture", nil)) then return end

	local weapon = client:GetActiveWeapon()

	if (not ix.entityplacing.IsBuildingTool(weapon)) then return end

	client:SetLocalVar("furniture")

	if (weapon:GetClass() == "ix_building") then
		client:StripWeapon("ix_building")
	end
end)

-- Numbers a client can make up: finite ones only (NaN is never greater than a
-- distance, so it would pass every "too far" test).
local function IsFinite(...)
	for _, value in ipairs({...}) do
		if (value ~= value or value == math.huge or value == -math.huge) then return false end
	end

	return true
end

ix.entityplacing.IsFinite = IsFinite

-- A prop is never placed farther than the longest reach there is from the
-- player, whatever its size (checked before it is made; the real reach of its
-- size is checked once it is).
local PLACE_HARD_RANGE_SLACK = 1000
-- After a placement that was refused: a player can't make the server create and
-- remove props as fast as messages arrive.
local FAILED_COOLDOWN = 0.3

-- Extra distance allowed on top of the tool's reach for the prop (see
-- ix.grid.GetReach): the check is from the player's feet to the prop's origin,
-- not from the eyes to where it was aimed.
local PLACE_RANGE_SLACK = 100
local CONSTRUCTION_COOLDOWN = 2
-- Between two props placed in a row with the hammer.
local SERIES_COOLDOWN = 0.25
-- How far below a placed prop's hull to still count as resting on something.
local SUPPORT_REACH = 4

-- Only ordinary props qualify as a support - never the map, a living thing,
-- a vehicle, a brush entity or a tilted one.
local function IsValidSupport(support, ent)
	if (not IsValid(support) or support:IsWorld() or support == ent) then return false end
	if (string.sub(support:GetClass(), 1, 5) ~= "prop_") then return false end
	if (support:IsRagdoll() or support:IsVehicle() or string.sub(support:GetModel() or "", 1, 1) == "*") then return false end

	return support:GetUp().z >= 0.98
end

-- Straight down from the prop's own center.
local function FindSupportByTrace(ent, client)
	local center = ent:LocalToWorld(ent:OBBCenter())
	local drop = ent:OBBCenter().z - ent:OBBMins().z + SUPPORT_REACH

	local trace = util.TraceLine({
		start = center,
		endpos = center - Vector(0, 0, drop),
		filter = {ent, client},
		mask = MASK_SOLID
	})

	if (trace.Hit and trace.HitNormal.z >= 0.9 and IsValidSupport(trace.Entity, ent)) then
		return trace.Entity
	end
end

-- Without tracing, from the props' own shapes: the prop whose top face the
-- new one's center sits over and whose top is level with the new one's
-- bottom. Covers a support the trace doesn't hit (a child prop, for one).
local function FindSupportByBounds(ent)
	local center = ent:LocalToWorld(ent:OBBCenter())
	local bottomZ = ent:GetPos().z + ent:OBBMins().z
	local best, bestGap

	for _, candidate in ipairs(ents.FindByClass("prop_*")) do
		if (IsValidSupport(candidate, ent)) then
			local mins, maxs = candidate:OBBMins(), candidate:OBBMaxs()
			local localCenter = candidate:WorldToLocal(center)
			local gap = bottomZ - candidate:LocalToWorld(Vector(0, 0, maxs.z)).z

			-- Both hulls carry a margin around their model, so a prop resting
			-- on another sinks into it by a fraction of a unit: allow for that.
			if (localCenter.x >= mins.x and localCenter.x <= maxs.x
			and localCenter.y >= mins.y and localCenter.y <= maxs.y
			and gap >= -2 and gap <= SUPPORT_REACH
			and (not bestGap or math.abs(gap) < bestGap)) then
				best, bestGap = candidate, math.abs(gap)
			end
		end
	end

	return best
end

-- What a freshly placed prop is resting on, if that's another prop. Worked
-- out here, never trusted from the client, which only sends a position.
local function FindSupport(ent, client)
	return FindSupportByTrace(ent, client) or FindSupportByBounds(ent)
end

-- The prop at the bottom of whatever stack `support` belongs to. Every prop
-- of a stack is attached straight to that one - never prop to prop in a
-- chain - so each of them follows when the base is moved, however tall the
-- stack is.
local function GetStackBase(support)
	local base = support

	while (true) do
		local parent = base:GetParent()

		if (not IsValid(parent) or string.sub(parent:GetClass(), 1, 5) ~= "prop_") then
			return base
		end

		base = parent
	end
end

-- Makes `ent` a child of `support`, exactly where it already is: it then
-- follows the support however that one is moved. Done in the support's own
-- local space, so the prop can't jump whatever SetPos/SetParent mean for a
-- parented entity.
local function AttachToSupport(ent, support)
	local localPos = support:WorldToLocal(ent:GetPos())
	local localAngles = support:WorldToLocalAngles(ent:GetAngles())

	ent:SetParent(support)
	ent:SetLocalPos(localPos)
	ent:SetLocalAngles(localAngles)

	-- Parenting must not change how the prop collides or whether it's frozen.
	ent:SetSolid(SOLID_VPHYSICS)

	local physObject = ent:GetPhysicsObject()

	if (IsValid(physObject)) then
		physObject:EnableMotion(false)
	end
end

-- Detaches every placed prop sitting on `entity`, leaving each where it
-- is. A parent's children are removed with it by the engine, which would
-- silently destroy items nobody got back - so this runs before a support
-- is picked up or removed.
function ix.entityplacing.ReleaseChildren(entity)
	if (not IsValid(entity)) then return 0 end

	local released = 0

	for _, child in ipairs(entity:GetChildren()) do
		if (IsValid(child) and not child:IsMarkedForDeletion() and child:GetNWBool("constructed", false)) then
			local pos, angles = child:GetPos(), child:GetAngles()

			child:SetParent(nil)
			child:SetPos(pos)
			child:SetAngles(angles)
			child:SetSolid(SOLID_VPHYSICS)
			released = released + 1

			local physObject = child:GetPhysicsObject()

			if (IsValid(physObject)) then
				physObject:EnableMotion(false)
			end
		end
	end

	return released
end

-- How long a prop that had others attached to it stays (hidden) after they've
-- been let go, so the clients get the children's new state before the parent
-- vanishes. Removed in the same instant, the children flickered or jumped.
local REMOVE_DELAY = 0.15

-- Removes a placed prop, letting go of the props attached to it first so
-- they stay where they are. (Without the attach option there are none, and
-- it's removed at once.)
function ix.entityplacing.RemoveProp(entity)
	if (not IsValid(entity)) then return end

	if (ix.entityplacing.ReleaseChildren(entity) == 0) then
		entity:Remove()
		return
	end

	entity:SetNoDraw(true)
	entity:SetNotSolid(true)

	timer.Simple(REMOVE_DELAY, function()
		if (IsValid(entity)) then entity:Remove() end
	end)
end

function PLUGIN:EntityRemoved(entity)
	if (entity:GetNWBool("constructed", false) or entity:GetNWBool("ixToolMade", false)) then
		ix.entityplacing.ReleaseChildren(entity)

		-- what rested on it may not be held up anymore
		ix.entityplacing.QueueStability()
	end
end

-- The impact sound of what the prop is made of (plastic, metal, wood...):
-- each physics material names its own, so a plate and a crate don't sound
-- alike. Heard by everyone around the prop.
local function GetImpactSoundName(ent)
	local sound = "Default.ImpactHard"
	local physObject = ent:GetPhysicsObject()

	if (IsValid(physObject)) then
		local surface = util.GetSurfaceData(util.GetSurfaceIndex(physObject:GetMaterial() or ""))

		if (surface) then
			local name = surface.impactHardSound

			if (not name or name == "") then
				name = surface.impactSoftSound
			end

			if (name and name ~= "") then
				sound = name
			end
		end
	end

	return sound
end

local function PlayPlacementSound(ent)
	ent:EmitSound(GetImpactSoundName(ent), 75, 100, 1)
end

-- (the sound of a prop being deleted is the very same one: sv_hammer.lua)
ix.entityplacing.GetImpactSoundName = GetImpactSoundName

-- (the tools' entities, placed from sv_toolplace.lua, sound the same way)
ix.entityplacing.PlayPlacementSound = PlayPlacementSound

-- With the buildingAttachProps option, a prop placed on top of another
-- follows it: it's attached to the base of that stack.
function ix.entityplacing.AttachPlaced(ent, client)
	if (not ix.config.Get("buildingAttachProps", false)) then return end

	local support = FindSupport(ent, client)

	if (IsValid(support)) then
		AttachToSupport(ent, GetStackBase(support))
	end
end

-- The impact sound of a placed prop, for the other placing code (the duplicator).
ix.entityplacing.PlayPlacementSound = PlayPlacementSound

net.Receive("CreateFurniture", function(len, client)
	local model = net.ReadString()
	local pos = net.ReadVector()
	local ang = net.ReadAngle()
	local bCantPlace = net.ReadBool()

	if (not IsValid(client)) then return end

	if ((client.ixNextConstruction or 0) > CurTime()) then
		client:NotifyLocalized("entWaitBeforePlacing")
		return
	end

	local furniture = client:GetLocalVar("furniture", false)

	if (not istable(furniture) or not furniture.model) then
		client:NotifyLocalized("entNoObjectEquipped")
		return
	end

	-- (The distance is checked once the prop exists: the reach depends on its size.)
	if (bCantPlace) then
		client:NotifyLocalized("entTooFar")
		return
	end

	if (not IsFinite(pos.x, pos.y, pos.z, ang.p, ang.y, ang.r) or pos:Distance(client:GetPos()) > ix.grid.MAX_REACH + PLACE_HARD_RANGE_SLACK) then
		client:NotifyLocalized("entTooFar")
		client.ixNextConstruction = CurTime() + FAILED_COOLDOWN
		return
	end

	if (model:lower() ~= furniture.model:lower()) then
		client:NotifyLocalized("entPlaceMismatch")
		return
	end

	local weapon = client:GetActiveWeapon()

	if (not ix.entityplacing.IsBuildingTool(weapon)) then return end

	local character = client:GetCharacter()

	if (not character or not ix.entityplacing.CanPlaceEntity(client, character, furniture.class)) then return end

	-- A prop chosen from the hammer's menu (not one of an item) is a permission.
	if (furniture.free and not ix.entityplacing.perms.Check(client, "place")) then return end

	-- A prop from the hammer can cost money (see buildingPaidProps): checked
	-- before it's made, taken once it is. One in the character's stock is used
	-- first, and a model they already paid for (when those are kept) is free.
	local price, stockUses, paidModels = 0, {}, {}

	if (furniture.free) then
		price, stockUses, paidModels = ix.entityplacing.GetModelsPrice({model}, character)
	end

	-- Whether this prop could go back to the stock if it's deleted: it costs
	-- something and isn't the character's for good (with paid models kept,
	-- what is paid for is theirs anyway: no stock needed).
	local refundable = furniture.free and ix.entityplacing.StockEnabled() and not ix.entityplacing.KeepsPaidProps()
		and ix.entityplacing.GetPrice(model) > 0

	if (price > 0 and not character:HasMoney(price)) then
		client:NotifyLocalized("entNoMoney", ix.entityplacing.FormatPrice(price))
		return
	end

	local ent = ents.Create(furniture.class or "prop_physics")

	if (not IsValid(ent)) then return end

	if (not furniture.class) then
		ent:SetModel(model)
	end

	ent:SetPos(pos)
	ent:SetAngles(ang)
	ent:Spawn()

	-- Same reach as the aim on the client: bigger props can be placed from
	-- farther away. A prop's origin can sit up to half its size past where
	-- it was aimed.
	if (pos:Distance(client:GetPos()) > ix.grid.GetReach(ent) + ix.grid.GetSize(ent) * 0.5 + PLACE_RANGE_SLACK) then
		ent:Remove()
		client:NotifyLocalized("entTooFar")
		client.ixNextConstruction = CurTime() + FAILED_COOLDOWN
		return
	end

	-- The box it takes up: an entity of an item by its own model, which can
	-- differ from the item's.
	local placeBox = ix.entityplacing.GetModelBox(furniture.class and ent:GetModel() or model, pos, ang)

	-- Under the player: not placed, not paid.
	if (ix.entityplacing.AnyUnderPlayer(client, {placeBox})) then
		ent:Remove()
		client:NotifyLocalized("entUnderPlayer")
		client.ixNextConstruction = CurTime() + FAILED_COOLDOWN
		return
	end

	-- Nothing to hold it up (stability on): not placed, not paid. An entity
	-- of an item only needs it when entities have a stability (hlx_entity's
	-- entityStability).
	local needsSupport = not furniture.class or (ix.entityplacing.ItemEntityStability and ix.entityplacing.ItemEntityStability())

	if (ix.entityplacing.StabilityEnabled() and needsSupport
	and not ix.entityplacing.CanPlaceStably({placeBox}, ent)) then
		ent:Remove()
		client:NotifyLocalized("entUnstablePlace")
		client.ixNextConstruction = CurTime() + FAILED_COOLDOWN
		return
	end

	if (price > 0) then
		character:TakeMoney(price)
		client:NotifyLocalized("entPaid", ix.entityplacing.FormatPrice(price))

		-- Paid for once: theirs for good (if the option is on).
		ix.entityplacing.UnlockModels(character, {model})
	end

	if (next(stockUses)) then
		ix.entityplacing.UseStock(character, stockUses)
		client:NotifyLocalized("entStockUsed", ix.entityplacing.GetStock(character, model))
	end

	if (refundable) then
		ent.ixStockModel = string.lower(model)
	end

	-- What this prop cost, to give part of it back if it is deleted.
	if (price > 0 and ix.entityplacing.RefundEnabled()) then
		ent.ixPaidPrice = price
	end

	ent:SetSolid(SOLID_VPHYSICS)
	ent:SetMoveType(MOVETYPE_VPHYSICS)
	ent:SetNotSolid(false)
	ent:SetNWBool("constructed", true)
	ent:SetNWString("item", furniture.item or "")
	ix.entityplacing.SetOwner(ent, client)
	ix.entityplacing.InitPlaced(ent)

	local physObject = ent:GetPhysicsObject()

	if (IsValid(physObject)) then
		physObject:EnableMotion(false)
		physObject:Wake()
	end

	ix.entityplacing.AttachPlaced(ent, client)
	PlayPlacementSound(ent)

	if (ix.entityplacing.RegisterUndo) then ix.entityplacing.RegisterUndo(client, {ent}, "Prop") end

	local itemName = "object"

	-- A prop chosen from the hammer's menu has no item behind it: nothing is
	-- taken from the inventory, and the prop isn't an item to pick back up.
	if (furniture.free) then
		itemName = string.StripExtension(string.GetFileFromFilename(model))

		if (ix.log.types and ix.log.types["spawnProp"]) then
			ix.log.Add(client, "spawnProp", model)
		end
	else
		-- An item (hlx_entity): loaded into the entity, used up.
		itemName = ix.entityplacing.CompleteDeploy(client, character, furniture, ent, model)
	end

	-- A prop chosen from the hammer's menu stays chosen, ghost and all, so
	-- as many as wanted can be placed in a row: right click ends it.
	if (furniture.free) then
		client.ixNextConstruction = CurTime() + SERIES_COOLDOWN

		-- the hammer strikes
		ix.entityplacing.SwingHammer(client, "place")

		return
	end

	client:SetLocalVar("furniture")

	-- The one-shot tool is used up.
	if (weapon:GetClass() == "ix_building") then
		client:StripWeapon("ix_building")
	end

	client:NotifyLocalized("entPlaced", itemName)

	client.ixNextConstruction = CurTime() + CONSTRUCTION_COOLDOWN
end)

-- (the player dying clears what they were placing: hlx_entity does it)

function PLUGIN:PlayerSwitchWeapon(client, oldweapon, newweapon)
	-- (the toolgun that carries the hammer's tools can't be chosen)
	if (ix.entityplacing.toolgun.IsEngine(newweapon)) then return true end

	if (not ix.entityplacing.IsBuildingTool(oldweapon)) then return end
	if (not client:GetCharacter()) then return end

	-- Going from one building tool to the other (picking a prop back up while
	-- holding the hammer, say) keeps the object being placed.
	if (not ix.entityplacing.IsBuildingTool(newweapon)) then
		client:SetLocalVar("furniture")
	end

	if (oldweapon:GetClass() == "ix_building") then
		timer.Simple(0.01, function()
			if (IsValid(client) and IsValid(oldweapon)) then
				client:StripWeapon("ix_building")
			end
		end)
	end
end

-- The hammer menu's gauges (the Home page): how many props and other entities
-- the character has placed, against the limits. Asked for while the page is
-- open, a few seconds apart; counted here since the server knows them all.
net.Receive("ixBuildingUsage", function(len, client)
	local character = IsValid(client) and client:GetCharacter()

	if (not character or (client.ixNextUsage or 0) > CurTime()) then return end

	client.ixNextUsage = CurTime() + 1

	local id = character:GetID()

	net.Start("ixBuildingUsage")
		net.WriteUInt(ix.entityplacing.CountOwned(id, "props"), 16)
		net.WriteUInt(ix.entityplacing.GetLimit("props"), 16)
		net.WriteUInt(ix.entityplacing.CountOwned(id, "entities"), 16)
		net.WriteUInt(ix.entityplacing.GetLimit("entities"), 16)
	net.Send(client)
end)
