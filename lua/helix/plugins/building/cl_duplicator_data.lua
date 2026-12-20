local PLUGIN = PLUGIN

-- The player's duplications: groups of props saved to be placed again
-- (see cl_duplicator.lua). Each one is a JSON file of its own in the game's
-- data folder, on the player's own computer - like the hammer's favorites it
-- follows the player from server to server, not the character.
--
-- A duplication = {
--     id = "1700000000_1234",                    its file's name
--     name = "My house",
--     created = 1700000000,
--     props = { {model, pos = Vector, ang = Angle, skin}, ... },
--     origin = {pos = Vector, ang = Angle, map = "gm_construct"} -- where the
--         anchor stood when it was made (optional: older ones have none)
--     folder = "Houses/Big"                      -- the folder it is kept in
--         ("" for none: the main list)
-- }
-- The folders are paths ("Houses/Big"); the empty ones are remembered in a
-- file of their own, the others are known from the duplications in them.
-- Its props are measured from the first one (the anchor, at the origin and
-- unturned): pasting only has to put the anchor somewhere and the rest
-- follows.

-- (the folder keeps the name it had before hlx_building was split from
-- hlx_entity, so what players already saved is still found)
local DIRECTORY = "hlx_entity/duplications"
local FOLDERS_FILE = "hlx_entity/duplication_folders.json"
local MAX_DUPLICATIONS = 200
local MAX_NAME_LENGTH = 40
local MAX_FOLDER_NAME_LENGTH = 30
local MAX_FOLDER_DEPTH = 5
local MAX_FOLDERS = 100

local store = {}
local list

local function Number(value, fallback)
	value = tonumber(value)

	if (not value or value ~= value or value == math.huge or value == -math.huge) then
		return fallback
	end

	return value
end

-- A position or an angle, from a Vector/Angle (a selection: they are not
-- tables, istable is false for them) or from a {x, y, z} / {p, y, r} table (a
-- file). Never trusted: anything that isn't a number is 0.
local function ReadVector(raw)
	if (not (isvector(raw) or istable(raw))) then return Vector(0, 0, 0) end

	return Vector(Number(raw.x, 0), Number(raw.y, 0), Number(raw.z, 0))
end

local function ReadAngle(raw)
	if (not (isangle(raw) or istable(raw))) then return Angle(0, 0, 0) end

	return Angle(Number(raw.p, 0), Number(raw.y, 0), Number(raw.r, 0))
end

-- Where a duplication was made: its anchor's position and angle, and the map.
-- nil when there's none (or it isn't usable).
local function CleanOrigin(raw)
	if (not istable(raw) or not (isvector(raw.pos) or istable(raw.pos))) then return end

	return {
		pos = ReadVector(raw.pos),
		ang = ReadAngle(raw.ang),
		map = isstring(raw.map) and string.sub(raw.map, 1, 100) or ""
	}
end

