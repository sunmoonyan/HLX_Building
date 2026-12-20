
-- Build plans: a duplication exported as an item (items/buildplan). Whoever
-- holds the item can look at a preview of it, or claim it: it then joins their
-- own duplications. What a plan holds is kept in the item's data, in a compact
-- form (each model named once, then one row of numbers per prop):
--
--   {name = "House", author = "John Doe", count = 12, models = {"models/...mdl", ...},
--    props = {{modelIndex, x, y, z, pitch, yaw, roll, skin}, ...}}
--
-- The positions are measured from the first prop, like a duplication's.

local PLUGIN = PLUGIN

local MAX_NAME_LENGTH = 40
local MAX_MODEL_LENGTH = 200
-- Nothing a duplication holds is farther than this from its first prop.
local MAX_SPREAD = 5000

ix.config.Add("buildingPlanPrice", 50, "Price of exporting a duplication as a build plan item (a fixed part, whatever it holds). 0 together with buildingPlanPricePerProp makes exporting free.", nil, {
	data = {min = 0, max = 100000},
	category = "Building"
})

ix.config.Add("buildingPlanPricePerProp", 3, "What each prop of an exported duplication adds to the price of its build plan (on top of buildingPlanPrice).", nil, {
	data = {min = 0, max = 10000},
	category = "Building"
})

-- What exporting a duplication of `count` props costs.
function ix.entityplacing.GetPlanPrice(count)
	local base = tonumber(ix.config.Get("buildingPlanPrice", 50)) or 0
	local each = tonumber(ix.config.Get("buildingPlanPricePerProp", 3)) or 0

	return math.max(math.Round(base + each * math.max(tonumber(count) or 0, 0)), 0)
end

local function Number(value)
	value = tonumber(value)

	if (not value or value ~= value or value == math.huge or value == -math.huge) then
		return 0
	end

	return value
end

local function Round(value)
	return math.Round(Number(value), 2)
end

local function CleanModel(model)
	if (not isstring(model)) then return end

	model = string.lower(string.Replace(model, "\\", "/"))

	if (#model > MAX_MODEL_LENGTH or string.GetExtensionFromFilename(model) ~= "mdl") then return end

	return model
end

function ix.entityplacing.CleanPlanName(name)
	return string.sub(string.Trim(tostring(name or "")), 1, MAX_NAME_LENGTH)
end

-- The data of a build plan item, from a list of props ({model, pos, ang,
-- skin}, with Vector and Angle) and the name of the character who made it: nothing in it can be anything but what it
-- should be. Returns nil when no prop of the list is usable.
function ix.entityplacing.EncodeBuildPlan(name, props, author)
	local models, indexes, rows = {}, {}, {}

	for _, prop in ipairs(props) do
		local model = CleanModel(prop.model)

		if (model and #rows < ix.entityplacing.MAX_DUPE_PROPS) then
			if (not indexes[model]) then
				models[#models + 1] = model
				indexes[model] = #models
			end

			local pos, ang = prop.pos or vector_origin, prop.ang or angle_zero

			rows[#rows + 1] = {
				indexes[model],
				math.Clamp(Round(pos.x), -MAX_SPREAD, MAX_SPREAD),
				math.Clamp(Round(pos.y), -MAX_SPREAD, MAX_SPREAD),
				math.Clamp(Round(pos.z), -MAX_SPREAD, MAX_SPREAD),
				Round(ang.p), Round(ang.y), Round(ang.r),
				math.Clamp(math.floor(Number(prop.skin)), 0, 255)
			}
		end
	end

	if (#rows == 0) then return end

	name = ix.entityplacing.CleanPlanName(name)

	return {
		name = name ~= "" and name or "Plan",
		author = string.sub(tostring(author or ""), 1, 60),
		count = #rows,
		models = models,
		props = rows
	}
end

-- The duplication a build plan holds ({name, props = {{model, pos, ang,
-- skin}}}), or nil if its data isn't one.
function ix.entityplacing.DecodeBuildPlan(data)
	if (not istable(data) or not istable(data.models) or not istable(data.props)) then return end

	local props = {}

	for _, row in ipairs(data.props) do
		if (#props >= ix.entityplacing.MAX_DUPE_PROPS) then break end

		local model = istable(row) and CleanModel(data.models[tonumber(row[1]) or 0])

		if (model) then
			props[#props + 1] = {
				model = model,
				pos = Vector(Number(row[2]), Number(row[3]), Number(row[4])),
				ang = Angle(Number(row[5]), Number(row[6]), Number(row[7])),
				skin = math.Clamp(math.floor(Number(row[8])), 0, 255)
			}
		end
	end

	if (#props == 0) then return end

	return {name = ix.entityplacing.CleanPlanName(data.name), author = string.sub(tostring(data.author or ""), 1, 60), props = props}
end

ix.util.Include("sv_buildplan.lua")
ix.util.Include("cl_buildplan.lua")
