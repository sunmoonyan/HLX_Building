
-- The hammer's server side (the weapon is entities/weapons/ix_hammer.lua):
-- choosing a prop from its menu, and deleting one's own props. Placing the
-- chosen prop goes through the same CreateFurniture handler as the
-- construction tool (sv_hooks.lua).

util.AddNetworkString("ixHammerSelect")
util.AddNetworkString("ixHammerDelete")
util.AddNetworkString("ixHammerSelectDupe")
util.AddNetworkString("ixHammerPaste")

local MAX_MODEL_LENGTH = 200
local DELETE_RANGE = 300
-- Between two deletions: shorter than the client's fastest (0.1 s), so only a
-- flood of requests is held back.
local DELETE_COOLDOWN = 0.07

local function GetHammer(client)
	if (not IsValid(client) or not client:Alive() or not client:GetCharacter()) then return end

	local weapon = client:GetActiveWeapon()

	if (IsValid(weapon) and weapon:GetClass() == "ix_hammer") then
		return weapon
	end
end

-- The hammer swings (when it is the tool in hand) as a prop is placed or
-- broken: `kind` is "place" or "break".
function ix.entityplacing.SwingHammer(client, kind)
	local hammer = GetHammer(client)

	if (hammer) then
		hammer:Swing(kind)
	end
end

