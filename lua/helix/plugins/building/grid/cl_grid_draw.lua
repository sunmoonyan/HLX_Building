-- Draws the placement grids while a building tool (ix_building, ix_hammer) has a ghost out:
-- the MAIN grid (blue), a SECONDARY grid (grey) subdividing EACH blue cell
-- to suit the prop being placed, and the cells the prop occupies (green).
-- Everything is drawn from the weapon's own placement result (see
-- ix.grid.Resolve), in that result's frame: the world's grid on the ground,
-- or the grid on top of a prop when the ghost is aimed at one.
--
-- Both grids fade out in a circle around the ghost. The lines are cut to that
-- circle and into just a few pieces (one opaque, a handful along each fade),
-- and the resulting segments are kept between frames: they are only worked
-- out again when something they depend on changes (the cell aimed at, the
-- prop, the surface), not every frame.
-- The main grid is in the interface's color (the config of Helix's scheme); the
-- color is kept here and updated before each draw.
local MAIN_GRID_COLOR = Color(60, 140, 255, 220)
local MAIN_GRID_ALPHA = 220

local function UpdateMainGridColor()
    local theme = ix.config.Get("color")

    MAIN_GRID_COLOR.r, MAIN_GRID_COLOR.g, MAIN_GRID_COLOR.b, MAIN_GRID_COLOR.a = theme.r, theme.g, theme.b, MAIN_GRID_ALPHA
end
local SUB_GRID_COLOR = Color(190, 190, 190, 110)
local FOOTPRINT_OUTLINE_COLOR = Color(90, 230, 130, 220)
local FOOTPRINT_FILL_COLOR = Color(90, 230, 130, 45)
-- ...and when the prop can't be placed there (nothing would hold it up).
local BLOCKED_OUTLINE_COLOR = Color(255, 70, 60, 230)
local BLOCKED_FILL_COLOR = Color(255, 60, 50, 60)

-- What is drawn first and what matters most: the prop's footprint (a filled
-- green rectangle with its outline), then the blue grid, then the grey
-- subdivisions last. Each layer also sits a hair above the one under it, so
-- that where two of them share the same spot the more important one is the
-- one seen, whatever the depth buffer would have made of it.
local FILL_LIFT = 0.04
local BLUE_LIFT = 0.08
local OUTLINE_LIFT = 0.12

-- How far the grids are drawn, in main cells, measured from the ghost's
-- center to the corner of the prop (the green outline) and then past it. The
-- cells themselves never change size: only how much of the grid is shown
-- grows with the prop.
local GRID_MARGIN = 6        -- blue grid: cells past the prop's corner
local MIN_MAIN_GRID_RADIUS = 6
local MAX_MAIN_GRID_RADIUS = 48
local SUB_MARGIN = 2         -- grey grid: cells past the prop's corner...
local SUB_MIN_MARGIN = 0.75  -- ...but never less than this, whatever the cost
local SUB_MIN_RADIUS = 2.5
-- Roughly how many grey lines the grey grid may have before its margin is
-- trimmed (every subdivision line costs drawing time).
local SUB_LINE_BUDGET = 700

-- Lines on a prop's top face sit this far above it, or they z-fight with
-- the face they're drawn on.
local SURFACE_LIFT = 0.2
-- With Shift held (precision), the middle of a prop's own grid is shown: a
-- small red cross, flat on the surface, and two yellow lines through it,
-- along the grid's two axes, that show where the halves are.
local CENTER_MARK_COLOR = Color(255, 40, 40, 255)
local CENTER_MARK_SIZE = 2
local CENTER_LINE_COLOR = Color(255, 215, 40, 200)
local CENTER_LINE_LIFT = 0.16
-- A line or the cross turns green when the prop's middle is on it (within
-- this many units).
local CENTER_ALIGNED_COLOR = Color(30, 255, 90, 255)
local CENTER_ALIGNED_TOLERANCE = 0.05

