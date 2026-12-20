
-- Build plans, client side: asking for a duplication to be exported as an
-- item (the server charges for it and makes the item), and the window that
-- shows what a plan holds.

local PLUGIN = PLUGIN

-- Right click on a duplication > export. Asks first, with the price.
function PLUGIN:AskExportDuplication(entry)
	local count = #entry.props
	local price = ix.entityplacing.GetPlanPrice(count)

	Derma_Query(
		L("entPlanExportAsk", entry.name, count, ix.entityplacing.FormatPrice(price)),
		L("entPlanExport"),
		L("entPlanExport"), function()
			net.Start("ixBuildPlanExport")
				net.WriteString(entry.name)
				net.WriteUInt(count, 8)

				for _, prop in ipairs(entry.props) do
					net.WriteString(prop.model)
					net.WriteVector(prop.pos)
					net.WriteAngle(prop.ang)
					net.WriteUInt(prop.skin or 0, 8)
				end
			net.SendToServer()
		end,
		L("entAdminCancel")
	)
end

-- The window of a plan's preview: a duplication drawn in 3D that can be
-- turned (drag) and zoomed (wheel). `entry` is what DecodeBuildPlan gives.
function PLUGIN:OpenBuildPlanPreview(entry)
	if (not entry) then
		notification.AddLegacy(L("entPlanInvalid"), NOTIFY_ERROR, 4)
		return
	end

	if (IsValid(self.buildPlanFrame)) then
		self.buildPlanFrame:Remove()
	end

	local frame = vgui.Create("DFrame")

	frame:SetTitle(L("entPlanTitle", entry.name))
	frame:SetSize(math.min(ScrW() - 80, 720), math.min(ScrH() - 80, 560))
	frame:Center()
	frame:MakePopup()

	local view = frame:Add("ixDuplicationPreview")

	view:Dock(FILL)
	view:SetInteractive(true)
	view:SetDuplication(entry)

	local hint = frame:Add("DLabel")

	hint:Dock(BOTTOM)
	hint:SetText(L("entPlanPreviewHint", #entry.props))
	hint:SetContentAlignment(5)
	hint:SetTall(22)

	self.buildPlanFrame = frame
end