-- Whether a model a client names can be placed: the name cleaned up, or nil
-- (with the player told why, when it's worth telling). By the same rules as
-- a prop from the spawn menu.
local function CheckModel(client, model, noRateLimit)
	if (not ix.entityplacing.perms.Check(client, "place")) then return end

	model = string.lower(string.Replace(tostring(model), "\\", "/"))

	if (model == "" or #model > MAX_MODEL_LENGTH or string.GetExtensionFromFilename(model) ~= "mdl") then return end

	if (not util.IsValidModel(model) or not util.IsValidProp(model)) then
		client:NotifyLocalized("entHammerInvalid")
		return
	end

	-- Turned off by an administrator (they can still place it themselves).
	if (ix.entityplacing.IsModelBlocked(client, model)) then
		client:NotifyLocalized("entModelDisabled")
		return
	end

	-- The prop protection's blacklist and spawn rate limit (a prop that
	-- shouldn't be spawned isn't placed either). The rate limit (one spawn
	-- every 0.75 s) is not for a duplication: its models are checked one after
	-- the other, and each would count as a spawn and refuse the next. With
	-- `noRateLimit` the blacklist is asked while the limit is out of the way
	-- (the hammer has its own delay between two placements).
	local saved = client.ixNextSpawn

	if (noRateLimit) then client.ixNextSpawn = nil end

	local allowed = hook.Run("PlayerSpawnObject", client, model, 0)

	if (noRateLimit) then client.ixNextSpawn = saved end

	if (allowed == false) then
		client:NotifyLocalized("entHammerInvalid")
		return
	end

	return model
end

-- The player picked a prop in the hammer's menu. The client only names a
-- model: whether it can be placed is decided here.
net.Receive("ixHammerSelect", function(len, client)
	local model = net.ReadString()

	if (not GetHammer(client)) then return end

	model = CheckModel(client, model)

	if (not model) then return end

	-- (a prop picked in tool mode: back to placing)
	ix.entityplacing.toolgun.LeaveToolMode(client)

	-- `free`: nothing from the inventory is used for it.
	client:SetLocalVar("furniture", {model = model, free = true})
end)

-- The player picked a duplication in the menu: its first prop is what goes on
-- the grid, and `dupe` says how many props it holds. What's pasted is sent
-- again, and checked, with the click (ixHammerPaste).
net.Receive("ixHammerSelectDupe", function(len, client)
	local count = net.ReadUInt(8)
	local model = net.ReadString()
	local withFile = net.ReadBool()

	if (not GetHammer(client)) then return end
	if (count < 1 or count > ix.entityplacing.MAX_DUPE_PROPS) then return end
	if (not ix.entityplacing.perms.Check(client, "duplicate")) then return end

	-- A duplication with a file may start with a gadget: its model is only for
	-- the ghost (the file is checked when it arrives), a prop's is checked.
	if (withFile) then
		model = string.lower(model)

		if (#model > 200 or string.GetExtensionFromFilename(model) ~= "mdl" or not util.IsValidModel(model)) then return end
	else
		-- (without the rate limit: a duplication is placed right after it is chosen)
		model = CheckModel(client, model, true)

		if (not model) then return end
	end

	ix.entityplacing.toolgun.LeaveToolMode(client)

	-- (a duplication held from before is forgotten: its file is sent again
	-- right after this, when it has one)
	client.ixDupeHeld = nil

	client:SetLocalVar("furniture", {model = model, free = true, dupe = count, file = withFile and true or nil})
end)

-- The props of a duplication must all be within this of the first one, and of
-- the player: it's meant for a building, not for filling the map.
local PASTE_SPREAD = 2500
local PASTE_REACH = 3500
local PASTE_COOLDOWN = 0.5
-- How far (units) a pasted prop may be from where it was asked to be.
local PASTE_TOLERANCE = 0.5

-- (shared with the duplications with a file: sv_dupefile.lua)
ix.entityplacing.pasteLimits = {spread = PASTE_SPREAD, reach = PASTE_REACH, cooldown = PASTE_COOLDOWN}
ix.entityplacing.CheckPasteModel = function(client, model, noRateLimit) return CheckModel(client, model, noRateLimit) end

-- A click with a duplication: all its props at once, or none.
net.Receive("ixHammerPaste", function(len, client)
	local count = net.ReadUInt(8)

	if (not GetHammer(client)) then return end

	local furniture = client:GetLocalVar("furniture", nil)

	if (not istable(furniture) or not furniture.dupe) then return end
	if (count ~= furniture.dupe or count < 1 or count > ix.entityplacing.MAX_DUPE_PROPS) then return end
	if (not ix.entityplacing.perms.Check(client, "duplicate")) then return end

	-- Read it all before anything is decided (the message has to be consumed).
	local props = {}

	for index = 1, count do
		props[index] = {
			model = net.ReadString(),
			pos = net.ReadVector(),
			ang = net.ReadAngle(),
			skin = net.ReadUInt(8)
		}
	end

	if ((client.ixNextConstruction or 0) > CurTime()) then
		client:NotifyLocalized("entWaitBeforePlacing")
		return
	end

	-- A duplication with a file is pasted from it (sv_dupefile.lua).
	if (furniture.file) then
		ix.entityplacing.dupefile.Paste(client, props, furniture)
		return
	end

	local character = client:GetCharacter()
	-- (the props of a list: all of them are props)
	if (not ix.entityplacing.CanPlaceKind(client, character, "props", count)) then return end

	local anchor = props[1].pos
	local checked = {}

	for _, prop in ipairs(props) do
		-- Numbers a client can make up: finite, and where a building could be.
		for _, value in ipairs({prop.pos.x, prop.pos.y, prop.pos.z, prop.ang.p, prop.ang.y, prop.ang.r}) do
			if (value ~= value or value == math.huge or value == -math.huge) then return end
		end

		if (prop.pos:Distance(anchor) > PASTE_SPREAD or prop.pos:Distance(client:GetPos()) > PASTE_REACH) then
			client:NotifyLocalized("entTooFar")
			return
		end

		if (checked[prop.model] == nil) then
			checked[prop.model] = CheckModel(client, prop.model, true) or false
		end

		if (not checked[prop.model]) then return end

		prop.model = checked[prop.model]
	end

	-- None of them under the player: the whole duplication or none.
	local under = {}

	for _, prop in ipairs(props) do
		under[#under + 1] = ix.entityplacing.GetModelBox(prop.model, prop.pos, prop.ang)
	end

	if (ix.entityplacing.AnyUnderPlayer(client, under)) then
		client:NotifyLocalized("entUnderPlayer")
		return
	end

	-- Every prop must be held up (stability on): the whole duplication or none.
	local boxes = {}

	if (ix.entityplacing.StabilityEnabled()) then
		for _, prop in ipairs(props) do
			boxes[#boxes + 1] = ix.entityplacing.GetModelBox(prop.model, prop.pos, prop.ang)
		end
	end

	if (not ix.entityplacing.CanPlaceStably(boxes)) then
		client:NotifyLocalized("entUnstablePlace")
		return
	end

	-- What it costs (nothing unless props are paid), all of it or none: the
	-- props in stock are used first, a model already paid for (when those are
	-- kept) is free, and a new one is paid once.
	local models = {}

	for _, prop in ipairs(props) do
		models[#models + 1] = prop.model
	end

	local total, stockUses, paidModels = ix.entityplacing.GetModelsPrice(models, character)

	-- Which models could go back to the stock if their props are deleted.
	local refundable = {}

	if (ix.entityplacing.StockEnabled() and not ix.entityplacing.KeepsPaidProps()) then
		for _, model in ipairs(models) do
			refundable[model] = ix.entityplacing.GetPrice(model) > 0
		end
	end

	if (total > 0 and not character:HasMoney(total)) then
		client:NotifyLocalized("entNoMoney", ix.entityplacing.FormatPrice(total))
		return
	end

	local placed, targets = {}, {}

	for _, prop in ipairs(props) do
		local ent = ents.Create("prop_physics")

		if (IsValid(ent)) then
			ent:SetModel(prop.model)
			ent:SetPos(prop.pos)
			ent:SetAngles(prop.ang)
			ent:Spawn()
			ent:SetSkin(math.min(prop.skin, math.max((ent:SkinCount() or 1) - 1, 0)))
			ent:SetSolid(SOLID_VPHYSICS)
			ent:SetMoveType(MOVETYPE_VPHYSICS)
			ent:SetNotSolid(false)
			-- Not colliding with the others while they're being put in place
			-- (they touch, and overlap a little): nothing to bump into, no
			-- impact sound, nothing pushed. Given back below.
			ent:SetCollisionGroup(COLLISION_GROUP_WORLD)
			ent:SetNWBool("constructed", true)
			ent:SetNWString("item", "")
			ix.entityplacing.SetOwner(ent, client)
			ix.entityplacing.InitPlaced(ent)

			local physObject = ent:GetPhysicsObject()

			if (IsValid(physObject)) then
				physObject:EnableMotion(false)
				physObject:Wake()
			end

			placed[#placed + 1] = ent
			targets[ent] = {pos = prop.pos, ang = prop.ang}
			if (refundable[prop.model]) then
				ent.ixStockModel = prop.model
			end

			-- What this prop cost, to give part of it back if it is deleted.
			if (ix.entityplacing.RefundEnabled()) then
				local cost = ix.entityplacing.GetPrice(prop.model)

				if (cost > 0) then ent.ixPaidPrice = cost end
			end
		end
	end

	-- Every prop must end up exactly where the client asked, whatever the
	-- engine did meanwhile (a prop that was pushed, or that sank, while the
	-- others were being made or attached): the ones that aren't are put back,
	-- in the parent's own space if they are attached.
	local function Correct()
		for _, ent in ipairs(placed) do
			local target = targets[ent]

			if (IsValid(ent) and target and ent:GetPos():DistToSqr(target.pos) > PASTE_TOLERANCE ^ 2) then
				local parent = ent:GetParent()

				if (IsValid(parent)) then
					ent:SetLocalPos(parent:WorldToLocal(target.pos))
					ent:SetLocalAngles(parent:WorldToLocalAngles(target.ang))
				else
					ent:SetPos(target.pos)
					ent:SetAngles(target.ang)
				end

				local physObject = ent:GetPhysicsObject()

				if (IsValid(physObject)) then
					physObject:EnableMotion(false)
				end
			end
		end
	end

	-- Attached one tick later, from the bottom up, once all of them are in
	-- place (a prop's support is found among the others), then checked.
	timer.Simple(0, function()
		for _, ent in ipairs(placed) do
			if (IsValid(ent)) then
				ix.entityplacing.AttachPlaced(ent, client)
			end
		end

		Correct()

		for _, ent in ipairs(placed) do
			if (IsValid(ent)) then
				ent:SetCollisionGroup(COLLISION_GROUP_NONE)
			end
		end
	end)

	timer.Simple(0.4, Correct)

	if (placed[1]) then
		ix.entityplacing.PlayPlacementSound(placed[1])
	end

	if (ix.log.types and ix.log.types["spawnProp"]) then
		ix.log.Add(client, "spawnProp", ("duplication x%d (%s)"):format(#placed, props[1].model))
	end

	if (#placed > 0) then
		ix.entityplacing.RegisterUndo(client, placed, "Duplicator")

		if (total > 0) then
			character:TakeMoney(total)
			client:NotifyLocalized("entPaid", ix.entityplacing.FormatPrice(total))

			-- Paid for once: theirs for good (if the option is on) - what
			-- was paid for, not what came out of the stock.
			ix.entityplacing.UnlockModels(character, table.GetKeys(paidModels))
		end

		ix.entityplacing.UseStock(character, stockUses)
	end

	client:NotifyLocalized("entDupePlaced", #placed)
	ix.entityplacing.SwingHammer(client, "place")

	-- The duplication stays chosen: another click places another.
	client.ixNextConstruction = CurTime() + PASTE_COOLDOWN
end)

-- Puts an item back where a picked-up prop's item goes: the inventory, or
-- on the floor when it's full.
local function ReturnItem(client, item)
	local inventory = client:GetCharacter():GetInventory()

	if (inventory and inventory:FindEmptySlot(item.width, item.height)) then
		inventory:Add(item.uniqueID)
	else
		ix.item.Spawn(item.uniqueID, client:GetPos())
	end
end

-- The sound of a prop being deleted by a player: the very impact sound it
-- makes when it is placed (from what its model is made of, see
-- ix.entityplacing.GetImpactSoundName). The prop is gone the next instant, so
-- it's played at its place instead of on it.
local function PlayDeleteSound(entity, volume)
	sound.Play(ix.entityplacing.GetImpactSoundName(entity), entity:LocalToWorld(entity:OBBCenter()), 75, 100, volume or 1)
end

-- What the other code that destroys props (durability, stability) uses: the
-- material's breaking sound, as it was.
local function PlayBreakSound(entity, volume)
	local soundName = "Default.ImpactHard"
	local physObject = entity:GetPhysicsObject()

	if (IsValid(physObject)) then
		local surface = util.GetSurfaceData(util.GetSurfaceIndex(physObject:GetMaterial() or ""))

		if (surface and surface.breakSound and surface.breakSound ~= "") then
			soundName = surface.breakSound
		end
	end

	sound.Play(soundName, entity:LocalToWorld(entity:OBBCenter()), 75, 100, volume or 1)
end

-- The glass impact effect, at the middle of the prop: it breaks apart.
local function PlayDeleteEffect(entity)
	local effect = EffectData()

	effect:SetOrigin(entity:LocalToWorld(entity:OBBCenter()))
	effect:SetNormal(vector_up)
	effect:SetScale(1)
	effect:SetMagnitude(1)

	util.Effect("GlassImpact", effect, true, true)
end

-- The same, for the other code that destroys props (durability, stability).
ix.entityplacing.PlayDeleteSound = PlayBreakSound
ix.entityplacing.PlayDeleteEffect = PlayDeleteEffect
ix.entityplacing.ReturnItem = ReturnItem

-- What deleting something gives back to its owner: the item a prop came from,
-- part of what it cost, the prop to the stock (what is on and applies), part of
-- a tool's price. Returns the name to tell the player. The hammer's delete and
-- the undo both go through here.
function ix.entityplacing.Reclaim(client, entity)
	local character = client:GetCharacter()
	local name = string.StripExtension(string.GetFileFromFilename(entity:GetModel() or ""))

	if (name == "") then name = entity:GetClass() end

	-- Something a tool placed.
	if (entity:GetClass() ~= "prop_physics") then
		local paid = entity.ixPaidPrice

		entity.ixPaidPrice = nil

		if (paid and ix.config.Get("buildingRefundTools", true) and character) then
			local ratio = math.Clamp(tonumber(ix.config.Get("buildingRefundRatio", 0.5)) or 0, 0, 1)
			local refund = math.max(math.Round(paid * ratio), 0)

			if (refund > 0) then
				character:GiveMoney(refund)
				client:NotifyLocalized("entRefunded", ix.entityplacing.FormatPrice(refund))
			end
		end

		return name
	end

	-- A prop that came from an item goes back to its owner instead of being
	-- lost; one chosen from the hammer's menu has none.
	local item = ix.item.Get(entity:GetNWString("item", ""))

	if (item) then
		ReturnItem(client, item)

		return item:GetName()
	end

	-- A bought prop gives part of its price back (when that is enabled).
	if (entity.ixPaidPrice) then
		local refund = ix.entityplacing.GetRefund(entity.ixPaidPrice)

		entity.ixPaidPrice = nil

		if (refund > 0 and character) then
			character:GiveMoney(refund)
			client:NotifyLocalized("entRefunded", ix.entityplacing.FormatPrice(refund))
		end
	end

	-- A prop that was bought goes back to the stock (when it's in use).
	if (entity.ixStockModel) then
		local model = entity.ixStockModel

		entity.ixStockModel = nil

		local count = ix.entityplacing.AddStock(character, model, 1)

		if (count) then
			client:NotifyLocalized("entStockAdded", name, count)
		end
	end

	return name
end

-- What the hammer placed can be undone (the undo key, or the console's
-- "undo"), as what the tools place is: one step for everything placed by one
-- click. Undoing gives back what deleting with the hammer would. `kind` is
-- the engine's name of the undo ("Prop", "Duplicator").
function ix.entityplacing.RegisterUndo(client, entities, kind)
	if (not undo or not IsValid(client) or #entities == 0) then return end

	undo.Create(kind or "Prop")
		undo.SetPlayer(client)

		for _, entity in ipairs(entities) do
			if (IsValid(entity)) then undo.AddEntity(entity) end
		end

		-- (before the entities go: what rests on them is let go, and what they
		-- cost is given back)
		undo.AddFunction(function(tab, list)
			for _, entity in ipairs(list) do
				if (IsValid(entity)) then
					ix.entityplacing.Reclaim(client, entity)
					ix.entityplacing.ReleaseChildren(entity)
					PlayDeleteSound(entity)
				end
			end
		end, entities)
	undo.Finish()
end

-- The ring filled up: delete the prop in front of the player, if it's theirs.
-- Nothing the client says is taken as is: the prop has to be the one the
-- player is actually looking at, within reach.
net.Receive("ixHammerDelete", function(len, client)
	local entity = net.ReadEntity()
	local hammer = GetHammer(client)

	if (not hammer or not IsValid(entity)) then return end
	if (client:GetLocalVar("furniture", nil)) then return end
	if ((client.ixNextHammerDelete or 0) > CurTime()) then return end

	client.ixNextHammerDelete = CurTime() + DELETE_COOLDOWN

	if (ix.entityplacing.TraceProp(client, DELETE_RANGE) ~= entity) then return end

	-- With the hammer in tool mode, what the tools made (gadgets, balloons...)
	-- goes the same way, when it is the player's: no refund or stock, there is
	-- no price.
	local tool = entity:GetClass() ~= "prop_physics"

	-- (what a tool placed: the hammer deletes it as it deletes its props)
	-- An entity made from an item (hlx_entity) is not deleted: it goes back
	-- to the inventory of its owner, and stays where it is when there is no
	-- room for it.
	local isItem = ix.entityplacing.IsItemEntity and ix.entityplacing.IsItemEntity(entity)

	if (tool and not isItem and (not entity:GetNWBool("ixToolMade", false) or entity:IsPlayer() or entity:IsNPC() or entity:IsWorld()
	or entity:IsVehicle())) then return end

	if (not ix.entityplacing.OwnsProp(entity, client)) then
		client:NotifyLocalized("entNotOwner")
		return
	end

	if (isItem) then
		local item = ix.entityplacing.itemsByClass[entity:GetClass()]
		local name = item:GetName()

		if (ix.entityplacing.PickupItemEntity(client, entity)) then
			PlayDeleteSound(entity)
			client:NotifyLocalized("entPickedUp", name)
			ix.entityplacing.SwingHammer(client, "break")
		end

		return
	end

	local name = ix.entityplacing.Reclaim(client, entity)

	-- Props resting on it stay where they are instead of vanishing with it.
	PlayDeleteSound(entity)
	PlayDeleteEffect(entity)
	ix.entityplacing.RemoveProp(entity)

	client:NotifyLocalized("entHammerDeleted", name)
	ix.entityplacing.SwingHammer(client, "break")
end)
