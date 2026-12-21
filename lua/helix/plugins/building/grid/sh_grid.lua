-- Shared grid-cell math for the construction system: a fixed MAIN grid that
-- never changes (the absolute reference every placement is measured
-- against), and a SECONDARY grid that subdivides it automatically to match
-- whatever prop is currently being placed - finer for a small prop, coarser
-- for a large one - which is what placement actually snaps to.
ix.grid = ix.grid or {}

ix.config.Add("buildingGridSize", 16, "Size (in units) of one MAIN world grid cell. This never changes per-prop - see ix.grid.GetLayout for the per-prop secondary grid.", nil, {
    data = {min = 4, max = 128, decimals = 0},
    category = "Building"
})

local MAX_SUBDIVISIONS = 16

-- Held Shift while placing: every main cell is cut into this many slices
-- per side whatever the prop's size, for fine positioning.
ix.config.Add("buildingGridFineSubdivisions", 9, "Slices per side of a main grid cell while E is held when placing a building prop (the fine grid).", nil, {
    data = {min = 2, max = MAX_SUBDIVISIONS, decimals = 0},
    category = "Building"
})

function ix.grid.GetCellSize()
    -- (set for a moment by the tools' grid: a finer one for small objects)
    return ix.grid.cellOverride or ix.config.Get("buildingGridSize", 16)
end

ix.config.Add("buildingReachScale", 1.5, "How much farther a prop can be placed per unit of its own size: reach = 200 + (largest dimension of the prop) x this. 0 = the same reach for every prop.", nil, {
    data = {min = 0, max = 10, decimals = 1},
    category = "Building"
})

-- The reach of the construction tool for a prop that needs none of the
-- scale: where a small prop can be put.
ix.grid.BASE_REACH = 200
-- However big the prop, never farther than this.
ix.grid.MAX_REACH = 5000

-- The largest dimension of the entity's hull.
function ix.grid.GetSize(entity)
    local mins, maxs = entity:OBBMins(), entity:OBBMaxs()

    return math.max(maxs.x - mins.x, maxs.y - mins.y, maxs.z - mins.z)
end

-- How far from the player's eyes a prop can be aimed and placed: the base
-- reach, plus more the bigger the prop is - a big prop is hard to put down
-- if it can't be held far away. The client's aim and the server's check both
-- use this, so they always agree.
function ix.grid.GetReach(entity)
    local reach = ix.grid.BASE_REACH + ix.grid.GetSize(entity) * ix.config.Get("buildingReachScale", 1.5)

    return math.min(reach, ix.grid.MAX_REACH)
end

-- The entity's footprint (x, y size): the box that encloses its hull once
-- turned. `orientation` is a yaw in degrees, or a full Angle (pitch, yaw,
-- roll) for a prop that's tilted too. At a quarter turn about the vertical
-- that's just the width and length swapped; in between, it's larger than
-- either.
function ix.grid.GetFootprint(entity, orientation)
    if (orientation ~= nil and not isnumber(orientation)) then
        local width, length = ix.grid.GetOrientedExtent(entity, orientation)

        return width, length
    end

    local yaw = orientation
    local mins, maxs = entity:OBBMins(), entity:OBBMaxs()
    local sizeX, sizeY = maxs.x - mins.x, maxs.y - mins.y
    local radians = math.rad(yaw or 0)
    local cos, sin = math.abs(math.cos(radians)), math.abs(math.sin(radians))

    -- Float noise at exact quarter turns would leave a hair of the other axis.
    if (cos < 1e-9) then cos = 0 end
    if (sin < 1e-9) then sin = 0 end

    return sizeX * cos + sizeY * sin, sizeX * sin + sizeY * cos
end

-- How a prop sits once turned by `orientation` (an Angle, relative to the
-- grid it's on - its yaw is the turn about the vertical, its pitch and roll
-- tilt it): returns (width, length, bottom).
--   width, length: the size, along the grid's x and y, of the box enclosing
--                  the prop's hull - what it takes up on the grid.
--   bottom:        the height of its lowest point, from the entity's origin
--                  and measured on its real mesh (see GetVisualBounds): put
--                  the origin at the surface height minus this and the prop
--                  rests on the surface, whatever way it's turned.
-- The box is symmetric around the hull's center, so the footprint stays
-- centered on that center however the prop is turned.
function ix.grid.GetOrientedExtent(entity, orientation)
    local hullMins, hullMaxs = entity:OBBMins(), entity:OBBMaxs()
    local visualMins, visualMaxs = ix.grid.GetVisualBounds(entity)

    local function Corners(mins, maxs)
        local corners = {}

        for _, x in ipairs({mins.x, maxs.x}) do
            for _, y in ipairs({mins.y, maxs.y}) do
                for _, z in ipairs({mins.z, maxs.z}) do
                    local corner = Vector(x, y, z)

                    corner:Rotate(orientation)
                    corners[#corners + 1] = corner
                end
            end
        end

        return corners
    end

    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge

    for _, corner in ipairs(Corners(hullMins, hullMaxs)) do
        minX, maxX = math.min(minX, corner.x), math.max(maxX, corner.x)
        minY, maxY = math.min(minY, corner.y), math.max(maxY, corner.y)
    end

    local bottom = math.huge

    for _, corner in ipairs(Corners(visualMins, visualMaxs)) do
        bottom = math.min(bottom, corner.z)
    end

    return maxX - minX, maxY - minY, bottom
end

-- The entity's real OBB center, in WORLD space - computed the same way
-- everywhere it's needed (positioning the ghost in ix_building.lua, and
-- drawing it in grid/cl_grid_draw.lua). entity:OBBCenter() is deliberately
-- NOT used for this: it does not reliably match (OBBMins() + OBBMaxs()) *
-- 0.5 for every entity (a clientside ghost prop included), and every other
-- calculation in this system assumes that exact midpoint - using the
-- built-in there instead of this function is what made the drawn grid and
-- the ghost's real position drift apart.
function ix.grid.GetWorldCenter(entity)
    local mins, maxs = entity:OBBMins(), entity:OBBMaxs()
    local localCenter = (mins + maxs) * 0.5

    return entity:LocalToWorld(localCenter)
end

-- The model's REAL extent: the bounds of its actual mesh, not the hull
-- OBBMins/OBBMaxs report (which carries a small safety margin around the
-- model - 0.25 units each side on the hunter blocks and plates, so a prop
-- sat by its hull floats half a unit above what it rests on). Used for
-- every height at which two props touch. Read from the client's mesh data
-- once per model and kept; falls back to the hull wherever the mesh isn't
-- available (the server, or a model with no/too much mesh data).
local MAX_MESH_VERTICES = 30000
local visualBoundsCache = {}

local function MeasureMeshBounds(model)
    local ok, meshes = pcall(util.GetModelMeshes, model)

    if (not ok or not istable(meshes)) then return nil end

    local mins, maxs
    local count = 0

    for _, mesh in ipairs(meshes) do
        for _, vertex in ipairs(mesh.triangles or {}) do
            count = count + 1

            if (count > MAX_MESH_VERTICES) then return nil end

            local pos = vertex.pos

            if (not mins) then
                mins, maxs = Vector(pos.x, pos.y, pos.z), Vector(pos.x, pos.y, pos.z)
            else
                mins.x, mins.y, mins.z = math.min(mins.x, pos.x), math.min(mins.y, pos.y), math.min(mins.z, pos.z)
                maxs.x, maxs.y, maxs.z = math.max(maxs.x, pos.x), math.max(maxs.y, pos.y), math.max(maxs.z, pos.z)
            end
        end
    end

    return mins and {mins = mins, maxs = maxs} or nil
end

-- Returns (mins, maxs) in the entity's local space. Read-only: the vectors
-- are shared between every entity using the same model.
function ix.grid.GetVisualBounds(entity)
    local model = entity:GetModel()

    if (CLIENT and model and model ~= "") then
        local cached = visualBoundsCache[model]

        if (cached == nil) then
            cached = MeasureMeshBounds(model) or false
            visualBoundsCache[model] = cached
        end

        if (cached) then return cached.mins, cached.maxs end
    end

    return entity:OBBMins(), entity:OBBMaxs()
end

-- Picks how the MAIN cell is subdivided for a prop of this footprint, so
-- that the prop covers a WHOLE number of secondary cells on both axes:
-- tries 1, 2, 3... slices per main cell (always an exact divisor, so the
-- white grid always lines up with the blue one) and keeps the first whose
-- cells the prop fills almost exactly - within a tolerance that absorbs
-- the small margin a model's collision bounds carry around its mesh.
-- Falls back to the closest fit if none is within tolerance.
-- The number of cells the prop covers is fixed here, once, and never
-- depends on where the prop is aimed - see SnapFootprint.
-- `cellW`/`cellL` are the main cell's size on each axis: both the world
-- cell size on the ground, but a prop's own top surface has its cells
-- fitted to it (see GetSurfaceFrame), which can differ very slightly
-- between the two axes.
-- With `fine` (Shift) the subdivision isn't searched for: it's the fixed
-- fine one from the config, and the prop simply covers however many of
-- those small cells it spans.
function ix.grid.GetLayout(width, length, cellW, cellL, fine)
    cellW = cellW or ix.grid.GetCellSize()
    cellL = cellL or cellW

    local function Build(subdivisions)
        local stepX, stepY = cellW / subdivisions, cellL / subdivisions
        local cellsX = math.max(1, math.Round(width / stepX))
        local cellsY = math.max(1, math.Round(length / stepY))

        return {
            subdivisions = subdivisions,
            stepX = stepX,
            stepY = stepY,
            cellsX = cellsX,
            cellsY = cellsY,
            fitError = math.max(math.abs(cellsX * stepX - width), math.abs(cellsY * stepY - length))
        }
    end

    if (fine) then
        return Build(math.Clamp(ix.config.Get("buildingGridFineSubdivisions", 9), 2, MAX_SUBDIVISIONS))
    end

    local tolerance = math.max(0.25, math.min(width, length) * 0.04)
    local best

    for subdivisions = 1, MAX_SUBDIVISIONS do
        local candidate = Build(subdivisions)

        if (not best or candidate.fitError < best.fitError - 0.0001) then
            best = candidate
        end

        if (candidate.fitError <= tolerance) then break end
    end

    return best
end

-- Places a footprint of the layout's fixed cell count so that its edges
-- land exactly on secondary grid lines, as close as possible to the
-- desired center. The occupied size is always cellsX/cellsY whole cells,
-- so the result is the same shape wherever it's aimed: on an even count
-- the center falls on a grid line, on an odd count in the middle of a cell.
-- Returns (centerX, centerY, width, length) of the occupied cells.
-- Given a surface `frame` the block is also kept inside it: clamped to
-- the surface's edges, which are themselves on the lattice, so it still
-- lands exactly on grid lines.
-- With `centerOnVertex` (Alt) the CENTER is what goes on the grid instead:
-- on the nearest crossing of two lines, wherever that leaves the edges.
-- With `overhang` (Shift) the block may stick out past the surface's edges:
-- only its CENTER has to stay over the surface, so at the very edge half of it
-- is outside. It still lands on grid lines (the lattice goes on past the edge).
function ix.grid.SnapFootprint(desiredX, desiredY, layout, frame, centerOnVertex, overhang)
    local function SnapAxis(desired, cells, step, extent)
        local size = cells * step
        local minEdge

        if (centerOnVertex) then
            minEdge = math.Round(desired / step) * step - size / 2
        else
            minEdge = math.Round((desired - size / 2) / step) * step
        end

        if (extent and overhang) then
            if (centerOnVertex) then
                minEdge = math.Clamp(minEdge, -size / 2, extent - size / 2)
            else
                -- The outermost positions whose edges are on the lattice and
                -- whose center is still over the surface.
                local lowest = math.ceil(-size / 2 / step - 1e-6) * step
                local highest = math.floor((extent - size / 2) / step + 1e-6) * step

                if (lowest <= highest) then
                    minEdge = math.Clamp(minEdge, lowest, highest)
                end
            end
        elseif (extent) then
            minEdge = math.Clamp(minEdge, 0, math.max(0, extent - size))
        end

        return minEdge + size / 2, size
    end

    local centerX, width = SnapAxis(desiredX, layout.cellsX, layout.stepX, frame and frame.sizeX)
    local centerY, length = SnapAxis(desiredY, layout.cellsY, layout.stepY, frame and frame.sizeY)

    return centerX, centerY, width, length
end

-- A "frame" is the coordinate space a grid lives in: x/y measured along
-- the grid's own axes from its origin, z up from it. The WORLD frame is
-- the map's own axes (an endless grid anchored on the map origin); a
-- SURFACE frame is the top face of a prop, so a grid on that prop turns
-- and moves with it and starts flush at its edge.
function ix.grid.WorldFrame()
    local cellSize = ix.grid.GetCellSize()

    return {cellW = cellSize, cellL = cellSize, origin = vector_origin, angles = angle_zero}
end

-- The grid on top of `support`, or nil if it can't host one (the map, a
-- living thing, something tilted over, or a face too small to matter).
-- Its main cells are fitted to the face - the cell size rounded to a whole
-- number of cells across, so a plate cut to 3 cells wide gets exactly 3
-- cells, edge to edge, instead of 3 and a sliver.
function ix.grid.GetSurfaceFrame(support)
    if (not IsValid(support) or support:IsWorld() or support:IsPlayer() or support:IsNPC() or support:IsRagdoll()) then
        return nil
    end

    if (support:GetUp().z < 0.98) then return nil end

    local mins, maxs = support:OBBMins(), support:OBBMaxs()
    local sizeX, sizeY = maxs.x - mins.x, maxs.y - mins.y

    if (sizeX < 4 or sizeY < 4) then return nil end

    local cellSize = ix.grid.GetCellSize()
    local cellsX = math.max(1, math.Round(sizeX / cellSize))
    local cellsY = math.max(1, math.Round(sizeY / cellSize))

    -- The face props actually rest on is the model's visible top, not the
    -- top of its hull, which sits a little above it.
    local _, visualMaxs = ix.grid.GetVisualBounds(support)

    return {
        isSurface = true,
        support = support,
        origin = support:LocalToWorld(Vector(mins.x, mins.y, visualMaxs.z)),
        angles = support:GetAngles(),
        sizeX = sizeX,
        sizeY = sizeY,
        cellsX = cellsX,
        cellsY = cellsY,
        cellW = sizeX / cellsX,
        cellL = sizeY / cellsY
    }
