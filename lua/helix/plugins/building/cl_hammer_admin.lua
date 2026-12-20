local PLUGIN = PLUGIN

-- The administrators' settings for the hammer's menu, the client's side (what
-- they are is in sh_hammer_admin.lua): what the server sent, and the changes
-- an administrator makes (sent back at once, the server decides).
--
-- There is no panel of their own: an administrator turns the administration
-- mode on in the hammer's menu itself (store.SetMode), and organises the Props
-- and the Tools where they are shown (cl_hammer.lua, cl_toolgun.lua).

local admin = ix.entityplacing.admin
local store = {}

-- Whoever listens to a change (the hammer's menu, the panel).
local listeners = {}

function store.Listen(id, callback)
	listeners[id] = callback
end

local function Changed()
	for id, callback in pairs(listeners) do
		callback()
	end
end

-- The server sent the settings.
net.Receive("ixHammerAdminData", function()
	local size = net.ReadUInt(16)
	local compressed = size > 0 and net.ReadData(size) or nil

	admin.SetConfig(compressed and util.JSONToTable(util.Decompress(compressed) or "") or nil)
	Changed()
end)

-- Asked for once the game is loaded: the server answers with the settings.
function store.Request()
	net.Start("ixHammerAdminRequest")
	net.SendToServer()
end

hook.Add("InitPostEntity", "ixEntHammerAdminRequest", store.Request)

-- Only the server's word counts (it checks the group again), this is for what
-- is shown.
function store.IsAdmin()
	local client = LocalPlayer()

	return IsValid(client) and client:IsAdmin() == true
end

-- The administration mode of the menu: the same menu, with everything shown
-- (what is turned off too) and the means to organise it. Left, it is the menu
-- the players see. Only for administrators, and only here (it isn't saved).
function store.InMode()
	return PLUGIN.hammerAdminMode == true and store.IsAdmin()
end

function store.SetMode(on)
	PLUGIN.hammerAdminMode = on == true and store.IsAdmin() or nil
	Changed()
end

function store.Send(config)
	local compressed = util.Compress(util.TableToJSON(config)) or ""

	net.Start("ixHammerAdminSet")
		net.WriteUInt(#compressed, 16)
		net.WriteData(compressed, #compressed)
	net.SendToServer()
end

-- Makes a change on a copy of the settings, keeps it here at once and sends
-- it. `change` gets the copy and returns whether it changed something (and
-- why not).
function store.Change(change)
	if (not store.IsAdmin()) then return false, "admin" end

	local copy = table.Copy(admin.GetConfig())
	local done, reason = change(copy)

	if (not done) then return false, reason end

	-- (set by the hammer's menu: what a category that is off blocks)
	if (store.Recompute) then store.Recompute(copy) end

	admin.SetConfig(copy)
	store.Send(copy)
	Changed()

	return true
end

function store.SetModelDisabled(model, disabled)
	return store.Change(function(config) return admin.SetModelDisabled(config, model, disabled) end)
end

function store.SetCategoryDisabled(key, disabled, models)
	return store.Change(function(config) return admin.SetCategoryDisabled(config, key, disabled, models) end)
end

-- `names`: one tool, or a list of them.
function store.SetToolsAllowed(names, allowed)
	return store.Change(function(config) return admin.SetToolsAllowed(config, names, allowed) end)
end

function store.AddToolCategory(parentPath, name)
	return store.Change(function(config) return admin.AddToolCategory(config, parentPath, name) end)
end

function store.RenameToolCategory(path, name)
	return store.Change(function(config) return admin.RenameToolCategory(config, path, name) end)
end

function store.DeleteToolCategory(path)
	return store.Change(function(config) return admin.DeleteToolCategory(config, path) end)
end

function store.MoveToolCategory(path, delta)
	return store.Change(function(config) return admin.MoveToolCategory(config, path, delta) end)
end

function store.SetToolCategoryDisabled(path, disabled)
	return store.Change(function(config) return admin.SetToolCategoryDisabled(config, path, disabled) end)
end

function store.SetToolNativeDisabled(key, disabled)
	return store.Change(function(config) return admin.SetToolNativeDisabled(config, key, disabled) end)
end

function store.RenameToolNative(key, name)
	return store.Change(function(config) return admin.RenameToolNative(config, key, name) end)
end

function store.SetToolNativeOrder(parentKey, keys)
	return store.Change(function(config) return admin.SetToolNativeOrder(config, parentKey, keys) end)
end

function store.AddToolTo(key, tool)
	return store.Change(function(config) return admin.AddToolTo(config, key, tool) end)
end

function store.RemoveToolFrom(key, tool)
	return store.Change(function(config) return admin.RemoveToolFrom(config, key, tool) end)
end

function store.MoveTool(fromKey, toKey, tool)
	return store.Change(function(config) return admin.MoveTool(config, fromKey, toKey, tool) end)
end

function store.SetToolOrder(key, tools)
	return store.Change(function(config) return admin.SetToolOrder(config, key, tools) end)
end

-- `price` nil: the default price again.
function store.SetToolPrice(tool, price)
	return store.Change(function(config) return admin.SetToolPrice(config, tool, price) end)
end

function store.AddCategory(parentPath, name)
	return store.Change(function(config) return admin.AddCategory(config, parentPath, name) end)
end

function store.RenameCategory(path, name)
	return store.Change(function(config) return admin.RenameCategory(config, path, name) end)
end

function store.DeleteCategory(path)
	return store.Change(function(config) return admin.DeleteCategory(config, path) end)
end

function store.SetCategoryIcon(path, icon)
	return store.Change(function(config) return admin.SetCategoryIcon(config, path, icon) end)
end

function store.SetToolCategoryIcon(path, icon)
	return store.Change(function(config) return admin.SetToolCategoryIcon(config, path, icon) end)
end

function store.AddModel(path, model)
	return store.Change(function(config) return admin.AddModelTo(config, path, model) end)
end

function store.RemoveModel(path, model)
	return store.Change(function(config) return admin.RemoveModelFrom(config, path, model) end)
end

function store.MoveModel(fromKey, toKey, model)
	return store.Change(function(config) return admin.MoveModel(config, fromKey, toKey, model) end)
end

function store.SetModelOrder(key, models)
	return store.Change(function(config) return admin.SetModelOrder(config, key, models) end)
end

function store.SetPropPrice(model, price)
	return store.Change(function(config) return admin.SetPropPrice(config, model, price) end)
end

function store.ResetProps()
	return store.Change(function(config) return admin.ResetProps(config) end)
end

function store.ResetTools()
	return store.Change(function(config) return admin.ResetTools(config) end)
end

function store.MoveCategoryTo(path, parentPath, index)
	return store.Change(function(config) return admin.MoveCategoryTo(config, path, parentPath, index) end)
end

function store.MoveToolCategoryTo(path, parentPath, index)
	return store.Change(function(config) return admin.MoveToolCategoryTo(config, path, parentPath, index) end)
end

function store.SetNativeParent(key, parentKey, keys)
	return store.Change(function(config) return admin.SetNativeParent(config, key, parentKey, keys) end)
end

function store.SetToolNativeParent(key, parentKey, keys)
	return store.Change(function(config) return admin.SetToolNativeParent(config, key, parentKey, keys) end)
end

function store.ResetModelOrder(key)
	return store.Change(function(config) return admin.ResetModelOrder(config, key) end)
end

function store.MoveCategory(path, delta)
	return store.Change(function(config) return admin.MoveCategory(config, path, delta) end)
end

function store.RenameNative(key, name)
	return store.Change(function(config) return admin.RenameNative(config, key, name) end)
end

function store.SetNativeOrder(parentKey, keys)
	return store.Change(function(config) return admin.SetNativeOrder(config, parentKey, keys) end)
end

PLUGIN.hammerAdmin = store

-- Why a change didn't happen, in words.
local REASONS = {
	name = "entAdminBadName", exists = "entAdminExists", depth = "entAdminDepth",
	full = "entAdminFull", model = "entAdminBadModel", missing = "entAdminMissing", native = "entAdminNativeKept",
	kind = "entAdminKind", cycle = "entAdminCycle"
}

function store.Explain(reason)
	notification.AddLegacy(L(REASONS[reason] or "entAdminFailed"), NOTIFY_ERROR, 4)
end

-- ---------------------------------------------------------------------------
-- The picker of a category's icon: the game's small icons ("icon16/...") in a
-- grid, or a name typed. `callback(icon)` gets the path, or nil for the usual icon.

function PLUGIN:AskIcon(current, callback)
	local frame = vgui.Create("DFrame")

	frame:SetTitle(L("entAdminIcon"))
	frame:SetSize(560, 460)
	frame:Center()
	frame:MakePopup()

	local bottom = frame:Add("DPanel")

	bottom:Dock(BOTTOM)
	bottom:SetTall(30)
	bottom:DockMargin(0, 6, 0, 0)
	bottom.Paint = function() end

	local entry = bottom:Add("DTextEntry")

	entry:Dock(FILL)
	entry:SetPlaceholderText("icon16/star.png")
	entry:SetText(current or "")

	local function Done(icon)
		if (icon ~= nil and not admin.CleanIcon(icon)) then return end

		callback(icon)
		frame:Remove()
	end

	local ok = bottom:Add("DButton")

	ok:Dock(RIGHT)
	ok:DockMargin(4, 0, 0, 0)
	ok:SetWide(90)
	ok:SetText(L("entAdminOk"))
	ok.DoClick = function() Done(string.Trim(entry:GetValue())) end

	local default = bottom:Add("DButton")

	default:Dock(RIGHT)
	default:DockMargin(4, 0, 0, 0)
	default:SetWide(130)
	default:SetText(L("entAdminIconDefault"))
	default.DoClick = function() Done(nil) end

	local browser = frame:Add("DIconBrowser")

	if (IsValid(browser)) then
		browser:Dock(FILL)

		if (current) then browser:SelectIcon(current) end

		browser.OnChange = function(panel)
			local path = panel.m_strSelectedIcon

			if (isstring(path)) then entry:SetText(path) end
		end
	end
end
