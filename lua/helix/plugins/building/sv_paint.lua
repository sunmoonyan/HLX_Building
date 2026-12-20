
-- Painting, server side: the spray can (entities/weapons/ix_spraycan.lua) asks
-- TryColor to change the color of a prop or of what a tool placed, and (in its
-- materials mode) TryMaterial to cover one with a material; everything is checked
-- here (whose prop it is, how far, the material, the price) before the prop
-- changes. The color and the material are the ones the tool holds (sent from
-- its menu: ixPaintColor, ixPaintMaterial). Also the materials' settings:
-- saved, sent to everybody, and changed only by administrators.

local paint = ix.entityplacing.paint

util.AddNetworkString("ixPaintMaterial")
util.AddNetworkString("ixPaintColor")
util.AddNetworkString("ixPaintData")
util.AddNetworkString("ixPaintRequest")
util.AddNetworkString("ixPaintMode")
util.AddNetworkString("ixPaintAdmin")

local DATA_KEY = "buildingPaint"
local ADMIN_COOLDOWN = 0.3
-- A little farther than the client's own reach: it moves.
local RANGE_SLACK = 60

local loaded = false

local function Load()
	if (loaded) then return end

	loaded = true
	paint.SetState(ix.data.Get(DATA_KEY, nil, true, true))
end

local function Save()
	ix.data.Set(DATA_KEY, paint.GetState(), true, true)
end

-- (for the duplications: the settings are loaded before a material is judged)
paint.EnsureLoaded = Load

-- Tells `target` (a player, or everyone) what the settings are now.
local function Send(target)
	Load()

	net.Start("ixPaintData")
		net.WriteString(util.TableToJSON(paint.GetState()) or "{}")

	if (target) then
		net.Send(target)
	else
		net.Broadcast()
	end
end

net.Receive("ixPaintRequest", function(len, client)
	Send(client)
end)

hook.Add("PlayerLoadedCharacter", "ixBuildingPaintData", function(client)
	Send(client)
end)

-- Takes the price from the character, or says it can't.
local function Charge(client, character, price)
	if (price <= 0) then return true end

	if (not character:HasMoney(price)) then
		client:NotifyLocalized("entPaintNoMoney", ix.entityplacing.FormatPrice(price))
		return false
	end

	character:TakeMoney(price)
	client:NotifyLocalized("entPaid", ix.entityplacing.FormatPrice(price))

	return true
end

-- The spray can sprays this color from now on (chosen in its menu).
net.Receive("ixPaintColor", function(len, client)
	local red, green, blue = net.ReadUInt(8), net.ReadUInt(8), net.ReadUInt(8)
	local weapon = IsValid(client) and client:Alive() and client:GetActiveWeapon()

	if (not IsValid(weapon) or not weapon.IsPainter) then return end

	if ((client.ixNextPaintColor or 0) > CurTime()) then return end

	client.ixNextPaintColor = CurTime() + 0.05

	weapon:SetPaintColor(Vector(red, green, blue))
end)

-- The spray can paints `entity` with this color: returns "painted", "same"
-- (it already has it), or why not ("notyours", "far", "money", "invalid").
function paint.TryColor(client, entity, red, green, blue)
	local character = IsValid(client) and client:GetCharacter()

	if (not character) then return "invalid" end

	if (not paint.IsPaintable(entity)) then return "invalid" end
	if (not ix.entityplacing.perms.Check(client, "paint")) then return "invalid" end

	if (not ix.entityplacing.OwnsProp(entity, client)) then
		client:NotifyLocalized("entPaintNotYours")
		return "notyours"
	end

	local eye = client:GetShootPos()

	if (eye:Distance(entity:NearestPoint(eye)) > paint.RANGE + RANGE_SLACK) then return "far" end

	local current = entity:GetColor()

	if (current.r == red and current.g == green and current.b == blue) then return "same" end

	Load()

	-- Back to the natural color is always free.
	local natural = red == 255 and green == 255 and blue == 255

	if (not Charge(client, character, natural and 0 or paint.GetColorPrice())) then return "money" end

	entity:SetColor(Color(red, green, blue, current.a))
	entity:EmitSound("ambient/water/water_spray1.wav", 55, math.random(95, 105), 0.4)

	return "painted"
end

-- The can works in the colors mode or the materials mode (the tab of its menu).
net.Receive("ixPaintMode", function(len, client)
	local material = net.ReadBool()
	local weapon = IsValid(client) and client:Alive() and client:GetActiveWeapon()

	if (not IsValid(weapon) or not weapon.IsPainter or not weapon.SetMaterialMode) then return end

	weapon:SetMaterialMode(material)
end)