end

-- The grid on one FACE of a prop - a side, the back, a tilted top - laid out
-- exactly like the grid on top of a prop: starting flush at the face's
-- corner, its main cells fitted to the face so a face 3 cells wide gets 3
-- whole cells edge to edge, its red post at the face's middle. `normal` is
-- the face aimed at; the face is whichever of the prop's six (along its own
-- axes) it points at, or nil when it points at none of them (a prop turned
-- on a diagonal) or the face is too small. On a vertical face the grid's x
-- runs horizontally along it and its y goes up, so a wall of props reads the
-- same way up everywhere; its z, out of the face, is where props go.
function ix.grid.GetFaceFrame(support, normal)
    if (not IsValid(support) or support:IsWorld() or support:IsPlayer() or support:IsNPC() or support:IsRagdoll()) then
        return nil
    end

    local center = support:LocalToWorld(vector_origin)
    local axes = {}

    for i, unit in ipairs({Vector(1, 0, 0), Vector(0, 1, 0), Vector(0, 0, 1)}) do
        axes[i] = support:LocalToWorld(unit) - center
        axes[i]:Normalize()
    end

    -- Which face: the axis (and side of it) closest to the normal.
    local axis, sign, best = nil, 1, 0.9

    for i = 1, 3 do
        local dot = normal:Dot(axes[i])

        if (math.abs(dot) > best) then
            axis, sign, best = i, dot > 0 and 1 or -1, math.abs(dot)
        end
    end

    if (not axis) then return nil end

    local faceNormal = axes[axis] * sign
    local others = {}

    for i = 1, 3 do
        if (i ~= axis) then others[#others + 1] = i end
    end

    -- x: the more horizontal of the face's two edges; y = z cross x, which
    -- is made to point up by turning x about when it doesn't.
    local first, second = others[1], others[2]

    if (math.abs(axes[second].z) < math.abs(axes[first].z)) then
        first, second = second, first
    end

    local xAxis = axes[first]
    local yAxis = faceNormal:Cross(xAxis)

    if (yAxis.z < -0.001) then
        xAxis = xAxis * -1
        yAxis = yAxis * -1
    end

    local mins, maxs = support:OBBMins(), support:OBBMaxs()
    local sizeX = (first == 1 and maxs.x - mins.x) or (first == 2 and maxs.y - mins.y) or (maxs.z - mins.z)
    local sizeY = (second == 1 and maxs.x - mins.x) or (second == 2 and maxs.y - mins.y) or (maxs.z - mins.z)

    if (sizeX < 4 or sizeY < 4) then return nil end

    -- The face's middle, on the plane the model actually shows (not the hull's).
    local visualMins, visualMaxs = ix.grid.GetVisualBounds(support)
    local middle = Vector((mins.x + maxs.x) / 2, (mins.y + maxs.y) / 2, (mins.z + maxs.z) / 2)
    local plane = sign > 0 and visualMaxs or visualMins

    if (axis == 1) then middle.x = plane.x elseif (axis == 2) then middle.y = plane.y else middle.z = plane.z end

    local middleWorld = support:LocalToWorld(middle)
    local cellSize = ix.grid.GetCellSize()
    local cellsX = math.max(1, math.Round(sizeX / cellSize))
    local cellsY = math.max(1, math.Round(sizeY / cellSize))

    return {
        isSurface = true,
        isFace = true,
        support = support,
        faceNormal = faceNormal,
        origin = middleWorld - xAxis * (sizeX / 2) - yAxis * (sizeY / 2),
        angles = xAxis:AngleEx(faceNormal),
        sizeX = sizeX,
        sizeY = sizeY,
        cellsX = cellsX,
        cellsY = cellsY,
        cellW = sizeX / cellsX,
        cellL = sizeY / cellsY
    }
