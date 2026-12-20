-- The hammer's full duplications, the server's side (see sh_dupefile.lua):
--   * ixDupeCopy: the player saved a selection: the server copies it with the
--     engine's duplicator (every entity as it is: its colors, materials,
--     bodygroups, what a gadget keeps - an Expression 2's code, Wiremod's
--     wires - and the constraints between them), signs the file, and sends it
--     back for the client to keep with the duplication.
--   * the file of the duplication chosen is sent up before it is placed: it
--     is checked, and kept until another thing is chosen.
--   * ixHammerPaste (sv_hammer.lua) calls dupefile.Paste when the duplication
--     has a file: the checks and the price are ours, the entities are made
--     the way the duplicator makes them, and what comes out is registered as
--     the player's build.

local PLUGIN = PLUGIN
local dupefile = ix.entityplacing.dupefile

util.AddNetworkString("ixDupeCopy")
util.AddNetworkString("ixDupeReady")
util.AddNetworkString("ixDupeSet")

local COPY_COOLDOWN = 2
local MAX_TAGS = 400
local PASTE_TOLERANCE = 0.5

-- ---- what the hammer adds to what is copied (entity modifiers: kept in the
-- entity's own data, and given back when it is pasted)

-- The tags (graffiti) of a prop.
local MODIFIER = "ixGraffiti"

duplicator.RegisterEntityModifier(MODIFIER, function(client, entity, data)
	local graffiti = ix.entityplacing.graffiti

	if (graffiti and graffiti.RestoreDots and IsValid(entity) and istable(data)) then
		graffiti.RestoreDots(entity, data.dots)
	end
end)

-- Colors and materials painted by the spray can (set straight on
-- the prop).
local PAINT = "ixPaint"

duplicator.RegisterEntityModifier(PAINT, function(client, entity, data)
	if (not IsValid(entity) or not istable(data)) then return end

	local paint = ix.entityplacing.paint

	if (istable(data.color)) then
		local alpha = math.Clamp(math.floor(tonumber(data.color[4]) or 255), 0, 255)

		entity:SetColor(Color(math.Clamp(math.floor(tonumber(data.color[1]) or 255), 0, 255),
			math.Clamp(math.floor(tonumber(data.color[2]) or 255), 0, 255),
			math.Clamp(math.floor(tonumber(data.color[3]) or 255), 0, 255), alpha))

		if (alpha < 255) then entity:SetRenderMode(RENDERMODE_TRANSCOLOR) end
	end

	if (isstring(data.material) and data.material ~= "" and paint) then
		if (paint.EnsureLoaded) then paint.EnsureLoaded() end

		local path = paint.CleanPath(data.material)

		if (path and paint.IsAllowed(path)) then entity:SetMaterial(path) end
	end

	duplicator.StoreEntityModifier(entity, PAINT, data)
end)

-- What a tool placed keeps the tool's name (its price, and that it may be
-- pasted at all).
local TOOLMADE = "ixToolMade"

duplicator.RegisterEntityModifier(TOOLMADE, function(client, entity, data)
	if (IsValid(entity) and istable(data) and isstring(data.tool)) then
		entity.ixToolName = data.tool
	end
end)

local function StoreToolMade(entity)
	if (entity:GetNWBool("ixToolMade", false) and isstring(entity.ixToolName)) then
		duplicator.StoreEntityModifier(entity, TOOLMADE, {tool = entity.ixToolName})
	end
end

local function StorePaint(entity)
	local color, material = entity:GetColor(), entity:GetMaterial() or ""

	if (color.r == 255 and color.g == 255 and color.b == 255 and color.a == 255 and material == "") then
		duplicator.ClearEntityModifier(entity, PAINT)
		return
	end

	duplicator.StoreEntityModifier(entity, PAINT, {color = {color.r, color.g, color.b, color.a}, material = material})
end