-- The can covers with this material from now on (chosen in its menu): the
-- path of an allowed material, or "" to take the material off.
net.Receive("ixPaintMaterial", function(len, client)
	local chosen, material = net.ReadBool(), net.ReadString()
	local weapon = IsValid(client) and client:Alive() and client:GetActiveWeapon()

	if (not IsValid(weapon) or not weapon.IsPainter) then return end

	if ((client.ixNextPaintMaterial or 0) > CurTime()) then return end

	client.ixNextPaintMaterial = CurTime() + 0.05

	Load()

	if (chosen and material ~= "") then
		material = paint.CleanPath(material)

		if (not material or not paint.IsAllowed(material)) then
			client:NotifyLocalized("entPaintDisabled")
			return
		end
	end

	weapon:SetChosen(chosen and true or false)
	weapon:SetPaintMaterial(chosen and material or "")
end)

-- The can covers `entity` with this material ("" takes it off): returns
-- "painted", "same", or why not ("notyours", "far", "money", "invalid",
-- "disabled").
function paint.TryMaterial(client, entity, material)
	local character = IsValid(client) and client:GetCharacter()

	if (not character) then return "invalid" end

	if (not paint.IsPaintable(entity)) then return "invalid" end
	if (not ix.entityplacing.perms.Check(client, "paint")) then return "invalid" end

	if (not ix.entityplacing.OwnsProp(entity, client)) then
		client:NotifyLocalized("entPaintNotYours")
		return "notyours"
	end

	local eye = client:GetShootPos()

	if (eye:Distance(entity:NearestPoint(eye)) > paint.RANGE + RANGE_SLACK) then return "far" end

	Load()

	if (material ~= "") then
		material = paint.CleanPath(material)

		if (not material or not paint.IsAllowed(material)) then
			client:NotifyLocalized("entPaintDisabled")
			return "disabled"
		end
	end

	if (entity:GetMaterial() == material) then return "same" end

	if (not Charge(client, character, material == "" and 0 or paint.GetMaterialPrice(material))) then return "money" end

	entity:SetMaterial(material)
	entity:EmitSound("physics/plaster/ceiling_tile_impact_soft" .. math.random(1, 3) .. ".wav", 55, math.random(95, 105), 0.6)

	return "painted"
end

-- Administrators: a price, a material added, a material taken out (or put
-- back: all the ones taken out at once).
local ADMIN_PRICE, ADMIN_ADD, ADMIN_REMOVE, ADMIN_RESTORE = 1, 2, 3, 4

net.Receive("ixPaintAdmin", function(len, client)
	local operation = net.ReadUInt(3)
	local path, price = "", 0

	if (operation == ADMIN_PRICE) then
		path, price = net.ReadString(), net.ReadInt(32)
	elseif (operation == ADMIN_ADD or operation == ADMIN_REMOVE) then
		path = net.ReadString()
	end

	if (not IsValid(client) or not ix.entityplacing.perms.Has(client, "manage")) then return end

	if ((client.ixNextPaintAdmin or 0) > CurTime()) then return end

	client.ixNextPaintAdmin = CurTime() + ADMIN_COOLDOWN

	Load()

	local state = paint.GetState()

	if (operation == ADMIN_RESTORE) then
		state.hidden = {}
	else
		path = paint.CleanPath(path)

		if (not path) then
			client:NotifyLocalized("entPaintBadPath")
			return
		end

		if (operation == ADMIN_PRICE) then
			-- A negative price puts back the default one.
			state.prices[path] = price >= 0 and price or nil
		elseif (operation == ADMIN_ADD) then
			if (not file.Exists("materials/" .. path .. ".vmt", "GAME")) then
				client:NotifyLocalized("entPaintBadPath")
				return
			end

			state.hidden[path] = nil

			if (not paint.IsAllowed(path)) then
				state.custom[#state.custom + 1] = path
			end
		elseif (operation == ADMIN_REMOVE) then
			-- One that was added is deleted; one that came with the game is
			-- only hidden (it can be put back).
			local added

			for index, known in ipairs(state.custom) do
				if (known == path) then
					table.remove(state.custom, index)
					added = true
					break
				end
			end

			if (not added) then state.hidden[path] = true end

			state.prices[path] = nil
		else
			return
		end
	end

	-- (cleaned again: the same rules as what is loaded)
	paint.SetState(state)
	Save()
	Send()
end)