end

function ix.grid.FrameToWorld(frame, x, y, z)
    return (LocalToWorld(Vector(x, y, z or 0), angle_zero, frame.origin, frame.angles))
end

function ix.grid.FrameToLocal(frame, worldPos)
    local localPos = WorldToLocal(worldPos, angle_zero, frame.origin, frame.angles)

    return localPos.x, localPos.y, localPos.z
end

-- How high a prop can be raised off the surface it's on (E), and so how far
-- off the aimed spot it can end up.

-- A surface with a normal this close to horizontal is a wall.
local WALL_NORMAL_Z = 0.5

function ix.grid.IsWall(normal)
    return math.abs(normal.z) < WALL_NORMAL_Z
end

-- The grid on a wall (or the side of a prop): a vertical plane through
-- `hitPos`, its x axis horizontal along the wall and its y axis up, anchored
-- on the point of the plane nearest the map origin - so on a wall facing a
-- map axis the lines are the world grid's own, and elsewhere they still sit
-- at whole cells from that point. Its z axis (the "up" of anything placed on
-- it) is the wall's normal, out of the wall.
function ix.grid.WallFrame(hitPos, normal)
    local cellSize = ix.grid.GetCellSize()
    local n = Vector(normal.x, normal.y, normal.z)

    n:Normalize()

    -- Walls facing a map axis (nearly all of them) are made exact, so the
    -- grid doesn't wobble with the hit point's float noise.
    if (math.abs(n.x) > 0.995) then
        n = Vector(n.x > 0 and 1 or -1, 0, 0)
    elseif (math.abs(n.y) > 0.995) then
        n = Vector(0, n.y > 0 and 1 or -1, 0)
    end

    local along = Vector(0, 0, 1):Cross(n)

    along:Normalize()

    return {
        cellW = cellSize,
        cellL = cellSize,
        origin = n * (math.Round(n:Dot(hitPos) * 100) / 100),
        angles = along:AngleEx(n),
        isWall = true,
        wallNormal = n
    }