-- A fade: fully opaque up to FADE_START of the way to the edge (or past the
-- prop's own edge for a big prop), then smoothly to nothing.
local FADE_START = 0.3
local MAX_FADE_START = 0.92
-- Each fade is cut into pieces about this long (in main cells), at most this
-- many per side of a line - fewer for the grey grid, which is fainter.
local RAMP_PIECE = 0.5
local MAX_RAMP_PIECES = 8
local MAX_SUB_RAMP_PIECES = 4

-- The grids are drawn around a center that is only moved when the ghost has
-- got this far from it (in main cells), not at every little step the ghost
-- makes: the fade is wide, so a center off by this much can't be seen, but
-- rebuilding the lines is the expensive part. With Shift held the ghost steps
-- by a ninth of a cell, so this is what keeps it from rebuilding every frame.
local RECENTER_DISTANCE = 0.5

-- The fade being worked on: its center and radius in the frame's units, and
-- the fraction of the radius that stays opaque. Set before each grid is built.
local fadeCenterX, fadeCenterY, fadeRadius, fadeInner = 0, 0, 1, 0.3

-- 1 at the center of the fade, 0 at its edge, eased in between.
local function FadeAt(x, y)
    local distance = math.sqrt((x - fadeCenterX) ^ 2 + (y - fadeCenterY) ^ 2) / fadeRadius

    if (distance <= fadeInner) then return 1 end
    if (distance >= 1) then return 0 end

    local t = (1 - distance) / (1 - fadeInner)

    return t * t * (3 - 2 * t)
end

-- The segments to draw, in the world, and how many of them there are; and
-- what they were built from. The segment tables, their vectors and colors are
-- kept and reused by every rebuild - making thousands of new ones each time
-- is what makes the garbage collector stall the game.
local segments, segmentCount = {}, 0
local builtFor, builtCenterX, builtCenterY

-- The frame being built, in the world: its origin and where one unit along
-- each of its axes leads. Worked out once per rebuild from FrameToWorld, so
-- that the segments' positions are plain arithmetic after that.
local originX, originY, originZ = 0, 0, 0
local axisXx, axisXy, axisXz = 1, 0, 0
local axisYx, axisYy, axisYz = 0, 1, 0
local axisZx, axisZy, axisZz = 0, 0, 1

local function SetFrameAxes(frame)
    local origin = ix.grid.FrameToWorld(frame, 0, 0, 0)
    local alongX = ix.grid.FrameToWorld(frame, 1, 0, 0)
    local alongY = ix.grid.FrameToWorld(frame, 0, 1, 0)
    local alongZ = ix.grid.FrameToWorld(frame, 0, 0, 1)

    originX, originY, originZ = origin.x, origin.y, origin.z
    axisXx, axisXy, axisXz = alongX.x - originX, alongX.y - originY, alongX.z - originZ
    axisYx, axisYy, axisYz = alongY.x - originX, alongY.y - originY, alongY.z - originZ
    axisZx, axisZy, axisZz = alongZ.x - originX, alongZ.y - originY, alongZ.z - originZ
end

local function AddSegment(x1, y1, x2, y2, z, color, alpha)
    segmentCount = segmentCount + 1

    local segment = segments[segmentCount]

    if (not segment) then
        segment = {from = Vector(0, 0, 0), to = Vector(0, 0, 0), color = Color(255, 255, 255, 255)}
        segments[segmentCount] = segment
    end

    local from, to, tint = segment.from, segment.to, segment.color

    from.x = originX + axisXx * x1 + axisYx * y1 + axisZx * z
    from.y = originY + axisXy * x1 + axisYy * y1 + axisZy * z
    from.z = originZ + axisXz * x1 + axisYz * y1 + axisZz * z

    to.x = originX + axisXx * x2 + axisYx * y2 + axisZx * z
    to.y = originY + axisXy * x2 + axisYy * y2 + axisZy * z
    to.z = originZ + axisXz * x2 + axisYz * y2 + axisZz * z

    tint.r, tint.g, tint.b, tint.a = color.r, color.g, color.b, color.a * alpha
end

-- Where each piece of the line being built starts and stops (reused).
local stops, stopCount = {}, 0

-- One grid line, straight along an axis, cut to the fade's circle and to the
-- surface (alongMin/alongMax, nil = endless) and faded along it. `vertical`:
-- the line is at x = `fixed` and runs along y; else at y = `fixed`, along x.
-- Built from few pieces: a fade is a few steps on each side of one opaque
-- stretch, wherever the line crosses the circle.
local function AddFadedLine(frame, vertical, fixed, alongMin, alongMax, z, color, maxRampPieces)
    local centerFixed = vertical and fadeCenterX or fadeCenterY
    local centerAlong = vertical and fadeCenterY or fadeCenterX

    local offset = math.abs(fixed - centerFixed)

    if (offset >= fadeRadius) then return end

    -- Half the line that's inside the circle, and half of what's inside the
    -- opaque part of it.
    local half = math.sqrt(fadeRadius ^ 2 - offset ^ 2)
    local innerRadius = fadeInner * fadeRadius
    local innerHalf = offset < innerRadius and math.sqrt(innerRadius ^ 2 - offset ^ 2) or 0

    local low = math.max(centerAlong - half, alongMin or -math.huge)
    local high = math.min(centerAlong + half, alongMax or math.huge)

    if (high - low < 0.01) then return end

    local ramp = half - innerHalf
    local pieces = math.Clamp(math.ceil(ramp / (RAMP_PIECE * frame.cellW)), 1, maxRampPieces)

    -- Where the pieces start and stop, along the line, from the far end of
    -- the circle's chord to the other: a fade, the opaque stretch, a fade.
    stopCount = 0

    for k = 0, pieces do
        stopCount = stopCount + 1
        stops[stopCount] = -half + ramp * k / pieces
    end

    for k = 0, pieces do
        stopCount = stopCount + 1
        stops[stopCount] = innerHalf + ramp * k / pieces
    end

    for i = 1, stopCount - 1 do
        local from = math.Clamp(centerAlong + stops[i], low, high)
        local to = math.Clamp(centerAlong + stops[i + 1], low, high)

        if (to - from > 0.001) then
            local middle = (from + to) / 2
            local alpha = vertical and FadeAt(fixed, middle) or FadeAt(middle, fixed)

            if (alpha > 0.01) then
                if (vertical) then
                    AddSegment(fixed, from, fixed, to, z, color, alpha)
                else
                    AddSegment(from, fixed, to, fixed, z, color, alpha)
                end
            end
        end
    end
end

-- The extent a surface's grid has along each axis (nil: the world's grid has
-- none).
local function Extent(frame)
    if (frame.cellsX) then
        return frame.cellsX * frame.cellW, frame.cellsY * frame.cellL
    end
