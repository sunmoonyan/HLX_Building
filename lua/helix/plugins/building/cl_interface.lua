
local PLUGIN = PLUGIN

-- The construction tool's on-screen help: one row of key icons with a short
-- label each, at the bottom of the screen. The icons are the CC0 "Free
-- Controller & Key Prompts" pack by Xelu, shipped to players by
-- resource.AddFile (see sv_hooks.lua).

local PROMPTS = {
	e = "hlx_building/prompts/e.png",
	r = "hlx_building/prompts/r.png",
	shift = "hlx_building/prompts/shift.png",
	alt = "hlx_building/prompts/alt.png",
	wheel = "hlx_building/prompts/wheel.png",
	c = "hlx_building/prompts/c.png",
	rmb = "hlx_building/prompts/rmb.png",
	lmb = "hlx_building/prompts/lmb.png",
	h = "hlx_building/prompts/h.png"
}

local icons = {}

for name, path in pairs(PROMPTS) do
	icons[name] = Material(path, "smooth mips")
end

local FONT = "ixSmallFont"
local TEXT_COLOR = Color(235, 235, 240)
local SHADOW_COLOR = Color(0, 0, 0, 200)

-- Laid out for a 1080p screen, scaled to the real one.
local function Scale(value)
	return math.Round(value * ScrH() / 1080)
end

