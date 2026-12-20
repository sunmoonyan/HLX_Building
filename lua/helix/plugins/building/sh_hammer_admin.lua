-- What the administrators set for the hammer's menu, shared by the server
-- (which keeps it, saves it and decides what can be placed) and the clients
-- (which show it): their own categories, and what is turned off.
--
-- config = {
--     disabledModels = {model, ...},               props turned off one by one
--     disabledCategories = {["Path/Of/Category"] = {model, ...}, ...}
--         spawn menu categories turned off, with the props they hold (the
--         server doesn't know the spawn menu: the admin's menu lists them)
--     categories = { {name = "...", models = {model, ...}, disabled = bool,
--                     children = { same, ... }}, ... }
--         the hammer's own categories, as a tree
--     tools = {"wire_button", ...}
--         the tools (of the toolgun, see sh_toolgun.lua) the players may see
--         and use from the hammer's menu; administrators have them all
--         (the server keeps it for the permissions, see sv_toolaccess.lua)
--     toolCategories = { {name = "...", tools = {tool, ...}, children = {same, ...}, disabled = bool}, ... }
--         the administrators' own categories of tools, as a tree, shown with
--         the spawn menu's own categories (which are never replaced); a tool
--         can be in as many as wanted
--     nativeEdits = {["@Path"] = {name = "...", add = {model, ...}, remove = {model, ...}, order = {model, ...}}}
--         what was changed in a spawn menu category of props (its name, props
--         added to it or taken out, their order); the category itself stays
--     nativeOrder = {[parentKey] = {key, ...}}
--         the order of the spawn menu's categories of props under a parent
--         ("" for the top)
--     toolNative = {["@Tab/Category"] = {name, disabled, add = {tool}, remove = {tool}, order = {tool}}}
--     toolNativeOrder = {[parentKey] = {key, ...}}
--         the same for the spawn menu's own categories of tools
--     legacyTools = true
--         a config saved when the sorting of the tools replaced the spawn
--         menu's: its categories are kept as the administrators' own, and the
--         spawn menu's are off until turned on
--     propPrices = {["models/props_c17/oildrum001.mdl"] = 12, ...}
--         the price set for a prop (instead of the one its size gives; the
--         multiplier is not applied to it)
--     toolPrices = {["wire_button"] = 5, ...}
--         the price of a use of a tool (see buildingPaidTools), when it is not
--         the default
-- }
--
-- Nothing in a config is trusted (it comes over the network, or from a file):
-- Sanitize rebuilds it within the limits below.

ix.entityplacing.admin = ix.entityplacing.admin or {}

local admin = ix.entityplacing.admin

admin.MAX_DEPTH = 5
admin.MAX_NODES = 120
admin.MAX_NAME_LENGTH = 40
admin.MAX_NODE_MODELS = 400
admin.MAX_DISABLED_MODELS = 1500
admin.MAX_DISABLED_CATEGORIES = 80
admin.MAX_CATEGORY_MODELS = 1500
admin.MAX_MODEL_LENGTH = 200
admin.MAX_TOOLS = 600
admin.MAX_TOOL_LENGTH = 64
admin.MAX_TOOL_DEPTH = 3
admin.MAX_TOOL_NODES = 60
admin.MAX_TOOL_PRICE = 1000000
admin.MAX_NATIVE_EDITS = 400
admin.MAX_KEY_LENGTH = 400
admin.MAX_ORDER_KEYS = 300
admin.VERSION = 2

function admin.Normalize(model)
	return string.lower(string.Trim(string.Replace(tostring(model or ""), "\\", "/")))
end

-- Whether this looks like the name of a model (the file is checked where it
-- matters: the server when it is placed, the client when it is added).
function admin.IsModelName(model)
	return isstring(model) and #model > 4 and #model <= admin.MAX_MODEL_LENGTH
		and string.GetExtensionFromFilename(model) == "mdl"
end

-- Whether the model is there: the game knows it, or its file is in what is
-- mounted (the content of an addon, Workshop's included, can be there without
-- the game having loaded the model yet: util.IsValidModel says no to those).
function admin.ModelExists(model)
	return admin.IsModelName(model) and (util.IsValidModel(model) or file.Exists(model, "GAME"))
end