end

local function BuildMainGrid(frame, z)
    local extentX, extentY = Extent(frame)

    local firstI = math.floor((fadeCenterX - fadeRadius) / frame.cellW)
    local lastI = math.ceil((fadeCenterX + fadeRadius) / frame.cellW)
    local firstJ = math.floor((fadeCenterY - fadeRadius) / frame.cellL)
    local lastJ = math.ceil((fadeCenterY + fadeRadius) / frame.cellL)

    if (extentX) then
        firstI, lastI = math.max(firstI, 0), math.min(lastI, frame.cellsX)
        firstJ, lastJ = math.max(firstJ, 0), math.min(lastJ, frame.cellsY)
    end

    UpdateMainGridColor()

    for i = firstI, lastI do
        AddFadedLine(frame, true, i * frame.cellW, extentY and 0, extentY, z, MAIN_GRID_COLOR, MAX_RAMP_PIECES)
    end

    for j = firstJ, lastJ do
        AddFadedLine(frame, false, j * frame.cellL, extentX and 0, extentX, z, MAIN_GRID_COLOR, MAX_RAMP_PIECES)
    end
end

-- Every main cell is split into `subdivisions` equal slices per side, so the
-- grey lines sit at every multiple of one slice - the same ones across all
-- cells, which lets each run as one long line - except where a blue line
-- already is (every `subdivisions`-th). A subdivisions of 1 draws nothing.
local function BuildSubGrid(frame, subdivisions, z)
    if (subdivisions <= 1) then return end

    local stepX, stepY = frame.cellW / subdivisions, frame.cellL / subdivisions
    local extentX, extentY = Extent(frame)

    local firstI = math.ceil((fadeCenterX - fadeRadius) / stepX)
    local lastI = math.floor((fadeCenterX + fadeRadius) / stepX)
    local firstJ = math.ceil((fadeCenterY - fadeRadius) / stepY)
    local lastJ = math.floor((fadeCenterY + fadeRadius) / stepY)

    if (extentX) then
        firstI, lastI = math.max(firstI, 0), math.min(lastI, frame.cellsX * subdivisions)
        firstJ, lastJ = math.max(firstJ, 0), math.min(lastJ, frame.cellsY * subdivisions)
    end

    for i = firstI, lastI do
        if (i % subdivisions ~= 0) then
            AddFadedLine(frame, true, i * stepX, extentY and 0, extentY, z, SUB_GRID_COLOR, MAX_SUB_RAMP_PIECES)
        end
    end

    for j = firstJ, lastJ do
        if (j % subdivisions ~= 0) then
            AddFadedLine(frame, false, j * stepY, extentX and 0, extentX, z, SUB_GRID_COLOR, MAX_SUB_RAMP_PIECES)
        end
    end