-- The hints, left to right. All in the one text color: what is held is
-- shown by what the prop does, not by a color.
-- `alternatives` are the other texts a hint can show: the slot is as wide as
-- the widest of them, so a label changing never moves the hints around it.
local function GetHints(client, weapon, placing)
	-- A tool of the toolgun: its clicks and R are the tool's; the grid keys
	-- when it shows a ghost; and the hammer's deletion.
	if (weapon.InToolMode and weapon:InToolMode()) then
		local shift = client:KeyDown(IN_SPEED)
		local ghost = weapon.ToolHasGhost
		local axis = " [" .. string.upper(weapon.ToolAxis or "z") .. "]"

		local hints = {
			{icon = "c", label = L("entHintToolMenu")},
			{icon = "lmb", label = L("entHintToolUse")},
			{icon = "rmb", label = shift and L("entHintToolLeave") or L("entHintToolSecondary"),
				alternatives = {L("entHintToolLeave"), L("entHintToolSecondary")}, highlight = shift}
		}

		-- (with a ghost, Shift + R turns the wheel about another axis: the one
		-- now in use shows next to it, as it does next to the wheel)
		if (ghost) then
			local alternatives = {}

			for _, name in ipairs({"X", "Y", "Z"}) do
				alternatives[#alternatives + 1] = L("entHintToolAxis") .. " [" .. name .. "]"
			end

			alternatives[#alternatives + 1] = L("entHintToolReload")

			hints[#hints + 1] = {icon = "r", label = shift and (L("entHintToolAxis") .. axis) or L("entHintToolReload"),
				alternatives = alternatives, highlight = shift}

			local rotate, snapped = L("entHintRotate"), "45°"
			local wheel = {}

			for _, name in ipairs({"X", "Y", "Z"}) do
				wheel[#wheel + 1] = rotate .. " [" .. name .. "]"
				wheel[#wheel + 1] = snapped .. " [" .. name .. "]"
			end

			hints[#hints + 1] = {icon = "wheel", label = (shift and snapped or rotate) .. axis, alternatives = wheel, highlight = shift}
			hints[#hints + 1] = {icon = "shift", label = L("entHintSnap"), highlight = shift}
			hints[#hints + 1] = {icon = "e", label = L("entHintFineGrid")}
		else
			hints[#hints + 1] = {icon = "r", label = L("entHintToolReload")}
		end

		return hints
	end

	-- Selecting props for a duplication.
	if (weapon.SelectMode) then
		return {
			{icon = "lmb", label = L("entHintSelect")},
			{icon = "alt", label = L("entHintSelectOne")},
			{icon = "c", label = L("entHintSaveDupe", weapon:GetSelectedCount()), alternatives = {L("entHintSaveDupe", 100)}},
			{icon = "rmb", label = L("entHintCancel")}
		}
	end

	-- The hammer with nothing to place: its menu, and deleting.
	if (not placing) then
		return {
			{icon = "c", label = L("entHintMenu")},
			{icon = "lmb", label = L("entHintDelete")}
		}
	end

	-- The wheel's text names the axis it turns about: "Rotate [X]", or
	-- "45° [X]" with Shift (the steps become 45 degrees).
	local shift = client:KeyDown(IN_SPEED)
	local axis = " [" .. string.upper(weapon.RotationAxis or "z") .. "]"
	local rotate, snapped = L("entHintRotate"), "45°"
	local alternatives = {}

	for _, name in ipairs({"X", "Y", "Z"}) do
		alternatives[#alternatives + 1] = rotate .. " [" .. name .. "]"
		alternatives[#alternatives + 1] = snapped .. " [" .. name .. "]"
	end

	-- What the click costs, when props cost money.
	local furniture = client:GetLocalVar("furniture", false)
	local character = client:GetCharacter()
	local price = ix.entityplacing.GetPlacingPrice(furniture, weapon.Dupe, character)
	local placeLabel = price > 0 and L("entHintPlacePrice", ix.entityplacing.FormatPrice(price)) or L("entHintPlace")

	-- A single prop that is in stock: how many are left.
	if (price == 0 and istable(furniture) and furniture.free and not furniture.dupe) then
		local stock = ix.entityplacing.GetStock(character, furniture.model)

		if (stock > 0) then
			placeLabel = L("entHintPlaceStock", stock)
		end
	end

	local hints = {
		{icon = "lmb", label = placeLabel},
		{icon = "rmb", label = L("entHintCancel")},
		{icon = "wheel", label = (shift and snapped or rotate) .. axis, alternatives = alternatives, highlight = shift},
		{icon = "shift", label = L("entHintSnap"), highlight = shift},
		{icon = "r", label = L("entHintAxis")},
		{icon = "e", label = L("entHintFineGrid")},
		{icon = "alt", label = L("entHintVertex")}
	}

	-- A duplication that remembers where it was made: H puts it back there.
	if (weapon.Dupe and weapon.DupeOrigin) then
		hints[#hints + 1] = {
			icon = "h",
			label = weapon.AtOrigin and L("entHintFreePlace") or L("entHintOriginal"),
			alternatives = {L("entHintOriginal"), L("entHintFreePlace")}
		}
	end

	return hints
end

-- The painters' hints: the color or the material in hand shows next to C.
-- `swatch` (a Color, drawn as a small round dot) and `material` are drawn after
-- the label.
local function GetPainterHints(client, weapon)
	local character = client:GetCharacter()
	local paint = ix.entityplacing.paint

	if (not weapon:GetMaterialMode()) then
		local shift = client:KeyDown(IN_SPEED)
		local color = weapon:GetRGB()
		-- (white, the natural color, is free)
		local price = (color.r == 255 and color.g == 255 and color.b == 255) and 0 or paint.GetColorPrice()
		local paintLabel = price > 0 and L("entHintPaintPrice", ix.entityplacing.FormatPrice(price)) or L("entHintPaint")
		local hints = {
			{icon = "c", label = L("entHintColor"), swatch = weapon:GetRGB()},
			{icon = "lmb", label = shift and L("entHintTagNow") or paintLabel,
				alternatives = {L("entHintTagNow"), paintLabel}}
		}

		if (ix.config.Get("buildingGraffitiEnabled", true)) then
			hints[#hints + 1] = {icon = "shift", label = L("entHintTag")}
		end

		hints[#hints + 1] = {icon = "rmb", label = L("entHintRag")}

		return hints
	end

	local path = PLUGIN.paintMaterial
	local price = (path and path ~= "") and paint.GetMaterialPrice(path) or 0
	local applyLabel = price > 0 and L("entHintApplyPrice", ix.entityplacing.FormatPrice(price)) or L("entHintApply")

	return {
		{icon = "c", label = path == nil and L("entHintPickMaterial") or L("entHintMaterial"),
			alternatives = {L("entHintPickMaterial"), L("entHintMaterial")}, material = (path and path ~= "") and path or nil, empty = path == ""},
		{icon = "lmb", label = applyLabel, alternatives = {L("entHintApply"), applyLabel}},
		{icon = "rmb", label = L("entHintRag")}
	}
end

-- Splits the hints into rows no wider than `maxWidth`, as evenly as it can
-- (two rows at most is what it takes, but it doesn't assume it).
local function SplitRows(hints, maxWidth, hintWidth, spacing)
	local total = 0

	for i, hint in ipairs(hints) do
		total = total + hintWidth(hint) + (i > 1 and spacing or 0)
	end

	if (total <= maxWidth) then
		return {hints}, total
	end

	local rows, row, rowWidth = {}, {}, 0
	local target = total / math.ceil(total / maxWidth)

	for _, hint in ipairs(hints) do
		local width = hintWidth(hint) + (#row > 0 and spacing or 0)

		if (#row > 0 and rowWidth + width > target + spacing) then
			rows[#rows + 1], row, rowWidth = row, {}, 0
			width = hintWidth(hint)
		end

		row[#row + 1] = hint
		rowWidth = rowWidth + width
	end

	rows[#rows + 1] = row

	return rows, total
end

local shownAt

hook.Add("HUDPaint", "ixBuildingInterface", function()
	local client = LocalPlayer()

	if (not IsValid(client) or not client:Alive() or not client:GetCharacter()) then return end

	local weapon = client:GetActiveWeapon()
	local painter = IsValid(weapon) and weapon.IsPainter
	local placing = false

	if (painter) then
		-- A painter's menu is its own window.
		if (PLUGIN:IsPaintMenuOpen()) then
			shownAt = nil
			return
		end
	else
		if (not ix.entityplacing.IsBuildingTool(weapon)) then
			shownAt = nil
			return
		end

		placing = client:GetLocalVar("furniture", false) and true or false

		-- The hammer's menu is its own window with its own help; and a one-shot
		-- construction tool without an object has nothing to show.
		if ((not placing and weapon:GetClass() ~= "ix_hammer") or PLUGIN:IsHammerMenuOpen()) then
			shownAt = nil
			return
		end

		-- While the tool is out, make sure the wheel reaches it first (cheap, and
		-- a no-op once done).
		PLUGIN:InstallSelectorWrapper()
	end

	shownAt = shownAt or CurTime()

	local alpha = math.Clamp((CurTime() - shownAt) * 6, 0, 1)

	local iconSize, gap, spacing = Scale(32), Scale(8), Scale(30)

	surface.SetFont(FONT)

	local hints = painter and GetPainterHints(client, weapon) or GetHints(client, weapon, placing)
	local dotSize = Scale(14)

	for _, hint in ipairs(hints) do
		-- The slot's width: the widest text this hint can ever show.
		hint.textWidth = 0

		-- (a key with no icon is a box as wide as its name)
		hint.keyWidth = hint.keyText and math.max(iconSize, (surface.GetTextSize(hint.keyText)) + Scale(14)) or iconSize

		for _, text in ipairs(hint.alternatives or {hint.label}) do
			hint.textWidth = math.max(hint.textWidth, (surface.GetTextSize(text)))
		end

		-- (a hint with its color or material after it: close to its own text)
		if (hint.swatch or hint.material or hint.empty) then
			hint.textWidth = (surface.GetTextSize(hint.label))
		end
	end

	local function HintWidth(hint)
		local extra = hint.swatch and (gap + dotSize) or ((hint.material or hint.empty) and (gap + dotSize + 4) or 0)

		return hint.keyWidth + gap + hint.textWidth + extra
	end

	-- What Shift changes shows in the interface's main color.
	local theme = ix.config.Get("color")
	local accent = Color(math.min(theme.r + 70, 255), math.min(theme.g + 70, 255), math.min(theme.b + 70, 255))

	local rows = SplitRows(hints, ScrW() * 0.95, HintWidth, spacing)
	local rowHeight = iconSize + Scale(10)
	local bottom = ScrH() - Scale(60) - (#rows - 1) * rowHeight / 2

	for rowIndex, row in ipairs(rows) do
		local width = 0

		for i, hint in ipairs(row) do
			width = width + HintWidth(hint) + (i > 1 and spacing or 0)
		end

		local x = (ScrW() - width) / 2
		local centerY = bottom + (rowIndex - 1) * rowHeight

		for _, hint in ipairs(row) do
			if (hint.keyText) then
				-- A key with no icon of its own: its name in a small rounded box.
				draw.RoundedBox(6, x, centerY - iconSize / 2 + 2, hint.keyWidth, iconSize - 4, Color(235, 235, 240, 235 * alpha))
				draw.SimpleText(hint.keyText, FONT, x + hint.keyWidth / 2, centerY, Color(30, 30, 34, 255 * alpha), TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
			else
				surface.SetDrawColor(255, 255, 255, 255 * alpha)

				surface.SetMaterial(icons[hint.icon])
				surface.DrawTexturedRect(x, centerY - iconSize / 2, iconSize, iconSize)
			end

			draw.SimpleTextOutlined(hint.label, FONT, x + hint.keyWidth + gap, centerY,
				ColorAlpha(hint.highlight and accent or TEXT_COLOR, 255 * alpha),
				TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, 1, ColorAlpha(SHADOW_COLOR, SHADOW_COLOR.a * alpha))

			-- The color or material in hand, after its label.
			if (hint.swatch or hint.material or hint.empty) then
				-- (right after the text that is shown, not after the longest it could be)
				local swatchX = x + hint.keyWidth + gap + (surface.GetTextSize(hint.label)) + Scale(6)

				if (hint.swatch) then
					-- A small round dot of the color, with a dark rim.
					draw.RoundedBox(dotSize / 2 + 1, swatchX - 1, centerY - dotSize / 2 - 1, dotSize + 2, dotSize + 2, Color(0, 0, 0, 200 * alpha))
					draw.RoundedBox(dotSize / 2, swatchX, centerY - dotSize / 2, dotSize, dotSize, ColorAlpha(hint.swatch, 255 * alpha))
				elseif (hint.material) then
					-- A round dot of the material, with a dark rim like the color's.
					local radius = dotSize / 2 + 2
					local centerX = swatchX + radius
					local rim, face = {}, {}

					for step = 0, 23 do
						local angle = math.rad(step * 15)
						local cosine, sine = math.cos(angle), math.sin(angle)

						rim[#rim + 1] = {x = centerX + cosine * (radius + 1), y = centerY + sine * (radius + 1)}
						face[#face + 1] = {x = centerX + cosine * radius, y = centerY + sine * radius, u = 0.5 + cosine * 0.5, v = 0.5 + sine * 0.5}
					end

					draw.NoTexture()
					surface.SetDrawColor(0, 0, 0, 200 * alpha)
					surface.DrawPoly(rim)

					surface.SetDrawColor(255, 255, 255, 255 * alpha)
					surface.SetMaterial(ix.entityplacing.paint.PreviewMaterial(hint.material))
					surface.DrawPoly(face)
				else
					local radius = dotSize / 2 + 2

					draw.RoundedBox(radius, swatchX, centerY - radius, radius * 2, radius * 2, Color(60, 60, 64, 220 * alpha))
				end
			end

			x = x + HintWidth(hint) + spacing
		end
	end
end)

-- The hammer's deletion ring: fills while left click is held on one of the
-- player's own props (SWEP.HoldProgress, see ix_hammer.lua), around the
-- crosshair. The same look as Helix's own item pickup ring
-- (ix.hud.DrawItemPickup): a white arc, radius 32 and thickness 6, growing
-- counterclockwise from the top and fading as it closes.
--
-- It's drawn here, polygon by polygon, with code of our own, not through
-- ix.util.DrawArc.
local RING_RADIUS = 32
local RING_THICKNESS = 6
local RING_SEGMENTS = 64

hook.Add("HUDPaint", "ixHammerDeleteRing", function()
	local client = LocalPlayer()

	if (not IsValid(client) or not client:Alive()) then return end

	local weapon = client:GetActiveWeapon()

	if (not IsValid(weapon) or weapon:GetClass() ~= "ix_hammer" or not weapon.HoldProgress) then return end

	local progress = weapon.HoldProgress
	local x, y = ScrW() / 2, ScrH() / 2

	if (progress > 0.002) then
		local outer, inner = RING_RADIUS, RING_RADIUS - RING_THICKNESS
		local pieces = math.max(1, math.ceil(progress * RING_SEGMENTS))

		draw.NoTexture()
		surface.SetDrawColor(255, 255, 255, (1 - progress) * 255)

		for i = 0, pieces - 1 do
			-- From the top (90 degrees), counterclockwise, like Helix's.
			local from = math.rad(90 + (i / RING_SEGMENTS) * 360)
			local to = math.rad(90 + math.min((i + 1) / RING_SEGMENTS, progress) * 360)

			local a = {x = x + math.cos(from) * outer, y = y - math.sin(from) * outer}
			local b = {x = x + math.cos(to) * outer, y = y - math.sin(to) * outer}
			local c = {x = x + math.cos(to) * inner, y = y - math.sin(to) * inner}
			local d = {x = x + math.cos(from) * inner, y = y - math.sin(from) * inner}

			-- A polygon is only seen from one side, whichever way round its
			-- corners go: drawn both ways, it can't turn out invisible.
			surface.DrawPoly({a, b, c, d})
			surface.DrawPoly({d, c, b, a})
		end
	end
end)