local function StoreTags(entity)
	local graffiti = ix.entityplacing.graffiti
	local dots = graffiti and graffiti.GetDotsOf and graffiti.GetDotsOf(entity, MAX_TAGS) or {}

	if (#dots > 0) then
		duplicator.StoreEntityModifier(entity, MODIFIER, {dots = dots})
	else
		duplicator.ClearEntityModifier(entity, MODIFIER)
	end
end

-- ---- the file: the data of the entities as JSON (vectors, angles and colors
-- tagged, tables with keys as lists of pairs, so nothing is lost on the way),
-- signed with a key only this server has, and compressed.

local MAX_DEPTH = 14
local MAX_NODES = 400000
local MAX_STRING = 400000

-- What a copied entity has that must not come back: the live state of wires
-- and of a running Expression 2, and the hammer's own bookkeeping.
local function SkipKey(key)
	return key == "Inputs" or key == "Outputs" or key == "context" or key == "OnDieFunctions" or key == "BaseClass"
		or key == "AutomaticFrameAdvance" or key == "m_tOutputs" or (isstring(key) and string.sub(key, 1, 2) == "ix")
end

-- A value as something JSON can hold, or nil when it can't be kept
-- (functions, entities, loops, too deep).
local function Encode(value, state, depth, seen)
	local kind = type(value)

	if (kind == "number") then
		if (value ~= value or value == math.huge or value == -math.huge) then return nil end

		return value
	elseif (kind == "string") then
		if (#value > MAX_STRING) then return nil end

		return value
	elseif (kind == "boolean") then
		return value
	elseif (isvector(value)) then
		return {__t = "v", x = value.x, y = value.y, z = value.z}
	elseif (isangle(value)) then
		return {__t = "a", p = value.p, y = value.y, r = value.r}
	elseif (kind ~= "table") then
		return nil
	end

	if (depth > MAX_DEPTH or seen[value]) then return nil end

	state.nodes = state.nodes + 1

	if (state.nodes > MAX_NODES) then
		state.over = true
		return nil
	end

	if (IsColor(value)) then
		return {__t = "c", r = value.r, g = value.g, b = value.b, a = value.a}
	end

	seen[value] = true

	local count = 0

	for _ in pairs(value) do count = count + 1 end

	local result

	if (count == #value) then
		-- a list
		result = {}

		for index = 1, count do
			local item = Encode(value[index], state, depth + 1, seen)

			if (item == nil) then
				result = nil
				break
			end

			result[index] = item
		end
	end

	if (not result) then
		local pairsList = {}

		for key, item in pairs(value) do
			if ((isstring(key) or isnumber(key)) and not (depth == 0 and SkipKey(key))) then
				local encoded = Encode(item, state, depth + 1, seen)

				if (encoded ~= nil) then pairsList[#pairsList + 1] = {key, encoded} end
			end
		end

		result = {__t = "m", p = pairsList}
	end

	seen[value] = nil

	return result
end

local function Decode(value, depth)
	if (not istable(value)) then return value end
	if (depth > MAX_DEPTH + 2) then return nil end

	local tag = value.__t

	if (tag == "v") then
		return Vector(tonumber(value.x) or 0, tonumber(value.y) or 0, tonumber(value.z) or 0)
	elseif (tag == "a") then
		return Angle(tonumber(value.p) or 0, tonumber(value.y) or 0, tonumber(value.r) or 0)
	elseif (tag == "c") then
		return Color(tonumber(value.r) or 255, tonumber(value.g) or 255, tonumber(value.b) or 255, tonumber(value.a) or 255)
	elseif (tag == "m") then
		local result = {}

		for _, pair in ipairs(istable(value.p) and value.p or {}) do
			if (istable(pair) and (isstring(pair[1]) or isnumber(pair[1]))) then
				result[pair[1]] = Decode(pair[2], depth + 1)
			end
		end

		return result
	end

	local result = {}

	for index, item in ipairs(value) do
		result[index] = Decode(item, depth + 1)
	end

	return result
end

-- The server's key: made once, kept in the data folder.
local KEY_FILE = "helix/building_dupe_key.txt"
local key

local function GetKey()
	if (key) then return key end

	local saved = file.Read(KEY_FILE, "DATA")

	if (isstring(saved) and #saved >= 64) then
		key = string.sub(saved, 1, 512)
	else
		local parts = {}

		for index = 1, 8 do
			parts[index] = util.SHA256(("%s|%s|%s|%s|%s"):format(SysTime(), os.time(), math.random(), index, tostring({})))
		end

		key = table.concat(parts)
		file.CreateDir("helix")
		file.Write(KEY_FILE, key)
	end

	return key
end

-- A payload (a table) as the file: the signature of its JSON (64 characters),
-- then the JSON, all compressed. (The signature is of the text: a hash of
-- binary data could stop at the first zero byte.)
local function Pack(payload)
	local json = util.TableToJSON(payload)

	if (not isstring(json) or json == "") then return end

	local body = util.Compress(util.SHA256(GetKey() .. json) .. json)

	if (isstring(body) and body ~= "") then return body end
end

-- The payload of a file made by this server, or nil.
local function Unpack(data)
	if (not isstring(data) or #data == 0 or #data > dupefile.MAX_FILE) then return end

	-- (the size it may grow to is limited: a small file can hold gigabytes, and
	-- it is the client's, read before the signature is checked)
	local text = util.Decompress(data, dupefile.MAX_DECOMPRESSED)

	if (not isstring(text) or #text <= 64 or #text > dupefile.MAX_DECOMPRESSED) then return end

	local signature, json = string.sub(text, 1, 64), string.sub(text, 65)

	if (util.SHA256(GetKey() .. json) ~= signature) then return end

	local payload = util.JSONToTable(json)

	if (istable(payload) and payload.v == 1 and istable(payload.ents) and istable(payload.cons)) then return payload end
end

-- ---- copy

-- The data of the entities (the anchor's place is the origin: what is kept
-- is measured from it) and of the constraints between them.
local function Capture(entities, anchor)
	local origin, angles = anchor:GetPos(), anchor:GetAngles()
	local state = {nodes = 0}
	local list, constraints, done = {}, {}, {}

	duplicator.SetLocalPos(origin)
	duplicator.SetLocalAng(angles)

	local ok, err = pcall(function()
		for index, entity in pairs(entities) do
			local data = duplicator.CopyEntTable(entity)
			local encoded = Encode(data, state, 0, {})

			if (encoded == nil) then error("an entity could not be kept: " .. entity:GetClass()) end

			list[#list + 1] = {i = index, d = encoded}
		end

		for _, entity in pairs(entities) do
			if (constraint.HasConstraints(entity)) then
				for _, info in pairs(constraint.GetTable(entity)) do
					local id = IsValid(info.Constraint) and info.Constraint:GetCreationID()

					if (id and not done[id]) then
						done[id] = true

						-- only between what is copied (and the world)
						local whole = true
						local ends = {}

						for position, side in pairs(info.Entity or {}) do
							if (not side.World and entities[side.Index] == nil) then whole = false break end

							ends[position] = {
								Index = side.Index, World = side.World and true or nil, Bone = side.Bone, Length = side.Length,
								LPos = side.LPos, WPos = side.WPos and WorldToLocal(side.WPos, angle_zero, origin, angles) or nil
							}
						end

						if (whole) then
							local copy = {}

							for field, value in pairs(info) do
								if (field ~= "Constraint" and field ~= "Entity") then copy[field] = value end
							end

							copy.Entity = ends

							local encoded = Encode(copy, state, 1, {})

							if (encoded ~= nil) then constraints[#constraints + 1] = encoded end
						end
					end
				end
			end
		end
	end)

	duplicator.SetLocalPos(vector_origin)
	duplicator.SetLocalAng(angle_zero)

	if (not ok) then
		ErrorNoHalt("[building] duplication: " .. tostring(err) .. "\n")
		return
	end

	if (state.over) then return end

	return {v = 1, head = anchor:EntIndex(), map = game.GetMap(), ents = list, cons = constraints}
end

-- Whether a duplication of this player may hold this entity: their own prop,
-- or a gadget their tools placed (of a class allowed), and near them.
local function IsKeepable(client, entity, reach)
	if (not IsValid(entity) or entity:IsWorld()) then return false end

	local class = entity:GetClass()

	if (class ~= "prop_physics" and not (entity:GetNWBool("ixToolMade", false) and dupefile.IsClassAllowed(class))) then return false end

	return ix.entityplacing.OwnsProp(entity, client) and entity:GetPos():Distance(client:GetPos()) <= reach
end

-- The selection and everything that is tied to it: what is constrained to
-- it (welds, ropes...) and what is wired to it, either way, that the player
-- may keep, and so on - so a duplication never loses the other end of a
-- link. Returns the list (lowest first: the anchor), or nil when it is more
-- than `max`.
local function Expand(client, seeds, max, reach)
	local set, list = {}, {}

	for _, entity in ipairs(seeds) do
		if (not set[entity]) then
			set[entity] = true
			list[#list + 1] = entity
		end
	end

	-- the wires, both ways
	local wired = {}

	local function Link(first, second)
		if (IsValid(first) and IsValid(second) and first ~= second) then
			wired[first] = wired[first] or {}
			wired[first][second] = true
			wired[second] = wired[second] or {}
			wired[second][first] = true
		end
	end

	for _, entity in ipairs(ents.GetAll()) do
		if (entity:GetNWBool("ixToolMade", false) and istable(entity.Inputs)) then
			for _, input in pairs(entity.Inputs) do
				if (istable(input)) then
					Link(entity, input.Src)

					for _, node in ipairs(istable(input.Path) and input.Path or {}) do
						Link(entity, node.Entity)
					end
				end
			end
		end
	end

	local head = 1

	while (list[head]) do
		local entity = list[head]
		local others = {}

		head = head + 1

		if (constraint.HasConstraints(entity)) then
			for other in pairs(constraint.GetAllConstrainedEntities(entity) or {}) do others[#others + 1] = other end
		end

		for other in pairs(wired[entity] or {}) do others[#others + 1] = other end

		for _, other in ipairs(others) do
			if (not set[other] and IsKeepable(client, other, reach)) then
				set[other] = true
				list[#list + 1] = other

				if (#list > max) then return nil end
			end
		end
	end

	-- (lowest first: it is what the duplication is put down by)
	local bottoms = {}

	for _, entity in ipairs(list) do
		bottoms[entity] = (entity:WorldSpaceAABB()).z
	end

	table.sort(list, function(a, b)
		if (bottoms[a] ~= bottoms[b]) then return bottoms[a] < bottoms[b] end

		return a:EntIndex() < b:EntIndex()
	end)

	return list
end

-- What the client keeps of a duplication besides the file: its list of props
-- (for the menu, the preview and the ghost), measured from the anchor, with
-- what each looks like; and where it was made.
local function SendSet(client, token, list)
	local anchor = list[1]
	local origin, angles = anchor:GetPos(), anchor:GetAngles()

	net.Start("ixDupeSet")
		net.WriteUInt(token, 16)
		net.WriteUInt(#list, 8)

		for _, entity in ipairs(list) do
			local pos, ang = WorldToLocal(entity:GetPos(), entity:GetAngles(), origin, angles)
			local color = entity:GetColor()

			net.WriteString(string.lower(entity:GetModel() or ""))
			net.WriteVector(pos)
			net.WriteAngle(ang)
			net.WriteUInt(math.Clamp(entity:GetSkin() or 0, 0, 255), 8)
			net.WriteUInt(color.r, 8)
			net.WriteUInt(color.g, 8)
			net.WriteUInt(color.b, 8)
			net.WriteUInt(color.a, 8)
			net.WriteString(entity:GetMaterial() or "")
		end

		net.WriteVector(origin)
		net.WriteAngle(angles)
		net.WriteString(game.GetMap())
	net.Send(client)
end

net.Receive("ixDupeCopy", function(length, client)
	local token = net.ReadUInt(16)
	local count = net.ReadUInt(10)
	local list = {}

	for index = 1, count do list[index] = net.ReadEntity() end

	if (not IsValid(client) or not client:Alive() or not client:GetCharacter()) then return end
	if (not ix.entityplacing.perms.Check(client, "duplicate")) then return end

	if ((client.ixNextDupeCopy or 0) > CurTime()) then
		client:NotifyLocalized("entWaitBeforePlacing")
		return
	end

	client.ixNextDupeCopy = CurTime() + COPY_COOLDOWN

	local max = dupefile.MaxEntities()

	if (count < 1 or count > max) then
		client:NotifyLocalized("entDupeTooMany", max)
		return
	end

	local reach = ix.entityplacing.pasteLimits and ix.entityplacing.pasteLimits.reach or 3500

	for _, entity in ipairs(list) do
		if (not IsKeepable(client, entity, reach)) then
			client:NotifyLocalized("entDupeFailed")
			return
		end
	end

	-- What is tied to the selection comes with it.
	local all = Expand(client, list, max, reach)

	if (not all) then
		client:NotifyLocalized("entDupeTooMany", max)
		return
	end

	if (#all > count) then client:NotifyLocalized("entDupeLinked", #all - count) end

	local entities = {}
	local anchor = all[1]

	for _, entity in ipairs(all) do
		entities[entity:EntIndex()] = entity
		StoreTags(entity)
		StorePaint(entity)
		StoreToolMade(entity)
	end

	local ok, payload = pcall(Capture, entities, anchor)
	local data = ok and payload and Pack(payload)

	if (not data or #data > dupefile.MAX_FILE) then
		client:NotifyLocalized("entDupeFailed")
		return
	end

	SendSet(client, token, all)
	dupefile.Send(client, dupefile.CHANNEL_COPY, token, data)
end)

-- ---- what a chosen duplication holds, checked

-- The file read back and made safe: only the kinds of entity allowed, only the
-- props that can be placed, only the gadgets of a tool the player may use, the
-- constraints between what is left. Returns the duplication {ents, cons,
-- models, tools, total}, or nil (the player is told why).
function dupefile.Check(client, data)
	local ok, payload = pcall(Unpack, data)

	if (not ok or not payload) then
		client:NotifyLocalized("entDupeFailed")
		return
	end

	local ents, kept, models = {}, 0, {}
	local tools = {}
	local check = ix.entityplacing.CheckPasteModel
	local checked = {}
	local toolgun = ix.entityplacing.toolgun

	for _, item in ipairs(payload.ents) do
		local index = istable(item) and tonumber(item.i)
		local entity = index and Decode(item.d, 0)

		if (istable(entity) and isstring(entity.Class) and dupefile.IsClassAllowed(entity.Class)
			and isvector(entity.Pos) and isangle(entity.Angle)) then
			local isProp = entity.Class == "prop_physics"
			local tool = not isProp and istable(entity.EntityMods) and istable(entity.EntityMods[TOOLMADE])
				and entity.EntityMods[TOOLMADE].tool or nil

			if (isProp) then
				local model = isstring(entity.Model) and string.lower(entity.Model) or ""

				-- (each model once, and without counting as a spawn each time)
				local allowed = checked[model]

				if (allowed == nil) then
					allowed = check and check(client, model, true) or false
					checked[model] = allowed
				end

				if (not allowed) then return end

				entity.Model = allowed
				models[#models + 1] = allowed
			end

			-- Not a prop: it has to be what one of the player's tools placed (they
			-- need to be allowed that tool), which is what is priced.
			if (isProp or (isstring(tool) and toolgun and toolgun.CanUse(client, tool))) then
				ents[index] = entity
				kept = kept + 1

				if (tool) then tools[#tools + 1] = tool end
			end
		end
	end

	if (kept == 0 or kept > dupefile.MaxEntities()) then
		client:NotifyLocalized(kept > 0 and "entDupeTooMany" or "entDupeFailed", dupefile.MaxEntities())
		return
	end

	-- The constraints that still have all their entities.
	local cons = {}

	for _, item in ipairs(payload.cons) do
		local constraint = Decode(item, 0)
		local whole = istable(constraint) and isstring(constraint.Type) and istable(constraint.Entity)

		if (whole) then
			for _, side in pairs(constraint.Entity) do
				if (not istable(side) or (not side.World and ents[side.Index] == nil)) then whole = false break end
			end
		end

		if (whole) then cons[#cons + 1] = constraint end
	end

	return {ents = ents, cons = cons, models = models, tools = tools, total = kept}
end

-- The file of the duplication chosen, sent by the client (a numbered upload:
-- only the last one counts). When it is checked the client is told, and only
-- then can it paste.
local function Answer(client, id, success)
	if (not IsValid(client)) then return end

	net.Start("ixDupeReady")
		net.WriteUInt(id, 16)
		net.WriteBool(success)
	net.Send(client)
end

dupefile.OnReceive(dupefile.CHANNEL_UPLOAD, function(client, id, data)
	if (not IsValid(client)) then return end

	-- (without the permission the file is refused, and the client is told so
	-- instead of waiting for it)
	if (not ix.entityplacing.perms.Check(client, "duplicate")) then
		client.ixDupeHeld = nil
		Answer(client, id, false)
		return
	end

	client.ixDupeUploadId = id
	client.ixDupeHeld = nil

	local ok, held = pcall(dupefile.Check, client, data)

	if (not ok) then ErrorNoHalt("[building] duplication: " .. tostring(held) .. "\n") held = nil end

	client.ixDupeHeld = held
	Answer(client, id, held ~= nil)
end)

-- ---- paste

-- A prop of the duplication, made where it goes and held in place (the
-- stability attaches it afterwards). Returns it.
local function PlaceProp(client, data, refundable)
	local entity = ents.Create("prop_physics")

	if (not IsValid(entity)) then return end

	duplicator.DoGeneric(entity, data)
	entity:Spawn()
	duplicator.DoGenericPhysics(entity, client, data)

	entity:SetSolid(SOLID_VPHYSICS)
	entity:SetMoveType(MOVETYPE_VPHYSICS)
	entity:SetNotSolid(false)
	-- Not colliding with the others while they're being put in place (they
	-- touch, and overlap a little): nothing to bump into, nothing pushed.
	-- Given back afterwards.
	entity:SetCollisionGroup(COLLISION_GROUP_WORLD)
	entity:SetNWBool("constructed", true)
	entity:SetNWString("item", "")
	ix.entityplacing.SetOwner(entity, client)
	ix.entityplacing.InitPlaced(entity)

	local physics = entity:GetPhysicsObject()

	if (IsValid(physics)) then
		physics:EnableMotion(false)
		physics:Wake()
	end

	local model = string.lower(entity:GetModel() or "")

	if (refundable[model]) then entity.ixStockModel = model end

	-- What this prop cost, to give part of it back if it is deleted.
	if (ix.entityplacing.RefundEnabled()) then
		local cost = ix.entityplacing.GetPrice(model)

		if (cost > 0) then entity.ixPaidPrice = cost end
	end

	return entity
end

-- A click with a duplication that has a file: the same rules as a list of
-- props (cooldown, count, reach, stability, price), then it is pasted.
-- `props` is what the client sent (only its first, the anchor, is used: where
-- the duplication goes); the rest of the duplication is the file's.
function dupefile.Paste(client, props, furniture)
	local held = client.ixDupeHeld
	local limits = ix.entityplacing.pasteLimits

	if (not held) then
		client:NotifyLocalized("entDupeLoading")
		return
	end

	local anchor = props[1]

	for _, value in ipairs({anchor.pos.x, anchor.pos.y, anchor.pos.z, anchor.ang.p, anchor.ang.y, anchor.ang.r}) do
		if (value ~= value or value == math.huge or value == -math.huge) then return end
	end

	if (anchor.pos:Distance(client:GetPos()) > limits.reach) then
		client:NotifyLocalized("entTooFar")
		return
	end

	local character = client:GetCharacter()
	-- The props and the gadgets of the duplication each have their own limit.
	local propCount, otherCount = 0, 0

	for _, entity in pairs(held.ents) do
		if (ix.entityplacing.GetKind(entity.Class) == "props") then
			propCount = propCount + 1
		else
			otherCount = otherCount + 1
		end
	end

	if (propCount > 0 and not ix.entityplacing.CanPlaceKind(client, character, "props", propCount)) then return end
	if (otherCount > 0 and not ix.entityplacing.CanPlaceKind(client, character, "entities", otherCount)) then return end

	-- Where the props end up: not scattered, and held up (stability on).
	local boxes, targets, underBoxes = {}, {}, {}

	for index, entity in pairs(held.ents) do
		local pos, ang = LocalToWorld(entity.Pos, entity.Angle, anchor.pos, anchor.ang)

		if (pos:Distance(anchor.pos) > limits.spread) then
			client:NotifyLocalized("entTooFar")
			return
		end

		if (entity.Class == "prop_physics") then
			targets[index] = {pos = pos, ang = ang}

			local box = ix.entityplacing.GetModelBox(entity.Model, pos, ang)

			underBoxes[#underBoxes + 1] = box

			if (ix.entityplacing.StabilityEnabled()) then boxes[#boxes + 1] = box end
		end
	end

	if (ix.entityplacing.AnyUnderPlayer(client, underBoxes)) then
		client:NotifyLocalized("entUnderPlayer")
		return
	end

	if (not ix.entityplacing.CanPlaceStably(boxes)) then
		client:NotifyLocalized("entUnstablePlace")
		return
	end

	-- What it costs (the props, and each use of a tool the gadgets came from),
	-- all of it or none.
	local total, stockUses, paidModels = ix.entityplacing.GetModelsPrice(held.models, character)

	for _, tool in ipairs(held.tools) do
		total = total + ix.entityplacing.toolgun.GetPrice(tool)
	end

	if (total > 0 and not character:HasMoney(total)) then
		client:NotifyLocalized("entNoMoney", ix.entityplacing.FormatPrice(total))
		return
	end

	local refundable = {}

	if (ix.entityplacing.StockEnabled() and not ix.entityplacing.KeepsPaidProps()) then
		for _, model in ipairs(held.models) do
			refundable[model] = ix.entityplacing.GetPrice(model) > 0
		end
	end

	-- The entities, made the way the duplicator makes them.
	local created, placedProps = {}, {}
	local data = table.Copy(held.ents)

	client.ixDupePasting = true
	-- (the gadgets ask the same hook as a spawned prop, which lets one through
	-- every 0.75 s: that wait is put aside for each, and given back after)
	local savedSpawn = client.ixNextSpawn

	duplicator.SetLocalPos(anchor.pos)
	duplicator.SetLocalAng(anchor.ang)

	local ok, err = pcall(function()
		for index, entity in pairs(data) do
			local made

			if (entity.Class == "prop_physics") then
				entity.Pos, entity.Angle = targets[index].pos, targets[index].ang
				made = PlaceProp(client, entity, refundable)

				if (IsValid(made)) then placedProps[made] = targets[index] end
			else
				client.ixNextSpawn = nil

				local ok, problem = pcall(function() made = duplicator.CreateEntityFromTable(client, entity) end)

				if (not ok) then MsgN(("[building] duplication: %s could not be made: %s"):format(entity.Class, tostring(problem))) end

				-- held where it is made (like the props), so nothing is pushed
				-- before the stability looks at it
				if (IsValid(made)) then
					for bone = 0, made:GetPhysicsObjectCount() - 1 do
						local physics = made:GetPhysicsObjectNum(bone)

						if (IsValid(physics)) then physics:EnableMotion(false) end
					end
				end
			end

			if (not IsValid(made)) then
				MsgN(("[building] duplication: an entity (%s) was not made (a limit of the sandbox, or a model the gadget refuses)"):format(tostring(entity.Class)))
			end

			if (IsValid(made)) then
				if (made.RestoreNetworkVars) then made:RestoreNetworkVars(entity.DT) end
				if (made.OnDuplicated) then made:OnDuplicated(entity) end

				made.BoneMods = table.Copy(entity.BoneMods)
				made.EntityMods = table.Copy(entity.EntityMods)
				made.PhysicsObjects = table.Copy(entity.PhysicsObjects)

				created[index] = made
			end
		end

		-- What they keep: colors, materials, a gadget's own data, the links of the wires
		for _, made in pairs(created) do
			duplicator.ApplyEntityModifiers(client, made)
			duplicator.ApplyBoneModifiers(client, made)

			if (made.PostEntityPaste) then made:PostEntityPaste(client, made, created) end
		end

		for _, link in ipairs(table.Copy(held.cons)) do
			for _, side in pairs(link.Entity) do
				if (isvector(side.WPos)) then side.WPos = LocalToWorld(side.WPos, angle_zero, anchor.pos, anchor.ang) end
			end

			pcall(duplicator.CreateConstraintFromTable, link, created, client)
		end
	end)

	duplicator.SetLocalPos(vector_origin)
	duplicator.SetLocalAng(angle_zero)
	client.ixDupePasting = nil
	client.ixNextSpawn = savedSpawn

	if (not ok) then ErrorNoHalt("[building] duplication: " .. tostring(err) .. "\n") end

	-- What was made is the player's build: a gadget with its tool (a
	-- durability, a stability), a prop with the hammer's.
	local placed = {}

	for _, made in pairs(created) do
		if (IsValid(made)) then
			ix.entityplacing.SetOwner(made, client)

			if (made:GetClass() == "prop_physics") then
				placed[#placed + 1] = made
			elseif (isstring(made.ixToolName)) then
				ix.entityplacing.toolgun.RegisterPlaced(made, client, made.ixToolName, ix.entityplacing.toolgun.GetPrice(made.ixToolName))
				placed[#placed + 1] = made
			else
				made:Remove()
			end
		end
	end

	if (#placed == 0) then return end

	if (#placed < held.total) then client:NotifyLocalized("entDupePartial", #placed, held.total) end

	ix.entityplacing.RegisterUndo(client, placed, "Duplicator")

	if (total > 0) then
		character:TakeMoney(total)
		client:NotifyLocalized("entPaid", ix.entityplacing.FormatPrice(total))
		ix.entityplacing.UnlockModels(character, table.GetKeys(paidModels))
	end

	ix.entityplacing.UseStock(character, stockUses)

	-- Attached one tick later, from the bottom up, once all of them are there
	-- (a prop's support is found among the others), then checked: every prop
	-- ends up exactly where it was asked, whatever the engine did meanwhile.
	timer.Simple(0, function()
		for _, made in ipairs(placed) do
			if (IsValid(made)) then ix.entityplacing.AttachPlaced(made, client) end
		end

		for made, target in pairs(placedProps) do
			if (IsValid(made) and made:GetPos():DistToSqr(target.pos) > PASTE_TOLERANCE ^ 2) then
				local parent = made:GetParent()

				if (IsValid(parent)) then
					made:SetLocalPos(parent:WorldToLocal(target.pos))
					made:SetLocalAngles(parent:WorldToLocalAngles(target.ang))
				else
					made:SetPos(target.pos)
					made:SetAngles(target.ang)
				end

				local physics = made:GetPhysicsObject()

				if (IsValid(physics)) then physics:EnableMotion(false) end
			end
		end

		for made in pairs(placedProps) do
			if (IsValid(made)) then made:SetCollisionGroup(COLLISION_GROUP_NONE) end
		end
	end)

	if (ix.log.types and ix.log.types["spawnProp"]) then
		ix.log.Add(client, "spawnProp", ("duplication x%d"):format(#placed))
	end

	ix.entityplacing.PlayPlacementSound(placed[1])
	client:NotifyLocalized("entDupePlaced", #placed)
	ix.entityplacing.SwingHammer(client, "place")

	client.ixNextConstruction = CurTime() + (limits.cooldown or 0.5)
end

-- Helix only lets some players spawn props (the "e" flag) and gadgets (admins):
-- the rules of the hammer replace them while it makes a duplication (the
-- classes were already filtered, and the count and price checked).
function PLUGIN:PlayerSpawnProp(client)
	if (IsValid(client) and client.ixDupePasting) then return true end
end

function PLUGIN:PlayerSpawnSENT(client, class)
	if (IsValid(client) and client.ixDupePasting and dupefile.IsClassAllowed(class)) then return true end
end

-- The player's held duplication goes when they leave.
function PLUGIN:PlayerDisconnected(client)
	client.ixDupeHeld = nil
end
