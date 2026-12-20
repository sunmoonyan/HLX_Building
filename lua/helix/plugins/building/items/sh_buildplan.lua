ITEM.name = "entPlanName"
ITEM.description = "entPlanDesc"
ITEM.category = "Building"
ITEM.model = "models/props_c17/paper01.mdl"
ITEM.width = 1
ITEM.height = 1

-- What a build plan holds (a duplication) is in its data: see
-- sh_buildplan.lua of the plugin.

function ITEM:GetName()
	local name = self:GetData("name")

	if (name and name ~= "") then
		return (CLIENT and L("entPlanTitle", name) or name)
	end

	return CLIENT and L(self.name) or "Build plan"
end

function ITEM:GetDescription()
	local author = self:GetData("author", "")

	if (author ~= "") then
		return L("entPlanDescAuthor", self:GetData("count", 0), author)
	end

	return L("entPlanDesc", self:GetData("count", 0))
end

-- A look at what the plan holds, in a window: the object turns, can be
-- dragged to look from another side and zoomed. Nothing is sent to the server.
ITEM.functions.Preview = {
	name = "entPlanPreview",
	icon = "icon16/zoom.png",
	OnClick = function(itemTable)
		local plugin = ix.plugin.Get("building")

		if (plugin and plugin.OpenBuildPlanPreview) then
			plugin:OpenBuildPlanPreview(ix.entityplacing.DecodeBuildPlan(itemTable.data))
		end

		return false
	end,
	OnRun = function()
		return false
	end
}

-- Claim: the duplication is added to the player's own (they live on the
-- player's computer, which saves it when it is clicked), and the plan is used
-- up. If the player's list is full, nothing happens and the plan is kept.
ITEM.functions.Claim = {
	name = "entPlanClaim",
	icon = "icon16/page_add.png",
	OnClick = function(itemTable)
		local plugin = ix.plugin.Get("building")
		local entry = ix.entityplacing.DecodeBuildPlan(itemTable.data)

		if (not plugin or not plugin.dupeStore or not entry) then
			notification.AddLegacy(L("entPlanInvalid"), NOTIFY_ERROR, 4)

			return false
		end

		local saved, reason = plugin.dupeStore.Save(entry.name, entry.props)

		if (not saved) then
			notification.AddLegacy(L(reason == "full" and "entPlanFull" or "entPlanInvalid"), NOTIFY_ERROR, 4)

			return false
		end

		notification.AddLegacy(L("entPlanClaimed", saved.name), NOTIFY_GENERIC, 4)
	end,
	OnRun = function(itemTable)
		-- (only reached when the client has saved it)
		return true
	end
}
