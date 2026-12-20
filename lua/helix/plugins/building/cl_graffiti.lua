
-- Graffiti, client side: the dots are drawn in batched meshes, the drops fall
-- from the ceilings, and the can's colored part takes any color. See
-- sh_graffiti.lua for what this is and its credits.

local G = ix.entityplacing.graffiti
local SEG, ENDK, POOL = G.SEG, G.END, G.POOL

local mats = {}

for index, texture in ipairs(G.DECAL_TEX) do
	mats[index] = CreateMaterial("ixgraffiti_quad_" .. index, "UnlitGeneric", {
		["$basetexture"] = texture,
		["$translucent"] = 1,
		["$vertexcolor"] = 1,
		["$vertexalpha"] = 1,
		["$nocull"] = 1
	})
end

local CHUNK = 256
-- [0 or entity] = {ent, kinds = {[kind] = {chunk...}}}; a chunk is
-- {quads, n, mesh, dirty}.
local layers = {}
local allChunks = {}
local total, depth = 0, 0

local function addQuad(ent, kind, pos, normal, col, size)
	local key = ent == game.GetWorld() and 0 or ent
	local layer = layers[key]

	if (not layer) then
		layer = {ent = ent, kinds = {}}
		layers[key] = layer
	end

	local list = layer.kinds[kind]

	if (not list) then
		list = {}
		layer.kinds[kind] = list
	end

	local chunk = list[#list]

	if (not chunk or chunk.n >= CHUNK) then
		chunk = {quads = {}, n = 0, dirty = true, list = list}
		list[#list + 1] = chunk
		allChunks[#allChunks + 1] = chunk
	end

	-- Lighting is baked once: unlit paint would glow in the dark.
	local worldPos, worldNormal = pos, normal

	if (key ~= 0) then
		worldPos = ent:LocalToWorld(pos)
		worldNormal = (ent:LocalToWorld(pos + normal) - worldPos):GetNormalized()
	end

	local light = render.ComputeLighting(worldPos + worldNormal * 2, worldNormal)

	local function lit(channel, value)
		return channel * math.Clamp(math.sqrt(math.max(value, 0)) * 1.15, 0.06, 1)
	end

	local angles = normal:Angle()
	local right, up = angles:Right(), angles:Up()
	local width, height = size, size

	if (kind == SEG) then
		width = size * 0.6
	elseif (kind ~= ENDK) then
		local angle = math.Rand(0, math.pi * 2)
		local cosine, sine = math.cos(angle), math.sin(angle)

		right, up = right * cosine + up * sine, up * cosine - right * sine
	end

	depth = (depth + 1) % 50

	local center = pos + normal * (0.12 + depth * 0.002)
	local halfRight, halfUp = right * (width / 2), up * (height / 2)

	chunk.n = chunk.n + 1
	chunk.quads[chunk.n] = {center - halfRight + halfUp, center + halfRight + halfUp, center + halfRight - halfUp, center - halfRight - halfUp, lit(col.r, light.x), lit(col.g, light.y), lit(col.b, light.z), pos}
	chunk.dirty = true
	total = total + 1

	while (total > G.HISTORY_MAX and #allChunks > 0) do
		local old = table.remove(allChunks, 1)

		total = total - old.n

		if (old.mesh) then old.mesh:Destroy() end

		table.RemoveByValue(old.list, old)
	end
end

local UV = {{0, 0}, {1, 0}, {1, 1}, {0, 1}}

local function build(chunk, material)
	if (chunk.mesh) then chunk.mesh:Destroy() end

	chunk.mesh = Mesh(material)
	mesh.Begin(chunk.mesh, MATERIAL_QUADS, chunk.n)

	for index = 1, chunk.n do
		local quad = chunk.quads[index]

		for vertex = 1, 4 do
			mesh.Position(quad[vertex])
			mesh.TexCoord(0, UV[vertex][1], UV[vertex][2])
			mesh.Color(quad[5], quad[6], quad[7], 255)
			mesh.AdvanceVertex()
		end
	end

	mesh.End()
	chunk.dirty = false
end

hook.Add("PreDrawTranslucentRenderables", "ixGraffitiDraw", function(_, sky, sky3d)
	if (sky or sky3d) then return end

	for key, layer in pairs(layers) do
		local pushed = false
		local gone = false

		if (key ~= 0) then
			if (not IsValid(layer.ent)) then
				for _, list in pairs(layer.kinds) do
					for _, chunk in ipairs(list) do
						if (chunk.mesh) then chunk.mesh:Destroy() end

						total = total - chunk.n
						table.RemoveByValue(allChunks, chunk)
					end
				end

				layers[key] = nil
				gone = true
			else
				cam.PushModelMatrix(layer.ent:GetWorldTransformMatrix())
				pushed = true
			end
		end

		if (not gone) then
			for kind = 1, #mats do
				local list = layer.kinds[kind]

				if (list) then
					render.SetMaterial(mats[kind])

					for _, chunk in ipairs(list) do
						if (chunk.n > 0) then
							if (chunk.dirty) then build(chunk, mats[kind]) end

							chunk.mesh:Draw()
						elseif (chunk.mesh) then
							chunk.mesh:Destroy()
							chunk.mesh = nil
						end
					end
				end
			end
		end

		if (pushed) then cam.PopModelMatrix() end
	end
end)

-- Drops of paint falling from the ceiling (the puddle itself is a normal dot,
-- made when it lands).
local fallingDrops = {}

local function clearAll()
	for _, chunk in ipairs(allChunks) do
		if (chunk.mesh) then chunk.mesh:Destroy() end
	end

	layers, allChunks, total, fallingDrops = {}, {}, 0, {}
end

hook.Add("PostCleanupMap", "ixGraffitiClear", clearAll)
net.Receive("ixGraffitiClear", clearAll)

-- The rag: the drips (and puddles) of the world within the radius.
net.Receive("ixGraffitiWipe", function()
	local pos = net.ReadVector()
	local radiusSqr = net.ReadFloat() ^ 2
	local layer = layers[0]

	if (not layer) then return end

	for kind = SEG, POOL do
		for _, chunk in ipairs(layer.kinds[kind] or {}) do
			local index = 1

			while (index <= chunk.n) do
				local quad = chunk.quads[index]

				if (((quad[1] + quad[3]) * 0.5):DistToSqr(pos) <= radiusSqr) then
					chunk.quads[index] = chunk.quads[chunk.n]
					chunk.quads[chunk.n] = nil
					chunk.n = chunk.n - 1
					total = total - 1
					chunk.dirty = true
				else
					index = index + 1
				end
			end
		end
	end
end)

-- The rag that erases: every dot (any kind) within the radius, on one entity
-- (the world or a prop) when the server names one, or on all.
net.Receive("ixGraffitiErase", function()
	local pos = net.ReadVector()
	local radiusSqr = net.ReadFloat() ^ 2
	local only = net.ReadBool() and net.ReadEntity() or nil

	for key, layer in pairs(layers) do
		local ent = layer.ent

		if ((key == 0 or IsValid(ent)) and (only == nil or (only == game.GetWorld() and key == 0) or only == ent)) then
			for _, list in pairs(layer.kinds) do
				for _, chunk in ipairs(list) do
					local index = 1

					while (index <= chunk.n) do
						-- The stored position (local to the prop, for props).
						local where = chunk.quads[index][8]

						if (key ~= 0) then where = ent:LocalToWorld(where) end

						if (where:DistToSqr(pos) <= radiusSqr) then
							chunk.quads[index] = chunk.quads[chunk.n]
							chunk.quads[chunk.n] = nil
							chunk.n = chunk.n - 1
							total = total - 1
							chunk.dirty = true
						else
							index = index + 1
						end
					end
				end
			end
		end
	end
end)

net.Receive("ixGraffitiDots", function()
	for _ = 1, net.ReadUInt(8) do
		local kind = net.ReadUInt(3)
		local pos = net.ReadVector()
		local normal = net.ReadNormal()
		local col = Color(net.ReadUInt(8), net.ReadUInt(8), net.ReadUInt(8))
		local size = net.ReadFloat()
		local ent = net.ReadEntity()

		-- (kind 0 and 7+ are not textures: nothing from the network is trusted)
		if (mats[kind] and (ent == game.GetWorld() or IsValid(ent))) then
			addQuad(ent, kind, pos, normal, col, size)
		end
	end
end)

net.Receive("ixGraffitiDrop", function()
	fallingDrops[#fallingDrops + 1] = {
		from = net.ReadVector(), to = net.ReadVector(), dur = net.ReadFloat(),
		col = Color(net.ReadUInt(8), net.ReadUInt(8), net.ReadUInt(8)), t0 = CurTime()
	}
end)

hook.Add("PostDrawTranslucentRenderables", "ixGraffitiDrops", function(_, sky, sky3d)
	if (sky or sky3d or #fallingDrops == 0) then return end

	render.SetColorMaterial()

	local now = CurTime()

	for index = #fallingDrops, 1, -1 do
		local drop = fallingDrops[index]
		local elapsed = now - drop.t0

		if (elapsed >= drop.dur) then
			table.remove(fallingDrops, index)
		else
			-- Free fall: the distance grows with the square of the time.
			local fraction = (elapsed / drop.dur) ^ 2

			render.DrawSphere(LerpVector(fraction, drop.from, drop.to), 0.9, 8, 8, drop.col)
		end
	end
end)

-- The colored part of a can (the sub-material ".../graffiti-swep/color") in
-- any color.
local colorMats = {}

function G.ColorMat(col)
	local key = col.r .. "_" .. col.g .. "_" .. col.b

	if (not colorMats[key]) then
		colorMats[key] = CreateMaterial("ixgraffiti_can_" .. key, "VertexLitGeneric", {
			["$basetexture"] = "effects/textures/white",
			["$color2"] = string.format("[%f %f %f]", col.r / 255, col.g / 255, col.b / 255),
			["$model"] = 1
		})
	end

	return colorMats[key]
end

function G.PaintModel(model, col)
	for index, material in ipairs(model:GetMaterials()) do
		if (string.find(material, "graffiti-swep/color", 1, true)) then
			model:SetSubMaterial(index - 1, "!" .. G.ColorMat(col):GetName())
		end
	end
end