end

local function DrawLine(frame, x1, y1, x2, y2, z, color)
    render.DrawLine(ix.grid.FrameToWorld(frame, x1, y1, z), ix.grid.FrameToWorld(frame, x2, y2, z), color, true)
end

-- The footprint as a filled rectangle, translucent so the lines and the ground
-- show through. A quad is only seen from one side, so it's drawn both ways.
local function DrawFootprintFill(frame, centerX, centerY, width, length, z, color)
    local minX, maxX = centerX - width / 2, centerX + width / 2
    local minY, maxY = centerY - length / 2, centerY + length / 2

    local a = ix.grid.FrameToWorld(frame, minX, minY, z)
    local b = ix.grid.FrameToWorld(frame, maxX, minY, z)
    local c = ix.grid.FrameToWorld(frame, maxX, maxY, z)
    local d = ix.grid.FrameToWorld(frame, minX, maxY, z)

    render.SetColorMaterial()
    render.DrawQuad(a, b, c, d, color)
    render.DrawQuad(d, c, b, a, color)
end

local function DrawFootprintOutline(frame, centerX, centerY, width, length, z, color)
    local minX, maxX = centerX - width / 2, centerX + width / 2
    local minY, maxY = centerY - length / 2, centerY + length / 2

    DrawLine(frame, minX, minY, maxX, minY, z, color)
    DrawLine(frame, maxX, minY, maxX, maxY, z, color)
    DrawLine(frame, maxX, maxY, minX, maxY, z, color)
    DrawLine(frame, minX, maxY, minX, minY, z, color)
end

