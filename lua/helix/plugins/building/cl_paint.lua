
-- Painting, client side: the spray can's menu, with a tab for the color (the
-- recent colors) and a tab for the materials (with the administrators' tools:
-- prices, adding and taking out materials), and what is sent to the server: the
-- color the can holds, the material it applies and which of the two it is
-- doing (the tab last used). It opens with C while the can is in hand.

local PLUGIN = PLUGIN
local paint = ix.entityplacing.paint

local RECENT_FILE = "hlx_building/recent_colors.json"
local MAX_RECENT = 12

local TEXT = Color(235, 235, 235)
local TEXT_DIM = Color(170, 170, 170)

-- What's picked: the color of the spray can (a Color), its material (a path, ""
-- for none) and whether it is the material that it sprays (the materials tab).
PLUGIN.paintColor = PLUGIN.paintColor or Color(255, 255, 255)
PLUGIN.paintMaterial = PLUGIN.paintMaterial or nil
PLUGIN.paintMode = PLUGIN.paintMode or false

-- ---- the recent colors

local recent

local function LoadRecent()
	if (recent) then return recent end

	recent = {}

	local data = util.JSONToTable(file.Read(RECENT_FILE, "DATA") or "")

	if (istable(data)) then
		for _, entry in ipairs(data) do
			if (istable(entry) and #recent < MAX_RECENT) then
				recent[#recent + 1] = Color(math.Clamp(math.floor(tonumber(entry[1]) or 0), 0, 255), math.Clamp(math.floor(tonumber(entry[2]) or 0), 0, 255), math.Clamp(math.floor(tonumber(entry[3]) or 0), 0, 255))
			end
		end
	end

	return recent
end

-- A color just used goes first (and is not twice in the list).
function PLUGIN:RememberColor(color)
	local list = LoadRecent()

	for index = #list, 1, -1 do
		local known = list[index]

		if (known.r == color.r and known.g == color.g and known.b == color.b) then
			table.remove(list, index)
		end
	end

	table.insert(list, 1, Color(color.r, color.g, color.b))

	while (#list > MAX_RECENT) do
		table.remove(list)
	end

	local saved = {}

	for index, known in ipairs(list) do saved[index] = {known.r, known.g, known.b} end

	file.CreateDir("hlx_building")
	file.Write(RECENT_FILE, util.TableToJSON(saved))
end

-- ---- sending

-- Tells the server which the can does: colors, or materials.
function PLUGIN:SendPaintMode(material)
	net.Start("ixPaintMode")
		net.WriteBool(material and true or false)
	net.SendToServer()
end

-- The can in hand has to be in the mode of the tab picked (as for its color).
function PLUGIN:SyncPaintMode(weapon)
	if (weapon:GetMaterialMode() == self.paintMode) then return end

	if ((self.nextModeSync or 0) > CurTime()) then return end

	self.nextModeSync = CurTime() + 0.5
	self:SendPaintMode(self.paintMode)
end

-- Tells the server the material the can applies (nil: none chosen yet).
function PLUGIN:SendPaintMaterial(material)
	net.Start("ixPaintMaterial")
		net.WriteBool(material ~= nil)
		net.WriteString(material or "")
	net.SendToServer()
end

-- Like SyncPaintColor: the can in hand has to hold the material picked.
function PLUGIN:SyncPaintMaterial(weapon)
	local chosen, held = weapon:GetChosen(), weapon:GetPaintMaterial()
	local material = self.paintMaterial

	if (chosen == (material ~= nil) and (material == nil or held == material)) then return end

	if ((self.nextMaterialSync or 0) > CurTime()) then return end

	self.nextMaterialSync = CurTime() + 0.5
	self:SendPaintMaterial(material)
end

-- Tells the server the color the can sprays.
function PLUGIN:SendPaintColor(color)
	net.Start("ixPaintColor")
		net.WriteUInt(color.r, 8)
		net.WriteUInt(color.g, 8)
		net.WriteUInt(color.b, 8)
	net.SendToServer()
end

-- The can in hand has to hold the color picked (it doesn't when it was just
-- given, or after a reconnection): called while it's in hand; sends it again
-- (at most twice a second) when they differ.
function PLUGIN:SyncPaintColor(weapon)
	local held = weapon:GetPaintColor()
	local color = self.paintColor

	if (math.floor(held.x) == color.r and math.floor(held.y) == color.g and math.floor(held.z) == color.b) then return end

	if ((self.nextColorSync or 0) > CurTime()) then return end

	self.nextColorSync = CurTime() + 0.5
	self:SendPaintColor(color)
end

-- ---- what the server says about the materials

net.Receive("ixPaintData", function()
	paint.SetState(util.JSONToTable(net.ReadString()))
	paint.received = true

	if (IsValid(PLUGIN.paintMenu)) then
		PLUGIN.paintMenu.materials:Fill()
		PLUGIN.paintMenu:RefreshTabs()
	end
end)

local function IsAdmin()
	return IsValid(LocalPlayer()) and LocalPlayer():IsAdmin()
end

local function Money(amount)
	return ix.entityplacing.FormatPrice(amount)
end

-- ---- materials drawn in the can's menu

local materials = {}

local function GetMaterial(path)
	if (not materials[path]) then materials[path] = Material(path) end

	return materials[path]
end

-- A material as it can be drawn flat in the interface. Many of them are lit
-- (models/..., phoenix_storms/...): drawn on the screen as they are, they
-- flicker. What is drawn instead is their texture, in a material that isn't
-- lit. (Made once for each; also used by the key hints.)
local previews = {}

function paint.PreviewMaterial(path)
	local cached = previews[path]

	if (cached) then return cached end

	local source = GetMaterial(path)
	local texture = (not source:IsError()) and source:GetTexture("$basetexture")

	if (texture) then
		cached = CreateMaterial("ixbuilding_preview_" .. util.CRC(path), "UnlitGeneric", {
			["$basetexture"] = texture:GetName(),
			["$vertexcolor"] = 1,
			["$vertexalpha"] = 1
		})
	else
		cached = source
	end

	previews[path] = cached

	return cached
end

-- ---- the menus
-- The look of the hammer's menu (cl_hammer.lua): the blurred dark window with an
-- outline and a title bar in the interface's color, the left to right gradient
-- behind what is picked, dark slots, and everything gliding (opening, closing,
-- changing tab, hovering).

local GRADIENT_LEFT = surface.GetTextureID("vgui/gradient-l")
local SLOT_BACKGROUND = Color(35, 35, 35, 85)
local SLOT_OUTLINE = Color(0, 0, 0, 250)
local LIST_BACKGROUND = Color(0, 0, 0, 100)

local function PaintGradient(x, y, width, height, color)
	surface.SetTexture(GRADIENT_LEFT)
	surface.SetDrawColor(color)
	surface.DrawTexturedRect(x, y, width, height)
end

-- Moves a value kept on a panel toward its target, a little each frame.
local function Smooth(panel, key, target, speed)
	local value = Lerp(math.min(FrameTime() * (speed or 14), 1), panel[key] or 0, target)

	panel[key] = value

	return value
end

local function SchemeColor(alpha)
	local color = ix.config.Get("color")

	return Color(color.r, color.g, color.b, alpha or color.a)
end

local function PaintSlot(width, height, amount)
	surface.SetDrawColor(Lerp(amount, SLOT_BACKGROUND.r, 55), Lerp(amount, SLOT_BACKGROUND.g, 55), Lerp(amount, SLOT_BACKGROUND.b, 55), Lerp(amount, SLOT_BACKGROUND.a, 140))
	surface.DrawRect(0, 0, width, height)

	local scheme = ix.config.Get("color")

	surface.SetDrawColor(Lerp(amount, 0, scheme.r), Lerp(amount, 0, scheme.g), Lerp(amount, 0, scheme.b), 250)
	surface.DrawOutlinedRect(0, 0, width, height)
end

-- A plain button: the skin's (as in the hammer's menu).
local function StyleButton(button)
	button:SetFont("ixBuildingFont")
end

-- Whether C (or Escape) was just pressed: closes the menu.
local function IsContextKey(key)
	local bound = input.LookupBinding("+menu_context")

	return bound and key == input.GetKeyCode(bound)
end

-- The menu closes when the can is put away, or the player dies.
local function PainterInHand()
	local client = LocalPlayer()
	local weapon = IsValid(client) and client:Alive() and client:GetActiveWeapon()

	return IsValid(weapon) and weapon.IsPainter
end

-- ---- the color tab: a color mixer, the colors used recently, white to start over.
local COLOR_TAB = {}

function COLOR_TAB:Init()
	self:DockPadding(10, 10, 10, 10)
	self.Paint = function() end

	local mixer = self:Add("DColorMixer")

	mixer:Dock(TOP)
	mixer:SetTall(230)
	mixer:SetPalette(false)
	mixer:SetAlphaBar(false)
	mixer:SetWangs(true)
	mixer:SetColor(PLUGIN.paintColor)
	-- The new color goes to the server, a few times a second at most (it is
	-- sent for good when the menu closes).
	mixer.ValueChanged = function(_, color)
		PLUGIN.paintColor = Color(color.r, color.g, color.b)
		self.pending = true
	end

	self.mixer = mixer

	local title = self:Add("DLabel")

	title:Dock(TOP)
	title:DockMargin(0, 10, 0, 6)
	title:SetTall(22)
	title:SetFont("ixBuildingTitleFont")
	title:SetTextColor(TEXT)
	title:SetText(L("entPaintRecent"))

	self.recent = self:Add("DIconLayout")
	self.recent:Dock(FILL)
	self.recent:SetSpaceX(6)
	self.recent:SetSpaceY(6)
end

-- (Re)made each time the menu opens: the recent colors have changed.
function COLOR_TAB:Fill()
	self.mixer:SetColor(PLUGIN.paintColor)
	self.recent:Clear()

	for _, color in ipairs(LoadRecent()) do
		local swatch = self.recent:Add("DButton")

		swatch:SetSize(38, 38)
		swatch:SetText("")
		swatch:SetTooltip(("%d, %d, %d"):format(color.r, color.g, color.b))
		swatch.Paint = function(button, w, h)
			local hover = Smooth(button, "hoverFade", button:IsHovered() and 1 or 0)

			PaintSlot(w, h, hover)
			surface.SetDrawColor(color)
			surface.DrawRect(3, 3, w - 6, h - 6)
		end
		swatch.DoClick = function()
			self.mixer:SetColor(color)
			PLUGIN.paintColor = Color(color.r, color.g, color.b)
			self.pending = true
		end
	end
end

-- The color is sent for good, and remembered with the recent ones (the menu
-- closing).
function COLOR_TAB:Commit()
	PLUGIN:SendPaintColor(PLUGIN.paintColor)
	PLUGIN:RememberColor(PLUGIN.paintColor)
end

-- The new color goes to the server a few times a second at most.
function COLOR_TAB:Think()
	if (self.pending and (self.nextSend or 0) < CurTime()) then
		self.pending = false
		self.nextSend = CurTime() + 0.1
		PLUGIN:SendPaintColor(PLUGIN.paintColor)
	end
end

vgui.Register("ixPaintColorTab", COLOR_TAB, "DPanel")

-- ---- the material tab: the materials, by group; an administrator can set
-- prices, add materials and take them out.
local CARD_SIZE = 106
local MATERIAL_TAB = {}

function MATERIAL_TAB:Init()
	self:DockPadding(10, 10, 10, 10)
	self.Paint = function() end

	-- (at the bottom: taking the material off, and the administrators' tools)
	local off = self:Add("DButton")

	off:Dock(BOTTOM)
	off:SetTall(30)
	off:SetText(L("entPaintNoMaterialButton"))
	StyleButton(off)
	off.DoClick = function()
		PLUGIN.paintMaterial = ""
		PLUGIN:SendPaintMaterial("")
		PLUGIN.paintMenu:Close()
	end

	if (IsAdmin()) then
		local bar = self:Add("DPanel")

		bar:Dock(BOTTOM)
		bar:SetTall(28)
		bar:DockMargin(0, 0, 0, 6)
		bar.Paint = function() end
		bar:SetTooltip(L("entPaintAdminHint"))
		bar:SetVisible(PLUGIN.paintAdminMode == true)

		self.adminBar = bar

		local add = bar:Add("DButton")

		add:Dock(LEFT)
		add:SetWide(150)
		add:SetText(L("entPaintAdd"))
		StyleButton(add)
		add.DoClick = function()
			Derma_StringRequest(L("entPaintAdd"), L("entPaintAddAsk"), "", function(text)
				net.Start("ixPaintAdmin")
					net.WriteUInt(2, 3)
					net.WriteString(text)
				net.SendToServer()
			end)
		end

		local restore = bar:Add("DButton")

		restore:Dock(FILL)
		restore:DockMargin(6, 0, 0, 0)
		restore:SetText(L("entPaintRestore"))
		StyleButton(restore)
		restore.DoClick = function()
			net.Start("ixPaintAdmin")
				net.WriteUInt(4, 3)
			net.SendToServer()
		end
	end

	self.scroll = self:Add("DScrollPanel")
	self.scroll:Dock(FILL)
	self.scroll:DockMargin(0, 0, 0, 8)
end

local function AskPrice(path)
	local current = paint.GetCustomPrice(path)

	Derma_StringRequest(L("entPaintPriceSet"), L("entPaintPriceAsk", path), current and tostring(current) or "", function(text)
		local value = tonumber(text)

		-- Empty: back to the default price.
		net.Start("ixPaintAdmin")
			net.WriteUInt(1, 3)
			net.WriteString(path)
			net.WriteInt(value and math.max(math.floor(value), 0) or -1, 32)
		net.SendToServer()
	end)
end

function MATERIAL_TAB:AddCard(layout, path)
	local card = layout:Add("DButton")

	card:SetSize(CARD_SIZE, CARD_SIZE + 20)
	card:SetText("")
	card:SetTooltip(path)
	card.Paint = function(button, w, h)
		local hover = Smooth(button, "hoverFade", button:IsHovered() and 1 or 0)
		local picked = Smooth(button, "pickFade", PLUGIN.paintMaterial == path and 1 or 0)

		PaintSlot(w, h, math.max(hover, picked))

		if (picked > 0.01) then PaintGradient(0, 0, w, h, SchemeColor(60 * picked)) end

		surface.SetDrawColor(255, 255, 255, 255)
		surface.SetMaterial(paint.PreviewMaterial(path))
		surface.DrawTexturedRect(4, 4, w - 8, w - 8)

		draw.SimpleText(string.match(path, "([^/]+)$"), "ixBuildingFont", w / 2, h - 11, TEXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

		local price = paint.GetMaterialPrice(path)
		local custom = paint.GetCustomPrice(path)

		-- The price when materials cost; an administrator also sees the ones
		-- they set when they don't.
		if (price > 0 or (PLUGIN.paintAdminMode and custom ~= nil)) then
			local shown = custom or price

			-- (as on the hammer's icons: bottom right, in the interface's color,
			-- the same font, outlined)
			draw.SimpleTextOutlined(Money(shown), "DermaDefaultBold", w - 5, w - 8, price > 0 and ix.config.Get("color") or TEXT_DIM,
				TEXT_ALIGN_RIGHT, TEXT_ALIGN_BOTTOM, 1, Color(0, 0, 0, 220))
		end
	end
	card.DoClick = function()
		PLUGIN.paintMaterial = path
		PLUGIN:SendPaintMaterial(path)
		PLUGIN.paintMenu:Close()
	end
	card.DoRightClick = function()
		if (not PLUGIN.paintAdminMode) then return end

		local menu = DermaMenu()

		menu:AddOption(L("entPaintPriceSet"), function() AskPrice(path) end):SetIcon("icon16/coins.png")
		menu:AddOption(L("entPaintCopyPath"), function() SetClipboardText(path) end):SetIcon("icon16/page_copy.png")
		menu:AddOption(L("entPaintRemove"), function()
			net.Start("ixPaintAdmin")
				net.WriteUInt(3, 3)
				net.WriteString(path)
			net.SendToServer()
		end):SetIcon("icon16/delete.png")
		menu:Open()
	end
end

-- Made again whenever the settings change.
function MATERIAL_TAB:Fill()
	self.scroll:Clear()

	for _, category in ipairs(paint.GetCategories()) do
		local title = self.scroll:Add("DLabel")

		title:Dock(TOP)
		title:SetTall(26)
		title:DockMargin(0, 2, 0, 4)
		title:SetFont("ixBuildingTitleFont")
		title:SetTextColor(TEXT)
		title:SetText(L("entPaintGroup_" .. category.id))

		local layout = self.scroll:Add("DIconLayout")

		layout:Dock(TOP)
		layout:SetSpaceX(6)
		layout:SetSpaceY(6)
		layout:DockMargin(0, 0, 0, 10)

		for _, path in ipairs(category.materials) do
			self:AddCard(layout, path)
		end
	end
end

vgui.Register("ixPaintMaterialTab", MATERIAL_TAB, "DPanel")

-- ---- the window
local MENU = {}

function MENU:Init()
	self:SetSize(math.min(ScrW() - 40, 400), math.min(ScrH() - 40, 500))
	self:Center()
	self:MakePopup()
	self:DockPadding(1, 0, 1, 1)

	self.header = self:Add("DPanel")
	self.header:Dock(TOP)
	self.header:SetTall(26)
	self.header.Paint = function(_, width, height)
		surface.SetDrawColor(ix.config.Get("color"))
		surface.DrawRect(0, 0, width, height)

		PaintGradient(0, 0, width, height, Color(255, 255, 255, 22))
		draw.SimpleText(string.upper(L("entPaintMenuTitle")), "ixBuildingBoldFont", 10, height / 2, color_white, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	end

	local close = self.header:Add("DButton")

	close:Dock(RIGHT)
	close:SetWide(30)
	close:SetText("")
	close.Paint = function(button, width, height)
		local hover = Smooth(button, "hoverFade", button:IsHovered() and 1 or 0)

		surface.SetDrawColor(255, 255, 255, 40 * hover)
		surface.DrawRect(0, 0, width, height)
		draw.SimpleText("X", "ixBuildingBoldFont", width / 2, height / 2, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
	close.DoClick = function() self:Close() end

	-- The tabs (the bar of the hammer's menu): what is picked has the gradient
	-- in the interface's color, what is hovered a lighter one.
	self.tabs = self:Add("DPanel")
	self.tabs:Dock(TOP)
	self.tabs:SetTall(30)
	self.tabs:DockMargin(8, 8, 8, 0)
	-- (the dark group behind the tabs, like the hammer's categories)
	self.tabs.Paint = function(_, w, h)
		surface.SetDrawColor(LIST_BACKGROUND)
		surface.DrawRect(0, 0, w, h)
		surface.SetDrawColor(SLOT_OUTLINE)
		surface.DrawOutlinedRect(0, 0, w, h)
	end

	self.colors = self:Add("ixPaintColorTab")
	self.materials = self:Add("ixPaintMaterialTab")
	self.colors:Dock(FILL)
	self.materials:Dock(FILL)

	self.tabButtons = {}

	for _, info in ipairs({{"color", "", "icon16/color_wheel.png"}, {"material", L("entPaintTabMaterial"), "icon16/picture.png"}}) do
		local key = info[1]
		local button = self.tabs:Add("DButton")

		button:Dock(LEFT)
		button:SetText("")
		button.label = info[2]
		button.Paint = function(this, w, h)
			local picked = Smooth(this, "pickedFraction", self.tab == key and 1 or 0)
			local hovered = Smooth(this, "hoverFraction", this:IsHovered() and 1 or 0)

			if (hovered > 0.01) then PaintGradient(0, 0, w, h, Color(255, 255, 255, 18 * hovered)) end
			if (picked > 0.01) then PaintGradient(0, 0, w * (0.4 + 0.6 * picked), h, SchemeColor(200 * picked)) end

			surface.SetDrawColor(255, 255, 255, 255)
			surface.SetMaterial(GetMaterial(info[3]))
			surface.DrawTexturedRect(10, h / 2 - 8, 16, 16)
			draw.SimpleText(this.label, "ixBuildingBoldFont", 32, h / 2, TEXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		end
		button.DoClick = function()
			if (self.tab ~= key) then self:SetTab(key) end
		end

		self.tabButtons[key] = button
	end

	self:RefreshTabs()

	-- The administrators' button (like the hammer's): the tools of the
	-- materials are shown while it is on.
	if (IsAdmin()) then
		local admin = self.tabs:Add("DButton")

		admin:Dock(RIGHT)
		admin:SetWide(130)
		admin:SetFont("ixBuildingFont")
		admin:SetImage("icon16/shield.png")
		admin.Paint = function(button, width, height)
			derma.SkinHook("Paint", "Button", button, width, height)

			if (PLUGIN.paintAdminMode) then PaintGradient(0, 0, width, height, SchemeColor(200)) end
		end
		admin.DoClick = function()
			PLUGIN.paintAdminMode = not PLUGIN.paintAdminMode or nil
			self:ShowAdmin()
		end

		self.adminButton = admin
		self:ShowAdmin()
	end
end

-- The names of the tabs: the color's has what a coat of paint costs.
function MENU:RefreshTabs()
	local price = paint.GetColorPrice()
	local names = {color = L("entPaintTabColor") .. (price > 0 and (" (" .. Money(price) .. ")") or ""), material = L("entPaintTabMaterial")}

	surface.SetFont("ixBuildingBoldFont")

	for key, button in pairs(self.tabButtons) do
		button.label = names[key]
		button:SetWide((surface.GetTextSize(button.label)) + 46)
	end
end

-- The administration mode on or off.
function MENU:ShowAdmin()
	local on = PLUGIN.paintAdminMode == true

	if (IsValid(self.adminButton)) then
		self.adminButton:SetText(L(on and "entHammerAdminLeave" or "entHammerAdminButton"))
		self.adminButton:SetWide(on and 160 or 130)
	end

	if (IsValid(self.materials.adminBar)) then
		self.materials.adminBar:SetVisible(on)
		self.materials:InvalidateLayout(true)
	end
end

-- Shows a tab: the other fades out, this one fades in. The tab picked is what
-- the can does.
function MENU:SetTab(key, instant)
	local material = key == "material"

	if (self.tab == key and not instant) then return end

	self.tab = key
	PLUGIN.paintMode = material
	PLUGIN:SendPaintMode(material)

	local show, hide = material and self.materials or self.colors, material and self.colors or self.materials

	hide:Stop()
	hide:SetVisible(false)
	show:Stop()
	show:SetVisible(true)

	if (instant) then
		show:SetAlpha(255)
	else
		show:SetAlpha(0)
		show:AlphaTo(255, 0.2, 0)
	end
end

function MENU:Paint(width, height)
	ix.util.DrawBlur(self, 1)

	surface.SetDrawColor(30, 30, 30, 150)
	surface.DrawRect(0, 0, width, height)

	surface.SetDrawColor(ix.config.Get("color"))
	surface.DrawOutlinedRect(0, 0, width, height)
end

-- It rises a little while it fades in.
function MENU:PlayIn()
	local x, y = self:GetPos()

	self:Stop()
	self:SetAlpha(0)
	self:SetPos(x, y + 16)
	self:AlphaTo(255, 0.25, 0)
	self:MoveTo(x, y, 0.3, 0, 0.25)
end

-- (Re)made each time the menu opens: the recent colors have changed; it opens
-- on the tab of what the can is doing.
function MENU:Fill()
	self.closing = false

	self.colors:Fill()
	self.materials:Fill()
	self:RefreshTabs()
	self:ShowAdmin()
	self:SetTab(PLUGIN.paintMode and "material" or "color", true)
	self:PlayIn()
end

function MENU:Think()
	if (not self.closing and not PainterInHand()) then self:Close() end
end

-- It fades out, then it is hidden (the window is made once).
function MENU:Close()
	if (self.closing) then return end

	self.closing = true
	self.colors:Commit()

	-- (the administration mode is for the time the menu is open)
	PLUGIN.paintAdminMode = nil

	self:Stop()
	self:AlphaTo(0, 0.15, 0, function()
		if (IsValid(self) and self.closing) then
			self:SetVisible(false)
			self:SetMouseInputEnabled(false)
			self:SetKeyboardInputEnabled(false)
		end
	end)
end

function MENU:OnKeyCodePressed(key)
	if (key == KEY_ESCAPE) then
		gui.HideGameUI()
		self:Close()
	elseif (IsContextKey(key)) then
		self:Close()
	end
end

vgui.Register("ixPaintMenu", MENU, "EditablePanel")

-- Whether the can's menu is on screen (its key hints hide then).
function PLUGIN:IsPaintMenuOpen()
	return IsValid(self.paintMenu) and self.paintMenu:IsVisible() and not self.paintMenu.closing
end

-- Opens the can's menu, or closes it when it's open.
function PLUGIN:TogglePaintMenu()
	local menu = self.paintMenu

	if (IsValid(menu)) then
		if (menu:IsVisible() and not menu.closing) then
			menu:Close()
		else
			menu:SetVisible(true)
			menu:MakePopup()
			menu:Fill()
		end

		return
	end

	-- The settings of the materials, if the server hasn't said yet.
	if (not paint.received) then
		net.Start("ixPaintRequest")
		net.SendToServer()
	end

	menu = vgui.Create("ixPaintMenu")
	menu:Fill()
	self.paintMenu = menu
end

-- C with the can in hand opens its menu instead of the context menu.
hook.Add("ContextMenuOpen", "ixBuildingPaintMenu", function()
	local client = LocalPlayer()
	local weapon = IsValid(client) and client:Alive() and client:GetCharacter() and client:GetActiveWeapon()

	if (not IsValid(weapon) or not weapon.IsPainter) then return end

	PLUGIN:TogglePaintMenu()

	return false
end)
