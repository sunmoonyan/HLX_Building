-- The permissions of the building system, in one place.
--
-- Every right that a group of players can be given or refused is a CAMI
-- privilege (so ULX, SAM, ServerGuard... all list it, and it is set per
-- group like any other). They are declared here, and asked with one function:
--
--     ix.entityplacing.perms.Has(client, "place")
--     ix.entityplacing.perms.Check(client, "duplicate")  -- also tells the player
--
-- What each one allows (the default is what a group gets without being set):
--
--   place      Place props from the hammer's menu (and the ones of a duplication).
--              Default: everyone. A prop placed from an item is not concerned:
--              owning the item is the permission.
--   duplicate  Copy, choose, paste and export duplications and build plans.
--              Default: everyone.
--   paint      Paint props with the spray can (color and materials).
--              Default: everyone.
--   manage     Change the hammer's settings (turned-off props and categories,
--              prices, paint materials, which tools are allowed).
--              Default: administrators.
--
-- The tools of the hammer's Tools page have one privilege each, "Helix -
-- Building Tool: <tool>" (see sv_toolaccess.lua). Administrators always pass
-- the permissions of the default "everyone" kind and the tools, as with the
-- rest of Helix; "manage" is asked to CAMI like the others.
--
-- Having the hammer, the construction tool, the spray can in
-- hand is a different thing (it is given with a flag or an item, as any
-- weapon) and is checked as before.
--
-- A plugin can still refuse (never grant) with the hook
-- `BuildingCanDo(client, key)`: returning false denies.

ix.entityplacing = ix.entityplacing or {}
ix.entityplacing.perms = ix.entityplacing.perms or {}

local perms = ix.entityplacing.perms
local PREFIX = "Helix - Building: "

-- The privileges, by the short name the code uses.
perms.list = {
	place = {
		name = PREFIX .. "Place props",
		min = "user",
		description = "Place props with the hammer."
	},
	duplicate = {
		name = PREFIX .. "Duplications",
		min = "user",
		description = "Copy, choose, paste and export duplications and build plans with the hammer."
	},
	paint = {
		name = PREFIX .. "Paint",
		min = "user",
		description = "Paint props with the spray can (color and materials)."
	},
	manage = {
		name = PREFIX .. "Manage settings",
		min = "admin",
		description = "Change the building settings: props, categories, prices, paint materials and tools."
	}
}

-- Declares them to CAMI (again when the admin mod loads after this).
function perms.Register()
	if (not CAMI or not CAMI.RegisterPrivilege) then return end

	for _, entry in pairs(perms.list) do
		if (not CAMI.GetPrivilege or not CAMI.GetPrivilege(entry.name)) then
			CAMI.RegisterPrivilege({
				Name = entry.name,
				MinAccess = entry.min,
				Description = entry.description
			})
		end
	end
end

perms.Register()

hook.Add("InitPostEntity", "ixBuildingPermsRegister", perms.Register)

if (SERVER) then
	-- Whether CAMI says this player has the privilege: true, false, or nil when
	-- nothing answered (no admin mod behind CAMI).
	local function Ask(client, name)
		if (not CAMI or not CAMI.PlayerHasAccess) then return end

		local answer

		local returned = CAMI.PlayerHasAccess(client, name, function(allowed)
			answer = allowed
		end)

		if (answer == nil) then answer = returned end
		if (answer == nil) then return end

		return answer == true
	end

	-- Whether this player has the permission `key` (see the list above).
	function perms.Has(client, key)
		local entry = perms.list[key]

		if (not entry or not IsValid(client) or not client:IsPlayer()) then return false end

		if (hook.Run("BuildingCanDo", client, key) == false) then return false end

		-- The "everyone" kind: administrators always have it.
		if (entry.min == "user" and client:IsAdmin()) then return true end

		local answer = Ask(client, entry.name)

		if (answer ~= nil) then return answer end

		-- No admin mod: what the privilege's default says.
		if (entry.min == "user") then return true end

		return client:IsAdmin() == true
	end

	-- The same, and the player is told when it is no (not more than every 2 s).
	function perms.Check(client, key)
		if (perms.Has(client, key)) then return true end

		if (IsValid(client) and (client.ixNextPermNotice or 0) < CurTime()) then
			client.ixNextPermNotice = CurTime() + 2
			client:NotifyLocalized("entNoPermission")
		end

		return false
	end
end