end

-- The same grid without its edges: the grid of a prop's top, carried on past
-- the prop. Used when the grid is locked (Shift), so the object can be moved
-- anywhere on the plane it was locked to.
function ix.grid.UnboundedFrame(frame)
    if (not frame.cellsX) then return frame end

    local copy = table.Copy(frame)

    copy.cellsX, copy.cellsY, copy.unbounded = nil, nil, true

    return copy
end

-- Where a footprint of this size goes on `frame` when aimed at `hitPos`: the
-- grid's subdivision for it and the occupied cells' center and size, in the
-- frame's own space. `localZ` is the height of the surface in frame space and
-- `normal` the direction "up" from it. `unbounded`: ignore the frame's edges.
-- `modes` (optional): `fine` for the very fine subdivision, which also lets
-- the prop overhang the edges of a prop's grid (E), `vertex` to center the
-- prop on a grid crossing (Alt).
function ix.grid.ResolveOnFrame(frame, hitPos, normal, localZ, width, length, modes, unbounded)
    modes = modes or {}

    local layout = ix.grid.GetLayout(width, length, frame.cellW, frame.cellL, modes.fine)
    local localX, localY = ix.grid.FrameToLocal(frame, hitPos)
    local bounds = (frame.sizeX and not (unbounded or frame.unbounded)) and frame or nil
    local centerX, centerY, snappedWidth, snappedLength = ix.grid.SnapFootprint(localX, localY, layout, bounds, modes.vertex, modes.fine)

    return {
        frame = frame,
        layout = layout,
        centerX = centerX,
        centerY = centerY,
        width = snappedWidth,
        length = snappedLength,
        localZ = localZ,
        normal = normal
    }