-- A prop from a file: nothing in it is trusted (a hand-edited or damaged file
-- can't make this misbehave). Returns nil for something unusable.
-- A color kept with a prop: {r, g, b, a}, or nil when it is the natural one.
local function CleanColor(raw)
	if (not istable(raw)) then return end

	local function Channel(...)
		for _, key in ipairs({...}) do
			if (isnumber(raw[key])) then return math.Clamp(math.floor(raw[key]), 0, 255) end
		end

		return 255
	end

	local red, green, blue, alpha = Channel("r", 1), Channel("g", 2), Channel("b", 3), Channel("a", 4)

	if (red == 255 and green == 255 and blue == 255 and alpha == 255) then return end

	return {red, green, blue, alpha}
end

-- The material painted on a prop: a path of letters, digits and / _ - . only.
local function CleanMaterial(raw)
	if (not isstring(raw) or raw == "" or #raw > 100 or string.find(raw, "[^%w_/%-%.]") or string.find(raw, "..", 1, true)) then return end

	return string.lower(raw)
end

local function CleanProp(raw)
	if (not istable(raw) or not isstring(raw.model)) then return end

	local model = string.lower(string.Replace(raw.model, "\\", "/"))

	if (#model > 200 or string.GetExtensionFromFilename(model) ~= "mdl") then return end

	-- A position or an angle is a Vector/Angle when it comes from a selection
	-- (they are not tables: istable is false for them) and a {x, y, z} /
	-- {p, y, r} table when it comes from a file.
	return {
		model = model,
		pos = ReadVector(raw.pos),
		ang = ReadAngle(raw.ang),
		skin = math.Clamp(math.floor(Number(raw.skin, 0)), 0, 255),
		color = CleanColor(raw.color),
		material = CleanMaterial(raw.material)
	}
end

local function CleanName(name)
	name = string.Trim(tostring(name or ""))

	return string.sub(name, 1, MAX_NAME_LENGTH)
end

-- A folder's name: no "/" in it (it is what separates the levels).
local function CleanFolderName(name)
	name = string.Trim(string.Replace(tostring(name or ""), "/", "-"))

	return string.sub(name, 1, MAX_FOLDER_NAME_LENGTH)
end

-- A folder's path from anything: clean names, no empty level, not too deep.
local function CleanFolder(path)
	local segments = {}

	for part in string.gmatch(tostring(path or ""), "[^/]+") do
		local segment = CleanFolderName(part)

		if (segment ~= "" and segment ~= "." and segment ~= ".." and #segments < MAX_FOLDER_DEPTH) then
			segments[#segments + 1] = segment
		end
	end

	return table.concat(segments, "/")
end

local function ParentOf(path)
	return string.match(path, "^(.*)/[^/]+$") or ""
end

local function NameOf(path)
	return string.match(path, "([^/]+)$") or path
end

local function Clean(raw, id)
	if (not istable(raw) or not istable(raw.props)) then return end

	local props = {}

	for _, rawProp in ipairs(raw.props) do
		local prop = CleanProp(rawProp)

		if (prop and #props < ix.entityplacing.MAX_DUPE_PROPS) then
			props[#props + 1] = prop
		end
	end

	if (#props == 0) then return end

	local name = CleanName(raw.name)

	-- The server's file (sh_dupefile.lua), kept as base64 in the file here and
	-- as the raw string in memory.
	local data

	if (isstring(raw.file) and raw.file ~= "") then
		data = raw.file

		-- (read from a file: it was written as base64)
		if (raw.fileEncoded) then data = util.Base64Decode(raw.file) end

		if (not isstring(data) or data == "") then data = nil end
	end

	return {
		id = id,
		name = name ~= "" and name or id,
		created = Number(raw.created, 0),
		props = props,
		origin = CleanOrigin(raw.origin),
		folder = CleanFolder(raw.folder),
		file = data
	}
end

local function Write(entry)
	local props = {}

	for index, prop in ipairs(entry.props) do
		props[index] = {
			model = prop.model,
			pos = {x = prop.pos.x, y = prop.pos.y, z = prop.pos.z},
			ang = {p = prop.ang.p, y = prop.ang.y, r = prop.ang.r},
			skin = prop.skin,
			color = prop.color,
			material = prop.material
		}
	end

	file.CreateDir("hlx_entity")
	file.CreateDir(DIRECTORY)
	local origin

	if (entry.origin) then
		local pos, ang = entry.origin.pos, entry.origin.ang

		origin = {
			pos = {x = pos.x, y = pos.y, z = pos.z},
			ang = {p = ang.p, y = ang.y, r = ang.r},
			map = entry.origin.map
		}
	end

	file.Write(("%s/%s.json"):format(DIRECTORY, entry.id), util.TableToJSON({
		name = entry.name, created = entry.created, props = props, origin = origin,
		folder = entry.folder ~= "" and entry.folder or nil,
		file = entry.file and util.Base64Encode(entry.file, true) or nil, fileEncoded = entry.file and true or nil
	}))
end

local function Load()
	list = {}

	local files = file.Find(DIRECTORY .. "/*.json", "DATA") or {}

	for _, name in ipairs(files) do
		local id = string.StripExtension(name)
		local entry = Clean(util.JSONToTable(file.Read(("%s/%s"):format(DIRECTORY, name), "DATA") or ""), id)

		if (entry and #list < MAX_DUPLICATIONS) then
			list[#list + 1] = entry
		end
	end

	-- The newest first.
	table.sort(list, function(a, b)
		if (a.created ~= b.created) then return a.created > b.created end

		return a.id > b.id
	end)
end

local function Ensure()
	if (not list) then Load() end

	return list
end

-- ---- folders

-- The folders made by hand (the empty ones too), from their file.
local emptyFolders

local function LoadFolders()
	emptyFolders = {}

	local raw = file.Exists(FOLDERS_FILE, "DATA") and util.JSONToTable(file.Read(FOLDERS_FILE, "DATA") or "") or nil

	for _, path in ipairs(istable(raw) and istable(raw.folders) and raw.folders or {}) do
		path = CleanFolder(path)

		if (path ~= "" and #emptyFolders < MAX_FOLDERS) then
			emptyFolders[#emptyFolders + 1] = path
		end
	end
end

local function SaveFolders()
	file.CreateDir("hlx_entity")
	file.Write(FOLDERS_FILE, util.TableToJSON({folders = emptyFolders}))
end

local function Folders()
	if (not emptyFolders) then LoadFolders() end

	return emptyFolders
end

store.MAX_NAME_LENGTH = MAX_NAME_LENGTH

-- All of them, the newest first.
function store.GetAll()
	return Ensure()
end

function store.Get(id)
	for _, entry in ipairs(Ensure()) do
		if (entry.id == id) then return entry end
	end
end

-- Saves a new duplication: `props` are measured from the first one, as
-- {model, pos, ang, skin}; `origin` is where its anchor stood ({pos, ang, map}),
-- kept so it can be put back there; `file` is the server's file of it
-- (a string), when it has one. Returns it, or nil (and a reason) when it
-- can't be.
function store.Save(name, props, origin, file)
	Ensure()

	if (#list >= MAX_DUPLICATIONS) then return nil, "full" end
	if (not istable(props) or #props == 0) then return nil, "empty" end
	if (#props > ix.entityplacing.MAX_DUPE_PROPS) then return nil, "tooMany" end

	local entry = Clean({name = name, created = os.time(), props = props, origin = origin, file = file}, ("%d_%04d"):format(os.time(), math.random(0, 9999)))

	if (not entry) then return nil, "empty" end

	-- A name already used by another one gets a number after it.
	local base, number = entry.name, 1

	while (true) do
		local taken = false

		for _, other in ipairs(list) do
			if (other.name == entry.name) then taken = true break end
		end

		if (not taken) then break end

		number = number + 1
		entry.name = string.sub(base, 1, MAX_NAME_LENGTH - #tostring(number) - 3) .. " (" .. number .. ")"
	end

	Write(entry)
	table.insert(list, 1, entry)

	return entry
end

function store.Rename(id, name)
	local entry = store.Get(id)
	name = CleanName(name)

	if (not entry or name == "") then return false end

	entry.name = name
	Write(entry)

	return true
end

function store.Delete(id)
	for index, entry in ipairs(Ensure()) do
		if (entry.id == id) then
			file.Delete(("%s/%s.json"):format(DIRECTORY, id))
			table.remove(list, index)

			return true
		end
	end

	return false
end

-- Every folder there is, with the ones above them, sorted.
function store.GetFolders()
	local seen, all = {}, {}

	local function Add(path)
		while (path ~= "" and not seen[path]) do
			seen[path] = true
			all[#all + 1] = path
			path = ParentOf(path)
		end
	end

	for _, path in ipairs(Folders()) do Add(path) end
	for _, entry in ipairs(Ensure()) do Add(entry.folder) end

	table.sort(all, function(a, b) return string.lower(a) < string.lower(b) end)

	return all
end

function store.FolderExists(path)
	path = CleanFolder(path)

	if (path == "") then return true end

	for _, other in ipairs(store.GetFolders()) do
		if (other == path) then return true end
	end

	return false
end

-- The folders directly in `path` ("" for the top): {path, name, count}, where
-- count is how many duplications are in it, the folders in it included.
function store.GetChildFolders(path)
	path = CleanFolder(path)

	local children = {}

	for _, other in ipairs(store.GetFolders()) do
		if (ParentOf(other) == path) then
			local count = 0

			for _, entry in ipairs(list) do
				if (entry.folder == other or string.sub(entry.folder, 1, #other + 1) == other .. "/") then
					count = count + 1
				end
			end

			children[#children + 1] = {path = other, name = NameOf(other), count = count}
		end
	end

	return children
end

-- The duplications kept directly in `path`, the newest first.
function store.GetInFolder(path)
	path = CleanFolder(path)

	local found = {}

	for _, entry in ipairs(Ensure()) do
		if (entry.folder == path) then found[#found + 1] = entry end
	end

	return found
end

function store.GetFolderDepth(path)
	local depth = 0

	for _ in string.gmatch(tostring(path or ""), "[^/]+") do depth = depth + 1 end

	return depth
end

-- A new folder in `parentPath`. Returns its path, or nil and why not.
function store.CreateFolder(parentPath, name)
	name = CleanFolderName(name)
	parentPath = CleanFolder(parentPath)

	if (name == "") then return nil, "name" end
	if (not store.FolderExists(parentPath)) then return nil, "missing" end
	if (store.GetFolderDepth(parentPath) >= MAX_FOLDER_DEPTH) then return nil, "depth" end
	if (#store.GetFolders() >= MAX_FOLDERS) then return nil, "full" end

	local path = parentPath == "" and name or (parentPath .. "/" .. name)

	for _, other in ipairs(store.GetFolders()) do
		if (string.lower(other) == string.lower(path)) then return nil, "exists" end
	end

	local folders = Folders()

	folders[#folders + 1] = path
	SaveFolders()

	return path
end

-- Renames the last level of `path`: the folders and duplications in it follow.
function store.RenameFolder(path, name)
	path = CleanFolder(path)
	name = CleanFolderName(name)

	if (path == "" or name == "") then return nil, "name" end
	if (not store.FolderExists(path)) then return nil, "missing" end

	local parent = ParentOf(path)
	local target = parent == "" and name or (parent .. "/" .. name)

	if (target == path) then return path end

	for _, other in ipairs(store.GetFolders()) do
		if (string.lower(other) == string.lower(target) and string.lower(other) ~= string.lower(path)) then return nil, "exists" end
	end

	local function Rebase(old)
		if (old == path) then return target end
		if (string.sub(old, 1, #path + 1) == path .. "/") then return target .. string.sub(old, #path + 1) end

		return old
	end

	-- (the empty folders are kept as the ones that exist by themselves)
	local folders = Folders()

	for index, other in ipairs(folders) do
		folders[index] = Rebase(other)
	end

	-- The path itself stays known even if it held only duplications.
	local known = false

	for _, other in ipairs(folders) do
		if (other == target) then known = true break end
	end

	if (not known) then folders[#folders + 1] = target end

	SaveFolders()

	for _, entry in ipairs(Ensure()) do
		local moved = Rebase(entry.folder)

		if (moved ~= entry.folder) then
			entry.folder = moved
			Write(entry)
		end
	end

	return target
end

-- Removes a folder and the ones in it: all the duplications in them go to
-- the folder above.
function store.DeleteFolder(path)
	path = CleanFolder(path)

	if (path == "" or not store.FolderExists(path)) then return false end

	local parent = ParentOf(path)

	local function Inside(other)
		return other == path or string.sub(other, 1, #path + 1) == path .. "/"
	end

	local folders, kept = Folders(), {}

	for _, other in ipairs(folders) do
		if (not Inside(other)) then kept[#kept + 1] = other end
	end

	emptyFolders = kept

	-- (the one above must still exist when that was all that held it)
	if (parent ~= "") then
		local known = false

		for _, other in ipairs(kept) do
			if (other == parent) then known = true break end
		end

		if (not known) then kept[#kept + 1] = parent end
	end

	SaveFolders()

	for _, entry in ipairs(Ensure()) do
		if (Inside(entry.folder)) then
			entry.folder = parent
			Write(entry)
		end
	end

	return true
end

-- Puts a duplication in a folder ("" for the main list).
function store.Move(id, path)
	local entry = store.Get(id)

	path = CleanFolder(path)

	if (not entry or not store.FolderExists(path)) then return false end

	entry.folder = path
	Write(entry)

	return true
end

store.CleanFolder = CleanFolder
store.ParentOf = ParentOf
store.MAX_FOLDER_DEPTH = MAX_FOLDER_DEPTH

-- Forgets what was read, so the next call reads the files again.
function store.Reset()
	list = nil
	emptyFolders = nil
end

PLUGIN.dupeStore = store
