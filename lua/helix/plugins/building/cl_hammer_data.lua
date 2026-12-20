
local PLUGIN = PLUGIN

-- What the hammer's menu remembers for the player: the props placed lately,
-- their favorites, and their collections (named lists of props). Kept in a
-- file in the game's data folder, on the player's own computer - it follows
-- the player from server to server, not the character.
--
-- data = {
--     recents = {model, ...},                    most recent first
--     favorites = {model, ...},
--     collections = { {name = "...", models = {model, ...}}, ... }
-- }

-- (the folder keeps the name it had before hlx_building was split from
-- hlx_entity, so what players already saved is still found)
local FILE = "hlx_entity/hammer.json"
local MAX_RECENTS = 60
local MAX_MODELS = 500
local MAX_COLLECTIONS = 50
local MAX_TOOLS = 12
local MAX_NAME_LENGTH = 40

local store = {}
local data

local function Normalize(model)
	return string.lower(string.Replace(tostring(model or ""), "\\", "/"))
end

-- A list of model names from a file: only strings, no repeats, no more than
-- `limit` (a hand-edited or damaged file can't make this misbehave).
local function CleanList(list, limit)
	local clean, seen = {}, {}

	if (not istable(list)) then return clean end

	for _, model in ipairs(list) do
		if (isstring(model) and model ~= "" and not seen[model] and #clean < limit) then
			seen[model] = true
			clean[#clean + 1] = model
		end
	end

	return clean
end

local function Load()
	local loaded

	if (file.Exists(FILE, "DATA")) then
		loaded = util.JSONToTable(file.Read(FILE, "DATA") or "")
	end

	loaded = istable(loaded) and loaded or {}

	data = {
		recents = CleanList(loaded.recents, MAX_RECENTS),
		favorites = CleanList(loaded.favorites, MAX_MODELS),
		tools = CleanList(loaded.tools, MAX_TOOLS),
		collections = {}
	}

	if (istable(loaded.collections)) then
		for _, collection in ipairs(loaded.collections) do
			if (istable(collection) and isstring(collection.name) and collection.name ~= ""
			and #data.collections < MAX_COLLECTIONS) then
				data.collections[#data.collections + 1] = {
					name = string.sub(collection.name, 1, MAX_NAME_LENGTH),
					models = CleanList(collection.models, MAX_MODELS)
				}
			end
		end
	end
end

local function Save()
	file.CreateDir("hlx_entity")
	file.Write(FILE, util.TableToJSON(data))
end

local function Get()
	if (not data) then Load() end

	return data
end

local function IndexOf(list, model)
	for index, other in ipairs(list) do
		if (other == model) then return index end
	end
end

-- ---- recents

function store.GetRecents()
	return Get().recents
end

-- A prop was chosen: it goes to the front of the recents.
function store.AddRecent(model)
	model = Normalize(model)

	local recents = Get().recents
	local index = IndexOf(recents, model)

	if (index) then table.remove(recents, index) end

	table.insert(recents, 1, model)

	while (#recents > MAX_RECENTS) do
		table.remove(recents)
	end

	Save()
end

-- ---- tools used lately (names, the most recent first)

function store.GetRecentTools()
	return Get().tools
end

function store.AddRecentTool(name)
	name = string.lower(tostring(name or ""))

	if (name == "") then return end

	local tools = Get().tools
	local index = IndexOf(tools, name)

	if (index) then table.remove(tools, index) end

	table.insert(tools, 1, name)

	while (#tools > MAX_TOOLS) do
		table.remove(tools)
	end

	Save()
end

-- ---- favorites

function store.GetFavorites()
	return Get().favorites
end

function store.IsFavorite(model)
	return IndexOf(Get().favorites, Normalize(model)) ~= nil
end

function store.SetFavorite(model, favorite)
	model = Normalize(model)

	local favorites = Get().favorites
	local index = IndexOf(favorites, model)

	if (favorite and not index and #favorites < MAX_MODELS) then
		favorites[#favorites + 1] = model
	elseif (not favorite and index) then
		table.remove(favorites, index)
	else
		return
	end

	Save()
end

-- ---- collections

function store.GetCollections()
	return Get().collections
end

function store.FindCollection(name)
	name = string.lower(string.Trim(tostring(name or "")))

	for _, collection in ipairs(Get().collections) do
		if (string.lower(collection.name) == name) then return collection end
	end
end

-- The collection called `name` (any case): the existing one if there is one,
-- else a new empty one. nil for an empty name or when there are too many.
function store.CreateCollection(name)
	name = string.sub(string.Trim(tostring(name or "")), 1, MAX_NAME_LENGTH)

	if (name == "") then return end

	local existing = store.FindCollection(name)

	if (existing) then return existing end

	local collections = Get().collections

	if (#collections >= MAX_COLLECTIONS) then return end

	local collection = {name = name, models = {}}

	collections[#collections + 1] = collection
	Save()

	return collection
end

function store.IsInCollection(name, model)
	local collection = store.FindCollection(name)

	return collection ~= nil and IndexOf(collection.models, Normalize(model)) ~= nil
end

function store.AddToCollection(name, model)
	local collection = store.FindCollection(name)

	model = Normalize(model)

	if (not collection or IndexOf(collection.models, model) or #collection.models >= MAX_MODELS) then return end

	collection.models[#collection.models + 1] = model
	Save()
end

function store.RemoveFromCollection(name, model)
	local collection = store.FindCollection(name)

	if (not collection) then return end

	local index = IndexOf(collection.models, Normalize(model))

	if (index) then
		table.remove(collection.models, index)
		Save()
	end
end

function store.DeleteCollection(name)
	local collection = store.FindCollection(name)

	if (not collection) then return end

	table.remove(Get().collections, IndexOf(Get().collections, collection))
	Save()
end

-- For tests and for reloading: forget what's in memory, read the file again
-- next time.
function store.Reset()
	data = nil
end

PLUGIN.hammerStore = store