function admin.CleanName(name)
	-- (no "/", it separates the levels of a path; no "@" at the start, it
	-- marks the spawn menu's categories in the keys of what is turned off)
	name = string.Trim((string.gsub(string.Replace(tostring(name or ""), "/", "-"), "^@+", "")))

	return string.sub(name, 1, admin.MAX_NAME_LENGTH)
end

-- The icon of a category: one of the game's small icons ("icon16/star.png"),
-- or nil.
function admin.CleanIcon(icon)
	if (not isstring(icon) or #icon > 60) then return end

	icon = string.lower(icon)

	if (string.match(icon, "^icon16/[%w_%-]+%.png$")) then return icon end
end

-- A list of model names: only usable ones, no repeats, at most `limit`.
local function CleanModels(list, limit)
	local clean, seen = {}, {}

	if (not istable(list)) then return clean end

	for _, model in ipairs(list) do
		model = admin.Normalize(model)

		if (admin.IsModelName(model) and not seen[model] and #clean < limit) then
			seen[model] = true
			clean[#clean + 1] = model
		end
	end

	return clean
end

-- The name of a tool (its mode: "rope", "wire_button"), or nil.
function admin.CleanTool(name)
	if (not isstring(name) or name == "" or #name > admin.MAX_TOOL_LENGTH) then return end

	return string.match(name, "^[%w_%-%.]+$")
end

-- A list of tool names; sorted, or (`keepOrder`) as it is: the order is the
-- administrators' own.
local function CleanTools(list, keepOrder)
	local clean, seen = {}, {}

	if (not istable(list)) then return clean end

	for _, name in ipairs(list) do
		name = admin.CleanTool(name)

		if (name and not seen[name] and #clean < admin.MAX_TOOLS) then
			seen[name] = true
			clean[#clean + 1] = name
		end
	end

	if (not keepOrder) then table.sort(clean) end

	return clean
end

-- The key of a category of the spawn menu ("@Path"), or nil.
local function CleanKey(key)
	if (isstring(key) and key ~= "" and #key <= admin.MAX_KEY_LENGTH) then return key end
end

-- {[key] = parentKey}: where a spawn menu category was put ("" the top).
local function CleanParents(raw)
	local clean, count = {}, 0

	if (not istable(raw)) then return clean end

	for key, parent in pairs(raw) do
		if (CleanKey(key) and isstring(parent) and #parent <= admin.MAX_KEY_LENGTH and count < admin.MAX_NATIVE_EDITS) then
			count = count + 1
			clean[key] = parent
		end
	end

	return clean
end

-- {[parentKey] = {key, ...}}: the order of the categories under each parent.
local function CleanOrders(raw)
	local clean, count = {}, 0

	if (not istable(raw)) then return clean end

	for parent, keys in pairs(raw) do
		if (isstring(parent) and #parent <= admin.MAX_KEY_LENGTH and istable(keys) and count < admin.MAX_NATIVE_EDITS) then
			local list, seen = {}, {}

			for _, key in ipairs(keys) do
				if (CleanKey(key) and not seen[key] and #list < admin.MAX_ORDER_KEYS) then
					seen[key] = true
					list[#list + 1] = key
				end
			end

			count = count + 1
			clean[parent] = list
		end
	end

	return clean
end

function admin.Empty()
	return {
		version = admin.VERSION, disabledModels = {}, disabledCategories = {}, categories = {}, tools = {}, toolCategories = {},
		toolPrices = {}, propPrices = {}, nativeEdits = {}, nativeOrder = {}, toolNative = {}, toolNativeOrder = {}, nativeParent = {}, toolNativeParent = {}
	}
end

-- A category and what is under it, `count` the nodes made so far (a table, so
-- that every call shares it).
local function CleanNode(raw, depth, count)
	if (not istable(raw) or depth > admin.MAX_DEPTH or count.n >= admin.MAX_NODES) then return end

	local name = admin.CleanName(raw.name)

	if (name == "") then return end

	count.n = count.n + 1

	local node = {
		name = name,
		models = CleanModels(raw.models, admin.MAX_NODE_MODELS),
		children = {},
		icon = admin.CleanIcon(raw.icon),
		disabled = raw.disabled == true or nil
	}

	local used = {}

	for _, rawChild in ipairs(istable(raw.children) and raw.children or {}) do
		local child = CleanNode(rawChild, depth + 1, count)

		-- (two with the same name under one parent would be one)
		if (child and not used[string.lower(child.name)]) then
			used[string.lower(child.name)] = true
			node.children[#node.children + 1] = child
		end
	end

	return node
end

-- A category of tools and what is under it. A tool can be in many categories.
local function CleanToolNode(raw, depth, count)
	if (not istable(raw) or depth > admin.MAX_TOOL_DEPTH or count.n >= admin.MAX_TOOL_NODES) then return end

	local name = admin.CleanName(raw.name)

	if (name == "") then return end

	count.n = count.n + 1

	local node = {name = name, tools = CleanTools(raw.tools, true), children = {}, icon = admin.CleanIcon(raw.icon), disabled = raw.disabled == true or nil}
	local used = {}

	for _, rawChild in ipairs(istable(raw.children) and raw.children or {}) do
		local child = CleanToolNode(rawChild, depth + 1, count)

		if (child and not used[string.lower(child.name)]) then
			used[string.lower(child.name)] = true
			node.children[#node.children + 1] = child
		end
	end

	return node
end

-- A config rebuilt within the limits, from anything.
function admin.Sanitize(raw)
	local config = admin.Empty()

	if (not istable(raw)) then return config end

	config.disabledModels = CleanModels(raw.disabledModels, admin.MAX_DISABLED_MODELS)
	config.tools = CleanTools(raw.tools)

	do
		local nodes, used = {n = 0}, {}

		for _, rawNode in ipairs(istable(raw.toolCategories) and raw.toolCategories or {}) do
			local node = CleanToolNode(rawNode, 1, nodes)

			if (node and not used[string.lower(node.name)]) then
				used[string.lower(node.name)] = true
				config.toolCategories[#config.toolCategories + 1] = node
			end
		end

		local propPrices = 0

		config.propPrices = {}

		for rawModel, rawPrice in pairs(istable(raw.propPrices) and raw.propPrices or {}) do
			local model, price = admin.Normalize(rawModel), tonumber(rawPrice)

			if (admin.IsModelName(model) and price and price == price and propPrices < admin.MAX_DISABLED_MODELS) then
				propPrices = propPrices + 1
				config.propPrices[model] = math.Clamp(math.floor(price), 0, admin.MAX_TOOL_PRICE)
			end
		end

		local prices = 0

		for rawTool, rawPrice in pairs(istable(raw.toolPrices) and raw.toolPrices or {}) do
			local tool, price = admin.CleanTool(rawTool), tonumber(rawPrice)

			if (tool and price and price == price and prices < admin.MAX_TOOLS) then
				prices = prices + 1
				config.toolPrices[tool] = math.Clamp(math.floor(price), 0, admin.MAX_TOOL_PRICE)
			end
		end
	end

	-- What was changed in the spawn menu's categories.
	do
		local count = 0

		for key, edit in pairs(istable(raw.nativeEdits) and raw.nativeEdits or {}) do
			if (CleanKey(key) and istable(edit) and count < admin.MAX_NATIVE_EDITS) then
				count = count + 1

				local name = admin.CleanName(edit.name)

				config.nativeEdits[key] = {
					name = name ~= "" and name or nil,
					add = CleanModels(edit.add, admin.MAX_CATEGORY_MODELS),
					remove = CleanModels(edit.remove, admin.MAX_CATEGORY_MODELS),
					order = CleanModels(edit.order, admin.MAX_CATEGORY_MODELS)
				}
			end
		end

		count = 0

		for key, edit in pairs(istable(raw.toolNative) and raw.toolNative or {}) do
			if (CleanKey(key) and istable(edit) and count < admin.MAX_NATIVE_EDITS) then
				count = count + 1

				local name = admin.CleanName(edit.name)

				config.toolNative[key] = {
					name = name ~= "" and name or nil,
					add = CleanTools(edit.add, true),
					remove = CleanTools(edit.remove, true),
					order = CleanTools(edit.order, true)
				}

				-- (explicitly on is different from not said: a config from before is off until then)
				if (edit.disabled == true or edit.disabled == false) then
					config.toolNative[key].disabled = edit.disabled
				end
			end
		end

		config.nativeOrder = CleanOrders(raw.nativeOrder)
		config.toolNativeOrder = CleanOrders(raw.toolNativeOrder)
		config.nativeParent = CleanParents(raw.nativeParent)
		config.toolNativeParent = CleanParents(raw.toolNativeParent)
	end

	local count = 0

	if (istable(raw.disabledCategories)) then
		for key, models in pairs(raw.disabledCategories) do
			if (isstring(key) and key ~= "" and #key <= 400 and count < admin.MAX_DISABLED_CATEGORIES) then
				count = count + 1
				config.disabledCategories[key] = CleanModels(istable(models) and models or {}, admin.MAX_CATEGORY_MODELS)
			end
		end
	end

	local nodes, used = {n = 0}, {}

	for _, rawNode in ipairs(istable(raw.categories) and raw.categories or {}) do
		local node = CleanNode(rawNode, 1, nodes)

		if (node and not used[string.lower(node.name)]) then
			used[string.lower(node.name)] = true
			config.categories[#config.categories + 1] = node
		end
	end

	-- (a config from before the spawn menu's categories of tools were kept
	-- apart: its own sorting replaced them, so they stay off until turned on)
	config.legacyTools = raw.legacyTools == true or (raw.version == nil and #config.toolCategories > 0) or nil

	return config
end

-- ---- the tree of categories, by path ("House/Walls")

function admin.PathOf(parentPath, name)
	if (not parentPath or parentPath == "") then return name end

	return parentPath .. "/" .. name
end

-- The node at `path`, and the list it is in (to take it out).
function admin.FindNode(config, path)
	local list, node, parentList = config.categories, nil, nil

	for segment in string.gmatch(tostring(path or ""), "[^/]+") do
		node = nil

		for _, candidate in ipairs(list) do
			if (string.lower(candidate.name) == string.lower(segment)) then
				node = candidate
				break
			end
		end

		if (not node) then return end

		parentList, list = list, node.children
	end

	return node, parentList
end

local function CountNodes(list)
	local total = 0

	for _, node in ipairs(list) do
		total = total + 1 + CountNodes(node.children)
	end

	return total
end

local function Depth(path)
	local depth = 0

	for _ in string.gmatch(tostring(path or ""), "[^/]+") do depth = depth + 1 end

	return depth
end

-- The categories of the administrators' are put in the menu by the same two
-- tables as the spawn menu's (`nativeParent` and `nativeOrder` for the props,
-- `toolNativeParent` and `toolNativeOrder` for the tools), by key: so one can be
-- put anywhere - under a spawn menu category, above them - and the spawn
-- menu's among them. A key of the administrators' is the path of its category,
-- which changes when it is renamed and is gone when it is deleted: what the
-- tables say about it follows (`new`) or goes (nil), and so for what is under
-- it.
local function RewriteKeys(config, parentsName, ordersName, old, new)
	local function Map(key)
		if (key == old) then return new end

		if (string.sub(key, 1, #old + 1) == old .. "/") then
			return new and (new .. string.sub(key, #old + 1)) or nil
		end

		return key
	end

	local parents, orders = config[parentsName], config[ordersName]

	if (istable(parents)) then
		local moved = {}

		for key, parent in pairs(parents) do
			local newKey, newParent = Map(key), Map(parent)

			if (newKey and newParent) then moved[newKey] = newParent end
		end

		config[parentsName] = moved
	end

	if (istable(orders)) then
		local moved = {}

		for parent, keys in pairs(orders) do
			local newParent = Map(parent)

			if (newParent) then
				local list = {}

				for _, key in ipairs(keys) do
					local newKey = Map(key)

					if (newKey) then list[#list + 1] = newKey end
				end

				moved[newParent] = list
			end
		end

		config[ordersName] = moved
	end
end

local function RewriteDisabled(config, old, new)
	local disabled = config.disabledCategories

	if (not istable(disabled)) then return end

	local moved = {}

	for key, models in pairs(disabled) do
		if (key == old) then
			if (new) then moved[new] = models end
		elseif (string.sub(key, 1, #old + 1) == old .. "/") then
			if (new) then moved[new .. string.sub(key, #old + 1)] = models end
		else
			moved[key] = models
		end
	end

	config.disabledCategories = moved
end

-- The path a category has once renamed.
local function RenamedPath(path, name)
	local parent = string.match(path, "^(.*)/[^/]+$")

	return parent and (parent .. "/" .. name) or name
end

-- ---- changes (each returns whether it did something, and why not)

-- A new category under `parentPath` ("" for the top).
function admin.AddCategory(config, parentPath, name)
	name = admin.CleanName(name)

	if (name == "") then return false, "name" end

	local list = config.categories

	-- Under a spawn menu category: made at the top of the administrators' own, and
	-- put there.
	local underNative = parentPath and string.sub(parentPath, 1, 1) == "@" and parentPath

	if (parentPath and parentPath ~= "" and not underNative) then
		local parent = admin.FindNode(config, parentPath)

		if (not parent) then return false, "missing" end
		if (Depth(parentPath) >= admin.MAX_DEPTH) then return false, "depth" end

		list = parent.children
	end

	if (CountNodes(config.categories) >= admin.MAX_NODES) then return false, "full" end

	for _, node in ipairs(list) do
		if (string.lower(node.name) == string.lower(name)) then return false, "exists" end
	end

	list[#list + 1] = {name = name, models = {}, children = {}}

	if (underNative) then
		config.nativeParent = config.nativeParent or {}
		config.nativeParent[name] = underNative
	end

	return true
end

function admin.RenameCategory(config, path, name)
	local node, list = admin.FindNode(config, path)

	name = admin.CleanName(name)

	if (not node or name == "") then return false, "name" end

	for _, other in ipairs(list or {}) do
		if (other ~= node and string.lower(other.name) == string.lower(name)) then return false, "exists" end
	end

	local newPath = RenamedPath(path, name)

	node.name = name

	if (newPath ~= path) then
		RewriteKeys(config, "nativeParent", "nativeOrder", path, newPath)
		RewriteDisabled(config, path, newPath)
	end

	return true
end

-- `icon` nil: the usual one again.
function admin.SetCategoryIcon(config, path, icon)
	local node = admin.FindNode(config, path)

	if (not node) then return false, "missing" end

	node.icon = admin.CleanIcon(icon)

	return true
end

function admin.SetToolCategoryIcon(config, path, icon)
	local node = admin.FindToolNode(config, path)

	if (not node) then return false, "missing" end

	node.icon = admin.CleanIcon(icon)

	return true
end

function admin.DeleteCategory(config, path)
	local node, list = admin.FindNode(config, path)

	if (not node or not list) then return false end

	for index, other in ipairs(list) do
		if (other == node) then
			table.remove(list, index)

			RewriteKeys(config, "nativeParent", "nativeOrder", path, nil)

			return true
		end
	end

	return false
end

function admin.AddModel(config, path, model)
	local node = admin.FindNode(config, path)

	model = admin.Normalize(model)

	if (not node) then return false, "missing" end
	if (not admin.IsModelName(model)) then return false, "model" end
	if (#node.models >= admin.MAX_NODE_MODELS) then return false, "full" end

	for _, other in ipairs(node.models) do
		if (other == model) then return false, "exists" end
	end

	node.models[#node.models + 1] = model

	return true
end

function admin.RemoveModel(config, path, model)
	local node = admin.FindNode(config, path)

	model = admin.Normalize(model)

	if (not node) then return false end

	for index, other in ipairs(node.models) do
		if (other == model) then
			table.remove(node.models, index)

			return true
		end
	end

	return false
end

local function IndexOf(list, value)
	for index, other in ipairs(list) do
		if (other == value) then return index end
	end
end

-- A prop turned off, or back on.
function admin.SetModelDisabled(config, model, disabled)
	model = admin.Normalize(model)

	if (not admin.IsModelName(model)) then return false, "model" end

	local index = IndexOf(config.disabledModels, model)

	if (disabled and not index) then
		if (#config.disabledModels >= admin.MAX_DISABLED_MODELS) then return false, "full" end

		config.disabledModels[#config.disabledModels + 1] = model
		return true
	elseif (not disabled and index) then
		table.remove(config.disabledModels, index)
		return true
	end

	return false
end

-- A category turned off or back on. For one of the spawn menu's, `models` are
-- the props it holds (and those of the categories under it); for one of the
-- hammer's own, `path` finds it and its own props are used.
function admin.SetCategoryDisabled(config, key, disabled, models)
	key = tostring(key or "")

	if (key == "") then return false, "missing" end

	local node = admin.FindNode(config, key)

	if (node) then
		node.disabled = disabled or nil

		-- What is blocked is the list kept for it (the props of the category
		-- and of the ones under it). The player's game works it out again
		-- after every change (cl_hammer.lua), leaving out the props that are
		-- also in a category that is still on: categories are not tied to
		-- each other.
		if (disabled) then
			config.disabledCategories[key] = CleanModels(admin.GetNodeModels(node, true), admin.MAX_CATEGORY_MODELS)
		else
			config.disabledCategories[key] = nil
		end

		return true
	end

	if (disabled) then
		if (config.disabledCategories[key]) then return false end

		local count = 0
		for _ in pairs(config.disabledCategories) do count = count + 1 end

		if (count >= admin.MAX_DISABLED_CATEGORIES) then return false, "full" end

		config.disabledCategories[key] = CleanModels(models, admin.MAX_CATEGORY_MODELS)

		return true
	elseif (config.disabledCategories[key]) then
		config.disabledCategories[key] = nil

		return true
	end

	return false
end

-- ---- what is turned off, worked out

-- The state read from a config: the set of props that can't be placed, and
-- the categories that are off (the hammer's own ones with their children).
function admin.BuildState(config)
	config = config or admin.Empty()

	local state = {config = config, models = {}, categories = {}, tools = {}}

	for _, name in ipairs(config.tools or {}) do
		state.tools[name] = true
	end

	for _, model in ipairs(config.disabledModels) do
		state.models[model] = true
	end

	for key, models in pairs(config.disabledCategories) do
		state.categories[key] = true

		for _, model in ipairs(models) do
			state.models[model] = true
		end
	end

	local function Walk(list, parentPath, parentDisabled)
		for _, node in ipairs(list) do
			local path = admin.PathOf(parentPath, node.name)
			local off = parentDisabled or node.disabled == true

			-- (the props of a hammer category that is off are blocked by the
			-- list kept for it in disabledCategories, not by being in it)
			if (off) then
				state.categories[path] = true
			end

			Walk(node.children, path, off)
		end
	end

	Walk(config.categories, "", false)

	return state
end

-- The state in use here (the server's own, or the one the server sent).
admin.state = admin.state or admin.BuildState(admin.Empty())

function admin.SetConfig(config)
	admin.state = admin.BuildState(admin.Sanitize(config))
	admin.version = (admin.version or 0) + 1

	return admin.state
end

function admin.IsModelDisabled(model)
	return admin.state.models[admin.Normalize(model)] == true
end

function admin.IsCategoryDisabled(key)
	return admin.state.categories[tostring(key or "")] == true
end

function admin.GetConfig()
	return admin.state.config
end

-- ---- the categories of tools, by path ("Wire/Gates")

function admin.FindToolNode(config, path)
	local list, node, parentList = config.toolCategories or {}, nil, nil

	for segment in string.gmatch(tostring(path or ""), "[^/]+") do
		node = nil

		for _, candidate in ipairs(list) do
			if (string.lower(candidate.name) == string.lower(segment)) then
				node = candidate
				break
			end
		end

		if (not node) then return end

		parentList, list = list, node.children
	end

	return node, parentList
end

function admin.AddToolCategory(config, parentPath, name)
	name = admin.CleanName(name)

	if (name == "") then return false, "name" end

	config.toolCategories = config.toolCategories or {}

	local list = config.toolCategories

	local underNative = parentPath and string.sub(parentPath, 1, 1) == "@" and parentPath

	if (parentPath and parentPath ~= "" and not underNative) then
		local parent = admin.FindToolNode(config, parentPath)

		if (not parent) then return false, "missing" end
		if (Depth(parentPath) >= admin.MAX_TOOL_DEPTH) then return false, "depth" end

		list = parent.children
	end

	if (CountNodes(config.toolCategories) >= admin.MAX_TOOL_NODES) then return false, "full" end

	for _, node in ipairs(list) do
		if (string.lower(node.name) == string.lower(name)) then return false, "exists" end
	end

	list[#list + 1] = {name = name, tools = {}, children = {}}

	if (underNative) then
		config.toolNativeParent = config.toolNativeParent or {}
		config.toolNativeParent[name] = underNative
	end

	return true
end

function admin.RenameToolCategory(config, path, name)
	local node, list = admin.FindToolNode(config, path)

	name = admin.CleanName(name)

	if (not node or name == "") then return false, "name" end

	for _, other in ipairs(list or {}) do
		if (other ~= node and string.lower(other.name) == string.lower(name)) then return false, "exists" end
	end

	local newPath = RenamedPath(path, name)

	node.name = name

	if (newPath ~= path) then
		RewriteKeys(config, "toolNativeParent", "toolNativeOrder", path, newPath)
	end

	return true
end

-- (the tools it held go back to the automatic sorting)
function admin.DeleteToolCategory(config, path)
	local node, list = admin.FindToolNode(config, path)

	if (not node or not list) then return false end

	for index, other in ipairs(list) do
		if (other == node) then
			table.remove(list, index)

			RewriteKeys(config, "toolNativeParent", "toolNativeOrder", path, nil)

			return true
		end
	end

	return false
end

-- ---- organising: the order of categories, what is in them

-- A key opens a spawn menu category ("@Path") or, without the "@", a category
-- of the administrators' (its path). Native categories are never deleted: they
-- are only turned on or off, renamed, reordered, and what is in them changed.
function admin.IsNativeKey(key)
	return string.sub(tostring(key or ""), 1, 1) == "@"
end

local function Insert(list, value, index)
	table.insert(list, math.Clamp(index or (#list + 1), 1, #list + 1), value)
end

-- A category of the administrators' moved among its siblings: `delta` -1 up,
-- +1 down.
local function MoveIn(list, node, delta)
	local index = IndexOf(list, node)

	if (not index) then return false, "missing" end

	local target = index + delta

	if (target < 1 or target > #list) then return false end

	list[index], list[target] = list[target], list[index]

	return true
end

function admin.MoveCategory(config, path, delta)
	local node, list = admin.FindNode(config, path)

	if (not node or not list) then return false, "missing" end

	return MoveIn(list, node, delta)
end

function admin.MoveToolCategory(config, path, delta)
	local node, list = admin.FindToolNode(config, path)

	if (not node or not list) then return false, "missing" end

	return MoveIn(list, node, delta)
end

-- The spawn menu's categories under `parentKey` ("" the top) in the order
-- wanted: `keys` are all of them as they are now, in the order they show.
local function SetOrder(orders, parentKey, keys)
	if (#keys > admin.MAX_ORDER_KEYS) then return false, "full" end

	local count = 0

	for _ in pairs(orders) do count = count + 1 end

	if (not orders[parentKey] and count >= admin.MAX_NATIVE_EDITS) then return false, "full" end

	orders[parentKey] = keys

	return true
end

function admin.SetNativeOrder(config, parentKey, keys)
	config.nativeOrder = config.nativeOrder or {}

	return SetOrder(config.nativeOrder, tostring(parentKey or ""), keys)
end

function admin.SetToolNativeOrder(config, parentKey, keys)
	config.toolNativeOrder = config.toolNativeOrder or {}

	return SetOrder(config.toolNativeOrder, tostring(parentKey or ""), keys)
end

-- What is changed in a spawn menu category of props (created when needed).
local function NativeEdit(config, key)
	config.nativeEdits = config.nativeEdits or {}

	local edit = config.nativeEdits[key]

	if (not edit) then
		local count = 0

		for _ in pairs(config.nativeEdits) do count = count + 1 end

		if (count >= admin.MAX_NATIVE_EDITS or #key > admin.MAX_KEY_LENGTH) then return end

		edit = {add = {}, remove = {}, order = {}}
		config.nativeEdits[key] = edit
	end

	return edit
end

local function ToolNativeEdit(config, key)
	config.toolNative = config.toolNative or {}

	local edit = config.toolNative[key]

	if (not edit) then
		local count = 0

		for _ in pairs(config.toolNative) do count = count + 1 end

		if (count >= admin.MAX_NATIVE_EDITS or #key > admin.MAX_KEY_LENGTH) then return end

		edit = {add = {}, remove = {}, order = {}}
		config.toolNative[key] = edit
	end

	return edit
end

-- A spawn menu category renamed (`name` nil or empty: its own name again).
function admin.RenameNative(config, key, name)
	local edit = NativeEdit(config, key)

	if (not edit) then return false, "full" end

	name = admin.CleanName(name)
	edit.name = name ~= "" and name or nil

	return true
end

function admin.RenameToolNative(config, key, name)
	local edit = ToolNativeEdit(config, key)

	if (not edit) then return false, "full" end

	name = admin.CleanName(name)
	edit.name = name ~= "" and name or nil

	return true
end

function admin.SetToolNativeDisabled(config, key, disabled)
	local edit = ToolNativeEdit(config, key)

	if (not edit) then return false, "full" end

	edit.disabled = disabled == true

	return true
end

function admin.SetToolCategoryDisabled(config, path, disabled)
	local node = admin.FindToolNode(config, path)

	if (not node) then return false, "missing" end

	node.disabled = disabled or nil

	return true
end

-- ---- the props of a category (a spawn menu one, or the administrators')

-- A prop put in a category.
function admin.AddModelTo(config, key, model)
	model = admin.Normalize(model)

	if (not admin.IsModelName(model)) then return false, "model" end

	if (not admin.IsNativeKey(key)) then return admin.AddModel(config, key, model) end

	local edit = NativeEdit(config, key)

	if (not edit) then return false, "full" end

	local removed = IndexOf(edit.remove, model)

	if (removed) then
		table.remove(edit.remove, removed)

		return true
	end

	if (IndexOf(edit.add, model)) then return false, "exists" end
	if (#edit.add >= admin.MAX_CATEGORY_MODELS) then return false, "full" end

	edit.add[#edit.add + 1] = model

	return true
end

-- A prop taken out of a category (a spawn menu one keeps its own props in
-- the game: it is only left out of the list).
function admin.RemoveModelFrom(config, key, model)
	model = admin.Normalize(model)

	if (not admin.IsNativeKey(key)) then return admin.RemoveModel(config, key, model) end

	local edit = NativeEdit(config, key)

	if (not edit) then return false, "full" end

	local added = IndexOf(edit.add, model)

	if (added) then
		table.remove(edit.add, added)
	elseif (not IndexOf(edit.remove, model)) then
		if (#edit.remove >= admin.MAX_CATEGORY_MODELS) then return false, "full" end

		edit.remove[#edit.remove + 1] = model
	end

	local ordered = IndexOf(edit.order, model)

	if (ordered) then table.remove(edit.order, ordered) end

	return true
end

-- A prop moved from one category to another.
function admin.MoveModel(config, fromKey, toKey, model)
	if (fromKey == toKey) then return false end

	local done, reason = admin.AddModelTo(config, toKey, model)

	if (not done and reason ~= "exists") then return false, reason end

	admin.RemoveModelFrom(config, fromKey, model)

	return true
end

-- The props of a category in the order wanted: `models` are all of them, as
-- they show.
function admin.SetModelOrder(config, key, models)
	models = CleanModels(models, admin.MAX_CATEGORY_MODELS)

	if (not admin.IsNativeKey(key)) then
		local node = admin.FindNode(config, key)

		if (not node) then return false, "missing" end

		-- (what the list given leaves out stays, after it)
		local seen = {}

		for _, model in ipairs(models) do seen[model] = true end

		for _, model in ipairs(node.models) do
			if (not seen[model]) then models[#models + 1] = model end
		end

		node.models = CleanModels(models, admin.MAX_NODE_MODELS)

		return true
	end

	local edit = NativeEdit(config, key)

	if (not edit) then return false, "full" end

	edit.order = models

	return true
end

-- The props of a category back in their own order: a spawn menu category's
-- order is the game's again; one of the administrators' has no other order
-- than the alphabetical one.
function admin.ResetModelOrder(config, key)
	if (not admin.IsNativeKey(key)) then
		local node = admin.FindNode(config, key)

		if (not node) then return false, "missing" end

		table.sort(node.models)

		return true
	end

	local edit = config.nativeEdits and config.nativeEdits[key]

	if (not edit or #edit.order == 0) then return false end

	edit.order = {}

	return true
end

-- ---- the tools of a category (a spawn menu one, or the administrators')

-- A tool put in a category; it stays in the others it was in.
function admin.AddToolTo(config, key, tool)
	tool = admin.CleanTool(tool)

	if (not tool) then return false, "name" end

	if (not admin.IsNativeKey(key)) then
		local node = admin.FindToolNode(config, key)

		if (not node) then return false, "missing" end
		if (IndexOf(node.tools, tool)) then return false, "exists" end
		if (#node.tools >= admin.MAX_TOOLS) then return false, "full" end

		node.tools[#node.tools + 1] = tool

		return true
	end

	local edit = ToolNativeEdit(config, key)

	if (not edit) then return false, "full" end

	local removed = IndexOf(edit.remove, tool)

	if (removed) then
		table.remove(edit.remove, removed)

		return true
	end

	if (IndexOf(edit.add, tool)) then return false, "exists" end
	if (#edit.add >= admin.MAX_TOOLS) then return false, "full" end

	edit.add[#edit.add + 1] = tool

	return true
end

-- A tool taken out of one category of the administrators' (the others keep
-- it). Not out of a spawn menu category: a tool there can only be turned off
-- (it would be lost for good: it couldn't be put back where it belongs).
function admin.RemoveToolFrom(config, key, tool)
	tool = admin.CleanTool(tool)

	if (not tool) then return false, "name" end
	if (admin.IsNativeKey(key)) then return false, "native" end

	local node = admin.FindToolNode(config, key)

	if (not node) then return false, "missing" end

	local index = IndexOf(node.tools, tool)

	if (not index) then return false end

	table.remove(node.tools, index)

	return true
end

-- A tool moved to another category. From a spawn menu category it is only put
-- in the other (it stays where it belongs).
function admin.MoveTool(config, fromKey, toKey, tool)
	if (fromKey == toKey) then return false end

	local done, reason = admin.AddToolTo(config, toKey, tool)

	if (not done and reason ~= "exists") then return false, reason end

	if (not admin.IsNativeKey(fromKey)) then admin.RemoveToolFrom(config, fromKey, tool) end

	return true
end

-- The tools of a category in the order wanted (`tools`: all of them, as they show).
function admin.SetToolOrder(config, key, tools)
	tools = CleanTools(tools, true)

	if (not admin.IsNativeKey(key)) then
		local node = admin.FindToolNode(config, key)

		if (not node) then return false, "missing" end

		node.tools = tools

		return true
	end

	local edit = ToolNativeEdit(config, key)

	if (not edit) then return false, "full" end

	edit.order = tools

	return true
end

-- ---- moving categories about: out of the one they are in, into another, to the top

-- How many levels a category and what is under it take.
local function Height(node, children)
	local height = 1

	for _, child in ipairs(node[children]) do
		height = math.max(height, 1 + Height(child, children))
	end

	return height
end

local function MoveNode(config, find, rootList, maxDepth, path, newParentPath, index)
	local node, list = find(config, path)

	if (not node or not list) then return false, "missing" end

	newParentPath = newParentPath or ""

	-- (not into itself, nor into what is under it)
	if (newParentPath == path or string.sub(newParentPath, 1, #path + 1) == path .. "/") then return false, "cycle" end

	local target = rootList

	if (newParentPath ~= "") then
		local parent = find(config, newParentPath)

		if (not parent) then return false, "missing" end

		target = parent.children
	end

	if (Depth(newParentPath) + Height(node, "children") > maxDepth) then return false, "depth" end

	for _, other in ipairs(target) do
		if (other ~= node and string.lower(other.name) == string.lower(node.name)) then return false, "exists" end
	end

	table.remove(list, IndexOf(list, node))
	Insert(target, node, index)

	return true
end

-- A category of the administrators' (of props) put under another (`newParentPath`,
-- "" for the top) at place `index` among its categories.
function admin.MoveCategoryTo(config, path, newParentPath, index)
	return MoveNode(config, admin.FindNode, config.categories, admin.MAX_DEPTH, path, newParentPath, index)
end

function admin.MoveToolCategoryTo(config, path, newParentPath, index)
	config.toolCategories = config.toolCategories or {}

	return MoveNode(config, admin.FindToolNode, config.toolCategories, admin.MAX_TOOL_DEPTH, path, newParentPath, index)
end

-- Everything the administrators set for the props: their categories, what was
-- changed in the spawn menu's (names, props added or taken out, order, place),
-- and what is turned off. What the players see is the spawn menu's, as it is.
function admin.ResetProps(config)
	config.categories = {}
	config.nativeEdits = {}
	config.nativeOrder = {}
	config.nativeParent = {}
	config.disabledCategories = {}
	config.disabledModels = {}
	config.propPrices = {}

	return true
end

-- The same for the tools' page: their categories, what was changed in the
-- spawn menu's, and the prices. Which tools the players may use is not part
-- of it (the limits of use are put back by the server, see sv_toolgun.lua).
function admin.ResetTools(config)
	config.toolCategories = {}
	config.toolNative = {}
	config.toolNativeOrder = {}
	config.toolNativeParent = {}
	config.toolPrices = {}
	config.legacyTools = nil

	return true
end

-- A spawn menu category put under another (`parentKey`, "" for the top), with
-- the categories there in the order wanted (`keys`: all of them, it included).
function admin.SetNativeParent(config, key, parentKey, keys)
	config.nativeParent = config.nativeParent or {}
	config.nativeParent[key] = tostring(parentKey or "")

	return admin.SetNativeOrder(config, parentKey, keys)
end

function admin.SetToolNativeParent(config, key, parentKey, keys)
	config.toolNativeParent = config.toolNativeParent or {}
	config.toolNativeParent[key] = tostring(parentKey or "")

	return admin.SetToolNativeOrder(config, parentKey, keys)
end

-- The spawn menu's categories as a tree, with where the administrators put
-- them and in what order. `nodes`: every category in the order the game lists
-- them, each {key = "@Path", defaultParent = "@Parent" or ""}. Sets each one's
-- `parentKey` and `children`, and returns the top ones. A parent that doesn't
-- exist (a game no longer mounted) or that would make a loop is left out: the
-- category stays where the game put it.
function admin.BuildNativeTree(nodes, parents, orders)
	local byKey = {}

	parents = parents or {}
	orders = orders or {}

	for _, node in ipairs(nodes) do
		byKey[node.key] = node
		node.children = {}
		node.parentKey = node.defaultParent
	end

	for _, node in ipairs(nodes) do
		local parent = parents[node.key]

		if (parent ~= nil and parent ~= node.key and (parent == "" or byKey[parent])) then node.parentKey = parent end
	end

	for _, node in ipairs(nodes) do
		local current, steps = node.parentKey, 0

		while (current ~= "" and steps < 64) do
			if (current == node.key) then
				node.parentKey = node.defaultParent

				break
			end

			current = byKey[current] and byKey[current].parentKey or ""
			steps = steps + 1
		end
	end

	local roots = {}

	for _, node in ipairs(nodes) do
		if (node.parentKey == "" or not byKey[node.parentKey]) then
			node.parentKey = ""
			roots[#roots + 1] = node
		else
			local list = byKey[node.parentKey].children

			list[#list + 1] = node
		end
	end

	local function Key(node) return node.key end

	for _, node in ipairs(nodes) do
		node.children = admin.ApplyOrder(node.children, orders[node.key], Key)
	end

	return admin.ApplyOrder(roots, orders[""], Key), byKey
end

-- A list (what a spawn menu category shows) in the order the administrators
-- set: what is in `order` first, in that order, then the rest as it was.
function admin.ApplyOrder(list, order, same)
	if (not istable(order) or #order == 0) then return list end

	local position, ordered, rest = {}, {}, {}

	for index, value in ipairs(order) do position[value] = index end

	for _, value in ipairs(list) do
		if (position[same and same(value) or value]) then ordered[#ordered + 1] = value else rest[#rest + 1] = value end
	end

	table.sort(ordered, function(a, b)
		return position[same and same(a) or a] < position[same and same(b) or b]
	end)

	for _, value in ipairs(rest) do ordered[#ordered + 1] = value end

	return ordered
end

-- The price set for a prop (nil: the one its size gives).
function admin.GetPropPrice(model)
	local prices = admin.state and admin.state.config and admin.state.config.propPrices

	return istable(prices) and prices[admin.Normalize(model)] or nil
end

-- A prop's own price set (`price` nil: the automatic one again).
function admin.SetPropPrice(config, model, price)
	model = admin.Normalize(model)

	if (not admin.IsModelName(model)) then return false, "model" end

	config.propPrices = config.propPrices or {}

	if (price == nil) then
		if (config.propPrices[model] == nil) then return false end

		config.propPrices[model] = nil

		return true
	end

	price = tonumber(price)

	if (not price or price ~= price) then return false, "name" end

	price = math.Clamp(math.floor(price), 0, admin.MAX_TOOL_PRICE)

	if (config.propPrices[model] == price) then return false end
	if (config.propPrices[model] == nil and table.Count(config.propPrices) >= admin.MAX_DISABLED_MODELS) then return false, "full" end

	config.propPrices[model] = price

	return true
end

-- The price of a tool (nil: the default one).
function admin.GetToolPrice(tool)
	local prices = admin.state.config and admin.state.config.toolPrices

	return istable(prices) and prices[tostring(tool or "")] or nil
end

-- A tool's own price set (nil: the default one is used again).
function admin.SetToolPrice(config, tool, price)
	tool = admin.CleanTool(tool)

	if (not tool) then return false, "name" end

	config.toolPrices = config.toolPrices or {}

	if (price == nil) then
		if (config.toolPrices[tool] == nil) then return false end

		config.toolPrices[tool] = nil

		return true
	end

	price = tonumber(price)

	if (not price or price ~= price) then return false, "name" end

	price = math.Clamp(math.floor(price), 0, admin.MAX_TOOL_PRICE)

	if (config.toolPrices[tool] == price) then return false end

	config.toolPrices[tool] = price

	return true
end

-- ---- the tools

-- Whether the players may see and use this tool (administrators always can).
function admin.IsToolAllowed(name)
	return admin.state.tools[tostring(name or "")] == true
end

-- Allows or forbids tools to the players: `names` is one name or a list.
-- Returns whether something changed (and why not).
function admin.SetToolsAllowed(config, names, allowed)
	if (isstring(names)) then names = {names} end

	config.tools = istable(config.tools) and config.tools or {}

	local set = {}

	for _, name in ipairs(config.tools) do set[name] = true end

	local changed = false

	for _, name in ipairs(istable(names) and names or {}) do
		name = admin.CleanTool(name)

		if (name and (set[name] == true) ~= (allowed == true)) then
			if (allowed and #config.tools >= admin.MAX_TOOLS) then return changed, "full" end

			set[name] = allowed and true or nil
			changed = true
			config.tools = {}

			for other in pairs(set) do config.tools[#config.tools + 1] = other end
		end
	end

	table.sort(config.tools)

	return changed
end

-- Every prop of the hammer's categories (all of them, to know which
-- are in one).
function admin.GetNodeModels(node, deep)
	local models = {}

	local function Add(current)
		for _, model in ipairs(current.models) do models[#models + 1] = model end

		if (deep) then
			for _, child in ipairs(current.children) do Add(child) end
		end
	end

	Add(node)

	return models
end
