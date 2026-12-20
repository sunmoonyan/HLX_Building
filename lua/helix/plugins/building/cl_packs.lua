-- Props packs that don't use the spawn menu's props tab. Many packs (like
-- "Roleplay Props") add their own tree entry from the PopulateContent hook and
-- keep their models in a local table, so spawnmenu.GetPropTable() never knows
-- them. Here those hooks are run against a stand-in tree and a hidden panel; the
-- node's DoClick is called, and what it puts on the panel (the "model" icons,
-- and the headers that split them) is read back. Each pack becomes a category
-- (a sub-category for each header) in the same shape as the spawn menu's, which
-- cl_hammer.lua adds to its own tree. Nothing to set up for a pack: any one
-- that fills the spawn menu this way is found.

local PLUGIN = PLUGIN

-- ids of these categories, far from the ones the spawn menu hands out
local FIRST_ID = 1000000

-- A stand-in for whatever a pack may call on the tree or on a node: every call
-- answers with itself. (Numbers are not answered, so a loop over it ends.)
local NULL = {}

setmetatable(NULL, {
	__index = function(_, key)
		if (isnumber(key)) then return nil end

		return NULL
	end,
	__call = function() return NULL end
})

-- A node of the stand-in tree: it keeps its name, its icon and its children,
-- and the DoClick the pack gives it.
local NODE = {}

NODE.__index = function(node, key)
	if (NODE[key] ~= nil) then return NODE[key] end
	if (isnumber(key)) then return nil end

	return NULL
end

function NODE:AddNode(name, icon)
	local child = setmetatable({name = tostring(name or ""), icon = icon, children = {}, parent = self}, NODE)

	self.children[#self.children + 1] = child

	return child
end

local function NewNode(name)
	return setmetatable({name = name, children = {}}, NODE)
end

-- Every panel under `panel`, put in `set`.
local function Snapshot(panel, set)
	for _, child in ipairs(panel:GetChildren()) do
		set[child] = true

		Snapshot(child, set)
	end

	return set
end

-- The models and headers on a panel, in the order they are laid out. The
-- panels in `known` were there before: they are not read.
local function Harvest(panel, objects, known)
	for _, child in ipairs(panel:GetChildren()) do
		if (not known[child]) then
			local model

			if (isfunction(child.GetSpawnName) and isfunction(child.GetContentType) and child:GetContentType() == "model") then
				model = child:GetSpawnName()
			elseif (isfunction(child.GetModelName)) then
				model = child:GetModelName()
			end

			if (isstring(model) and model ~= "") then
				objects[#objects + 1] = {type = "model", model = model}
			elseif (child.ClassName == "ContentHeader" or (isfunction(child.GetText) and tostring(child.ClassName):find("Header", 1, true))) then
				local text = string.Trim(tostring(child:GetText() or ""))

				if (text ~= "") then objects[#objects + 1] = {type = "header", text = text} end
			end
		end

		Harvest(child, objects, known)
	end
end

-- What a node's DoClick puts on the panel.
local function ReadNode(node, content)
	local click = rawget(node, "DoClick")

	if (not isfunction(click)) then return end

	-- (the panels the pack made in its hook - its container - stay: the click
	-- fills them, and only what is new is read)
	local known = Snapshot(content, {})
	local ok, err = pcall(click, node)

	if (not ok) then
		ErrorNoHalt("[building] pack node '" .. tostring(node.name) .. "': " .. tostring(err) .. "\n")
		return
	end

	local objects = {}

	Harvest(content, objects, known)

	return objects
end

local nextID

-- The categories a node (and the ones below it) makes. `parentID` is the
-- category it goes in (0: the top).
local function BuildCategories(node, parentID, content, result)
	local objects = ReadNode(node, content) or {}
	local hasModels = false

	for _, object in ipairs(objects) do
		if (object.type == "model") then hasModels = true break end
	end

	local before = #result
	local info

	local function Make(name, parent)
		nextID = nextID + 1

		local made = {id = nextID, parentid = parent, name = name, icon = node.icon, contents = {}, pack = true}

		result[#result + 1] = made

		return made
	end

	-- (a node that only holds other nodes still gets a category, so they have a
	-- place; dropped again below if nothing ended up in it)
	info = Make(node.name, parentID)

	-- The headers stay what they are in a list: titles between the props of
	-- the one category (not sub-categories).
	for _, object in ipairs(objects) do
		-- (a header that repeats the node's name adds nothing)
		if (object.type ~= "header" or object.text ~= node.name) then
			info.contents[#info.contents + 1] = object
		end
	end

	for _, child in ipairs(node.children) do
		BuildCategories(child, info.id, content, result)
	end

	-- Nothing in this node and under it: no category.
	local used = hasModels

	for index = before + 2, #result do
		if (#result[index].contents > 0) then used = true break end
	end

	if (not used) then
		for index = #result, before + 1, -1 do table.remove(result, index) end
	end
end

-- Runs every PopulateContent hook and returns the categories the packs make.
local function Collect()
	local result = {}
	local hooks = hook.GetTable().PopulateContent

	if (not istable(hooks)) then return result end

	nextID = FIRST_ID

	-- The hidden panel stands in for the spawn menu's content area.
	local content = vgui.Create("DPanel")

	content:SetVisible(false)
	content:SetSize(800, 600)
	content.SwitchPanel = function() end

	-- The game's own hooks for its tabs (saved spawnlists, games): they need the
	-- real tree, and hold no pack.
	local OWN = {AddCustomContent = true, AddGamesContent = true, AddSearchContent = true, AddNPCContent = true,
		AddEntityContent = true, AddVehicleContent = true, AddWeaponContent = true, AddPostProcessContent = true}

	for name, callback in pairs(hooks) do
		if (isfunction(callback) and not OWN[tostring(name)]) then
			local root = NewNode("")
			local ok, err = pcall(callback, content, root, NULL)

			if (not ok) then
				ErrorNoHalt("[building] pack hook '" .. tostring(name) .. "': " .. tostring(err) .. "\n")
			else
				for _, node in ipairs(root.children) do
					BuildCategories(node, 0, content, result)
				end
			end
		end
	end

	content:Remove()

	return result
end

-- The categories the packs make, found once: when the hooks are not there yet
-- (nothing found), it is tried again the next time.
function PLUGIN:GetPackCategories()
	if (self.packCategories) then return self.packCategories end

	local result = Collect()

	if (#result > 0 or (self.packTries or 0) >= 3) then
		self.packCategories = result
	end

	self.packTries = (self.packTries or 0) + 1

	return result
end
