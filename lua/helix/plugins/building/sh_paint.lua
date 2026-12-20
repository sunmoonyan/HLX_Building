
-- Painting props: the spray can (ix_spraycan) changes the color of the
-- player's own props, the spray can, in its materials mode, puts a material on
-- them. Both can be made to cost money. Shared here: the settings, the list
-- of materials and what administrators changed in it (their prices, the
-- materials they added or took out), and the prices.

local PLUGIN = PLUGIN

ix.config.Add("buildingPaintPaid", true, "When enabled, every coat of paint put on a prop with the spray can costs money (see buildingPaintPrice). Resetting a prop to white is always free.", nil, {
	category = "Building"
})

ix.config.Add("buildingPaintPrice", 5, "What one coat of paint from the spray can costs. Only matters when buildingPaintPaid is enabled.", nil, {
	data = {min = 0, max = 100000},
	category = "Building"
})

ix.config.Add("buildingMaterialPaid", true, "When enabled, every material put on a prop with the spray can costs money: the price set for that material by an administrator in the can's menu, or buildingMaterialPrice when it has none. Taking a material off is always free.", nil, {
	category = "Building"
})

ix.config.Add("buildingMaterialPrice", 20, "What a material from the spray can costs when an administrator has not set a price for it. Only matters when buildingMaterialPaid is enabled.", nil, {
	data = {min = 0, max = 100000},
	category = "Building"
})

ix.entityplacing.paint = ix.entityplacing.paint or {}

local paint = ix.entityplacing.paint

-- How far a painter reaches (units).
paint.RANGE = 250

-- Whether the spray can can paint this entity: a prop, or what a tool placed
-- (Wiremod's gadgets, the sandbox's: the classes a duplication may hold, see
-- buildingDupeClasses). Whether it is the player's is checked apart.
function paint.IsPaintable(entity)
	if (not IsValid(entity)) then return false end

	local class = entity:GetClass()

	if (class == "prop_physics") then return true end

	return not entity:IsPlayer() and not entity:IsNPC() and ix.entityplacing.dupefile and ix.entityplacing.dupefile.IsClassAllowed(class) or false
end

local MAX_PATH = 100
local MAX_CUSTOM = 100
local MAX_PRICE = 100000

-- The materials of the can's menu (a list of the server's choosing).
-- Administrators add and take out more.
paint.categories = {
	{id = "materials", materials = {
		"brick/brick_model",
		"models/props_pipes/guttermetal01a",
		"models/props_pipes/pipesystem01a_skin3",
		"models/props_wasteland/wood_fence01a",
		"models/props_foliage/tree_deciduous_01a_trunk",
		"models/props_c17/furniturefabric003a",
		"models/props_c17/furnituremetal001a",
		"models/props_c17/paper01",
		"models/flesh",
		"phoenix_storms/metalset_1-2",
		"phoenix_storms/metalfloor_2-3",
		"phoenix_storms/plastic",
		"phoenix_storms/wood",
		"phoenix_storms/bluemetal",
		"phoenix_storms/cube",
		"phoenix_storms/dome",
		"phoenix_storms/gear",
		"phoenix_storms/stripes",
		"phoenix_storms/wire/pcb_green",
		"phoenix_storms/wire/pcb_red",
		"phoenix_storms/wire/pcb_blue",
		"hunter/myplastic"
	}}
}

-- What the administrators changed: {prices = {[material] = price},
-- custom = {material, ...}, hidden = {[material] = true}}.
local state = {prices = {}, custom = {}, hidden = {}}

-- A material path as it can be used: lowercase, letters, digits and _ / - .
function paint.CleanPath(path)
	if (not isstring(path)) then return end

	path = string.lower(string.Trim(string.Replace(path, "\\", "/")))
	path = string.gsub(path, "%.vmt$", "")

	if (path == "" or #path > MAX_PATH or string.find(path, "[^%w_/%-%.]") or string.find(path, "..", 1, true)) then return end

	return path
end

-- Settings that were saved, or sent: anything that isn't usable is dropped.
function paint.CleanState(raw)
	local clean = {prices = {}, custom = {}, hidden = {}}

	if (not istable(raw)) then return clean end

	if (istable(raw.prices)) then
		for rawPath, rawPrice in pairs(raw.prices) do
			local path, price = paint.CleanPath(rawPath), tonumber(rawPrice)

			if (path and price and price == price) then
				clean.prices[path] = math.Clamp(math.floor(price), 0, MAX_PRICE)
			end
		end
	end

	if (istable(raw.custom)) then
		local seen = {}

		for _, rawPath in ipairs(raw.custom) do
			local path = paint.CleanPath(rawPath)

			if (path and not seen[path] and #clean.custom < MAX_CUSTOM) then
				seen[path] = true
				clean.custom[#clean.custom + 1] = path
			end
		end
	end

	if (istable(raw.hidden)) then
		for rawPath, hidden in pairs(raw.hidden) do
			local path = paint.CleanPath(rawPath)

			if (path and hidden) then clean.hidden[path] = true end
		end
	end

	return clean
end

function paint.SetState(raw)
	state = paint.CleanState(raw)
end

function paint.GetState()
	return state
end

-- The groups of the menu: {id, materials}, what is taken out left out, and the
-- materials administrators added in a group of their own at the end.
function paint.GetCategories()
	local result = {}

	for _, category in ipairs(paint.categories) do
		local materials = {}

		for _, path in ipairs(category.materials) do
			if (not state.hidden[path]) then materials[#materials + 1] = path end
		end

		if (#materials > 0) then
			result[#result + 1] = {id = category.id, materials = materials}
		end
	end

	local custom = {}

	for _, path in ipairs(state.custom) do
		if (not state.hidden[path]) then custom[#custom + 1] = path end
	end

	if (#custom > 0) then
		result[#result + 1] = {id = "custom", materials = custom}
	end

	return result
end

-- Whether the can can put this material (it is in the menu).
function paint.IsAllowed(path)
	path = paint.CleanPath(path)

	if (not path or state.hidden[path]) then return false end

	for _, category in ipairs(paint.categories) do
		for _, known in ipairs(category.materials) do
			if (known == path) then return true end
		end
	end

	for _, known in ipairs(state.custom) do
		if (known == path) then return true end
	end

	return false
end

-- What an administrator set for a material, or nil when nothing.
function paint.GetCustomPrice(path)
	return state.prices[path]
end

-- What one coat of paint costs.
function paint.GetColorPrice()
	if (not ix.config.Get("buildingPaintPaid", true)) then return 0 end

	return math.max(math.floor(tonumber(ix.config.Get("buildingPaintPrice", 5)) or 0), 0)
end

-- What this material costs (0 when materials are free).
function paint.GetMaterialPrice(path)
	if (not ix.config.Get("buildingMaterialPaid", true)) then return 0 end

	local custom = state.prices[path]

	if (custom ~= nil) then return custom end

	return math.max(math.floor(tonumber(ix.config.Get("buildingMaterialPrice", 20)) or 0), 0)
end

ix.util.Include("sv_paint.lua")
ix.util.Include("cl_paint.lua")
