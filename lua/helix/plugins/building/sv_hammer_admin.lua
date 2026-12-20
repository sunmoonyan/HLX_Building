-- The administrators' settings for the hammer's menu, the server's side (what
-- they are, and how they are built, is in sh_hammer_admin.lua): kept and
-- saved here, sent to every player, changed only by administrators, and
-- enforced when a prop is placed (a prop turned off can't be placed by anyone
-- but them).

local PLUGIN = PLUGIN
local admin = ix.entityplacing.admin

util.AddNetworkString("ixHammerAdminData")
util.AddNetworkString("ixHammerAdminRequest")
util.AddNetworkString("ixHammerAdminSet")

-- A message is 64 KB at most.
local MAX_COMPRESSED = 60000
local SET_COOLDOWN = 0.3

local function Save()
	PLUGIN:SetData(admin.GetConfig(), true, true)
end

-- Reads what was saved (all maps share it).
function PLUGIN:LoadData()
	local data = ix.data.Get(self.uniqueID, nil, true, true)

	-- Saved before the construction system was split from hlx_entity, under
	-- that plugin's name: taken over once, then kept under this one.
	local legacy = data == nil and ix.data.Get("entity", nil, true, true) or nil

	if (istable(legacy) and (next(legacy) ~= nil)) then
		data = legacy
	end

	admin.SetConfig(data)

	if (legacy == data and data ~= nil) then
		Save()
	end
end

-- Whether this player may change the settings.
function admin.CanEdit(client)
	return IsValid(client) and ix.entityplacing.perms.Has(client, "manage")
end

-- Tells `target` (a player, or everyone) what the settings are now.
-- The tools are what the permissions say (see sv_toolaccess.lua), so each
-- player gets the list that is theirs.
function admin.Send(target)
	local players = target and {target} or player.GetAll()
	local base = admin.GetConfig()
	local cache = {}

	for _, client in ipairs(players) do
		if (IsValid(client)) then
			local list = ix.entityplacing.toolaccess and ix.entityplacing.toolaccess.ListFor(client) or base.tools
			local key = table.concat(list, ",")

			if (not cache[key]) then
				local copy = {}

				for name, value in pairs(base) do copy[name] = value end

				copy.tools = list
				cache[key] = util.Compress(util.TableToJSON(copy)) or ""
			end

			local compressed = cache[key]

			net.Start("ixHammerAdminData")
				net.WriteUInt(#compressed, 16)
				net.WriteData(compressed, #compressed)
			net.Send(client)
		end
	end
end

-- A player's menu asks for the settings when it is loaded.
net.Receive("ixHammerAdminRequest", function(len, client)
	if ((client.ixNextAdminRequest or 0) > CurTime()) then return end

	client.ixNextAdminRequest = CurTime() + 2

	admin.Send(client)
end)

-- An administrator sends the settings as they want them (the whole of it:
-- every change they make in the menu or the panel is sent like this).
net.Receive("ixHammerAdminSet", function(len, client)
	local size = net.ReadUInt(16)
	local compressed = size > 0 and size <= MAX_COMPRESSED and net.ReadData(size) or nil

	if (not admin.CanEdit(client)) then return end
	if (not compressed) then return end
	if ((client.ixNextAdminSet or 0) > CurTime()) then return end

	client.ixNextAdminSet = CurTime() + SET_COOLDOWN

	local config = admin.Sanitize(util.JSONToTable(util.Decompress(compressed) or ""))

	-- Too big to be sent back to everyone: refused.
	if (#(util.Compress(util.TableToJSON(config)) or "") > MAX_COMPRESSED) then
		client:NotifyLocalized("entAdminTooBig")
		return
	end

	-- The tools ticked go to the permissions (the menu and the admin mod are
	-- the same thing); the list kept here is only for when it can't be.
	local access = ix.entityplacing.toolaccess

	if (access and access.Apply(config.tools)) then
		config.tools = {}
	end

	admin.SetConfig(config)
	Save()
	admin.Send()
end)

-- Whether a prop is turned off for this player (administrators can still
-- place it: to try it, to turn it back on).
function ix.entityplacing.IsModelBlocked(client, model)
	if (not admin.IsModelDisabled(model)) then return false end

	return not admin.CanEdit(client)
end