-- Works the segments of both grids out for this placement, around the given
-- center (which can be a little off the ghost's: see RECENTER_DISTANCE).
local function Rebuild(result, z, centerX, centerY)
    local frame = result.frame
    local cellSize = (frame.cellW + frame.cellL) / 2

    -- From the ghost's center to the corner of its footprint, in cells: the
    -- grids must reach past that, or the prop (the green outline) would sit
    -- on the edge of the lines that are meant to guide it. Plus how far the
    -- ghost can be from the center the grids are built around.
    local cornerCells = math.sqrt((result.width / frame.cellW) ^ 2 + (result.length / frame.cellL) ^ 2) / 2 + RECENTER_DISTANCE
    local subdivisions = result.layout.subdivisions

    segmentCount = 0
    SetFrameAxes(frame)

    local mainRadius = math.Clamp(math.ceil(cornerCells) + GRID_MARGIN, MIN_MAIN_GRID_RADIUS, MAX_MAIN_GRID_RADIUS)

    fadeCenterX, fadeCenterY = centerX, centerY
    fadeRadius = mainRadius * cellSize
    fadeInner = math.min(math.max(FADE_START, (cornerCells + 1) / mainRadius), MAX_FADE_START)
    BuildMainGrid(frame, z + BLUE_LIFT)

    -- Trim the grey grid's margin if it would have too many lines, but never
    -- to less than SUB_MIN_MARGIN past the prop.
    local budgetRadius = SUB_LINE_BUDGET / (4 * math.max(subdivisions, 1))
    local subRadius = math.max(SUB_MIN_RADIUS, math.min(cornerCells + SUB_MARGIN, math.max(budgetRadius, cornerCells + SUB_MIN_MARGIN)))

    fadeRadius = subRadius * cellSize
    fadeInner = math.min(math.max(FADE_START, (cornerCells + 0.5) / subRadius), MAX_FADE_START)
    BuildSubGrid(frame, subdivisions, z)
end

-- What the segments depend on besides their center, as one string to compare.
local function KeyFor(result, z)
    local frame = result.frame
    local origin, angles = frame.origin, frame.angles

    return ("%s|%.3f,%.3f,%.3f|%.3f,%.3f,%.3f|%.4f,%.4f|%d,%d|%.3f,%.3f|%d|%.3f"):format(
        frame.isSurface and (frame.unbounded and "u" or "s") or (frame.isWall and "v" or "w"),
        origin.x, origin.y, origin.z, angles.p, angles.y, angles.r,
        frame.cellW, frame.cellL, frame.cellsX or 0, frame.cellsY or 0,
        result.width, result.length, result.layout.subdivisions, z)
end

-- What it costs, for the debug readout: rebuilds in the last second, how long
-- the last one took, and the hook's average time per frame (all in ms).
local stats = {rebuilds = 0, rebuildsPerSecond = 0, windowStart = 0, lastRebuildMs = 0, hookMs = 0}

-- Drawn BEFORE the translucent entities (not after, as it used to be): the
-- ghost is one of them and doesn't write to the depth buffer, so lines drawn
-- after it showed through it and hid the model. Drawn first, the ghost is
-- drawn over them and the model comes first. (Not in the depth or skybox
-- passes, which have nothing to show.)
hook.Add("PreDrawTranslucentRenderables", "ixBuildingGridDraw", function(drawingDepth, drawingSkybox)
    if (drawingDepth or drawingSkybox) then return end

    local client = LocalPlayer()
    local weapon = IsValid(client) and client:GetActiveWeapon()

    if (not ix.entityplacing.IsBuildingTool(weapon)) then return end

    local ghost = weapon.GhostEntity
    local result = weapon.GridResult

    -- (a tool of the hammer aims at the same grid, with no ghost)
    if (weapon.InToolMode and weapon:InToolMode()) then
        if (not result) then return end
    elseif (not IsValid(ghost) or ghost:GetNoDraw() or not result) then
        return
    end

    local started = SysTime()

    local frame = result.frame
    local z = result.localZ + (frame.isSurface and SURFACE_LIFT or 0)

    -- Rebuild when the prop, the surface or the grid changed - or when the
    -- ghost has gone far enough from the center the lines were built around.
    local key = KeyFor(result, z)
    local recenterDistance = RECENTER_DISTANCE * (frame.cellW + frame.cellL) / 2

    if (key ~= builtFor or not builtCenterX
    or (result.centerX - builtCenterX) ^ 2 + (result.centerY - builtCenterY) ^ 2 > recenterDistance ^ 2) then
        local rebuildStarted = SysTime()

        builtFor, builtCenterX, builtCenterY = key, result.centerX, result.centerY
        Rebuild(result, z, builtCenterX, builtCenterY)

        stats.rebuilds = stats.rebuilds + 1
        stats.lastRebuildMs = (SysTime() - rebuildStarted) * 1000
    end

    if (started - stats.windowStart >= 1) then
        stats.rebuildsPerSecond, stats.rebuilds, stats.windowStart = stats.rebuilds, 0, started
    end

    -- In order of importance: the prop's footprint, then the lines, which
    -- were built blue first and grey after (see Rebuild).
    -- (red when nothing would hold the prop up: it can't be placed here)
    local blocked = weapon.PlaceUnstable == true

    DrawFootprintFill(frame, result.centerX, result.centerY, result.width, result.length, z + FILL_LIFT,
        blocked and BLOCKED_FILL_COLOR or FOOTPRINT_FILL_COLOR)
    DrawFootprintOutline(frame, result.centerX, result.centerY, result.width, result.length, z + OUTLINE_LIFT,
        blocked and BLOCKED_OUTLINE_COLOR or FOOTPRINT_OUTLINE_COLOR)

    for i = 1, segmentCount do
        local segment = segments[i]

        render.DrawLine(segment.from, segment.to, segment.color, true)
    end

    -- Shift held (precision), on a prop's own grid: its middle - a small
    -- cross, and two lines through it along the grid's axes, across the face
    -- and no farther (even on a locked grid carried on past the prop's edges).
    if (frame.isSurface and client:KeyDown(IN_SPEED)) then
        local x, y = frame.sizeX / 2, frame.sizeY / 2
        local lift = z + CENTER_LINE_LIFT

        -- The prop's middle on one of the lines (or on both, at the cross).
        local onHorizontal = math.abs(result.centerY - y) <= CENTER_ALIGNED_TOLERANCE
        local onVertical = math.abs(result.centerX - x) <= CENTER_ALIGNED_TOLERANCE
        local markColor = (onHorizontal and onVertical) and CENTER_ALIGNED_COLOR or CENTER_MARK_COLOR

        DrawLine(frame, 0, y, frame.sizeX, y, lift, onHorizontal and CENTER_ALIGNED_COLOR or CENTER_LINE_COLOR)
        DrawLine(frame, x, 0, x, frame.sizeY, lift, onVertical and CENTER_ALIGNED_COLOR or CENTER_LINE_COLOR)
        DrawLine(frame, x - CENTER_MARK_SIZE, y, x + CENTER_MARK_SIZE, y, lift + 0.02, markColor)
        DrawLine(frame, x, y - CENTER_MARK_SIZE, x, y + CENTER_MARK_SIZE, lift + 0.02, markColor)
    end

    stats.hookMs = stats.hookMs * 0.9 + (SysTime() - started) * 1000 * 0.1
end)

-- Segment count of the grids as last drawn, and what drawing them costs (for
-- the debug readout).
function ix.grid.GetDrawnSegmentCount()
    return segmentCount
end

function ix.grid.GetDrawStats()
    return stats
end

-- Debug readout: the real numbers behind the current placement. Off unless
-- `ix_building_debug 1` is set in the console.
local debugConVar = CreateClientConVar("ix_building_debug", "0", false, false)

hook.Add("HUDPaint", "ixBuildingGridDebugText", function()
    if (not debugConVar:GetBool()) then return end

    local client = LocalPlayer()
    local weapon = IsValid(client) and client:GetActiveWeapon()

    if (not ix.entityplacing.IsBuildingTool(weapon)) then return end

    local ghost = weapon.GhostEntity
    local result = weapon.GridResult

    if (not IsValid(ghost) or ghost:GetNoDraw() or not result) then return end

    local frame, layout = result.frame, result.layout
    local width, length = ix.grid.GetFootprint(ghost, weapon.furnitureAngles)
    local center = ix.grid.GetWorldCenter(ghost)

    local lines = {
        ("model: %s"):format(ghost:GetModel() or "?"),
        ("raw footprint (OBB): %.2f x %.2f"):format(width, length)
    }

    if (frame.isSurface) then
        lines[#lines + 1] = ("LOCAL grid on %s: %.2f x %.2f, %d x %d cells of %.2f x %.2f"):format(
            frame.support:GetModel() or "?", frame.sizeX, frame.sizeY, frame.cellsX, frame.cellsY, frame.cellW, frame.cellL)
    else
        lines[#lines + 1] = ("WORLD grid, main cellSize: %d"):format(frame.cellW)
    end

    local visualMins = ix.grid.GetVisualBounds(ghost)

    lines[#lines + 1] = ("ghost bottom (local z): hull %.3f, visual %.3f"):format(ghost:OBBMins().z, visualMins.z)

    if (frame.isSurface) then
        local _, supportVisualMaxs = ix.grid.GetVisualBounds(frame.support)

        lines[#lines + 1] = ("support top (local z): hull %.3f, visual %.3f"):format(frame.support:OBBMaxs().z, supportVisualMaxs.z)

        local surfaceCenter = ix.grid.FrameToWorld(frame, frame.sizeX / 2, frame.sizeY / 2, 0)

        lines[#lines + 1] = ("red mark (surface center, world): %.2f, %.2f, %.2f"):format(surfaceCenter.x, surfaceCenter.y, surfaceCenter.z)
    end

    local modes = result.modes or {}

    lines[#lines + 1] = ("mode: %s%s"):format(
        modes.fine and "FINE grid (E)" or "auto subdivision",
        modes.vertex and " + CENTER ON VERTEX (Alt)" or " + edges on lines")
    lines[#lines + 1] = ("subdivisions per main cell: %d (step %.3f x %.3f)"):format(layout.subdivisions, layout.stepX, layout.stepY)
    lines[#lines + 1] = ("occupied cells: %d x %d = %.2f x %.2f (fit error %.2f)"):format(layout.cellsX, layout.cellsY, result.width, result.length, layout.fitError)
    lines[#lines + 1] = ("ghost center (world): %.2f, %.2f, %.2f"):format(center.x, center.y, center.z)
    lines[#lines + 1] = ("snapped center (frame): %.2f, %.2f"):format(result.centerX, result.centerY)
    local stats = ix.grid.GetDrawStats()

    lines[#lines + 1] = ("grid: %d segments | %d rebuilds in the last second (last: %.2f ms) | draw hook: %.2f ms per frame"):format(
        ix.grid.GetDrawnSegmentCount(), stats.rebuildsPerSecond, stats.lastRebuildMs, stats.hookMs)

    for i, line in ipairs(lines) do
        draw.SimpleText(line, "DermaDefault", 10, 10 + (i - 1) * 16, color_white, TEXT_ALIGN_LEFT)
    end
end)
