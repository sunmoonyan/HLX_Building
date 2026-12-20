local PLUGIN = PLUGIN

-- The hammer's tools, the client's side (see sh_toolgun.lua): the Tools page
-- of the hammer's menu, and the grid the tools aim at.
--
-- The page lists the tools the way the spawn menu's Tools tab does: they are
-- read from spawnmenu.GetTools(), the table every addon adds its tools to
-- (Wiremod's included), and the options of a tool are the control panel the
-- tool itself builds. Players only see the tools administrators allowed;
-- administrators see all of them, with a box to allow each one (and buttons
-- to allow or forbid a whole group).

local tg = ix.entityplacing.toolgun
local admin = ix.entityplacing.admin
local adminStore = PLUGIN.hammerAdmin

local LIST_BACKGROUND = Color(0, 0, 0, 70)
local HEADER_BACKGROUND = Color(255, 255, 255, 14)
local ROW_HOVER = Color(255, 255, 255, 16)
local TEXT = Color(235, 237, 242)
local TEXT_DIM = Color(160, 165, 175)
local TEXT_OFF = Color(235, 120, 110)

local StyleControls

net.Receive("ixToolLimit", function()
	local tool, limit = net.ReadString(), net.ReadString()

	tg.limitOf[tool] = limit
end)

-- How many of a limit a player can have, for the ones this client has no console
-- variable for (see tg.GetUsage).
net.Receive("ixToolMaxes", function()
	tg.remoteMax = net.ReadTable()
end)

local function Report(done, reason)
	if (not done and reason) then adminStore.Explain(reason) end

	return done
end

local function Phrase(text)
	text = tostring(text or "")

	if (text:sub(1, 1) == "#") then text = text:sub(2) end

	return language.GetPhrase(text)
end

-- The tools of the toolgun, in groups: {{label = "...", tools = {{name =
-- "wire_button", text = "Button", item = <the spawn menu's entry>}, ...}}, ...}
-- Everything, whoever is looking (what is shown is decided by the page).
function PLUGIN:GetToolGroups()
	local tabs = spawnmenu.GetTools()

	-- The tools are made when the spawn menu is built; if that hasn't
	-- happened, the hooks that fill them in are run now.
	if (not istable(tabs) or #tabs == 0) then
		for _, name in ipairs({"AddGamemodeToolMenuTabs", "AddToolMenuTabs", "AddGamemodeToolMenuCategories", "AddToolMenuCategories", "PopulateToolMenu"}) do
			hook.Run(name)
		end

		tabs = spawnmenu.GetTools()
	end

	local groups = {}

	for _, tab in ipairs(istable(tabs) and tabs or {}) do
		for _, category in ipairs(istable(tab.Items) and tab.Items or {}) do
			local tools = {}

			for _, item in ipairs(category) do
				if (istable(item) and isstring(item.ItemName) and isstring(item.Command) and string.StartWith(item.Command, "gmod_tool ")
					and admin.CleanTool(item.ItemName)) then
					tools[#tools + 1] = {name = item.ItemName, text = Phrase(item.Text or item.ItemName), item = item}
				end
			end

			if (#tools > 0) then
				-- (the sandbox's own tab is the first, "Main": its groups need no tab name)
				local label = Phrase(category.Text or category.ItemName)
				local main = tab.Name == "AAAAAAA_Main" or not isstring(tab.Label)

				if (not main) then
					label = Phrase(tab.Label) .. " - " .. label
				end

				table.sort(tools, function(a, b) return a.text:lower() < b.text:lower() end)

				-- (`tab` and `category`: the two levels the page shows by default)
				groups[#groups + 1] = {label = label, tools = tools, tabKey = tab.Name, category = Phrase(category.Text or category.ItemName),
					wire = string.find(string.lower(tostring(tab.Name)), "^wire") ~= nil or string.find(string.lower(Phrase(tab.Label or "")), "^wire") ~= nil,
					tab = main and L("entToolsMainTab") or Phrase(tab.Label)}
			end
		end
	end

	return groups
end

-- The tools in a tree of categories, for the page: {{label = "Wire", path =
-- "@Wire", key = "@Wire", native = true, off = false, tools = {...}, children =
-- {...}}, ...}. First the spawn menu's own sorting, a category per tab (the
-- sandbox's tools, Wiremod's...) with the tab's categories under it, as the
-- administrators changed it (renamed, ordered, turned off, tools put in or
-- taken out); then the categories the administrators made (path and key are
-- the same, no "@"). Nothing the administrators do removes the spawn menu's
-- categories: they are turned off, at most. A tool can be in many categories.
function PLUGIN:GetToolTree()
	local groups = self:GetToolGroups()
	local config = admin.GetConfig()
	local natives, byName = config.toolNative or {}, {}

	for _, group in ipairs(groups) do
		for _, tool in ipairs(group.tools) do byName[tool.name] = tool end
	end

	local function ToolKey(tool) return tool.name end

	-- The tools of a spawn menu category with the changes made to it.
	local function EditedTools(edit, base)
		if (not edit) then return base end

		-- (a tool is never taken out of a spawn menu category: an old
		-- `remove` is ignored)
		local present, tools = {}, {}

		for _, tool in ipairs(base) do
			present[tool.name] = true
			tools[#tools + 1] = tool
		end

		for _, name in ipairs(edit.add) do
			if (byName[name] and not present[name]) then
				present[name] = true
				tools[#tools + 1] = byName[name]
			end
		end

		return admin.ApplyOrder(tools, edit.order, ToolKey)
	end

	-- (every category of the spawn menu, the tabs and the categories in them,
	-- as a tree where the administrators put them)
	local nodes, byTab = {}, {}

	for _, group in ipairs(groups) do
		local top = byTab[group.tabKey]

		if (not top) then
			top = {label = group.tab, path = "@" .. group.tab, tools = {}, wire = group.wire, native = true, defaultParent = ""}
			byTab[group.tabKey] = top
			nodes[#nodes + 1] = top
		end

		nodes[#nodes + 1] = {
			label = group.category, path = top.path .. "/" .. group.category, tools = group.tools, native = true, defaultParent = top.path
		}
	end

	-- The administrators' own categories are in the same list: each can be put
	-- anywhere, under a spawn menu category or above them (where nothing was set
	-- they come after the spawn menu's, as before).
	local function AddCustom(list, parentPath)
		for _, node in ipairs(list) do
			local path = parentPath == "" and node.name or (parentPath .. "/" .. node.name)
			local tools = {}

			for _, name in ipairs(node.tools) do
				if (byName[name]) then tools[#tools + 1] = byName[name] end
			end

			nodes[#nodes + 1] = {
				label = node.name, path = path, tools = tools, custom = true, icon = node.icon, disabled = node.disabled == true,
				defaultParent = parentPath
			}

			AddCustom(node.children, path)
		end
	end

	AddCustom(config.toolCategories or {}, "")

	for _, node in ipairs(nodes) do node.key = node.path end

	local tree = admin.BuildNativeTree(nodes, config.toolNativeParent, config.toolNativeOrder)

	local function Decorate(list, depth, parentOff)
		for _, node in ipairs(list) do
			local edit = not node.custom and natives[node.path] or nil
			local own = edit and edit.disabled

			if (node.custom) then own = node.disabled end

			-- (a config from before the spawn menu's categories were kept apart:
			-- the top ones are off until turned on)
			if (own == nil) then own = not node.custom and depth == 0 and config.legacyTools == true end

			node.off = parentOff or own
			node.label = edit and edit.name or node.label
			node.tools = EditedTools(edit, node.tools)
			Decorate(node.children, depth + 1, node.off)
		end
	end

	Decorate(tree, 0, false)

	return tree
end

-- Whether this tool is switched on on the server (toolmode_allow_<tool>).
local function ToolEnabled(name)
	local cvar = GetConVar("toolmode_allow_" .. name)

	return not cvar or cvar:GetBool()
end

-- Whether the tool is shown to the one looking, and can be used.
local function Visible(name)
	return adminStore.InMode() or (admin.IsToolAllowed(name) and ToolEnabled(name))
end

-- Whether the Tools page is worth showing: the toolgun in the menu is on,
-- and there is a tool to pick.
function PLUGIN:HasToolsPage()
	if (not ix.config.Get("buildingToolgun", true)) then return false end

	if (adminStore.InMode()) then return true end

	return #(admin.GetConfig().tools or {}) > 0
end

-- The tree of the tools as the one looking sees it: only the tools they can
-- use and the categories that are on, the categories with nothing in them
-- left out. In the administration mode, everything.
function PLUGIN:GetVisibleToolTree()
	local inMode = adminStore.InMode()

	local function Filter(nodes)
		local out = {}

		for _, node in ipairs(nodes) do
			if (inMode or not node.off) then
				local tools = {}

				for _, tool in ipairs(node.tools) do
					if (Visible(tool.name)) then tools[#tools + 1] = tool end
				end

				local children = Filter(node.children)

				if (inMode or #tools > 0 or #children > 0) then
					local copy = {}

					for field, value in pairs(node) do copy[field] = value end

					copy.tools, copy.children = tools, children
					out[#out + 1] = copy
				end
			end
		end

		return out
	end

	return Filter(self:GetToolTree())
end

-- The names of the tools under a category of the tree (its sub-categories'
-- too), whoever is looking.
function PLUGIN:GetToolNames(path)
	local names = {}

	local function Find(nodes)
		for _, node in ipairs(nodes) do
			if (node.path == path) then return node end

			local found = Find(node.children)

			if (found) then return found end
		end
	end

	local function Collect(node)
		for _, tool in ipairs(node.tools) do names[#names + 1] = tool.name end

		for _, child in ipairs(node.children) do Collect(child) end
	end

	local node = Find(self:GetToolTree())

	if (node) then Collect(node) end

	return names
end

-- The entry of a tool (its text...) if the one looking can use it.
function PLUGIN:FindTool(name)
	for _, group in ipairs(self:GetToolGroups()) do
		for _, tool in ipairs(group.tools) do
			if (tool.name == name and Visible(name)) then return tool end
		end
	end
end

-- The tree of the tools the one looking sees, in two: the sandbox's tools,
-- and Wiremod's (a top category named "Wire..."). Each is a list of nodes.
function PLUGIN:SplitToolTree()
	local normal, wire = {}, {}

	for _, node in ipairs(self:GetVisibleToolTree()) do
		if (node.wire or string.find(string.lower(node.label), "^wire")) then
			wire[#wire + 1] = node
		else
			normal[#normal + 1] = node
		end
	end

	return normal, wire
end

-- Asks the server to put the hammer in tool mode, with this tool ("" puts it
-- back to placing props).
function PLUGIN:SelectTool(name)
	self.lastTool = name ~= "" and name or self.lastTool

	if (name ~= "") then self.hammerStore.AddRecentTool(name) end

	net.Start("ixToolSelect")
		net.WriteString(name)
	net.SendToServer()
end

-- ---------------------------------------------------------------------------
-- The page: the tools of one category of the menu's list (the categories are
-- rows of the hammer menu, like the props' - see cl_hammer.lua), and the
-- options of the tool picked.

-- What the sorting of the tools looks like in the settings (to know when the
-- list has to be made again).
local function TreeSignature()
	local config = admin.GetConfig()

	return util.TableToJSON({
		config.toolCategories or {}, config.toolPrices or {}, config.toolNative or {}, config.toolNativeOrder or {}, config.toolNativeParent or {},
		config.legacyTools or false, adminStore.InMode()
	})
end

-- Light texts on what the tools build (labels, buttons, boxes, fields), so it
-- reads on the dark panel. Each panel is done once.
StyleControls = function(panel)
	for _, child in ipairs(panel:GetChildren()) do
		if (IsValid(child) and not child.ixStyled) then
			child.ixStyled = true

			if (child:GetClassName() == "TextEntry" or child.ClassName == "DTextEntry") then
				child:SetTextColor(TEXT)
				child:SetCursorColor(TEXT)
				child:SetHighlightColor(ColorAlpha(ix.config.Get("color"), 160))
				child.Paint = function(entry, width, height)
					draw.RoundedBox(3, 0, 0, width, height, Color(0, 0, 0, 120))
					entry:DrawTextEntryText(TEXT, ColorAlpha(ix.config.Get("color"), 160), TEXT)
				end
			elseif (child.SetTextStyleColor and child.SetFGColor) then
				-- (labels, buttons, check boxes...: the skin picks their color each time it is applied)
				child.UpdateColours = function(label)
					label:SetTextStyleColor(TEXT)
				end

				child:SetTextStyleColor(TEXT)
				child:SetFGColor(TEXT)

				if (child.SetDark) then child:SetDark(false) end
			end
		end

		if (IsValid(child)) then StyleControls(child) end
	end
end

local PANEL = {}

function PANEL:Init()
	self.rows = {}

	self.left = self:Add("DPanel")
	self.left:Dock(LEFT)
	self.left:SetWide(270)
	self.left.Paint = function(panel, width, height)
		draw.RoundedBox(4, 0, 0, width, height, LIST_BACKGROUND)
	end

	self.search = self.left:Add("DTextEntry")
	self.search:Dock(TOP)
	self.search:DockMargin(4, 4, 4, 2)
	self.search:SetPlaceholderText(L("entToolsSearch"))
	self.search:SetUpdateOnType(true)
	self.search.OnValueChange = function()
		self:Populate()
	end

	self.list = self.left:Add("DScrollPanel")
	self.list:Dock(FILL)

	self.options = self:Add("DScrollPanel")
	self.options:Dock(FILL)
	self.options:DockMargin(8, 0, 0, 0)
	self.options.Paint = function(panel, width, height)
		draw.RoundedBox(4, 0, 0, width, height, LIST_BACKGROUND)
	end

	-- The tools' controls are made for the spawn menu's light panels: their
	-- texts are painted dark. They are given light ones, now and as the tool
	-- adds more (some fill their panel later).
	self.options.nextStyle = 0
	self.options.Think = function(panel)
		if (CurTime() < panel.nextStyle) then return end

		panel.nextStyle = CurTime() + 0.4
		StyleControls(panel:GetCanvas())
	end

	-- The tool the hammer is in tool mode with, or the last one picked.
	local current = tg.GetActiveMode(LocalPlayer())

	self.selected = current ~= "" and current or PLUGIN.lastTool

	adminStore.Listen("tools", function()
		if (IsValid(self)) then self:OnConfigChanged() end
	end)
end

function PANEL:OnRemove()
	adminStore.Listen("tools", nil)
end

-- Shows the tools of a category (its path in the tree).
function PANEL:SetNode(path)
	self.nodePath = path
	self:Populate()
end

-- The administrators' settings changed.
function PANEL:OnConfigChanged()
	-- (the sorting or the prices changed: the list is made again)
	if (self.signature ~= TreeSignature() or not adminStore.InMode()) then
		self:Populate()
	else
		for _, row in ipairs(self.rows) do
			if (IsValid(row.check)) then row.check:SetChecked(admin.IsToolAllowed(row.entry.name)) end
		end
	end
end

-- Every tool under a node of the tree (its sub-categories' too).
local function CollectTools(node, list)
	list = list or {}

	for _, tool in ipairs(node.tools) do list[#list + 1] = tool end

	for _, child in ipairs(node.children) do CollectTools(child, list) end

	return list
end

local function FindNode(nodes, path)
	for _, node in ipairs(nodes) do
		if (node.path == path) then return node end

		local found = FindNode(node.children, path)

		if (found) then return found end
	end
end

-- The title of the list: the category's name, and for the administrators
-- buttons to allow or forbid everything in it.
function PANEL:AddHeader(label, tools)
	local header = self.list:Add("DPanel")

	header:Dock(TOP)
	header:DockMargin(4, 4, 4, 0)
	header:SetTall(26)
	header.Paint = function(panel, width, height)
		draw.RoundedBox(4, 0, 0, width, height, HEADER_BACKGROUND)
		draw.SimpleText(label, "DermaDefaultBold", 8, height / 2, TEXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
	end

	if (adminStore.InMode() and #tools > 0) then
		local names = {}

		for _, tool in ipairs(tools) do names[#names + 1] = tool.name end

		local function Button(icon, tip, allowed)
			local button = header:Add("DButton")

			button:Dock(RIGHT)
			button:SetWide(24)
			button:SetText("")
			button:SetImage(icon)
			button:SetTooltip(tip)
			button.Paint = function() end
			button.DoClick = function()
				local done, reason = adminStore.SetToolsAllowed(names, allowed)

				if (not done and reason) then adminStore.Explain(reason) end
			end
		end

		Button("icon16/cross.png", L("entToolsForbidGroup"), false)
		Button("icon16/tick.png", L("entToolsAllowGroup"), true)
	end
end

function PANEL:AddTool(entry)
	local row = self.list:Add("DButton")

	row:Dock(TOP)
	row:DockMargin(8, 2, 4, 0)
	row:SetTall(26)
	row:SetText("")
	row.entry = entry

	local isAdmin = adminStore.InMode()

	row.Paint = function(button, width, height)
		-- (the tool the hammer works as now)
		local picked = tg.GetActiveMode(LocalPlayer()) == entry.name

		if (picked) then
			draw.RoundedBox(4, 0, 0, width, height, ColorAlpha(ix.config.Get("color"), 110))
		elseif (button:IsHovered()) then
			draw.RoundedBox(4, 0, 0, width, height, ROW_HOVER)
		end

		-- (what the players can't use, shown to the administrators only)
		local off = isAdmin and (not admin.IsToolAllowed(entry.name) or not ToolEnabled(entry.name))

		-- What a use costs (when tools are paid), next to the name: "Rope (5$)".
		local price = tg.GetPrice(entry.name)
		local text = entry.text

		if (price > 0) then
			text = text .. " (" .. price .. (ix.currency and ix.currency.symbol or "$") .. ")"
		end

		draw.SimpleText(text, "DermaDefault", 8, height / 2, off and TEXT_OFF or TEXT, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

		-- What the player has placed with the tool, against its limit: "3/100"
		-- (only the number when there is no limit, nothing when the tool has
		-- none), in the color of the tool's name.
		local client = LocalPlayer()

		-- (looked up a few times a second, not on every frame)
		if ((button.nextUsage or 0) < SysTime()) then
			button.nextUsage = SysTime() + 0.25
			button.used, button.limit = tg.GetUsage(client, entry.name)
		end

		local used, limit = button.used, button.limit
		local right = isAdmin and width - 30 or width - 8

		if (used) then
			local count = limit >= 0 and (used .. "/" .. limit) or tostring(used)

			draw.SimpleText(count, "DermaDefault", right, height / 2, off and TEXT_OFF or TEXT, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
		end
	end

	row.DoClick = function()
		self:SelectTool(entry)
	end

	if (isAdmin) then
		local node = self.node

		row.DoRightClick = function()
			self:OpenToolMenu(entry, node)
		end

		-- A tool is dragged to another place of its category (it goes there),
		-- or onto another category on the left of the menu (it moves there).
		if (node and node.key) then
			row.catKey = node.key
			row.dragKind = "tool"
			row.toolName = entry.name
			row:Droppable("ixHammerItem")

			row:Receiver("ixHammerItem", function(receiver, panels, dropped)
				if (not dropped) then return end

				for _, dragged in ipairs(panels) do
					if (dragged ~= receiver and dragged.dragKind == "tool" and dragged.toolName) then
						if (dragged.catKey == receiver.catKey) then
							self:ReorderTool(receiver.catKey, dragged.toolName, receiver.toolName)
						else
							Report(adminStore.MoveTool(dragged.catKey, receiver.catKey, dragged.toolName))
						end
					end
				end
			end)
		end

		row.check = row:Add("DCheckBox")
		row.check:SetSize(16, 16)
		row.check:SetTooltip(L("entToolsAllowed"))
		row.check:SetChecked(admin.IsToolAllowed(entry.name))
		row.check.OnChange = function(_, value)
			local done, reason = adminStore.SetToolsAllowed(entry.name, value)

			if (not done and reason) then adminStore.Explain(reason) end
		end

		row.PerformLayout = function(button, width, height)
			button.check:SetPos(width - 22, (height - 16) / 2)
		end
	end

	self.rows[#self.rows + 1] = row

	return row
end

-- (Re)makes the list: the tools of the category, or the ones the search finds
-- in all of them.
function PANEL:Populate()
	self.list:Clear()
	self.rows = {}
	self.signature = TreeSignature()

	local tree = PLUGIN:GetVisibleToolTree()
	local text = string.lower(string.Trim(self.search:GetValue() or ""))
	local node = FindNode(tree, self.nodePath or "")
	local entries, label = {}, ""

	-- (the category being shown: what the administrators' menus work on)
	self.node = text == "" and node or nil

	if (text ~= "") then
		label = L("entToolsSearch")

		for _, tool in ipairs(CollectTools({tools = {}, children = tree})) do
			if (string.find(tool.text:lower(), text, 1, true) or string.find(tool.name:lower(), text, 1, true)) then
				entries[#entries + 1] = tool
			end
		end

		table.sort(entries, function(a, b) return a.text:lower() < b.text:lower() end)
	elseif (node) then
		label = node.label
		entries = node.tools
	end

	self:AddHeader(label, node and text == "" and CollectTools(node) or {})

	for _, tool in ipairs(entries) do
		self:AddTool(tool)
	end

	if (#entries == 0) then
		local note = self.list:Add("DLabel")

		note:Dock(TOP)
		note:DockMargin(8, 12, 8, 0)
		note:SetWrap(true)
		note:SetAutoStretchVertical(true)
		note:SetFont("DermaDefault")
		note:SetTextColor(TEXT_DIM)
		note:SetText(text == "" and node and #node.children > 0 and L("entToolsSubcategories") or L("entToolsNone"))
	end

	-- The tool in hand, or the last one picked, has its options shown.
	if (self.selected) then
		for _, tool in ipairs(CollectTools({tools = {}, children = tree})) do
			if (tool.name == self.selected) then
				self:ShowOptions(tool)

				return
			end
		end
	end

	self.options:Clear()
end

-- Picks a tool: the toolgun is given, set to it, and its options are shown.
function PANEL:SelectTool(entry)
	self.selected = entry.name

	if (Visible(entry.name)) then PLUGIN:SelectTool(entry.name) end

	self:ShowOptions(entry)
end

-- The options the tool builds for itself (the same function the spawn menu's
-- Tools tab calls), in a control panel of this page's own.
function PANEL:ShowOptions(entry)
	self.options:Clear()

	local title = self.options:Add("DLabel")

	title:Dock(TOP)
	title:DockMargin(8, 4, 8, 0)
	title:SetFont("DermaLarge")
	title:SetTextColor(TEXT)
	title:SetText(entry.text)
	title:SizeToContents()

	local description = Phrase("tool." .. entry.name .. ".desc")

	if (description ~= "tool." .. entry.name .. ".desc") then
		local label = self.options:Add("DLabel")

		label:Dock(TOP)
		label:DockMargin(8, 2, 8, 6)
		label:SetWrap(true)
		label:SetAutoStretchVertical(true)
		label:SetTextColor(TEXT_DIM)
		label:SetText(description)
	end

	local controls = self.options:Add("ControlPanel")

	controls:Dock(TOP)
	controls:DockMargin(4, 4, 4, 4)

	-- (what it builds is made light: see StyleControls)
	self.options.nextStyle = 0

	local ok, err = pcall(controls.FillViaTable, controls, {
		Text = entry.text, ControlPanelBuildFunction = entry.item.CPanelFunction
	})

	if (not ok) then
		ErrorNoHalt(("[building] the options of the tool %s: %s\n"):format(entry.name, tostring(err)))
	end
end

-- A tool of a category put just before another (the order is the list's).
function PANEL:ReorderTool(key, tool, before)
	local names = {}

	for _, row in ipairs(self.rows) do
		if (IsValid(row) and row.toolName and row.toolName ~= tool) then
			if (row.toolName == before) then names[#names + 1] = tool end

			names[#names + 1] = row.toolName
		end
	end

	Report(adminStore.SetToolOrder(key, names))
end

-- A submenu listing every category of tools (each level a little further in);
-- `callback(key)` gets the one picked. `current` is left out.
local function AddCategoryPicker(menu, title, icon, current, callback)
	local submenu, option = menu:AddSubMenu(title)

	option:SetIcon(icon)

	local function Add(nodes, depth)
		for _, node in ipairs(nodes) do
			if (node.key ~= current) then
				submenu:AddOption(string.rep("    ", depth) .. node.label, function()
					callback(node.key)
				end):SetIcon(node.custom and "icon16/folder_star.png" or "icon16/folder_wrench.png")
			end

			Add(node.children, depth + 1)
		end
	end

	Add(PLUGIN:GetToolTree(), 0)
end

-- The menu of a tool (right click), in the administration mode: allow or
-- forbid it to the players, its price, and where it is: moved to another
-- category, added to others as well, taken out of this one.
function PANEL:OpenToolMenu(entry, node)
	local menu = DermaMenu()
	local allowed = admin.IsToolAllowed(entry.name)

	menu:AddOption(L(allowed and "entToolsForbid" or "entToolsAllow"), function()
		Report(adminStore.SetToolsAllowed(entry.name, not allowed))
	end):SetIcon(allowed and "icon16/lock.png" or "icon16/lock_open.png")

	menu:AddOption(L("entAdminToolPrice"), function()
		local own = admin.GetToolPrice(entry.name)

		Derma_StringRequest(L("entAdminToolPrice"), L("entAdminToolPricePrompt", tostring(tg.GetPrice(entry.name))),
			own ~= nil and tostring(own) or "", function(text)
				text = string.Trim(text or "")

				-- (empty: the default price again)
				Report(adminStore.SetToolPrice(entry.name, text ~= "" and tonumber(text) or nil))
			end)
	end):SetIcon("icon16/money.png")

	-- The limit the tool's things count against (Wiremod's too), when it has one.
	local _, limitMax, limitName = tg.GetUsage(LocalPlayer(), entry.name)

	if (limitName) then
		menu:AddOption(L("entToolLimit"), function()
			Derma_StringRequest(L("entToolLimit"), L("entToolLimitPrompt", limitName), tostring(limitMax or -1), function(text)
				local value = tonumber(string.Trim(text or ""))

				if (not value) then return end

				net.Start("ixToolSetLimit")
					net.WriteString(limitName)
					net.WriteInt(math.Clamp(math.floor(value), -1, 100000), 20)
				net.SendToServer()

				-- (the new value asked for at once)
				tg.nextMaxAsk = 0
			end)
		end):SetIcon("icon16/chart_bar.png")
	end

	menu:AddSpacer()

	local key = node and node.key

	-- (a tool of a spawn menu category stays in it - it is turned off, not
	-- taken out - so it can only be put in other categories as well)
	if (key and not (node and node.native)) then
		AddCategoryPicker(menu, L("entAdminMoveTo"), "icon16/folder_go.png", key, function(target)
			Report(adminStore.MoveTool(key, target, entry.name))
		end)
	end

	AddCategoryPicker(menu, L("entAdminAlsoIn"), "icon16/folder_star.png", key, function(target)
		Report(adminStore.AddToolTo(target, entry.name))
	end)

	if (key and not (node and node.native)) then
		menu:AddOption(L("entAdminRemoveFromCategory"), function()
			Report(adminStore.RemoveToolFrom(key, entry.name))
		end):SetIcon("icon16/folder_delete.png")
	end

	menu:Open()
end

vgui.Register("ixHammerTools", PANEL, "EditablePanel")

-- ---------------------------------------------------------------------------
-- Some addons' windows (Wiremod's editors, say) are frames whose title was
-- taken out: Helix's skin asked it for its title every frame and failed every
-- time. Such a frame is painted plain.

local function GuardFrameSkin()
	local skin = derma.GetNamedSkin and derma.GetNamedSkin("helix")

	if (not skin or skin.ixFrameGuard or not isfunction(skin.PaintFrame)) then return end

	skin.ixFrameGuard = true

	local paint = skin.PaintFrame

	function skin:PaintFrame(panel, ...)
		if (not IsValid(panel.lblTitle) or not IsValid(panel.btnClose)) then
			surface.SetDrawColor(30, 30, 30, 200)
			surface.DrawRect(0, 0, panel:GetWide(), panel:GetTall())

			return
		end

		return paint(self, panel, ...)
	end
end

GuardFrameSkin()
hook.Add("InitPostEntity", "ixHammerFrameSkin", GuardFrameSkin)
