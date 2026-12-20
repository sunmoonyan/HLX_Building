
local PLUGIN = PLUGIN

-- The hammer's prop menu (C while holding it): the spawn menu's prop list
-- in a window of its own. Nothing is copied from the spawn menu - the
-- categories and the props in them are read from spawnmenu.GetPropTable(),
-- the table the spawn menu itself is built from, so whatever the spawn menu
-- lists (the game's lists, the player's own, addons') is here too.
--
-- Clicking a prop closes the menu and asks the server to start placing it.
-- Right click on a prop adds it to the favorites or to a collection. The
-- first page, "Home", shows the props placed lately, the favorites and the
-- collections (what's remembered is in cl_hammer_data.lua).
--
-- The window is made once and only hidden when it closes, and the pages of
-- props are kept once they are made (their icons are the costly part): opening
-- the menu again is instant. What changes with time (the prices, the stock,
-- the stars) is looked at again, a prop at a time, when it is painted.
--
-- Administrators have a mode of their own (the button on the right of the bar
-- on top): the same menu with what is turned off shown too, and the means to
-- organise it where it is - categories and sub-categories (made, renamed,
-- ordered, turned on and off, deleted), the props in them (ordered by dragging
-- them, turned off, moved, added: right click) and the tools (cl_toolgun.lua).
-- Duplications can be put in folders.

-- The look is Helix's own (cl_skin.lua): the blurred dark window with an
-- outline in the interface's color and a title bar of that color, the left
-- to right gradient of its menus for what is picked, the dark slots with a
-- black outline of its inventory. The scroll bars and buttons are left to the
-- skin.
-- The menu's own fonts, smaller than Helix's (which are made for its big
-- menus): 12 pixels on a 1080p screen, scaled to the real one, 11 at least; Tahoma, the font of the default Derma.
local function MakeFonts()
	local size = math.max(math.Round(ScrH() * 12 / 1080), 11)
	local family = "Tahoma"

	surface.CreateFont("ixBuildingFont", {font = family, size = size, weight = 500, extended = true, antialias = true})
	surface.CreateFont("ixBuildingBoldFont", {font = family, size = size, weight = 700, extended = true, antialias = true})

	-- (the titles of the pages' sections: a bit bigger)
	surface.CreateFont("ixBuildingTitleFont", {font = family, size = math.max(math.Round(ScrH() * 17 / 1080), 14), weight = 700, extended = true, antialias = true})
end

MakeFonts()
hook.Add("OnScreenSizeChanged", "ixBuildingFonts", MakeFonts)

local LIST_BACKGROUND = Color(0, 0, 0, 100)
local SLOT_BACKGROUND = Color(35, 35, 35, 85)
local SLOT_OUTLINE = Color(0, 0, 0, 250)
local ROW_HOVER = Color(255, 255, 255, 18)
local GRADIENT_LEFT = surface.GetTextureID("vgui/gradient-l")

-- The gradient Helix puts behind what is selected.
local function PaintGradient(x, y, width, height, color)
	surface.SetTexture(GRADIENT_LEFT)
	surface.SetDrawColor(color)
	surface.DrawTexturedRect(x, y, width, height)
end

-- A slot like the ones of Helix's inventory: dark, with a black outline, and
-- one in the interface's color when it is hovered.
local function PaintSlot(width, height, hovered)
	surface.SetDrawColor(hovered and Color(55, 55, 55, 140) or SLOT_BACKGROUND)
	surface.DrawRect(0, 0, width, height)

	surface.SetDrawColor(hovered and ix.config.Get("color") or SLOT_OUTLINE)
	surface.DrawOutlinedRect(0, 0, width, height)
end

-- Moves a value kept on a panel toward its target, a little each frame: what
-- hovers and what is picked glides instead of switching.
local function Smooth(panel, key, target, speed)
	local value = Lerp(math.min(FrameTime() * (speed or 14), 1), panel[key] or 0, target)

	panel[key] = value

	return value
end

-- A list's dark background (the categories, the picker).
local function PaintList(width, height)
	surface.SetDrawColor(LIST_BACKGROUND)
	surface.DrawRect(0, 0, width, height)
	surface.SetDrawColor(SLOT_OUTLINE)
	surface.DrawOutlinedRect(0, 0, width, height)
end
local TEXT = Color(235, 237, 242)
local TEXT_DIM = Color(160, 165, 175)
local TEXT_OFF = Color(235, 120, 110)
local OFF_SHADE = Color(20, 0, 0, 150)

local admin = ix.entityplacing.admin
local adminStore = PLUGIN.hammerAdmin

-- What an administrator's change gave: it says why when it didn't happen.
local function Explain(done, reason)
	if (not done and reason) then adminStore.Explain(reason) end

	return done
end

local ICON_SIZE = 64
-- The props placed lately fill this many rows on the Home page.
local RECENT_ROWS = 2
-- Icons made per frame when a category opens: a big one (hundreds of props)
-- fills in over a few frames instead of freezing the game for one.
local ICONS_PER_FRAME = 24
local MAX_DEPTH = 8
-- A duplication's card on the pages that show them.
local DUPE_WIDTH, DUPE_HEIGHT = 150, 170
-- Duplications shown on the Home page (the Duplication page shows them all).
local HOME_DUPES = 11

local materials = {}

local function GetMaterial(path)
	if (not isstring(path) or path == "") then
		path = "icon16/folder.png"
	end

	materials[path] = materials[path] or Material(path)

	return materials[path]
end

-- Category names come either plain or as a language key ("#spawnmenu...").
local function Localize(name)
	name = tostring(name or "")

	if (name:sub(1, 1) == "#") then
		return language.GetPhrase(name:sub(2))
	end

	return name
end

-- The spawn menu's categories under `parentID`, in the order it lists them
-- (by the name of their spawnlist file, which is numbered).
local function GetChildren(props, parentID)
	local children, keys = {}, {}

	-- (the keys can be numbers or text, the packs' categories being added to
	-- the spawn menu's: SortedPairs would fail on the mix)
	for key in pairs(props) do keys[#keys + 1] = key end

	table.sort(keys, function(a, b)
		-- (the packs' categories come last, added after the spawn menu's)
		local packA, packB = istable(props[a]) and props[a].pack or false, istable(props[b]) and props[b].pack or false

		if (packA ~= packB) then return packB == true end

		-- (then numbers first, then text: one consistent order)
		if (isnumber(a) ~= isnumber(b)) then return isnumber(a) end
		if (isnumber(a)) then return a < b end

		return tostring(a) < tostring(b)
	end)

	for _, key in ipairs(keys) do
		local info = props[key]

		if (istable(info) and (info.parentid or 0) == parentID) then
			children[#children + 1] = info
		end
	end

	return children
end

-- The spawn menu's table of props. Addons add their categories to it from the
-- PopulatePropMenu hook, which the game only runs when the spawn menu is
-- built: if it hasn't been (the menu isn't used here), it is run now, once.
local function PropTable()
	if (not PLUGIN.hammerPropHookRun) then
		PLUGIN.hammerPropHookRun = true

		local ok, err = pcall(hook.Run, "PopulatePropMenu")

		if (not ok) then
			ErrorNoHalt("[building] PopulatePropMenu: " .. tostring(err) .. "\n")
		end
	end

	local props = spawnmenu.GetPropTable()

	-- The table is filled when the spawn menu is built; if that hasn't
	-- happened, have the engine read the spawnlists now.
	if (table.IsEmpty(props)) then
		spawnmenu.PopulateFromEngineTextFiles()
		props = spawnmenu.GetPropTable()
	end

	-- The props packs that fill their own tree (cl_packs.lua): their categories
	-- go in a copy, the spawn menu's own table is left as it is.
	local packs = PLUGIN.GetPackCategories and PLUGIN:GetPackCategories() or {}

	if (#packs > 0) then
		local merged = {}

		for key, info in pairs(props) do merged[key] = info end

		-- (numeric keys, like the spawn menu's: SortedPairs can't mix numbers and text)
		for _, info in ipairs(packs) do merged[info.id] = info end

		props = merged
	end

	return props
end

local function IsMissing(info)
	-- A list that needs a game that isn't mounted would only be empty.
	return isstring(info.needsapp) and info.needsapp ~= "" and not IsMounted(info.needsapp)
end

-- What a spawn menu category lists once the administrators' changes are
-- applied (`config`): its props and headers, minus what was taken out, plus
-- what was added, and in their order when they set one (the headers then go:
-- they were titles of the lists as they were).
local function NativeObjects(config, key, info)
	local edit = config.nativeEdits and config.nativeEdits[key]
	local removed, present, objects = {}, {}, {}

	for _, model in ipairs(edit and edit.remove or {}) do removed[model] = true end

	for _, object in SortedPairs(istable(info.contents) and info.contents or {}) do
		if (istable(object) and object.type == "model" and isstring(object.model)) then
			local model = admin.Normalize(object.model)

			if (not removed[model] and not present[model]) then
				present[model] = true
				objects[#objects + 1] = object
			end
		elseif (istable(object) and object.type == "header") then
			objects[#objects + 1] = object
		end
	end

	for _, model in ipairs(edit and edit.add or {}) do
		if (not present[model]) then
			present[model] = true
			objects[#objects + 1] = {type = "model", model = model}
		end
	end

	if (edit and #edit.order > 0) then
		local models = {}

		for _, object in ipairs(objects) do
			if (object.type == "model") then models[#models + 1] = object end
		end

		return admin.ApplyOrder(models, edit.order, function(object) return admin.Normalize(object.model) end)
	end

	return objects
end

-- The categories of props as a tree, where the administrators put them and in
-- the order they set (admin.BuildNativeTree): the spawn menu's ("@Path") and the
-- administrators' own (their path) together, each one anywhere - a category of
-- the administrators' can be under a spawn menu one, or above them all. Where
-- nothing was set the administrators' come first, then the spawn menu's, as
-- before. Each node: {key, path, info (the spawn menu's) or node (the
-- administrators': `custom`), parentKey, children}.
local function NativeTree(props, config)
	local nodes, visited = {}, {}

	local function AddCustom(list, parentPath)
		for _, node in ipairs(list) do
			local path = admin.PathOf(parentPath, node.name)

			nodes[#nodes + 1] = {custom = true, node = node, path = path, key = path, defaultParent = parentPath}

			AddCustom(node.children, path)
		end
	end

	AddCustom(config.categories, "")

	local function Scan(parentID, depth, parentPath)
		if (depth > MAX_DEPTH) then return end

		for _, info in ipairs(GetChildren(props, parentID)) do
			if (not IsMissing(info) and not visited[info]) then
				visited[info] = true

				local path = parentPath == "" and tostring(info.name) or (parentPath .. "/" .. tostring(info.name))

				nodes[#nodes + 1] = {info = info, path = path, key = "@" .. path, defaultParent = parentPath == "" and "" or ("@" .. parentPath)}

				Scan(info.id, depth + 1, path)
			end
		end
	end

	Scan(0, 0, "")

	return (admin.BuildNativeTree(nodes, config.nativeParent, config.nativeOrder))
end

-- Changes when the menu's layout does: a menu made by an older version of this
-- file (kept hidden, since it is made only once) is made again.
local MENU_VERSION = 3

local GetCharacter, PageKey

local PANEL = {}

-- What the rows and pages depend on besides the props themselves: when it
-- changes the pages kept are made again. (Prices, stock, stars and so on are
-- not in it: they are read again as icons are painted.)
local function Signature()
	local character = GetCharacter()

	return table.concat({
		character and character:GetID() or 0,
		tostring(ix.entityplacing.StockEnabled()),
		tostring(adminStore.InMode()),
		tostring(PLUGIN:HasToolsPage()),
		-- (the favorites and the collections are in the list once they have something)
		#PLUGIN.hammerStore.GetFavorites() > 0 and "f" or "",
		#PLUGIN.hammerStore.GetCollections() > 0 and "c" or "",
		-- (the categories addons add to the spawn menu, as they turn up)
		table.Count(spawnmenu.GetPropTable()),
		-- (and the packs' own)
		PLUGIN.GetPackCategories and #PLUGIN:GetPackCategories() or 0
	}, "|")
end

function PANEL:Init()
	self.layoutVersion = MENU_VERSION
	self:SetSize(math.min(ScrW() * 0.8, 1400), math.min(ScrH() * 0.8, 860))
	self:Center()

	-- (made in advance, out of sight: no cursor, no input - see WarmHammerMenu)
	if (not PLUGIN.hammerWarming) then self:MakePopup() end
	self:DockPadding(8, 0, 8, 8)

	self.queue = {}
	-- The categories of the page on the left (data: {info, depth, ...}) and
	-- the rows made for the ones that show.
	self.entries = {}
	self.rows = {}
	self.tabButtons = {}
	self.tab = "home"
	-- The pages made so far, by page key, and when the prices (and the like)
	-- were last looked at.
	self.pages = {}
	self.epoch = 1
	self.signature = Signature()
	self.dupeFolder = ""

	-- The title bar, in the interface's color like Helix's windows, with the
	-- close button.
	self.header = self:Add("DPanel")
	self.header:Dock(TOP)
	self.header:DockMargin(-8, 0, -8, 8)
	self.header:SetTall(26)
	self.header.Paint = function(panel, width, height)
		surface.SetDrawColor(ix.config.Get("color"))
		surface.DrawRect(0, 0, width, height)

		PaintGradient(0, 0, width, height, Color(255, 255, 255, 22))
		draw.SimpleText(string.upper(L("entHammerTitle")), "ixBuildingBoldFont", 10, height / 2, color_white, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	end

	self.closeButton = self.header:Add("DButton")
	self.closeButton:Dock(RIGHT)
	self.closeButton:SetWide(34)
	self.closeButton:SetText("")
	self.closeButton.Paint = function(button, w, h)
		if (button:IsHovered()) then
			surface.SetDrawColor(0, 0, 0, 90)
			surface.DrawRect(0, 0, w, h)
		end

		draw.SimpleText("X", "ixBuildingBoldFont", w / 2, h / 2, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
	end
	self.closeButton.DoClick = function() self:Close() end

	-- The bar of the pages (Home, Props, Duplications, Tools, Wire...), and the
	-- administrators' button on the right.
	self.top = self:Add("DPanel")
	self.top:Dock(TOP)
	self.top:DockMargin(0, 0, 0, 8)
	self.top:SetTall(30)
	self.top.Paint = function(panel, width, height)
		surface.SetDrawColor(0, 0, 0, 100)
		surface.DrawRect(0, 0, width, height)
		surface.SetDrawColor(SLOT_OUTLINE)
		surface.DrawOutlinedRect(0, 0, width, height)
	end

	self.adminButton = self.top:Add("DButton")
	self.adminButton:Dock(RIGHT)
	self.adminButton:DockMargin(0, 0, 0, 0)
	self.adminButton:SetWide(170)
	self.adminButton:SetText(L("entHammerAdminButton"))
	self.adminButton:SetImage("icon16/shield.png")
	self.adminButton.DoClick = function()
		adminStore.SetMode(not adminStore.InMode())

		if (IsValid(self.picker)) then self.picker:Remove() end
	end

	-- (lit while the administration mode is on)
	self.adminButton.Paint = function(button, width, height)
		derma.SkinHook("Paint", "Button", button, width, height)

		if (adminStore.InMode()) then
			PaintGradient(0, 0, width, height, ColorAlpha(ix.config.Get("color"), 200))
		end
	end

	-- The categories of a page, on the left (only the pages that have some),
	-- and for the administrators the button to make one.
	self.left = self:Add("DPanel")
	self.left:Dock(LEFT)
	self.left:SetWide(230)
	self.left.Paint = function() end

	-- (the two buttons of the administrators, side by side)
	self.adminRow = self.left:Add("DPanel")
	self.adminRow:Dock(BOTTOM)
	self.adminRow:DockMargin(0, 6, 0, 0)
	self.adminRow:SetTall(28)
	self.adminRow.Paint = function() end

	self.resetCategories = self.adminRow:Add("DButton")
	self.resetCategories:Dock(RIGHT)
	self.resetCategories:DockMargin(6, 0, 0, 0)
	self.resetCategories:SetWide(96)
	self.resetCategories:SetText(L("entAdminReset"))
	self.resetCategories:SetImage("icon16/arrow_undo.png")
	self.resetCategories.DoClick = function()
		self:AskReset()
	end

	self.newCategory = self.adminRow:Add("DButton")
	self.newCategory:Dock(FILL)
	self.newCategory:SetText(L("entAdminNew"))
	self.newCategory:SetImage("icon16/folder_add.png")
	self.newCategory.DoClick = function()
		self:AskNewCategory()
	end

	self.categories = self.left:Add("DScrollPanel")
	self.categories:Dock(FILL)
	self.categories.Paint = function(panel, width, height)
		PaintList(width, height)
	end

	-- A category dropped on the empty space of the list goes to the top.
	self.categories:Receiver("ixHammerItem", function(receiver, panels, dropped)
		if (not dropped or not adminStore.InMode()) then return end

		for _, dragged in ipairs(panels) do
			if (dragged.dragKind == "category" and dragged.catInfo) then self:DropCategory(dragged.catInfo, nil, "into") end
		end
	end)

	-- The page on the right.
	self.content = self:Add("DScrollPanel")
	self.content:Dock(FILL)
	self.content:DockMargin(8, 0, 0, 0)

	-- So the sizes are known when the Home page works out its rows.
	self:InvalidateLayout(true)

	self:ShowAdminButton()
	self:BuildTabs()
	self:SetTab(PLUGIN.hammerMenuState and PLUGIN.hammerMenuState.tab or "home")

	adminStore.Listen("menu", function()
		if (IsValid(self) and self:IsVisible()) then self:OnAdminChanged() end
	end)
end

function PANEL:OnRemove()
	adminStore.Listen("menu", nil)
end

function PANEL:Paint(width, height)
	ix.util.DrawBlur(self, 10)

	surface.SetDrawColor(30, 30, 30, 150)
	surface.DrawRect(0, 0, width, height)

	surface.SetDrawColor(ix.config.Get("color"))
	surface.DrawOutlinedRect(0, 0, width, height)
end

function PANEL:ShowAdminButton()
	self.adminButton:SetVisible(adminStore.IsAdmin())
	self.adminButton:SetText(L(adminStore.InMode() and "entHammerAdminLeave" or "entHammerAdminButton"))
	self.adminButton:SetImage(adminStore.InMode() and "icon16/user.png" or "icon16/shield.png")
end

-- A new layout for the icons of a page.
function PANEL:NewLayout()
	local layout = self.content:Add("DIconLayout")

	layout:Dock(TOP)
	layout:SetSpaceX(4)
	layout:SetSpaceY(4)

	-- What spans the page (the titles, the gauges, the spaces, the notes) is
	-- made as wide as the page is when it is laid out - not as it was when they
	-- were made: the menu may not have had its final size yet, and a title too
	-- short let the first icons slip in beside it.
	local layoutBase = layout.PerformLayout

	layout.PerformLayout = function(this, w, h)
		for _, child in ipairs(this:GetChildren()) do
			if (child.fullWidth and child:GetWide() ~= w - 6) then child:SetWide(math.max(w - 6, 100)) end
		end

		layoutBase(this, w, h)
	end

	return layout
end

-- The pages kept are thrown away (their icons made again when needed).
function PANEL:DropPages()
	if (IsValid(self.toolsPage)) then self.toolsPage:Remove() end

	for key, layout in pairs(self.pages) do
		if (IsValid(layout)) then layout:Remove() end

		self.pages[key] = nil
	end

	self.layout = nil
end

-- The menu is shown again: nothing is made again unless something changed
-- (the settings, the prices...), and what is looked at on the way - the
-- prices, the stock, the stars - is read again as it is painted.
-- The window comes in: it fades up while it rises a few pixels, like Helix's
-- own menu.
function PANEL:PlayIn()
	local x, y = self:GetPos()

	self:Stop()
	self:SetAlpha(0)
	self:SetPos(x, y + 16)
	self:AlphaTo(255, 0.25, 0)
	self:MoveTo(x, y, 0.3, 0, 0.25)
end

function PANEL:Open()
	self.closing = false
	self.warming = nil
	self:SetVisible(true)
	self:MakePopup()
	self:Center()
	self:PlayIn()

	self.epoch = self.epoch + 1
	self:ShowAdminButton()

	local signature = Signature()

	if (signature ~= self.signature or self.adminVersion ~= admin.version) then
		self.signature = signature
		self:Rebuild()

		return
	end

	-- The page shown is made again if it was dropped when the menu closed
	-- (what changes with time: Home, the favorites, the collections...), or
	-- changes with time, scrolled where it was. Without that the page stayed
	-- empty until another category was picked.
	if (self.current and not self.current.tools) then
		local kept = self.pages[PageKey(self.current)]
		local dynamic = self.current.home or self.current.dupes or self.current.stock or self.current.favorites or self.current.collections

		if (dynamic or not IsValid(kept) or not kept.complete) then
			local scroll = self.content:GetVBar():GetScroll()

			self:ShowCategory(self.current)
			self.restoreScroll = scroll
		elseif (IsValid(kept)) then
			-- (the page kept is still on show)
			self.layout = kept
			kept:SetVisible(true)
		end
	elseif (self.current and IsValid(self.toolsPage)) then
		self.toolsPage:SetVisible(true)
	end
end

-- Everything made again (the settings changed).
function PANEL:Rebuild()
	self:DropPages()
	self:BuildTabs()
	self:SetTab(self.tab)
end

-- The administrators' settings changed (while the menu is open).
function PANEL:OnAdminChanged()
	local scroll = self.content:GetVBar():GetScroll()

	self:ShowAdminButton()
	self:Rebuild()

	-- (what was being worked on stays where it was)
	self.restoreScroll = scroll
end

-- The price shown on a prop or a duplication, when props cost money: "$5".
-- (the prices are in the interface's color: read when drawn, it can change)
local function PriceColor() return ix.config.Get("color") end
local STOCK_COLOR = Color(140, 255, 160)
local PRICE_SHADOW = Color(0, 0, 0, 220)

local function PriceText(price)
	if (price and price > 0) then
		return ix.entityplacing.FormatPrice(price)
	end
end

-- The character whose money, stock and paid props are shown.
function GetCharacter()
	local client = LocalPlayer()

	return IsValid(client) and client:GetCharacter() or nil
end

-- What is drawn over an icon or a card (PaintOver): its price (bottom right,
-- or top right on a card) and how many are in stock (top left, "x5").
local function OverlayPainter(price, stock, priceTop)
	return function(panel, width, height)
		if (price) then
			draw.SimpleTextOutlined(price, "DermaDefaultBold", width - 5, priceTop and 4 or height - 4, PriceColor(),
				TEXT_ALIGN_RIGHT, priceTop and TEXT_ALIGN_TOP or TEXT_ALIGN_BOTTOM, 1, PRICE_SHADOW)
		end

		if (stock) then
			draw.SimpleTextOutlined(stock, "DermaDefaultBold", 5, 4, STOCK_COLOR, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP, 1, PRICE_SHADOW)
		end
	end
end

-- What identifies a page, to find it again when the menu is reopened.
function PageKey(info)
	if (info.home) then return "home" end
	if (info.dupes) then return "dupes" end
	if (info.stock) then return "stock" end
	if (info.favorites) then return "favorites" end
	if (info.collections) then return "collections" end
	if (info.tools) then return "tools:" .. tostring(info.toolPath) end
	if (info.custom) then return "custom:" .. tostring(info.path) end

	return tostring(info.id or info.name)
end

-- Every prop of a spawn menu category and of the ones under it.
local function CollectModels(props, info, out, depth)
	for _, object in pairs(istable(info.contents) and info.contents or {}) do
		if (istable(object) and object.type == "model" and isstring(object.model)) then
			out[#out + 1] = object.model
		end
	end

	if (depth < MAX_DEPTH) then
		for _, child in ipairs(GetChildren(props, info.id)) do
			CollectModels(props, child, out, depth + 1)
		end
	end

	return out
end

-- Works out what the categories that are off block. A category being off
-- blocks the props that are in it (and in the ones under it) - unless the
-- same prop is also in a category that is still on: the categories are not
-- tied to each other (a prop turned off in "Half-Life 2" stays available in
-- "Construction Props" if that one is on). Done on every change an
-- administrator makes, on the copy about to be sent.
function adminStore.Recompute(config)
	local props = PropTable()
	local places, byKey = {}, {}

	local function AddPlace(key, models, parent, own)
		local place = {key = key, models = models, parent = parent, own = own, children = {}}

		places[#places + 1] = place
		byKey[key] = place

		if (parent) then parent.children[#parent.children + 1] = place end

		return place
	end

	-- (the tree as it is shown: a category is under the one it was put under,
	-- of the administrators' or the spawn menu's)
	local function AddBuiltIn(nodes, parent)
		for _, node in ipairs(nodes) do
			if (node.custom) then
				AddBuiltIn(node.children, AddPlace(node.key, node.node.models, parent, node.node.disabled == true))
			else
				local models = {}

				-- (what the category lists now: with the administrators' changes)
				for _, object in ipairs(NativeObjects(config, node.key, node.info)) do
					if (object.type == "model") then models[#models + 1] = admin.Normalize(object.model) end
				end

				AddBuiltIn(node.children, AddPlace(node.key, models, parent, config.disabledCategories[node.key] ~= nil))
			end
		end
	end

	AddBuiltIn(NativeTree(props, config), nil)

	-- Whether a place is off: itself, or what it is under.
	local function IsOff(place)
		while (place) do
			if (place.own) then return true end

			place = place.parent
		end

		return false
	end

	-- The props that are in a place that is on.
	local available = {}

	for _, place in ipairs(places) do
		if (not IsOff(place)) then
			for _, model in ipairs(place.models) do available[model] = true end
		end
	end

	local function Collect(place, out, seen)
		for _, model in ipairs(place.models) do
			if (not available[model] and not seen[model]) then
				seen[model] = true
				out[#out + 1] = model
			end
		end

		for _, child in ipairs(place.children) do Collect(child, out, seen) end

		return out
	end

	-- (what is kept for the hammer's own categories is made again from
	-- scratch; a spawn menu category that isn't found - a game no longer
	-- mounted - keeps what it had)
	for key in pairs(config.disabledCategories) do
		if (string.sub(key, 1, 1) ~= "@") then config.disabledCategories[key] = nil end
	end

	for _, place in ipairs(places) do
		if (place.own) then
			config.disabledCategories[place.key] = Collect(place, {}, {})
		end
	end
end

-- The pages of the bar on top. Props, Duplications and the others are one
-- each; the tools of the sandbox and Wiremod's have a page each.
function PANEL:BuildTabs()
	for _, button in pairs(self.tabButtons) do
		if (IsValid(button)) then button:Remove() end
	end

	self.tabButtons = {}

	local tabs = {
		{"home", L("entHammerHome"), "icon16/house.png"},
		{"props", L("entTabProps"), "icon16/brick.png"}
	}

	-- (My props, only when props are bought and kept: right after Props)
	if (ix.entityplacing.StockEnabled()) then
		tabs[#tabs + 1] = {"stock", L("entInventoryTitle"), "icon16/box.png"}
	end

	tabs[#tabs + 1] = {"dupes", L("entDupeTitle"), "icon16/package.png"}

	if (PLUGIN:HasToolsPage()) then
		local normal, wire = PLUGIN:SplitToolTree()

		if (#normal > 0) then tabs[#tabs + 1] = {"tools", L("entToolsTitle"), "icon16/wrench.png"} end
		if (#wire > 0) then tabs[#tabs + 1] = {"wire", L("entTabWire"), "icon16/lightning.png"} end
	end

	surface.SetFont("ixBuildingBoldFont")

	for _, tab in ipairs(tabs) do
		local key = tab[1]
		local button = self.top:Add("DButton")
		local width = surface.GetTextSize(tab[2])

		button:Dock(LEFT)
		button:DockMargin(0, 0, 0, 0)
		button:SetWide(width + 46)
		button:SetText("")
		button.Paint = function(panel, w, h)
			local picked = Smooth(panel, "pickedFraction", self.tab == key and 1 or 0)
			local hovered = Smooth(panel, "hoverFraction", panel:IsHovered() and 1 or 0)

			if (hovered > 0.01) then
				PaintGradient(0, 0, w, h, ColorAlpha(ROW_HOVER, ROW_HOVER.a * hovered))
			end

			if (picked > 0.01) then
				PaintGradient(0, 0, w * (0.4 + 0.6 * picked), h, ColorAlpha(ix.config.Get("color"), 200 * picked))
			end

			surface.SetDrawColor(255, 255, 255, 255)
			surface.SetMaterial(GetMaterial(tab[3]))
			surface.DrawTexturedRect(10, h / 2 - 8, 16, 16)
			draw.SimpleText(tab[2], "ixBuildingBoldFont", 32, h / 2, TEXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
		end
		button.DoClick = function()
			if (self.tab ~= key) then self:SetTab(key) end
		end

		self.tabButtons[key] = button
	end
end

-- Goes to a page of the bar on top: its categories on the left (if it has
-- any), and the category it was last on.
function PANEL:SetTab(tab)
	if (not self.tabButtons[tab]) then tab = "home" end

	local changed = self.tab ~= tab

	self.tab = tab
	self:BuildCategories()

	if (changed) then
		self.left:SetAlpha(0)
		self.left:AlphaTo(255, 0.3, 0)
	end
end

-- Every category of the props page, as a flat list {info, depth}: the
-- administrators' own (a tree of their own), then the spawn menu's, each level
-- in the order the administrators set. What is turned off, with what is under
-- it, only in the administration mode.
local function CollectPropCategories(includeOff)
	local props = PropTable()
	local config = admin.GetConfig()
	local list = {}

	local function Add(nodes, depth, parentOff)
		for _, node in ipairs(nodes) do
			if (node.custom) then
				local off = parentOff or node.node.disabled == true or admin.IsCategoryDisabled(node.key)

				if (includeOff or not off) then
					list[#list + 1] = {depth = depth, info = {
						name = node.node.name, icon = node.node.icon or "icon16/folder_star.png", custom = true, path = node.path, key = node.key,
						off = off, parentKey = node.parentKey
					}}

					Add(node.children, depth + 1, off)
				end
			else
				local info = node.info
				local off = parentOff or admin.IsCategoryDisabled(node.key)
				local edit = config.nativeEdits and config.nativeEdits[node.key]

				if (includeOff or not off) then
					-- (a row of its own: the spawn menu's table is not changed)
					list[#list + 1] = {depth = depth, info = {
						name = edit and edit.name or info.name, icon = info.icon, id = info.id, contents = info.contents,
						key = node.key, off = off, source = info, native = true, parentKey = node.parentKey
					}}

					Add(node.children, depth + 1, off)
				end
			end
		end
	end

	Add(NativeTree(props, config), 0, false)

	return list
end

-- The categories of the props page (what the player keeps comes first: the
-- favorites, and the collections they made).
function PANEL:BuildPropEntries()
	-- (they only show once there is something in them: the first category of
	-- the spawn menu is the one the page opens on)
	local store = PLUGIN.hammerStore

	if (#store.GetFavorites() > 0) then
		self:AddCategoryRow({name = L("entHammerFavorites"), icon = "icon16/star.png", favorites = true}, 0)
	end

	if (#store.GetCollections() > 0) then
		self:AddCategoryRow({name = L("entHammerCollections"), icon = "icon16/folder_heart.png", collections = true}, 0)
	end

	for _, entry in ipairs(CollectPropCategories(adminStore.InMode())) do
		self:AddCategoryRow(entry.info, entry.depth)
	end
end

-- Every category of props, to pick one in a menu: {key, name, depth, custom}.
local function ListPropCategories()
	local list = {}

	for _, entry in ipairs(CollectPropCategories(true)) do
		list[#list + 1] = {key = entry.info.key, name = Localize(entry.info.name), depth = entry.depth, custom = entry.info.custom}
	end

	return list
end

-- The categories of a tools page (the sandbox's or Wiremod's): the tree of
-- the tools, from the first level that has categories.
function PANEL:BuildToolEntries(tab)
	local normal, wire = PLUGIN:SplitToolTree()
	local nodes = tab == "wire" and wire or normal

	-- (the spawn menu's own sorting has one node per tab: when there is one,
	-- its categories are the first level; the administrators' own come after)
	local natives, flat = 0, {}

	self.toolRoot = ""

	for _, node in ipairs(nodes) do
		if (node.native) then natives = natives + 1 end
	end

	for _, node in ipairs(nodes) do
		if (node.native and natives == 1 and #node.tools == 0 and #node.children > 0) then
			-- (what the top of the list is, for a category dropped there)
			self.toolRoot = node.key

			for _, child in ipairs(node.children) do flat[#flat + 1] = child end
		else
			flat[#flat + 1] = node
		end
	end

	local function Add(list, depth)
		for _, node in ipairs(list) do
			self:AddCategoryRow({
				name = node.label, icon = node.icon or (depth == 0 and "icon16/wrench.png" or "icon16/folder_wrench.png"), tools = true,
				toolPath = node.path, key = node.path, native = node.native, custom = node.custom, off = node.off, parentKey = node.parentKey
			}, depth)

			Add(node.children, depth + 1)
		end
	end

	Add(flat, 0)
end

local TAB_PAGES = {
	home = {home = true, name = "Home"},
	dupes = {dupes = true, name = "Duplications"},
	stock = {stock = true, name = "Stock"}
}

function PANEL:BuildCategories()
	self.entries = {}
	self.adminVersion = admin.version

	local tab = self.tab
	local tree = tab == "props" or tab == "tools" or tab == "wire"

	self.left:SetVisible(tree)
	self.adminRow:SetVisible(adminStore.InMode())

	-- Home, Duplications and Stock are one page each.
	if (not tree) then
		self.rows = {}
		self.categories:Clear()
		self.dupeFolder = PLUGIN.hammerMenuState and PLUGIN.hammerMenuState.folder or self.dupeFolder or ""
		self:ShowCategory(TAB_PAGES[tab])

		return
	end

	if (tab == "props") then
		self:BuildPropEntries()
	else
		self:BuildToolEntries(tab)
	end

	-- The category this page was last on (else the first).
	PLUGIN.hammerTabKeys = PLUGIN.hammerTabKeys or {}

	local remembered = PLUGIN.hammerMenuState
	local start = self.entries[1]

	for _, entry in ipairs(self.entries) do
		if (PageKey(entry.info) == PLUGIN.hammerTabKeys[tab]) then
			start = entry

			break
		end
	end

	self.dupeFolder = remembered and remembered.folder or self.dupeFolder or ""

	if (not start) then
		self.rows = {}
		self.categories:Clear()
		self.content:SetVisible(true)

		if (IsValid(self.toolsPage)) then self.toolsPage:SetVisible(false) end

		self.queue = {{type = "note", text = L(tab == "props" and "entHammerNoProps" or "entToolsNone")}}
		self.current = nil

		for _, other in pairs(self.pages) do
			if (IsValid(other)) then other:SetVisible(false) end
		end

		self.layout = self:NewLayout()

		return
	end

	-- (scrolled where it was when the menu was closed on it)
	if (remembered and remembered.tab == tab and PageKey(start.info) == remembered.key and not self.current) then
		self.restoreScroll = remembered.scroll
	end

	self:SelectCategory(start, true)
end

-- A category of the list on the left: kept as data, the rows are made from the
-- list (RenderRows) so a folded category can leave out what is under it.
function PANEL:AddCategoryRow(info, depth)
	local entry = {info = info, depth = depth, foldKey = PageKey(info)}

	self.entries[#self.entries + 1] = entry

	return entry
end

-- Makes the rows of the categories shown: all but what is under a folded one.
function PANEL:RenderRows()
	local scroll = self.categories:GetVBar():GetScroll()
	local entries = self.entries
	local hideBelow

	self.categories:Clear()
	self.rows = {}

	for index, entry in ipairs(entries) do
		entry.hasChildren = entries[index + 1] ~= nil and entries[index + 1].depth > entry.depth

		if (not (hideBelow and entry.depth > hideBelow)) then
			hideBelow = nil

			self:AddRow(entry)

			if (entry.hasChildren and self:IsFolded(entry)) then hideBelow = entry.depth end
		end
	end

	self.categories:InvalidateLayout(true)
	self.categories:GetCanvas():InvalidateLayout(true)
	self.categories:GetVBar():SetScroll(scroll)
end

function PANEL:AddRow(entry)
	local info, depth = entry.info, entry.depth
	local row = self.categories:Add("DButton")

	row:Dock(TOP)
	row:SetTall(26)
	row:DockMargin(4 + depth * 14, 2, 4, 0)
	row:SetText("")

	row.entry = entry
	row.name = Localize(info.name)
	row.icon = GetMaterial(info.icon)

	row.Paint = function(button, width, height)
		local picked = Smooth(button, "pickedFraction", entry.selected and 1 or 0)
		local hovered = Smooth(button, "hoverFraction", button:IsHovered() and 1 or 0)

		if (hovered > 0.01) then
			PaintGradient(0, 0, width, height, ColorAlpha(ROW_HOVER, ROW_HOVER.a * hovered))
		end

		if (picked > 0.01) then
			PaintGradient(0, 0, width * (0.4 + 0.6 * picked), height, ColorAlpha(ix.config.Get("color"), 190 * picked))
		end

		surface.SetDrawColor(255, 255, 255, info.off and 90 or 255)
		surface.SetMaterial(button.icon)
		surface.DrawTexturedRect(6, height / 2 - 8, 16, 16)

		-- (what is turned off, shown to the administrators only)
		draw.SimpleText(info.off and (button.name .. " " .. L("entHammerOffTag")) or button.name, "ixBuildingFont", 30, height / 2,
			info.off and TEXT_OFF or TEXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

		-- (a category with others under it folds: the arrow on the right)
		if (entry.hasChildren) then
			surface.SetDrawColor(255, 255, 255, 200)
			surface.SetMaterial(GetMaterial(self:IsFolded(entry) and "icon16/bullet_arrow_down.png" or "icon16/bullet_arrow_up.png"))
			surface.DrawTexturedRect(width - 22, height / 2 - 8, 16, 16)
		end
	end

	row.DoClick = function(button)
		-- (the arrow folds it, the rest picks it)
		if (entry.hasChildren and (button:CursorPos()) >= button:GetWide() - 28) then
			self:ToggleFold(entry)

			return
		end

		self:SelectCategory(entry)
	end

	-- Right click: fold it, and for the administrators the category's menu.
	row.DoRightClick = function()
		self:OpenCategoryMenu(info, entry)
	end

	-- Administration mode: a category is dragged (by its row) to another place
	-- - above or below another (same level), onto another (it goes under it) or
	-- onto the empty space of the list (the top). A prop (or a tool, on the
	-- tools pages) dragged onto a category moves there.
	if (adminStore.InMode() and info.key) then
		row.dragKind = "category"
		row.catInfo = info
		row:Droppable("ixHammerItem")

		row:Receiver("ixHammerItem", function(receiver, panels, dropped, menuIndex, x, y)
			local height = receiver:GetTall()
			local zone = (y or height / 2) < height * 0.28 and "before" or ((y or 0) > height * 0.72 and "after" or "into")

			for _, dragged in ipairs(panels) do
				if (dragged.dragKind == "category") then
					if (not dropped) then
						-- (where it would go, drawn by the row)
						receiver.dropZone, receiver.dropAt = zone, SysTime()
					elseif (dragged.catInfo) then
						self:DropCategory(dragged.catInfo, info, zone)
					end
				elseif (dropped and dragged.catKey and dragged.catKey ~= info.key) then
					if (dragged.dragKind == "prop" and not info.tools and dragged.model) then
						Explain(adminStore.MoveModel(dragged.catKey, info.key, dragged.model))
					elseif (dragged.dragKind == "tool" and info.tools and dragged.toolName) then
						Explain(adminStore.MoveTool(dragged.catKey, info.key, dragged.toolName))
					end
				end
			end
		end)

		local paint = row.Paint

		row.Paint = function(button, width, height)
			paint(button, width, height)

			if (button.dropAt and SysTime() - button.dropAt < 0.15) then
				local color = ix.config.Get("color")

				if (button.dropZone == "into") then
					surface.SetDrawColor(color.r, color.g, color.b, 90)
					surface.DrawRect(0, 0, width, height)
				else
					surface.SetDrawColor(color.r, color.g, color.b, 255)
					surface.DrawRect(0, button.dropZone == "before" and 0 or height - 2, width, 2)
				end
			end
		end
	end

	self.rows[#self.rows + 1] = row

	return row
end

-- Whether a category is folded (what is under it not shown).
function PANEL:IsFolded(entry)
	return PLUGIN.hammerFolded ~= nil and PLUGIN.hammerFolded[entry.foldKey] == true
end

function PANEL:ToggleFold(entry)
	PLUGIN.hammerFolded = PLUGIN.hammerFolded or {}
	PLUGIN.hammerFolded[entry.foldKey] = not self:IsFolded(entry) or nil
	self:RenderRows()
end

-- Opens the categories above one, so it can be seen. Returns whether any was
-- folded.
function PANEL:Reveal(entry)
	local depth, changed = entry.depth, false

	for index = table.KeyFromValue(self.entries, entry) - 1, 1, -1 do
		local other = self.entries[index]

		if (other.depth < depth) then
			if (self:IsFolded(other)) then
				PLUGIN.hammerFolded[other.foldKey] = nil
				changed = true
			end

			depth = other.depth
		end
	end

	return changed
end

-- The siblings of a category of the list on the left (same parent, same kind),
-- in the order they show.
function PANEL:GetSiblings(info)
	local siblings = {}

	for _, entry in ipairs(self.entries) do
		local other = entry.info

		if (other.parentKey == info.parentKey and (other.tools or false) == (info.tools or false) and other.key) then
			siblings[#siblings + 1] = other
		end
	end

	return siblings
end

-- A category moved up or down among its siblings (-1, 1).
function PANEL:MoveCategory(info, delta)
	local keys, index = {}, nil

	for position, other in ipairs(self:GetSiblings(info)) do
		keys[#keys + 1] = other.key

		if (other.key == info.key) then index = position end
	end

	local target = index and index + delta

	if (not target or target < 1 or target > #keys) then return end

	keys[index], keys[target] = keys[target], keys[index]

	-- (every category, the administrators' or the spawn menu's, is put in place
	-- by the same list of keys)
	if (info.tools) then
		Explain(adminStore.SetToolNativeOrder(info.parentKey, keys))
	else
		Explain(adminStore.SetNativeOrder(info.parentKey, keys))
	end
end

-- The menu of a category (right click): fold it, and in the administration
-- mode everything to organise it: turn it off or on, rename it, move it, make
-- or delete categories. The spawn menu's own categories can't be deleted.
function PANEL:OpenCategoryMenu(info, row)
	local inMode = adminStore.InMode()

	-- (nothing to offer: no menu)
	if (not inMode and not (row and row.hasChildren)) then return end

	local menu = DermaMenu()

	if (row and row.hasChildren) then
		menu:AddOption(L(self:IsFolded(row) and "entHammerUnfold" or "entHammerFold"), function()
			self:ToggleFold(row)
		end):SetIcon(self:IsFolded(row) and "icon16/arrow_down.png" or "icon16/arrow_up.png")
	end

	if (inMode and info.key) then
		if (row and row.hasChildren) then menu:AddSpacer() end

		if (info.tools) then
			self:AddToolCategoryOptions(menu, info)
		else
			self:AddPropCategoryOptions(menu, info)
		end
	end

	menu:Open()
end

-- The options of a category of props, in the administration mode.
function PANEL:AddPropCategoryOptions(menu, info)
	menu:AddOption(L(info.off and "entAdminEnableCategory" or "entAdminDisableCategory"), function()
		local models = {}

		if (info.source) then
			for _, object in ipairs(NativeObjects(admin.GetConfig(), info.key, info.source)) do
				if (object.type == "model") then models[#models + 1] = object.model end
			end
		end

		Explain(adminStore.SetCategoryDisabled(info.key, not info.off, models))
	end):SetIcon(info.off and "icon16/accept.png" or "icon16/cross.png")

	menu:AddOption(L("entAdminRename"), function()
		Derma_StringRequest(L("entAdminRename"), L("entAdminNamePrompt"), Localize(info.name), function(text)
			if (info.custom) then
				Explain(adminStore.RenameCategory(info.path, text))
			else
				Explain(adminStore.RenameNative(info.key, text))
			end
		end)
	end):SetIcon("icon16/pencil.png")

	menu:AddOption(L("entAdminResetOrder"), function()
		Explain(adminStore.ResetModelOrder(info.key))
	end):SetIcon("icon16/arrow_undo.png")

	menu:AddOption(L("entAdminMoveUp"), function() self:MoveCategory(info, -1) end):SetIcon("icon16/arrow_up.png")
	menu:AddOption(L("entAdminMoveDown"), function() self:MoveCategory(info, 1) end):SetIcon("icon16/arrow_down.png")

	menu:AddSpacer()

	-- (the categories the administrators make: under the top, or under one of theirs)
	menu:AddOption(L("entAdminNew"), function() self:AskCategory("") end):SetIcon("icon16/folder_add.png")

	-- (under any category: a spawn menu one too)
	menu:AddOption(L("entAdminNewSub"), function() self:AskCategory(info.key) end):SetIcon("icon16/folder_go.png")

	if (info.custom) then

		menu:AddOption(L("entAdminIcon"), function()
			PLUGIN:AskIcon(info.icon, function(icon) Explain(adminStore.SetCategoryIcon(info.path, icon)) end)
		end):SetIcon("icon16/picture.png")

		menu:AddOption(L("entAdminDelete"), function()
			Derma_Query(L("entAdminDeleteAsk", info.path), L("entAdminDelete"), L("entAdminDelete"), function()
				Explain(adminStore.DeleteCategory(info.path))
			end, L("entAdminCancel"))
		end):SetIcon("icon16/folder_delete.png")
	end
end

-- Everything the administrators set for this page, taken back (after a
-- question): the props' or the tools'.
function PANEL:AskReset()
	local props = self.tab == "props"

	Derma_Query(L(props and "entAdminResetProps" or "entAdminResetTools"), L("entAdminReset"), L("entAdminReset"), function()
		if (props) then
			Explain(adminStore.ResetProps())
		else
			Explain(adminStore.ResetTools())

			-- (the limits of use set with the tools' menu: the server puts them back)
			net.Start("ixToolResetLimits")
			net.SendToServer()
		end
	end, L("entAdminCancel"))
end

-- A category of props made by the administrators, under `parentPath`.
function PANEL:AskCategory(parentPath)
	Derma_StringRequest(L("entAdminNew"), L("entAdminNamePrompt"), "", function(text)
		Explain(adminStore.AddCategory(parentPath, text))
	end)
end

-- The button under the list of categories: a new one at the top, of props or
-- of tools according to the page.
function PANEL:AskNewCategory()
	if (self.tab == "props") then
		self:AskCategory("")
	else
		Derma_StringRequest(L("entAdminNew"), L("entAdminNamePrompt"), "", function(text)
			Explain(adminStore.AddToolCategory("", text))
		end)
	end
end

-- The options of a category of tools, in the administration mode. The spawn
-- menu's categories (native ones) are only turned on or off, renamed and
-- ordered; the administrators' own can also be made under, given an icon and
-- deleted.
function PANEL:AddToolCategoryOptions(menu, info)
	local key = info.key

	menu:AddOption(L(info.off and "entAdminEnableCategory" or "entAdminDisableCategory"), function()
		if (info.native) then
			Explain(adminStore.SetToolNativeDisabled(key, not info.off))
		else
			Explain(adminStore.SetToolCategoryDisabled(key, not info.off))
		end
	end):SetIcon(info.off and "icon16/accept.png" or "icon16/cross.png")

	-- (every tool under it allowed or forbidden to the players, in one go)
	local names = PLUGIN:GetToolNames(info.toolPath)
	local allowed = false

	for _, name in ipairs(names) do
		if (admin.IsToolAllowed(name)) then allowed = true break end
	end

	if (#names > 0) then
		menu:AddOption(L(allowed and "entToolsForbidGroup" or "entToolsAllowGroup"), function()
			Explain(adminStore.SetToolsAllowed(names, not allowed))
		end):SetIcon(allowed and "icon16/lock.png" or "icon16/lock_open.png")
	end

	menu:AddOption(L("entAdminRename"), function()
		Derma_StringRequest(L("entAdminRename"), L("entAdminNamePrompt"), Localize(info.name), function(text)
			if (info.native) then
				Explain(adminStore.RenameToolNative(key, text))
			else
				Explain(adminStore.RenameToolCategory(key, text))
			end
		end)
	end):SetIcon("icon16/pencil.png")

	menu:AddOption(L("entAdminMoveUp"), function() self:MoveCategory(info, -1) end):SetIcon("icon16/arrow_up.png")
	menu:AddOption(L("entAdminMoveDown"), function() self:MoveCategory(info, 1) end):SetIcon("icon16/arrow_down.png")

	menu:AddSpacer()

	menu:AddOption(L("entAdminNew"), function() self:AskNewCategory() end):SetIcon("icon16/folder_add.png")

	-- (under any category: a spawn menu one too)
	menu:AddOption(L("entAdminNewSub"), function()
		Derma_StringRequest(L("entAdminNewSub"), L("entAdminNamePrompt"), "", function(text)
			Explain(adminStore.AddToolCategory(key, text))
		end)
	end):SetIcon("icon16/folder_go.png")

	if (info.custom) then

		menu:AddOption(L("entAdminIcon"), function()
			PLUGIN:AskIcon(info.icon, function(icon) Explain(adminStore.SetToolCategoryIcon(key, icon)) end)
		end):SetIcon("icon16/picture.png")

		menu:AddOption(L("entAdminDelete"), function()
			Derma_Query(L("entAdminDeleteAsk", key), L("entAdminDelete"), L("entAdminDelete"), function()
				Explain(adminStore.DeleteToolCategory(key))
			end, L("entAdminCancel"))
		end):SetIcon("icon16/folder_delete.png")
	end
end

-- The categories under a parent (same kind as `info`), in their order, except `info`.
function PANEL:GetChildrenOf(parentKey, info)
	local list = {}

	for _, entry in ipairs(self.entries) do
		local other = entry.info

		if (other.key and other.parentKey == parentKey and other.key ~= info.key and (other.tools or false) == (info.tools or false)) then
			list[#list + 1] = other
		end
	end

	return list
end

-- A category dropped: `target` is the row it was dropped on (nil: the empty
-- space of the list) and `zone` where on it - "before", "after" (a sibling of
-- it) or "into" (a child of it).
function PANEL:DropCategory(info, target, zone)
	if (target and target.key == info.key) then return end

	-- (not into what is under it)
	local byKey = {}

	for _, entry in ipairs(self.entries) do
		if (entry.info.key) then byKey[entry.info.key] = entry.info end
	end

	local function Under(key)
		local steps = 0

		while (key and key ~= "" and steps < 64) do
			if (key == info.key) then return true end

			key = byKey[key] and byKey[key].parentKey
			steps = steps + 1
		end

		return false
	end

	local parentKey, siblings, index

	if (not target) then
		-- (the top of the list: where the page's own first level is)
		parentKey = info.tools and (self.toolRoot or "") or ""
		siblings = self:GetChildrenOf(parentKey, info)
		index = #siblings + 1
	elseif (zone == "into") then
		parentKey = target.key
		siblings = self:GetChildrenOf(parentKey, info)
		index = #siblings + 1
	else
		parentKey = target.parentKey or ""
		siblings = self:GetChildrenOf(parentKey, info)
		index = #siblings + 1

		for position, other in ipairs(siblings) do
			if (other.key == target.key) then index = zone == "after" and position + 1 or position break end
		end
	end

	if (Under(parentKey)) then
		Explain(false, "cycle")

		return
	end

	local keys = {}

	for position, other in ipairs(siblings) do
		if (position == index) then keys[#keys + 1] = info.key end

		keys[#keys + 1] = other.key
	end

	if (index > #siblings) then keys[#keys + 1] = info.key end

	-- (the same for every category: where it is, and what comes before it)
	if (info.tools) then
		Explain(adminStore.SetToolNativeParent(info.key, parentKey, keys))
	else
		Explain(adminStore.SetNativeParent(info.key, parentKey, keys))
	end
end

function PANEL:SelectCategory(entry, render)
	PLUGIN.hammerTabKeys = PLUGIN.hammerTabKeys or {}
	PLUGIN.hammerTabKeys[self.tab] = PageKey(entry.info)

	local changed = self:Reveal(entry)

	for _, other in ipairs(self.entries) do
		other.selected = (other == entry)
	end

	if (changed or render) then self:RenderRows() end

	self:ShowCategory(entry.info)
end

-- Whether a prop is listed for the one looking: what is turned off is only
-- shown to the administrators.
local function Listed(model)
	return adminStore.InMode() or not admin.IsModelDisabled(model)
end

-- Lays out the props of one category: the models as spawn icons, the
-- headers some lists have as titles. Icons are made a few at a time (Think).
-- A page that was made completely is kept, and shown again as it is.
function PANEL:ShowCategory(info)
	-- The sizes first: the page on the left comes and goes with the tabs, and
	-- until the menu has been laid out the page is still as wide as it was. The
	-- headers and notes are as wide as the page, so a stale width left them
	-- short and a card sat beside them.
	self:InvalidateLayout(true)
	self.content:InvalidateLayout(true)

	self.current = info
	self.queue = {}
	self.fadeIndex = 0

	-- The page comes in: it fades up while its icons come one after another.
	self.content:Stop()
	self.content:SetAlpha(0)
	self.content:AlphaTo(255, 0.25, 0)

	-- (only the Duplications page has a menu on its background)
	self.content.OnMousePressed = nil
	self.content:GetCanvas().OnMousePressed = nil

	-- The tools have a page of their own, in place of the icons.
	if (IsValid(self.toolsPage)) then self.toolsPage:SetVisible(false) end

	self.content:SetVisible(not info.tools)

	if (info.tools) then
		for _, other in pairs(self.pages) do
			if (IsValid(other)) then other:SetVisible(false) end
		end

		self.layout = nil

		if (not IsValid(self.toolsPage)) then
			self.toolsPage = self:Add("ixHammerTools")
			self.toolsPage:Dock(FILL)
			self.toolsPage:DockMargin(8, 0, 0, 0)
		end

		self.toolsPage:SetVisible(true)
		self.toolsPage:SetNode(info.toolPath)

		return
	end

	local key = PageKey(info)
	local dynamic = info.home or info.dupes or info.stock or info.favorites or info.collections

	for _, other in pairs(self.pages) do
		if (IsValid(other)) then other:SetVisible(false) end
	end

	local kept = self.pages[key]

	if (IsValid(kept) and kept.complete and not dynamic) then
		self.layout = kept
		kept:SetVisible(true)
		self.content:InvalidateLayout(true)
		self.content:GetVBar():SetScroll(0)

		return
	end

	-- (a page left half made, or one that changes with time, starts again)
	if (IsValid(kept)) then kept:Remove() end

	self.layout = self:NewLayout()
	self.layout.cacheable = not dynamic
	self.layout.complete = false
	self.pages[key] = self.layout
	self.content:GetVBar():SetScroll(0)

	if (info.home) then
		self:BuildHome()

		return
	end

	if (info.dupes) then
		self:BuildDuplications()

		return
	end

	if (info.stock) then
		self:BuildStock()

		return
	end

	if (info.favorites or info.collections) then
		self:BuildSaved(info.collections)

		return
	end

	if (info.custom) then
		local node = admin.FindNode(admin.GetConfig(), info.path)

		for _, model in ipairs(node and node.models or {}) do
			if (Listed(model)) then
				self.queue[#self.queue + 1] = {type = "model", model = model, customPath = info.path, catKey = info.path}
			end
		end
	else
		-- (read from the spawn menu's own table, as it is now, with what the
		-- administrators changed in it)
		for _, object in ipairs(NativeObjects(admin.GetConfig(), info.key, info.source or info)) do
			if (object.type == "model") then
				if (Listed(object.model)) then
					-- (a copy: the spawn menu's own objects are not touched)
					local copy = {}

					for field, value in pairs(object) do copy[field] = value end

					copy.catKey = info.key
					self.queue[#self.queue + 1] = copy
				end
			else
				self.queue[#self.queue + 1] = object
			end
		end
	end

	-- In the administration mode, a right click on the page itself adds a prop to the category.
	local function Background(panel, code)
		if (code == MOUSE_RIGHT) then self:OpenPageMenu(info) end
	end

	if (adminStore.InMode() and info.key) then
		self.layout.OnMousePressed = Background
		self.content:GetCanvas().OnMousePressed = Background
		self.content.OnMousePressed = Background
	end

	if (#self.queue == 0) then
		self.queue[1] = {type = "note", text = L("entHammerNoProps")}
	end
end

-- The menu of the empty space of a category's page (administration mode): add a prop to it.
function PANEL:OpenPageMenu(info)
	if (not adminStore.InMode() or not info.key or self.tab ~= "props") then return end

	local menu = DermaMenu()

	menu:AddOption(L("entAdminAddProp"), function()
		self:AskAddProp(info.key, info.name)
	end):SetIcon("icon16/brick_add.png")

	menu:AddOption(L("entAdminResetOrder"), function()
		Explain(adminStore.ResetModelOrder(info.key))
	end):SetIcon("icon16/arrow_undo.png")

	menu:Open()
end

-- ---- the prop picker: a spawn menu on the right to put props in a category

-- Every model of the game (the spawn menu's ones, then what is on the disk: an
-- addon's, Workshop's, Steam's, Garry's Mod's) as a list, found little by little
-- so the game doesn't stop while the folders are read.
local function ModelIndex()
	local index = PLUGIN.hammerModelIndex

	if (index) then return index end

	index = {list = {}, set = {}, folders = {"models"}, done = false}
	PLUGIN.hammerModelIndex = index

	local function Add(model)
		model = admin.Normalize(model)

		if (model ~= "" and not index.set[model]) then
			index.set[model] = true
			index.list[#index.list + 1] = model
		end
	end

	for _, info in pairs(PropTable()) do
		for _, object in pairs(istable(info.contents) and info.contents or {}) do
			if (istable(object) and object.type == "model" and isstring(object.model)) then Add(object.model) end
		end
	end

	timer.Create("ixHammerModelIndex", 0, 0, function()
		for _ = 1, 24 do
			local folder = table.remove(index.folders)

			if (not folder) then
				index.done = true
				timer.Remove("ixHammerModelIndex")

				return
			end

			local files, folders = file.Find(folder .. "/*", "GAME")

			for _, name in ipairs(files) do
				if (string.sub(name, -4) == ".mdl") then Add(folder .. "/" .. name) end
			end

			for _, name in ipairs(folders) do index.folders[#index.folders + 1] = folder .. "/" .. name end
		end
	end)

	return index
end

-- Opens (or moves) the picker for a category: clicking a prop puts it in
-- `key` (a category of the administrators', or a spawn menu's one).
function PANEL:OpenPicker(key, title)
	if (IsValid(self.picker)) then self.picker:Remove() end

	local picker = self:Add("EditablePanel")

	picker:Dock(RIGHT)
	picker:DockMargin(8, 0, 0, 0)
	picker:SetWide(math.Clamp(self:GetWide() * 0.38, 300, 460))
	picker.Paint = function(panel, width, height)
		PaintList(width, height)
	end

	self.picker = picker

	local header = picker:Add("DPanel")

	header:Dock(TOP)
	header:SetTall(30)
	header:DockPadding(6, 4, 4, 4)
	header.Paint = nil

	local close = header:Add("DButton")

	close:Dock(RIGHT)
	close:SetWide(26)
	close:SetText("X")
	close.DoClick = function() picker:Remove() end

	local label = header:Add("DLabel")

	label:Dock(FILL)
	label:SetFont("DermaDefaultBold")
	label:SetTextColor(TEXT)
	label:SetText(L("entAdminPickerTitle", title or ""))

	local search = picker:Add("DTextEntry")

	search:Dock(TOP)
	search:DockMargin(6, 0, 6, 4)
	search:SetPlaceholderText(L("entAdminPickerSearch"))
	search:SetUpdateOnType(true)

	local status = picker:Add("DLabel")

	status:Dock(BOTTOM)
	status:DockMargin(8, 2, 8, 4)
	status:SetTextColor(TEXT_DIM)
	status:SetText("")

	local scroll = picker:Add("DScrollPanel")

	scroll:Dock(FILL)
	scroll:DockMargin(4, 0, 4, 0)

	local layout = scroll:Add("DIconLayout")

	layout:Dock(TOP)
	layout:SetSpaceX(4)
	layout:SetSpaceY(4)

	local index = ModelIndex()
	local results, shown, query = {}, 0, ""
	local inCategory = {}

	-- (what the category has already, marked)
	local function Refresh()
		inCategory = {}

		for _, models in ipairs({self:ModelsOf(key)}) do
			for _, model in ipairs(models) do inCategory[model] = true end
		end
	end

	local function Match()
		results = {}

		local words = {}

		for word in string.gmatch(string.lower(query), "[^%s]+") do words[#words + 1] = word end

		for _, model in ipairs(index.list) do
			local ok = true

			for _, word in ipairs(words) do
				if (not string.find(model, word, 1, true)) then ok = false break end
			end

			if (ok) then results[#results + 1] = model end
		end

		layout:Clear()
		shown = 0
		scroll:GetVBar():SetScroll(0)
		picker.matched = #index.list
	end

	local function AddMore(count)
		for _ = 1, count do
			shown = shown + 1

			local model = results[shown]

			if (not model) then shown = shown - 1 break end

			local icon = layout:Add("SpawnIcon")

			icon:SetSize(ICON_SIZE * 0.8, ICON_SIZE * 0.8)
			icon:SetModel(model)
			icon:SetTooltip(model)
			icon.model = model
			icon.DoClick = function(button)
				-- (not twice: the same prop in the category once)
				if (inCategory[model]) then return end

				local done, reason = adminStore.AddModel(key, model)

				if (done) then
					inCategory[model] = true
					surface.PlaySound("garrysmod/ui_click.wav")
				else
					Explain(done, reason)
				end
			end
			icon.DoRightClick = nil
			icon.PaintOver = function(button, width, height)
				if (inCategory[model]) then
					surface.SetDrawColor(0, 0, 0, 150)
					surface.DrawRect(0, 0, width, height)
					draw.SimpleTextOutlined("OK", "DermaDefaultBold", width / 2, height / 2, TEXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 1, PRICE_SHADOW)
				end
			end
		end

		layout:InvalidateLayout(true)
	end

	search.OnValueChange = function(_, value)
		query = value
		Match()
		AddMore(60)
	end

	-- More icons as the list is scrolled down; the folders read so far are
	-- looked at again until all are read.
	picker.Think = function(panel)
		if (not IsValid(layout)) then return end

		if (not index.done and panel.matched ~= #index.list) then
			Match()
			AddMore(60)
			status:SetText(L("entAdminPickerReading", #index.list))
		elseif (index.done and not panel.finished) then
			panel.finished = true
			Match()
			AddMore(60)
		end

		if (index.done) then status:SetText(L("entAdminPickerCount", #results)) end

		local bar = scroll:GetVBar()

		if (shown < #results and bar:GetScroll() + scroll:GetTall() * 2 > scroll:GetCanvas():GetTall()) then AddMore(30) end
	end

	Refresh()
	Match()
	AddMore(60)
	search:RequestFocus()

	self:InvalidateLayout(true)
end

-- The models a category lists (the spawn menu's, with the changes made, or one
-- of the administrators').
function PANEL:ModelsOf(key)
	local models = {}
	local config = admin.GetConfig()

	if (string.sub(key, 1, 1) == "@") then
		local props = PropTable()

		local function Find(list)
			for _, node in ipairs(list) do
				if (node.key == key) then return node end

				local found = Find(node.children)

				if (found) then return found end
			end
		end

		local node = Find(NativeTree(props, config))

		if (node) then
			for _, object in ipairs(NativeObjects(config, key, node.info)) do
				if (object.type == "model") then models[#models + 1] = admin.Normalize(object.model) end
			end
		end
	else
		local node = admin.FindNode(config, key)

		if (node) then
			for _, model in ipairs(node.models) do models[#models + 1] = model end
		end
	end

	return models
end

-- Opens the picker to put props in a category.
function PANEL:AskAddProp(key, name)
	self:OpenPicker(key, name or key)
end

-- The Home page, as a list of things to lay out (see AddObject): the props
-- placed lately on two rows, the duplications (with a card to make one), and
-- the tools used lately.
function PANEL:BuildHome()
	local store = PLUGIN.hammerStore
	local queue = self.queue
	local columns = math.max(1, math.floor((self.content:GetWide() - 20) / (ICON_SIZE + 4)))
	local shown = 0

	queue[#queue + 1] = {type = "stats"}
	queue[#queue + 1] = {type = "spacer", height = 18}
	queue[#queue + 1] = {type = "header", text = L("entHammerRecent")}

	for _, model in ipairs(store.GetRecents()) do
		if (shown >= columns * RECENT_ROWS) then break end

		if (Listed(model)) then
			shown = shown + 1
			queue[#queue + 1] = {type = "model", model = model}
		end
	end

	if (shown == 0) then
		queue[#queue + 1] = {type = "note", text = L("entHammerNoRecent")}
	end

	queue[#queue + 1] = {type = "spacer", height = 22}
	queue[#queue + 1] = {type = "header", text = L("entHammerRecentDupes")}

	for index, entry in ipairs(PLUGIN.dupeStore.GetAll()) do
		if (index > HOME_DUPES) then break end

		queue[#queue + 1] = {type = "dupe", entry = entry}
	end

	queue[#queue + 1] = {type = "dupecreate"}

	if (PLUGIN:HasToolsPage()) then
		queue[#queue + 1] = {type = "spacer", height = 22}
		queue[#queue + 1] = {type = "header", text = L("entHammerRecentTools")}

		local tools = 0

		for _, name in ipairs(store.GetRecentTools()) do
			local tool = PLUGIN:FindTool(name)

			if (tool) then
				tools = tools + 1
				queue[#queue + 1] = {type = "tool", tool = tool}
			end
		end

		if (tools == 0) then
			queue[#queue + 1] = {type = "note", text = L("entHammerNoRecentTools")}
		end
	end
end

-- The favorites, or the collections (named lists of props the player made).
function PANEL:BuildSaved(collections)
	local store = PLUGIN.hammerStore
	local queue = self.queue

	local function AddModels(models, collection)
		for _, model in ipairs(models) do
			if (Listed(model)) then
				queue[#queue + 1] = {type = "model", model = model, collection = collection}
			end
		end
	end

	if (not collections) then
		if (#store.GetFavorites() == 0) then
			queue[#queue + 1] = {type = "note", text = L("entHammerNoFavorites")}
		end

		AddModels(store.GetFavorites())

		return
	end

	if (#store.GetCollections() == 0) then
		queue[#queue + 1] = {type = "note", text = L("entHammerNoCollections")}
	end

	for _, collection in ipairs(store.GetCollections()) do
		queue[#queue + 1] = {
			type = "header", sub = true, collection = collection.name,
			text = ("%s (%d)"):format(collection.name, #collection.models)
		}

		if (#collection.models == 0) then
			queue[#queue + 1] = {type = "note", text = L("entHammerCollectionEmpty")}
		end

		AddModels(collection.models, collection.name)
	end
end

-- The stock page: the props the character bought and can place again, with
-- how many of each.
function PANEL:BuildStock()
	local queue = self.queue
	local stock = GetCharacter() and GetCharacter():GetData(ix.entityplacing.STOCK_KEY, nil)
	local models = {}

	for model, count in pairs(istable(stock) and stock or {}) do
		if (isstring(model) and tonumber(count) and tonumber(count) > 0) then
			models[#models + 1] = model
		end
	end

	table.sort(models)

	local shown = 0

	for _, model in ipairs(models) do
		if (Listed(model)) then
			shown = shown + 1
			queue[#queue + 1] = {type = "model", model = model}
		end
	end

	if (shown == 0) then
		queue[#queue + 1] = {type = "note", text = L("entInventoryEmpty")}
	end
end

-- The Duplication page: where we are (the folders above), a button to make
-- a duplication, the folders here, then the duplications in this folder.
function PANEL:BuildDuplications()
	local queue = self.queue
	local store = PLUGIN.dupeStore

	if (not store.FolderExists(self.dupeFolder)) then
		self.dupeFolder = ""
	end

	local folder = self.dupeFolder

	-- Right click on the page itself: make a folder (the only way to).
	local function Background(panel, code)
		if (code == MOUSE_RIGHT) then
			local menu = DermaMenu()

			menu:AddOption(L("entDupeFolderNew"), function() self:AskNewFolder() end):SetIcon("icon16/folder_add.png")
			menu:Open()
		end
	end

	self.layout.OnMousePressed = Background
	self.content:GetCanvas().OnMousePressed = Background
	self.content.OnMousePressed = Background

	if (folder ~= "") then
		queue[#queue + 1] = {type = "folder", up = true, path = store.ParentOf(folder), name = L("entDupeUp")}
	end

	for _, child in ipairs(store.GetChildFolders(folder)) do
		queue[#queue + 1] = {type = "folder", path = child.path, name = child.name, count = child.count}
	end

	local entries = store.GetInFolder(folder)

	if (#entries == 0 and #store.GetChildFolders(folder) == 0) then
		queue[#queue + 1] = {type = "note", text = L(folder == "" and "entDupeNone" or "entDupeFolderEmpty")}
	end

	for _, entry in ipairs(entries) do
		queue[#queue + 1] = {type = "dupe", entry = entry}
	end

	-- (the card to make one is the last, like on Home)
	queue[#queue + 1] = {type = "dupecreate"}
end

-- Opens a folder of the Duplication page.
function PANEL:OpenFolder(path)
	self.dupeFolder = PLUGIN.dupeStore.CleanFolder(path)
	self:ShowCategory(self.current)
end

-- Shows the page again after the favorites or collections changed (only
-- Home displays them), keeping its scroll.
function PANEL:Refresh()
	-- (the stars, the stock... on the pages kept are read again as they are painted)
	self.epoch = self.epoch + 1

	if (not self.current or not (self.current.home or self.current.dupes or self.current.favorites or self.current.collections)) then return end

	local scroll = self.content:GetVBar():GetScroll()

	self:ShowCategory(self.current)
	self.restoreScroll = scroll
end

-- The menu of a prop (right click): favorite or not, add to a collection
-- (an existing one, or a new one named on the spot), and, on a collection's
-- page, take it out of that collection.
function PANEL:OpenPropMenu(model, object)
	local store = PLUGIN.hammerStore
	local menu = DermaMenu()
	local favorite = store.IsFavorite(model)

	menu:AddOption(L(favorite and "entHammerRemoveFavorite" or "entHammerAddFavorite"), function()
		store.SetFavorite(model, not favorite)
		self:Refresh()
	end):SetIcon(favorite and "icon16/star_delete.png" or "icon16/star.png")

	local submenu, option = menu:AddSubMenu(L("entHammerAddToCollection"))

	option:SetIcon("icon16/folder_add.png")

	for _, collection in ipairs(store.GetCollections()) do
		local entry = submenu:AddOption(collection.name, function()
			store.AddToCollection(collection.name, model)
			self:Refresh()
		end)

		entry:SetIcon("icon16/folder.png")

		-- Already in it: nothing to add.
		if (store.IsInCollection(collection.name, model)) then
			entry:SetEnabled(false)
			entry:SetIcon("icon16/tick.png")
		end
	end

	if (#store.GetCollections() > 0) then
		submenu:AddSpacer()
	end

	submenu:AddOption(L("entHammerNewCollection"), function()
		Derma_StringRequest(L("entHammerCollectionName"), L("entHammerCollectionPrompt"), "", function(text)
			local collection = store.CreateCollection(text)

			if (collection) then
				store.AddToCollection(collection.name, model)
				self:Refresh()
			end
		end)
	end):SetIcon("icon16/add.png")

	if (object and object.collection) then
		menu:AddSpacer()
		menu:AddOption(L("entHammerRemoveFromCollection"), function()
			store.RemoveFromCollection(object.collection, model)
			self:Refresh()
		end):SetIcon("icon16/folder_delete.png")
	end

	-- Administration mode: turn the prop off for the players, and organise it:
	-- moved to another category, added to others, taken out of this one.
	if (adminStore.InMode()) then
		menu:AddSpacer()

		-- The price of this prop (empty: the automatic one again).
		menu:AddOption(L("entAdminPropPrice"), function()
			local own = admin.GetPropPrice(model)

			Derma_StringRequest(L("entAdminPropPrice"), L("entAdminPropPricePrompt", tostring(ix.entityplacing.GetPrice(model))),
				own ~= nil and tostring(own) or "", function(text)
					text = string.Trim(text or "")

					Explain(adminStore.SetPropPrice(model, text ~= "" and tonumber(text) or nil))
				end)
		end):SetIcon("icon16/money.png")

		local off = admin.IsModelDisabled(model)

		menu:AddOption(L(off and "entHammerEnableProp" or "entHammerDisableProp"), function()
			Explain(adminStore.SetModelDisabled(model, not off))
		end):SetIcon(off and "icon16/accept.png" or "icon16/cross.png")

		local current = object and object.catKey

		if (current) then
			self:AddCategoryPicker(menu, L("entAdminMoveTo"), "icon16/folder_go.png", current, function(key)
				Explain(adminStore.MoveModel(current, key, model))
			end)
		end

		self:AddCategoryPicker(menu, L("entHammerAddToHammerCategory"), "icon16/folder_star.png", nil, function(key)
			Explain(adminStore.AddModel(key, model))
		end, model)

		if (current) then
			menu:AddOption(L("entHammerRemoveFromHammerCategory"), function()
				Explain(adminStore.RemoveModel(current, model))
			end):SetIcon("icon16/folder_delete.png")
		end
	end

	menu:Open()
end

-- A submenu listing every category of props (the spawn menu's and the
-- administrators', each level a little further in): `callback(key)` gets the
-- one picked. `current` is left out (it is where the prop is); a prop already
-- in a category (`model` given) shows a tick there.
function PANEL:AddCategoryPicker(menu, title, icon, current, callback, model)
	local submenu, option = menu:AddSubMenu(title)

	option:SetIcon(icon)

	local config = admin.GetConfig()
	local normalized = model and admin.Normalize(model)

	local function Holds(key)
		if (not normalized) then return false end

		if (admin.IsNativeKey(key)) then
			local edit = config.nativeEdits and config.nativeEdits[key]

			for _, other in ipairs(edit and edit.add or {}) do
				if (other == normalized) then return true end
			end

			return false
		end

		local node = admin.FindNode(config, key)

		for _, other in ipairs(node and node.models or {}) do
			if (other == normalized) then return true end
		end

		return false
	end

	for _, category in ipairs(ListPropCategories()) do
		if (category.key ~= current) then
			local entry = submenu:AddOption(string.rep("    ", category.depth) .. category.name, function()
				callback(category.key)
			end)

			local holds = Holds(category.key)

			entry:SetIcon(holds and "icon16/tick.png" or (category.custom and "icon16/folder_star.png" or "icon16/folder.png"))
			entry:SetEnabled(not holds)
		end
	end
end

-- The menu of a collection's title (right click).
function PANEL:OpenCollectionMenu(name)
	local menu = DermaMenu()

	menu:AddOption(L("entHammerDeleteCollection"), function()
		PLUGIN.hammerStore.DeleteCollection(name)
		self:Refresh()
	end):SetIcon("icon16/folder_delete.png")

	menu:Open()
end

-- The menu of a duplication (right click): rename it, delete it.
function PANEL:OpenDuplicationMenu(entry)
	local menu = DermaMenu()

	menu:AddOption(L("entDupeRename"), function()
		Derma_StringRequest(L("entDupeRename"), L("entDupeName"), entry.name, function(text)
			if (PLUGIN.dupeStore.Rename(entry.id, text)) then
				self:Refresh()
			end
		end)
	end):SetIcon("icon16/pencil.png")

	-- Into a folder: the main list, any folder, or a new one.
	local store = PLUGIN.dupeStore
	local submenu, option = menu:AddSubMenu(L("entDupeMoveTo"))

	option:SetIcon("icon16/folder_go.png")

	local root = submenu:AddOption(L("entDupeRoot"), function()
		store.Move(entry.id, "")
		self:Refresh()
	end)

	root:SetIcon("icon16/house.png")
	root:SetEnabled(entry.folder ~= "")

	for _, path in ipairs(store.GetFolders()) do
		local depth = store.GetFolderDepth(path) - 1
		local item = submenu:AddOption(string.rep("    ", depth) .. string.match(path, "([^/]+)$"), function()
			store.Move(entry.id, path)
			self:Refresh()
		end)

		item:SetIcon("icon16/folder.png")
		item:SetEnabled(entry.folder ~= path)
	end

	submenu:AddSpacer()
	submenu:AddOption(L("entDupeFolderNew"), function()
		Derma_StringRequest(L("entDupeFolderNew"), L("entDupeFolderName"), "", function(text)
			local path, reason = store.CreateFolder(self.dupeFolder, text)

			if (path) then
				store.Move(entry.id, path)
				self:Refresh()
			else
				self:ExplainFolder(reason)
			end
		end)
	end):SetIcon("icon16/folder_add.png")

	menu:AddOption(L("entPlanExport"), function()
		PLUGIN:AskExportDuplication(entry)
	end):SetIcon("icon16/page_go.png")

	menu:AddOption(L("entDupeDelete"), function()
		PLUGIN.dupeStore.Delete(entry.id)
		self:Refresh()
	end):SetIcon("icon16/delete.png")

	menu:Open()
end

-- Why a folder couldn't be made or renamed.
function PANEL:ExplainFolder(reason)
	if (reason == "exists") then
		notification.AddLegacy(L("entDupeFolderExists"), NOTIFY_ERROR, 4)
	elseif (reason) then
		notification.AddLegacy(L("entAdminFailed"), NOTIFY_ERROR, 4)
	end
end

-- A new folder, where the Duplication page is.
function PANEL:AskNewFolder()
	Derma_StringRequest(L("entDupeFolderNew"), L("entDupeFolderName"), "", function(text)
		local path, reason = PLUGIN.dupeStore.CreateFolder(self.dupeFolder, text)

		if (path) then
			self:Refresh()
		else
			self:ExplainFolder(reason)
		end
	end)
end

-- The menu of a folder (right click): rename it, delete it.
function PANEL:OpenFolderMenu(path)
	local menu = DermaMenu()
	local store = PLUGIN.dupeStore

	menu:AddOption(L("entDupeFolderNew"), function()
		self:AskNewFolder()
	end):SetIcon("icon16/folder_add.png")

	menu:AddOption(L("entDupeFolderRename"), function()
		Derma_StringRequest(L("entDupeFolderRename"), L("entDupeFolderName"), string.match(path, "([^/]+)$"), function(text)
			local renamed, reason = store.RenameFolder(path, text)

			if (renamed) then
				-- (the page may be in the folder that was renamed)
				if (self.dupeFolder == path or string.sub(self.dupeFolder, 1, #path + 1) == path .. "/") then
					self.dupeFolder = renamed .. string.sub(self.dupeFolder, #path + 1)
				end

				self:Refresh()
			else
				self:ExplainFolder(reason)
			end
		end)
	end):SetIcon("icon16/pencil.png")

	menu:AddOption(L("entDupeFolderDelete"), function()
		Derma_Query(L("entDupeFolderDeleteAsk", path), L("entDupeFolderDelete"),
			L("entAdminDelete"), function()
				if (store.DeleteFolder(path)) then
					if (self.dupeFolder == path or string.sub(self.dupeFolder, 1, #path + 1) == path .. "/") then
						self.dupeFolder = store.ParentOf(path)
					end

					self:Refresh()
				end
			end,
			L("entAdminCancel"))
	end):SetIcon("icon16/folder_delete.png")

	menu:Open()
end

-- The selection mode of the hammer, to make a duplication.
function PANEL:StartSelection()
	local client = LocalPlayer()
	local weapon = IsValid(client) and client:GetActiveWeapon()

	self:Close()

	if (IsValid(weapon) and weapon.StartSelection) then
		-- A tool in hand is put away: the hammer is only the hammer again.
		if (weapon.InToolMode and weapon:InToolMode()) then
			PLUGIN:SelectTool("")
		end

		weapon:StartSelection()
	end
end

-- A duplication was picked: it's put on the grid like a prop.
function PANEL:ChooseDuplication(entry)
	local client = LocalPlayer()
	local weapon = IsValid(client) and client:GetActiveWeapon()

	if (IsValid(weapon) and weapon.StartDuplication) then
		weapon:StartDuplication(entry)
	end

	self:Close()
end

function PANEL:AddDuplicationCard(entry)
	local card = self.layout:Add("DButton")

	card:SetSize(DUPE_WIDTH, DUPE_HEIGHT)
	card:SetText(entry.name)
	card:SetContentAlignment(2)
	card:SetTooltip(L("entDupeProps", #entry.props))

	-- The price of all of it, when props cost money.
	local price = PriceText(ix.entityplacing.GetPlacingPrice({free = true, dupe = true, model = entry.props[1].model}, entry.props, GetCharacter()))

	if (price) then
		card:SetTooltip(L("entDupeProps", #entry.props) .. " (" .. price .. ")")
		card.PaintOver = OverlayPainter(price, nil, true)
	end

	local preview = card:Add("ixDuplicationPreview")

	preview:SetPos(4, 4)
	preview:SetSize(DUPE_WIDTH - 8, DUPE_HEIGHT - 34)
	preview.clip = self.content
	preview:SetDuplication(entry)

	card.DoClick = function()
		surface.PlaySound("ui/buttonclickrelease.wav")
		self:ChooseDuplication(entry)
	end

	card.DoRightClick = function()
		self:OpenDuplicationMenu(entry)
	end

	-- Dragged onto a folder (or onto a level of the path above) to put it there.
	card.entry = entry
	card:Droppable("ixDuplication")
end

-- Something that takes the duplications dropped on it into a folder.
function PANEL:ReceiveDuplications(target, path)
	target:Receiver("ixDuplication", function(receiver, panels, dropped)
		if (not dropped) then return end

		for _, dragged in ipairs(panels) do
			if (dragged.entry) then
				PLUGIN.dupeStore.Move(dragged.entry.id, path)
			end
		end

		self:Refresh()
	end)
end

-- What the character has placed against the limits, kept from the server's
-- last answer (see sv_hooks.lua).
net.Receive("ixBuildingUsage", function()
	PLUGIN.hammerUsage = {
		props = net.ReadUInt(16), propsMax = net.ReadUInt(16),
		entities = net.ReadUInt(16), entitiesMax = net.ReadUInt(16),
		shown = (PLUGIN.hammerUsage and PLUGIN.hammerUsage.shown) or {props = 0, entities = 0}
	}
end)

local WARNING_COLOR = Color(230, 180, 0)
local FULL_COLOR = Color(255, 100, 100)

-- One gauge: its name and "placed / limit" above a bar that fills (in the
-- interface's color, then yellow near the limit and red at it).
local function PaintGauge(x, y, width, label, count, max, fraction)
	local color = ix.config.Get("color")

	draw.SimpleText(label, "ixBuildingBoldFont", x, y, TEXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
	draw.SimpleText(count .. " / " .. max, "ixBuildingBoldFont", x + width, y, TEXT_DIM, TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP)

	local barY = y + 22
	local ratio = max > 0 and count / max or 0

	if (ratio >= 1) then color = FULL_COLOR elseif (ratio >= 0.8) then color = WARNING_COLOR end

	surface.SetDrawColor(0, 0, 0, 140)
	surface.DrawRect(x, barY, width, 10)
	surface.SetDrawColor(color)
	surface.DrawRect(x + 1, barY + 1, math.max((width - 2) * math.Clamp(fraction, 0, 1), 0), 8)
	surface.SetDrawColor(SLOT_OUTLINE)
	surface.DrawOutlinedRect(x, barY, width, 10)
end

function PANEL:AddStats(width)
	local panel = self.layout:Add("DPanel")

	panel:SetSize(width, 60)
	panel.fullWidth = true
	panel.nextAsk = 0

	panel.Think = function(this)
		-- (asked again every few seconds while the page is on show)
		if (CurTime() >= this.nextAsk) then
			this.nextAsk = CurTime() + 3

			net.Start("ixBuildingUsage")
			net.SendToServer()
		end
	end

	panel.Paint = function(this, w, h)
		PaintList(w, h)

		local usage = PLUGIN.hammerUsage

		if (not usage) then return end

		-- (the bars glide to their value)
		local shown = usage.shown
		local step = math.min(FrameTime() * 8, 1)

		shown.props = Lerp(step, shown.props, usage.props)
		shown.entities = Lerp(step, shown.entities, usage.entities)

		local gap, pad = 24, 12
		local half = (w - pad * 2 - gap) / 2

		PaintGauge(pad, 8, half, L("entStatsProps"), usage.props, usage.propsMax, shown.props / math.max(usage.propsMax, 1))
		PaintGauge(pad + half + gap, 8, half, L("entStatsEntities"), usage.entities, usage.entitiesMax, shown.entities / math.max(usage.entitiesMax, 1))
	end
end

function PANEL:AddObject(object)
	local width = math.max(self.content:GetWide() - 30, 100)

	-- Space between the sections of a page.
	if (object.type == "spacer") then
		local spacer = self.layout:Add("DPanel")

		spacer:SetSize(width, object.height or 16)
		spacer.fullWidth = true
		spacer.Paint = function() end

		return
	end

	-- The gauges at the top of Home.
	if (object.type == "stats") then
		self:AddStats(width)

		return
	end

	if (object.type == "dupe") then
		self:AddDuplicationCard(object.entry)

		return
	end

	-- A folder (or the way up): click to open it, drop duplications on it,
	-- right click to rename or delete it.
	if (object.type == "folder") then
		local card = self.layout:Add("DButton")

		card:SetSize(DUPE_WIDTH, DUPE_HEIGHT)
		card:SetText("")

		-- (as big as a duplication's card: the folder in the middle, its name below)
		card.Paint = function(button, w, h)
			PaintSlot(w, h, button:IsHovered())

			local size = 64

			surface.SetDrawColor(255, 255, 255, 255)
			surface.SetMaterial(GetMaterial(object.up and "icon16/arrow_up.png" or "icon16/folder.png"))
			surface.DrawTexturedRect(w / 2 - size / 2, (h - 34) / 2 - size / 2, size, size)
			draw.SimpleText(object.name, "DermaDefaultBold", w / 2, h - 28, TEXT, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

			if (object.count) then
				draw.SimpleText(L("entDupeFolderCount", object.count), "DermaDefault", w / 2, h - 12, TEXT_DIM, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
			end
		end

		card.DoClick = function()
			self:OpenFolder(object.path)
		end

		if (not object.up) then
			card.DoRightClick = function()
				self:OpenFolderMenu(object.path)
			end
		end

		self:ReceiveDuplications(card, object.path)

		return
	end

	if (object.type == "dupecreate" or object.type == "button") then
		local button = self.layout:Add("DButton")
		local isCard = object.type == "dupecreate"

		button:SetText(isCard and L("entDupeCreate") or object.text)
		button:SetImage("icon16/add.png")
		button:SetSize(isCard and DUPE_WIDTH or width, isCard and DUPE_HEIGHT or 32)
		button.fullWidth = not isCard
		button.DoClick = function()
			self:StartSelection()
		end

		return
	end

	-- A tool used lately: click to take it up.
	if (object.type == "tool") then
		local button = self.layout:Add("DButton")

		button:SetSize(180, 32)
		button:SetText(object.tool.text)
		button:SetImage("icon16/wrench.png")
		button.DoClick = function()
			surface.PlaySound("ui/buttonclickrelease.wav")
			PLUGIN:SelectTool(object.tool.name)
			self:Close()
		end

		return
	end

	if (object.type == "header" or object.type == "note") then
		local label = self.layout:Add("DLabel")
		local isNote = object.type == "note"

		label:SetFont((isNote or object.sub) and "DermaDefault" or "ixBuildingTitleFont")
		label:SetTextColor(isNote and TEXT_DIM or TEXT)
		label:SetText(Localize(object.text))
		label:SetSize(width, isNote and 24 or 34)
		label.fullWidth = true

		-- A collection's title: right click to delete it.
		if (object.collection) then
			label:SetMouseInputEnabled(true)
			label.DoRightClick = function()
				self:OpenCollectionMenu(object.collection)
			end
		end

		return
	end

	local model = object.model
	local icon = self.layout:Add("SpawnIcon")

	-- (one after another, a few frames apart: the ones made in the same frame
	-- come in a ripple)
	self.fadeIndex = (self.fadeIndex or 0) + 1
	icon:SetAlpha(0)
	icon:AlphaTo(255, 0.25, math.min(self.fadeIndex, 40) * 0.012)

	icon:SetSize(object.wide or ICON_SIZE, object.tall or ICON_SIZE)
	icon:SetModel(model, object.skin or 0, object.body ~= nil and string.Trim(tostring(object.body), "B") or nil)
	icon:SetTooltip(string.StripExtension(string.GetFileFromFilename(model)))

	-- What is shown over it (its price, the stock, the star, turned off) can
	-- change while the page is kept: it is read when painted, again after the
	-- menu was opened again or something changed (see RefreshIcon).
	icon.model = model
	icon.epoch = 0
	icon.PaintOver = function(panel, width, height)
		if (panel.epoch ~= self.epoch) then self:RefreshIcon(panel) end

		if (panel.off) then
			surface.SetDrawColor(OFF_SHADE)
			surface.DrawRect(0, 0, width, height)
			draw.SimpleTextOutlined("X", "DermaLarge", width / 2, height / 2, TEXT_OFF, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 1, PRICE_SHADOW)
		end

		if (panel.price) then
			draw.SimpleTextOutlined(panel.price, "DermaDefaultBold", width - 5, height - 4, PriceColor(),
				TEXT_ALIGN_RIGHT, TEXT_ALIGN_BOTTOM, 1, PRICE_SHADOW)
		end

		if (panel.stock) then
			draw.SimpleTextOutlined(panel.stock, "DermaDefaultBold", 5, 4, STOCK_COLOR, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP, 1, PRICE_SHADOW)
		end

		-- A star on the favorites, wherever they show up.
		if (panel.favorite) then
			surface.SetDrawColor(255, 255, 255, 255)
			surface.SetMaterial(GetMaterial("icon16/star.png"))
			surface.DrawTexturedRect(width - 18, 2, 16, 16)
		end
	end

	icon.DoClick = function()
		surface.PlaySound("ui/buttonclickrelease.wav")
		self:Choose(model)
	end

	icon.DoRightClick = function()
		self:OpenPropMenu(model, object)
	end

	-- Administration mode: a prop is dragged to another place of its page (it
	-- goes there) or onto another category on the left (it moves there).
	if (adminStore.InMode() and object.catKey) then
		icon.catKey = object.catKey
		icon.dragKind = "prop"
		icon:Droppable("ixHammerItem")

		icon:Receiver("ixHammerItem", function(receiver, panels, dropped)
			if (not dropped) then return end

			for _, dragged in ipairs(panels) do
				if (dragged ~= receiver and dragged.dragKind == "prop" and dragged.model) then
					if (dragged.catKey == receiver.catKey) then
						self:ReorderProp(receiver.catKey, dragged.model, receiver.model)
					else
						Explain(adminStore.MoveModel(dragged.catKey, receiver.catKey, dragged.model))
					end
				end
			end
		end)
	end
end

-- A prop of a category put just before another (the order is the page's: the
-- icons as they are laid out).
function PANEL:ReorderProp(key, model, before)
	if (#self.queue > 0) then return end

	local models = {}

	for _, child in ipairs(self.layout:GetChildren()) do
		if (child.model and child.catKey == key and child.model ~= model) then
			if (child.model == before) then models[#models + 1] = model end

			models[#models + 1] = child.model
		end
	end

	Explain(adminStore.SetModelOrder(key, models))
end

-- Reads what changes with time on a prop's icon: its price, how many are in
-- stock, whether it was paid for, whether it is a favorite or turned off.
function PANEL:RefreshIcon(icon)
	local model = icon.model
	local character = GetCharacter()
	local price = PriceText(ix.entityplacing.GetPrice(model, character))
	local count = ix.entityplacing.GetStock(character, model)
	local unlocked = ix.entityplacing.IsPaid() and ix.entityplacing.IsUnlocked(character, model)
	local tip = string.StripExtension(string.GetFileFromFilename(model))

	icon.epoch = self.epoch
	icon.price = price
	icon.stock = count > 0 and ("x" .. count) or nil
	icon.favorite = PLUGIN.hammerStore.IsFavorite(model)
	icon.off = adminStore.InMode() and admin.IsModelDisabled(model) or false

	if (price) then tip = tip .. " (" .. price .. ")" end
	if (count > 0) then tip = tip .. " - " .. L("entStockCount", count) end
	if (unlocked) then tip = tip .. " - " .. L("entUnlocked") end
	if (icon.off) then tip = tip .. " " .. L("entHammerOffTag") end

	icon:SetTooltip(tip)
end

-- A prop was picked: the server starts placing it, and the menu goes away.
function PANEL:Choose(model)
	PLUGIN.hammerStore.AddRecent(model)

	net.Start("ixHammerSelect")
		net.WriteString(model)
	net.SendToServer()

	self:Close()
end

-- Closing only hides the window (see the top of this file). The page
-- and how far it was scrolled are kept as they are, the pages that change with
-- time are dropped (their previews of duplications are models).
function PANEL:Close()
	if (self.closing) then return end

	if (self.current) then
		PLUGIN.hammerMenuState = {
			key = PageKey(self.current), tab = self.tab, scroll = self.content:GetVBar():GetScroll(), folder = self.dupeFolder
		}
	end

	self.closing = true

	if (IsValid(self.picker)) then self.picker:Remove() end

	-- (the administration mode is for the time the menu is open)
	if (PLUGIN.hammerAdminMode) then PLUGIN.hammerAdminMode = nil end

	for key, layout in pairs(self.pages) do
		if (IsValid(layout) and not layout.cacheable) then
			layout:Remove()
			self.pages[key] = nil
		end
	end

	-- (it fades out, then it is hidden: unless it was opened again meanwhile)
	self:Stop()
	self:AlphaTo(0, 0.15, 0, function()
		if (IsValid(self) and self.closing) then self:SetVisible(false) end
	end)
end

function PANEL:Think()
	local client = LocalPlayer()
	local weapon = IsValid(client) and client:GetActiveWeapon()

	-- Dead, or the hammer put away: nothing to choose for any more.
	if (not IsValid(client) or not client:Alive() or not IsValid(weapon) or weapon:GetClass() ~= "ix_hammer") then
		self:Close()
		return
	end

	for _ = 1, ICONS_PER_FRAME do
		local object = table.remove(self.queue, 1)

		if (not object) then break end

		self:AddObject(object)
	end

	-- A page that is made completely is kept.
	if (#self.queue == 0 and IsValid(self.layout) and not self.layout.complete) then
		self.layout.complete = self.layout.cacheable == true
	end

	-- After a refresh: back to where the page was scrolled to.
	if (self.restoreScroll and #self.queue == 0) then
		self.content:InvalidateLayout(true)
		self.content:GetVBar():SetScroll(self.restoreScroll)
		self.restoreScroll = nil
	end
end

-- Escape, or C again, closes it.
function PANEL:OnKeyCodePressed(key)
	if (key == KEY_ESCAPE) then
		gui.HideGameUI()
		self:Close()

		return
	end

	local bound = input.LookupBinding("+menu_context")

	if (bound and key == input.GetKeyCode(bound)) then
		self:Close()
	end
end

vgui.Register("ixHammerMenu", PANEL, "EditablePanel")

-- Whether the menu is on screen (it is kept, hidden, when closed).
function PLUGIN:IsHammerMenuOpen()
	return IsValid(self.hammerMenu) and self.hammerMenu:IsVisible() and not self.hammerMenu.closing and not self.hammerMenu.warming
end

-- Opens the menu, or closes it if it's already open. It is made the first
-- time and shown again after that.
function PLUGIN:ToggleHammerMenu()
	if (IsValid(self.hammerMenu) and self.hammerMenu.layoutVersion ~= MENU_VERSION) then
		self.hammerMenu:Remove()
	end

	if (IsValid(self.hammerMenu)) then
		if (self.hammerMenu:IsVisible() and not self.hammerMenu.closing and not self.hammerMenu.warming) then
			self.hammerMenu:Close()
		else
			self.hammerMenu:Open()
		end

		return
	end

	self.hammerMenu = vgui.Create("ixHammerMenu")
	self.hammerMenu:PlayIn()
end

-- The first time the menu opens, its icons are loaded from disk and the game
-- freezes for a moment. So the menu is made once the hammer is first taken
-- out - Home, with everything on it, laid out and painted - nearly invisible
-- and without input, and put away after a couple of seconds. Opened for real
-- it is already warm.
function PLUGIN:WarmHammerMenu()
	if (IsValid(self.hammerMenu)) then return end

	self.hammerWarming = true

	local menu = vgui.Create("ixHammerMenu")

	self.hammerWarming = false
	self.hammerMenu = menu

	menu.warming = true
	menu:SetAlpha(1)
	menu:SetMouseInputEnabled(false)
	menu:SetKeyboardInputEnabled(false)

	timer.Simple(2.5, function()
		if (IsValid(menu) and menu.warming) then
			menu.warming = nil
			menu.closing = true
			menu:SetVisible(false)
		end
	end)
end

hook.Add("Think", "ixHammerMenuWarm", function()
	local client = LocalPlayer()

	if (not IsValid(client) or not client:Alive() or not client:GetCharacter()) then return end

	local weapon = client:GetActiveWeapon()

	if (IsValid(weapon) and weapon:GetClass() == "ix_hammer") then
		PLUGIN:WarmHammerMenu()
		hook.Remove("Think", "ixHammerMenuWarm")
	end
end)

-- C with the hammer in hand opens this menu instead of the context menu.
function PLUGIN:ContextMenuOpen()
	local client = LocalPlayer()
	local weapon = IsValid(client) and client:GetActiveWeapon()

	if (not IsValid(weapon) or weapon:GetClass() ~= "ix_hammer" or not client:Alive() or not client:GetCharacter()) then return end

	-- Selecting props for a duplication: C saves them.
	if (weapon.SelectMode) then
		self:OpenDuplicationSave(weapon)

		return false
	end

	self:ToggleHammerMenu()

	return false
end
