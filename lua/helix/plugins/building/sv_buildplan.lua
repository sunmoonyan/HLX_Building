
-- Build plans, server side: exporting a duplication as an item (the player
-- pays for it), and what happens when the item is claimed (it is used up; the
-- duplication itself is saved by the player's own client, which is where
-- duplications live - see items/buildplan).

util.AddNetworkString("ixBuildPlanExport")

local EXPORT_COOLDOWN = 1
local MAX_MODEL_LENGTH = 200

-- The client sends the duplication it wants exported: a name, then each prop.
-- Nothing in it is trusted: the models, the numbers and the price are checked
-- here, and the money is only taken once the item has found room.
net.Receive("ixBuildPlanExport", function(len, client)
	local name = net.ReadString()
	local count = net.ReadUInt(8)

	if (count < 1 or count > ix.entityplacing.MAX_DUPE_PROPS) then return end

	-- Read it all first (the message has to be consumed).
	local props = {}

	for index = 1, count do
		props[index] = {
			model = net.ReadString(),
			pos = net.ReadVector(),
			ang = net.ReadAngle(),
			skin = net.ReadUInt(8)
		}
	end

	local character = IsValid(client) and client:GetCharacter()

	if (not character) then return end
	if (not ix.entityplacing.perms.Check(client, "duplicate")) then return end

	if ((client.ixNextPlanExport or 0) > CurTime()) then return end

	client.ixNextPlanExport = CurTime() + EXPORT_COOLDOWN

	for _, prop in ipairs(props) do
		if (#prop.model > MAX_MODEL_LENGTH or not util.IsValidModel(prop.model)) then
			client:NotifyLocalized("entHammerInvalid")
			return
		end
	end

	local data = ix.entityplacing.EncodeBuildPlan(name, props, character:GetName())

	if (not data or data.count ~= count) then
		client:NotifyLocalized("entHammerInvalid")
		return
	end

	local price = ix.entityplacing.GetPlanPrice(data.count)

	if (price > 0 and not character:HasMoney(price)) then
		client:NotifyLocalized("entPlanNoMoney", ix.entityplacing.FormatPrice(price))
		return
	end

	local inventory = character:GetInventory()

	if (not inventory or not inventory:Add("buildplan", 1, data)) then
		client:NotifyLocalized("entPlanNoSpace")
		return
	end

	if (price > 0) then
		character:TakeMoney(price)
	end

	client:NotifyLocalized("entPlanExported", data.name, price > 0 and ix.entityplacing.FormatPrice(price) or "0")
end)
