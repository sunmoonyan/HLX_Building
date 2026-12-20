local PLUGIN = PLUGIN

-- The duplicator, client side: copying groups of props to place them again.
--
--  * Selecting (the hammer's selection mode, see ix_hammer.lua): which props
--    sit on which, how a selection is turned into a duplication, and how the
--    selected props are shown.
--  * The save window.
--  * The 3D preview of a duplication, for the hammer's menu.
--
-- Where the duplications are kept is cl_duplicator_data.lua; placing one is the
-- hammer's job (ix_hammer.lua) and the server's (sv_hammer.lua).

-- How close, in units, a prop's underside must be to another's top to count as
-- resting on it.
local REST_TOLERANCE = 3
-- ...and how much their footprints must overlap.
local REST_OVERLAP = 1
local SELECT_RANGE = 1500

-- Two props whose boxes are this close (units) or closer are touching: the
-- hulls carry a margin, so props that touch are rarely exactly 0 apart.
local ADJACENT_GAP = 2

-- Whether two boxes are at most `gap` apart (or overlap), on every axis.
local function BoxesTouch(minsA, maxsA, minsB, maxsB, gap)
	return minsB.x - maxsA.x <= gap and minsA.x - maxsB.x <= gap
		and minsB.y - maxsA.y <= gap and minsA.y - maxsB.y <= gap
		and minsB.z - maxsA.z <= gap and minsA.z - maxsB.z <= gap
end

-- Everything that goes with `root` as one piece, found from prop to prop:
-- what rests on it however high the stack goes, what is attached to it, and
-- what is right up against it (and what's against those, and so on), so
-- clicking one part of a building takes the building. What is wholly below
-- `root` isn't part of it - the floor it stands on, the props it is on. Only
-- `owner`'s own props count. Returns a list, `root` first.
-- Whether what the tools placed can be part of a duplication.
function ix.entityplacing.CanSelectToolEntities()
	return ix.entityplacing.dupefile and ix.entityplacing.dupefile.Enabled() or false
end

-- Whether this entity can go in a duplication: a placed prop, or what a tool
-- placed (of a kind a duplication may hold).
function ix.entityplacing.IsSelectable(entity)
	if (not ix.entityplacing.IsBuilt(entity)) then return false end

	return entity:GetClass() == "prop_physics" or (ix.entityplacing.CanSelectToolEntities() and ix.entityplacing.dupefile.IsClassAllowed(entity:GetClass()))
end

function ix.entityplacing.GetConnectedProps(root, owner)
	local found, list, queue = {[root] = true}, {root}, {root}
	local rootBottom = (root:WorldSpaceAABB()).z
	local candidates = {}

	-- (the props, and what the tools placed when a duplication can hold them)
	local pool = ents.FindByClass("prop_physics")

	if (ix.entityplacing.CanSelectToolEntities()) then
		for _, entity in ipairs(ents.GetAll()) do
			if (entity:GetNWBool("ixToolMade", false)) then pool[#pool + 1] = entity end
		end
	end

	for _, entity in ipairs(pool) do
		if (entity ~= root and ix.entityplacing.IsSelectable(entity) and ix.entityplacing.OwnsProp(entity, owner)) then
			candidates[#candidates + 1] = entity
		end
	end

	while (#queue > 0) do
		local current = table.remove(queue, 1)
		local currentMins, currentMaxs = current:WorldSpaceAABB()

		for _, candidate in ipairs(candidates) do
			if (not found[candidate]) then
				local mins, maxs = candidate:WorldSpaceAABB()

				local resting = math.abs(mins.z - currentMaxs.z) <= REST_TOLERANCE
					and mins.x < currentMaxs.x - REST_OVERLAP and maxs.x > currentMins.x + REST_OVERLAP
					and mins.y < currentMaxs.y - REST_OVERLAP and maxs.y > currentMins.y + REST_OVERLAP

				local beside = maxs.z > rootBottom + REST_TOLERANCE
					and BoxesTouch(currentMins, currentMaxs, mins, maxs, ADJACENT_GAP)

				if (resting or beside or candidate:GetParent() == current) then
					found[candidate] = true
					list[#list + 1] = candidate
					queue[#queue + 1] = candidate
				end
			end
		end
	end

	return list
end

-- A selection turned into the props of a duplication. The anchor is the
-- lowest one (the one that rests on the ground, so the whole thing can be put
-- down by it), at the origin and unturned; the others are measured from it,
-- from the bottom up.
-- `entities`: a list of props. Returns the props, and where the anchor stands
-- ({pos, ang, map}: so the duplication can be put back where it was made), or
-- nil when there's none.
function ix.entityplacing.BuildDuplication(entities)
	local list = {}

	for _, entity in ipairs(entities) do
		if (IsValid(entity)) then
			local mins = entity:WorldSpaceAABB()

			list[#list + 1] = {entity = entity, bottom = mins.z}
		end
	end

	if (#list == 0) then return nil end

	table.sort(list, function(a, b) return a.bottom < b.bottom end)

	local anchor = list[1].entity
	local props = {}

	for index, item in ipairs(list) do
		local entity = item.entity
		local pos, ang = WorldToLocal(entity:GetPos(), entity:GetAngles(), anchor:GetPos(), anchor:GetAngles())

		props[index] = {
			model = string.lower(entity:GetModel() or ""),
			pos = pos,
			ang = ang,
			skin = entity:GetSkin() or 0,
			-- what the props were painted with (kept for the preview)
			color = entity:GetColor(),
			material = entity:GetMaterial()
		}
	end

	local origin = {pos = anchor:GetPos(), ang = anchor:GetAngles(), map = game.GetMap()}

	-- (the entities in the same order: the anchor first)
	local sorted = {}

	for index, item in ipairs(list) do sorted[index] = item.entity end

	return props, origin, sorted
end

-- The prop the crosshair is on that can be selected (one of the player's own).
function ix.entityplacing.GetSelectableProp(owner)
	local entity = ix.entityplacing.TraceProp(owner, SELECT_RANGE)

	if (IsValid(entity) and ix.entityplacing.IsSelectable(entity) and ix.entityplacing.OwnsProp(entity, owner)) then
		return entity
	end
end

-- The selected props, shown in a color over their own model, and the one
-- that would be selected with the next click (with what's on it) in another.
local SELECTED_COLOR = {0.25, 1, 0.45}
local HOVER_COLOR = {1, 0.8, 0.25}
local highlight = Material("models/debug/debugwhite")
local hoverEntity, hoverStack, hoverTime = nil, {}, 0

local function DrawOver(entity, color, blend)
	render.SetColorModulation(color[1], color[2], color[3])
	render.SetBlend(blend)
	render.MaterialOverride(highlight)
	entity:DrawModel()
end

hook.Add("PostDrawTranslucentRenderables", "ixDuplicatorSelection", function()
	local client = LocalPlayer()
	local weapon = IsValid(client) and client:GetActiveWeapon()

	if (not IsValid(weapon) or not weapon.SelectMode) then
		hoverEntity = nil
		return
	end

	-- What the next click would pick: worked out again only when the aim moves
	-- to another prop (or from time to time).
	local aimed = ix.entityplacing.GetSelectableProp(client)

	if (aimed ~= hoverEntity or (aimed and CurTime() - hoverTime > 0.5)) then
		hoverEntity, hoverTime = aimed, CurTime()
		hoverStack = aimed and (client:KeyDown(IN_WALK) and {aimed} or ix.entityplacing.GetConnectedProps(aimed, client)) or {}
	end

	render.SuppressEngineLighting(true)

	for entity in pairs(weapon.Selected or {}) do
		if (IsValid(entity)) then DrawOver(entity, SELECTED_COLOR, 0.55) end
	end

	for _, entity in ipairs(hoverStack) do
		if (IsValid(entity) and not (weapon.Selected or {})[entity]) then
			DrawOver(entity, HOVER_COLOR, 0.35)
		end
	end

	render.MaterialOverride(nil)
	render.SetBlend(1)
	render.SetColorModulation(1, 1, 1)
	render.SuppressEngineLighting(false)
end)

-- The window that saves the selection as a duplication: its name, and the
-- number of props it holds. Opened with C in selection mode.
local SAVE = {}

function SAVE:Init()
	self:SetSize(360, 168)
	self:Center()
	self:MakePopup()
	self:DockPadding(1, 0, 1, 1)

	-- The title bar in the interface's color, like the hammer's menu.
	self.header = self:Add("DPanel")
	self.header:Dock(TOP)
	self.header:SetTall(26)
	self.header.Paint = function(_, width, height)
		surface.SetDrawColor(ix.config.Get("color"))
		surface.DrawRect(0, 0, width, height)

		surface.SetTexture(surface.GetTextureID("vgui/gradient-l"))
		surface.SetDrawColor(255, 255, 255, 22)
		surface.DrawTexturedRect(0, 0, width, height)

		draw.SimpleText(string.upper(L("entDupeSaveTitle")), "ixBuildingBoldFont", 10, height / 2, color_white, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	end

	local body = self:Add("DPanel")

	body:Dock(FILL)
	body:DockPadding(12, 10, 12, 12)
	body.Paint = function() end

	self.count = body:Add("DLabel")
	self.count:Dock(TOP)
	self.count:DockMargin(0, 0, 0, 8)
	self.count:SetFont("ixBuildingFont")
	self.count:SetTextColor(Color(160, 165, 175))

	self.name = body:Add("DTextEntry")
	self.name:Dock(TOP)
	self.name:SetTall(26)
	self.name:SetFont("ixBuildingFont")
	self.name:SetPlaceholderText(L("entDupeName"))
	self.name:SetUpdateOnType(false)
	self.name.OnEnter = function()
		self:Save()
	end

	-- Plain buttons, the skin's (as in the hammer's menu).
	local buttons = body:Add("DPanel")

	buttons:Dock(BOTTOM)
	buttons:SetTall(28)
	buttons:SetPaintBackground(false)

	self.saveButton = buttons:Add("DButton")
	self.saveButton:Dock(LEFT)
	self.saveButton:SetWide(160)
	self.saveButton:SetFont("ixBuildingFont")
	self.saveButton:SetText(L("entDupeSave"))
	self.saveButton.DoClick = function()
		self:Save()
	end

	self.cancelButton = buttons:Add("DButton")
	self.cancelButton:Dock(RIGHT)
	self.cancelButton:SetWide(160)
	self.cancelButton:SetFont("ixBuildingFont")
	self.cancelButton:SetText(L("entDupeCancel"))
	self.cancelButton.DoClick = function()
		self:Remove()
	end

	-- It rises a little while it fades in.
	local x, y = self:GetPos()

	self:SetAlpha(0)
	self:SetPos(x, y + 16)
	self:AlphaTo(255, 0.25, 0)
	self:MoveTo(x, y, 0.3, 0, 0.25)
end

function SAVE:Setup(weapon)
	self.weapon = weapon

	local count = table.Count(weapon.Selected or {})

	self.count:SetText(L("entDupeSelected", count))
	self.name:SetText(L("entDupeDefaultName", #PLUGIN.dupeStore.GetAll() + 1))
	self.name:RequestFocus()
	self.name:SelectAllText()
end

-- The blurred dark window with an outline in the interface's color.
function SAVE:Paint(width, height)
	ix.util.DrawBlur(self, 10)

	surface.SetDrawColor(30, 30, 30, 150)
	surface.DrawRect(0, 0, width, height)

	surface.SetDrawColor(ix.config.Get("color"))
	surface.DrawOutlinedRect(0, 0, width, height)
end

function SAVE:Save()
	local weapon = self.weapon

	if (not IsValid(weapon)) then
		self:Remove()
		return
	end

	local entities = {}

	for entity in pairs(weapon.Selected or {}) do
		entities[#entities + 1] = entity
	end

	if (#entities == 0) then
		notification.AddLegacy(L("entDupeNothing"), NOTIFY_ERROR, 4)
		self:Remove()
		return
	end

	-- The server copies the selection (everything it holds, as it is), and the
	-- duplication is saved when its file comes back.
	local max = ix.entityplacing.dupefile.MaxEntities()

	if (#entities > max) then
		notification.AddLegacy(L("entDupeTooMany", max), NOTIFY_ERROR, 5)
		return
	end

	PLUGIN:SaveFullDuplication(self.name:GetValue(), entities, function(entry, reason)
		if (not entry) then
			notification.AddLegacy(reason == "full" and L("entDupeFull") or L("entDupeFailed"), NOTIFY_ERROR, 5)
			return
		end

		notification.AddLegacy(L("entDupeSaved", entry.name, #entry.props), NOTIFY_GENERIC, 5)
		surface.PlaySound("buttons/button14.wav")
	end)

	notification.AddLegacy(L("entDupeSaving"), NOTIFY_HINT, 3)

	if (IsValid(weapon)) then weapon:StopSelection() end

	self:Remove()
end

function SAVE:OnKeyCodePressed(key)
	if (key == KEY_ESCAPE) then
		gui.HideGameUI()
		self:Remove()
	end
end

vgui.Register("ixDuplicationSave", SAVE, "EditablePanel")

function PLUGIN:OpenDuplicationSave(weapon)
	if (IsValid(self.dupeSave)) then self.dupeSave:Remove() end

	if (table.Count(weapon.Selected or {}) == 0) then
		notification.AddLegacy(L("entDupeNothing"), NOTIFY_ERROR, 4)
		return
	end

	self.dupeSave = vgui.Create("ixDuplicationSave")
	self.dupeSave:Setup(weapon)
end

-- A duplication drawn in 3D, still, and far enough for all of it to be seen
-- (for the hammer's menu). Its props are made as client models the first time
-- it's drawn and removed with it.
local PREVIEW = {}

function PREVIEW:Init()
	self.models = {}
	self.yaw, self.pitch, self.zoom = 40, 25, 1
	self:SetMouseInputEnabled(false)
end

-- A preview to look around (a build plan's window): drag to turn it, the
-- wheel zooms.
function PREVIEW:SetInteractive(state)
	self.interactive = state
	self:SetMouseInputEnabled(state)
end

function PREVIEW:OnMousePressed(code)
	if (not self.interactive) then return end

	self.dragging = true
	self:MouseCapture(true)
end

function PREVIEW:OnMouseReleased(code)
	self.dragging = false
	self:MouseCapture(false)
end

function PREVIEW:OnCursorMoved(x, y)
	if (not self.dragging) then return end

	local lastX, lastY = self.lastX or x, self.lastY or y

	self.yaw = self.yaw - (x - lastX) * 0.6
	self.pitch = math.Clamp(self.pitch + (y - lastY) * 0.5, -85, 85)
	self.lastX, self.lastY = x, y
end

function PREVIEW:OnMouseWheeled(delta)
	if (not self.interactive) then return end

	self.zoom = math.Clamp(self.zoom * (delta > 0 and 0.9 or 1.1), 0.25, 3)
end

function PREVIEW:SetDuplication(entry)
	self.entry = entry
end

-- Makes the models and works out what to frame.
function PREVIEW:Build()
	self.built = true

	local mins, maxs

	for index, prop in ipairs(self.entry.props) do
		if (index > ix.entityplacing.MAX_DUPE_PROPS) then break end

		local model = ClientsideModel(prop.model, RENDERGROUP_OTHER)

		if (IsValid(model)) then
			model:SetNoDraw(true)
			model:SetPos(prop.pos)
			model:SetAngles(prop.ang)
			model:SetSkin(prop.skin or 0)

			-- (painted as they were: drawn with the color and the material, since
			-- these models are drawn by hand and the engine would not apply them)
			if (istable(prop.color) or (isstring(prop.material) and prop.material ~= "")) then
				local color = istable(prop.color) and prop.color or {255, 255, 255, 255}

				model.ixLook = {
					(color[1] or 255) / 255, (color[2] or 255) / 255, (color[3] or 255) / 255, (color[4] or 255) / 255,
					material = (isstring(prop.material) and prop.material ~= "") and Material(prop.material) or nil
				}
			end

			self.models[#self.models + 1] = model

			local center = model:LocalToWorld((model:OBBMins() + model:OBBMaxs()) * 0.5)
			local radius = (model:OBBMaxs() - model:OBBMins()):Length() * 0.5

			if (not mins) then
				mins, maxs = center - Vector(radius, radius, radius), center + Vector(radius, radius, radius)
			else
				mins = Vector(math.min(mins.x, center.x - radius), math.min(mins.y, center.y - radius), math.min(mins.z, center.z - radius))
				maxs = Vector(math.max(maxs.x, center.x + radius), math.max(maxs.y, center.y + radius), math.max(maxs.z, center.z + radius))
			end
		end
	end

	mins, maxs = mins or Vector(-16, -16, -16), maxs or Vector(16, 16, 16)

	self.center = (mins + maxs) * 0.5
	self.radius = math.max((maxs - mins):Length() * 0.5, 8)
end

function PREVIEW:Paint(width, height)
	draw.RoundedBox(4, 0, 0, width, height, Color(0, 0, 0, 90))

	if (not self.entry) then return end
	if (not self.built) then self:Build() end

	-- While the hammer's menu is made in advance (see WarmHammerMenu), the models
	-- are made - the part that takes time - but not drawn: they are drawn by hand
	-- and don't follow the menu's transparency, they would show on the screen.
	local menu = PLUGIN.hammerMenu

	if (IsValid(menu) and menu.warming and self:HasParent(menu)) then return end

	local x, y = self:LocalToScreen(0, 0)

	-- Not outside the scrolling list it sits in.
	local clipX, clipY, clipRight, clipBottom = x, y, x + width, y + height

	if (IsValid(self.clip)) then
		local cx, cy = self.clip:LocalToScreen(0, 0)

		clipX, clipY = math.max(clipX, cx), math.max(clipY, cy)
		clipRight, clipBottom = math.min(clipRight, cx + self.clip:GetWide()), math.min(clipBottom, cy + self.clip:GetTall())

		if (clipRight <= clipX or clipBottom <= clipY) then return end
	end

	-- Nothing turns by itself: a fixed view (the window of a build plan can be
	-- turned by dragging).
	local yaw, pitch, zoom = self.yaw, self.pitch, self.zoom

	if (not self.interactive) then
		yaw, pitch, zoom = 40, 25, 1
	end

	if (not self.dragging) then self.lastX, self.lastY = nil, nil end

	-- Far enough for the whole thing to be in view, whatever its size or the
	-- shape of the panel (the narrower side is what must fit).
	local fov = 35
	local fit = 1 / math.sin(math.rad(fov / 2)) * 1.1 * math.max(1, height / math.max(width, 1))
	local direction = Angle(pitch, yaw, 0):Forward()
	local distance = self.radius * fit * zoom

	render.SetScissorRect(clipX, clipY, clipRight, clipBottom, true)
	cam.Start3D(self.center - direction * distance, direction:Angle(), fov, x, y, width, height, 2, distance + self.radius * 4)
	render.SuppressEngineLighting(true)
	render.SetLightingOrigin(self.center)
	render.ResetModelLighting(0.45, 0.45, 0.5)
	render.SetModelLighting(BOX_TOP, 1, 1, 1)
	render.SetModelLighting(BOX_FRONT, 0.7, 0.7, 0.7)
	render.SetModelLighting(BOX_RIGHT, 0.55, 0.55, 0.6)

	for _, model in ipairs(self.models) do
		local look = model.ixLook

		if (look) then
			render.SetColorModulation(look[1], look[2], look[3])
			render.SetBlend(look[4])

			if (look.material and not look.material:IsError()) then render.MaterialOverride(look.material) end
		end

		model:DrawModel()

		if (look) then
			render.MaterialOverride(nil)
			render.SetBlend(1)
			render.SetColorModulation(1, 1, 1)
		end
	end

	render.SuppressEngineLighting(false)
	cam.End3D()
	render.SetScissorRect(0, 0, 0, 0, false)
end

function PREVIEW:OnRemove()
	for _, model in ipairs(self.models) do
		if (IsValid(model)) then model:Remove() end
	end

	self.models = {}
end

vgui.Register("ixDuplicationPreview", PREVIEW, "DPanel")