end

-- Everything about where a prop of this footprint goes when aimed at
-- `hitPos` on `support` (the entity under the crosshair, `normal` being the
-- face hit): the grid it lands on, that grid's subdivision for this prop,
-- and the occupied cells' center and size, all in the frame's own space.
-- Aimed at the top of a prop big enough to hold it, that's the prop's own
-- local grid; aimed at another face of one, the grid of that face; aimed at
-- a wall, a vertical grid on it; anywhere else, the world grid. See ResolveOnFrame for the rest.
function ix.grid.Resolve(support, hitPos, normal, width, length, modes)
    modes = modes or {}

    if (IsValid(support) and not support:IsWorld() and normal:Dot(support:GetUp()) > 0.9) then
        local frame = ix.grid.GetSurfaceFrame(support)

        if (frame) then
            local layout = ix.grid.GetLayout(width, length, frame.cellW, frame.cellL, modes.fine)
            -- A prop is allowed past the edges (even to be bigger than the
            -- surface) when overhanging, with the fine grid (E).
            local fits = modes.fine or (layout.cellsX * layout.stepX <= frame.sizeX + 0.01
                and layout.cellsY * layout.stepY <= frame.sizeY + 0.01)

            if (fits) then
                return ix.grid.ResolveOnFrame(frame, hitPos, support:GetUp(), 0, width, length, modes)
            end
        end
    end

    -- Any other face of a prop (its sides, a tilted top) has a grid of its own
    -- too, laid out like the one on top.
    local face = IsValid(support) and not support:IsWorld() and ix.grid.GetFaceFrame(support, normal) or nil

    if (face) then
        local layout = ix.grid.GetLayout(width, length, face.cellW, face.cellL, modes.fine)
        local fits = modes.fine or (layout.cellsX * layout.stepX <= face.sizeX + 0.01
            and layout.cellsY * layout.stepY <= face.sizeY + 0.01)

        if (fits) then
            return ix.grid.ResolveOnFrame(face, hitPos, face.faceNormal, 0, width, length, modes)
        end
    end

    -- Otherwise the world's grid, or a wall's. Where the surface is a prop's,
    -- it's at the prop's face as the model shows it - not where the line of
    -- sight struck, which is on the (slightly larger) hull: that's what held
    -- props off the surface they were meant to rest on.
    if (ix.grid.IsWall(normal)) then
        local frame = ix.grid.WallFrame(face and face.origin or hitPos, face and face.faceNormal or normal)

        return ix.grid.ResolveOnFrame(frame, hitPos, frame.wallNormal, 0, width, length, modes)
    end

    if (face and math.abs(face.faceNormal.z) > 0.99) then
        return ix.grid.ResolveOnFrame(ix.grid.WorldFrame(), hitPos, face.faceNormal, face.origin.z, width, length, modes)
    end

    return ix.grid.ResolveOnFrame(ix.grid.WorldFrame(), hitPos, normal, hitPos.z, width, length, modes)
