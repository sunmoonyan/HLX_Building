-- Who may use which tool through the hammer: the CAMI permissions, so what is
-- set in the admin mod (ULX: the groups' permissions) and what is switched in
-- the hammer's menu are the same thing.
--
-- Each tool has a privilege ("Helix - Building Tool: <tool>"); by default
-- administrators have it and players don't. A tool ticked in the hammer's menu
-- is allowed to the players' group (config buildingToolGroup, "user") in the
-- admin mod, one that is unticked is revoked from it; and a permission changed
-- in the admin mod shows in the menu (it is sent again). Without ULib to
-- change the permissions, the menu's own list (config.tools) is used.

local PLUGIN = PLUGIN
local admin = ix.entityplacing.admin
local tg = ix.entityplacing.toolgun

ix.entityplacing.toolaccess = ix.entityplacing.toolaccess or {}

local access = ix.entityplacing.toolaccess

ix.config.Add("buildingToolGroup", "user", "The usergroup of the admin mod (ULX) whose tool permissions the hammer's Tools page ticks and unticks: ticking a tool there gives that group the permission, unticking takes it away, and what is set in the admin mod shows in the page. Players of other groups use the permissions their group has.", nil, {
	category = "Building"
})

local PREFIX = "Helix - Building Tool: "

function access.Privilege(tool)
	return PREFIX .. tool
end

-- Whether ULib's groups can be read and changed.
function access.HasULib()
	return istable(ULib) and istable(ULib.ucl) and istable(ULib.ucl.groups) and isfunction(ULib.ucl.groupAllow)
end

function access.GetGroup()
	local group = tostring(ix.config.Get("buildingToolGroup", "user") or "user")

	return group ~= "" and group or "user"
end

-- Whether a ULib group has a permission, its own or inherited (nil: unknown).
local function GroupHas(group, privilege, depth)
	if (not access.HasULib() or (depth or 0) > 12) then return end

	local info = ULib.ucl.groups[group]

	if (not istable(info)) then return end

	local key = string.lower(privilege)
	local allow = info.allow

	if (istable(allow)) then
		if (allow[key] ~= nil and allow[key] ~= false) then return true end

		for _, value in ipairs(allow) do
			if (isstring(value) and string.lower(value) == key) then return true end
		end
	end

	if (isstring(info.inherit_from) and info.inherit_from ~= "") then
		return GroupHas(info.inherit_from, privilege, (depth or 0) + 1)
	end

	return false
end

-- The tools there are (the toolgun's).
function access.AllTools()
	local stored = weapons.GetStored("gmod_tool")
	local list = {}

	if (stored and istable(stored.Tool)) then
		for name in pairs(stored.Tool) do
			if (isstring(name) and admin.CleanTool(name)) then list[#list + 1] = name end
		end
	end

	table.sort(list)

	return list
end

-- Declares the privileges (once the tools are loaded).
function access.Register()
	if (not CAMI or not CAMI.RegisterPrivilege) then return end

	for _, tool in ipairs(access.AllTools()) do
		local name = access.Privilege(tool)

		if (not CAMI.GetPrivilege or not CAMI.GetPrivilege(name)) then
			CAMI.RegisterPrivilege({
				Name = name,
				MinAccess = "admin",
				Description = "Use the tool " .. tool .. " from the hammer."
			})
		end
	end
end

-- Whether the players' group may use this tool: the admin mod's word when it
-- can be read, the menu's own list if not.
function access.GroupAllows(tool)
	local value = GroupHas(access.GetGroup(), access.Privilege(tool))

	if (value ~= nil) then return value end

	return admin.IsToolAllowed(tool)
end

-- Whether this player may use this tool (not counting being an administrator).
function access.PlayerAllows(client, tool)
	if (CAMI and CAMI.PlayerHasAccess) then
		local answer

		local returned = CAMI.PlayerHasAccess(client, access.Privilege(tool), function(allowed)
			answer = allowed
		end)

		if (answer == nil and returned ~= nil) then answer = returned end
		if (answer == true) then return true end
		if (answer ~= nil and access.HasULib()) then return false end
	end

	return admin.IsToolAllowed(tool)
end

-- What tg.CanUse asks on the server.
function tg.AccessFor(client, tool)
	return access.PlayerAllows(client, tool)
end

-- The tools shown ticked to this player: an administrator sees the players'
-- group's (they untick and tick for it); a player sees their own.
function access.ListFor(client)
	local list = {}

	for _, tool in ipairs(access.AllTools()) do
		local allowed

		if (admin.CanEdit(client)) then
			allowed = access.GroupAllows(tool)
		else
			allowed = access.PlayerAllows(client, tool)
		end

		if (allowed) then list[#list + 1] = tool end
	end

	return list
end

-- An administrator's menu says which tools are ticked: the difference with
-- what the players' group has is applied to its permissions. Returns whether
-- the admin mod took them (then the menu's own list is not needed).
function access.Apply(wanted)
	if (not access.HasULib()) then return false end

	local set = {}

	for _, tool in ipairs(wanted) do set[tool] = true end

	local group, changed = access.GetGroup(), false

	for _, tool in ipairs(access.AllTools()) do
		local has = GroupHas(group, access.Privilege(tool)) == true

		if (has ~= (set[tool] == true)) then
			ULib.ucl.groupAllow(group, string.lower(access.Privilege(tool)), not set[tool])
			changed = true
		end
	end

	if (changed and ULib.ucl.saveGroups) then ULib.ucl.saveGroups() end

	return true
end

-- What was ticked before the permissions took over is given to the group once.
local function Migrate()
	local config = admin.GetConfig()

	if (not access.HasULib() or #(config.tools or {}) == 0) then return end

	local wanted = {}

	for _, tool in ipairs(access.AllTools()) do
		if (access.GroupAllows(tool) or admin.IsToolAllowed(tool)) then wanted[#wanted + 1] = tool end
	end

	access.Apply(wanted)

	local copy = table.Copy(config)

	copy.tools = {}
	admin.SetConfig(copy)
	PLUGIN:SetData(admin.GetConfig(), true, true)
end

-- Sent again soon (many changes at once are sent once).
function access.Refresh()
	timer.Create("ixToolAccessRefresh", 0.5, 1, function()
		admin.Send()
	end)
end

hook.Add("InitPostEntity", "ixToolAccessSetup", function()
	timer.Simple(2, function()
		access.Register()
		Migrate()
		admin.Send()
	end)
end)

-- A permission or a group changed in the admin mod.
for _, name in ipairs({"UCLChanged", "ULibGroupAccessChanged", "ULibUserGroupChange", "CAMI.PlayerUsergroupChanged", "CAMI.SteamIDUsergroupChanged"}) do
	hook.Add(name, "ixToolAccessChanged", access.Refresh)
end