end

-- Where the placed entity's ORIGIN goes for a placement `result`, given the
-- hull's center in the entity's own space, how the prop is turned relative
-- to the grid, the height of its lowest point from its origin (see
-- GetOrientedExtent) and how far it's raised off the surface. The footprint
-- is centered on the hull's center, which is rarely the origin (a model
-- whose pivot is at a corner, say), and the prop rests on its lowest point.
function ix.grid.GetPlacementOrigin(result, hullCenter, relativeAngles, bottom)
    local offset = Vector(hullCenter.x, hullCenter.y, hullCenter.z)

    offset:Rotate(relativeAngles)

    local contact = ix.grid.FrameToWorld(result.frame, result.centerX - offset.x, result.centerY - offset.y, result.localZ)

    return contact - result.normal * bottom
end

-- Where the line of sight `direction` from `eye` meets the plane of a grid
-- (through the surface of `frame` at `localZ`, facing `normal`): the point,
-- or nil when it's looking away from it, along it, or farther than
-- `maxDistance`.
function ix.grid.TracePlane(frame, localZ, normal, eye, direction, maxDistance)
    local facing = direction:Dot(normal)

    if (math.abs(facing) < 0.02) then return nil end

    local onPlane = ix.grid.FrameToWorld(frame, 0, 0, localZ)
    local distance = (onPlane - eye):Dot(normal) / facing

    if (distance <= 0 or distance > maxDistance) then return nil end

    return eye + direction * distance
end
