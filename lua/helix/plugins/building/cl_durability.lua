-- The indicator under the crosshair when looking at a placed prop: its
-- durability (when props have one) and its stability (when it is on).

local PLUGIN = PLUGIN

-- How far the prop looked at can be (units), and how often it is looked for.
local RANGE = 400
local LOOK_INTERVAL = 0.1

-- The look of the two lines: the font and the text style of the hammer's key
-- hints (cl_interface.lua), small, one line under the other.
local FONT = "ixSmallFont"
local LINE_SPACING = 1 -- of a line's height
local TOP = 0.04 -- how far under the crosshair, of the screen's height
local DURABILITY_COLOR = Color(235, 235, 240)
local SHADOW = Color(0, 0, 0, 200)

local target, nextLook = nil, 0

-- What was last seen of each prop looked at, to tell when it changed (only
-- used with buildingHudOnChange): entity -> {durability, max, stability, when
-- it last changed}.
local seen = setmetatable({}, {__mode = "k"})

-- Whether something happened to this prop that is worth showing: its
-- durability or stability changed lately, or it is not fully stable.
local function HasNews(entity, durability, stability)
	local record = seen[entity]
	local current, max, stable = durability and durability[1] or -1, durability and durability[2] or -1, stability or -1

	if (not record) then
		record = {current, max, stable, -math.huge}
		seen[entity] = record
	elseif (record[1] ~= current or record[2] ~= max or record[3] ~= stable) then
		record[1], record[2], record[3], record[4] = current, max, stable, CurTime()
	end

	if (CurTime() - record[4] < ix.config.Get("buildingHudChangeSeconds", 4)) then return true end

	return stability ~= nil and stability < 100
end

-- Green when held up well, amber when it is getting thin, red when it is
-- about to fall - all a little muted.
function ix.entityplacing.GetStabilityColor(percent)
	if (percent >= 70) then return Color(105, 210, 115) end
	if (percent >= 35) then return Color(225, 185, 85) end

	return Color(215, 90, 85)
end

-- Whether this is an entity placed from an item (hlx_entity), as opposed to
-- a prop: those have the tooltip, not the indicator under the crosshair.
local function IsItemEntity(entity)
	return IsValid(entity) and entity:GetClass() ~= "prop_physics" and ix.entityplacing.itemsByClass ~= nil
		and ix.entityplacing.itemsByClass[entity:GetClass()] ~= nil
end

-- The placed prop the player is looking at, looked for a few times a second.
local function GetLookedProp(client)
	if (CurTime() >= nextLook) then
		nextLook = CurTime() + LOOK_INTERVAL

		local entity = ix.entityplacing.TraceProp(client, RANGE)

		if (ix.entityplacing.IsBuilt(entity)) then
			target = entity
		else
			target = nil
		end
	end

	return IsValid(target) and target or nil
end

function PLUGIN:HUDPaint()
	if (not ix.entityplacing.DurabilityEnabled() and not ix.entityplacing.StabilityEnabled()) then return end

	local client = LocalPlayer()

	if (not IsValid(client) or not client:Alive() or not client:GetCharacter()) then return end
	if (vgui.CursorVisible() or client:GetLocalVar("furniture", nil)) then return end

	local entity = GetLookedProp(client)

	if (not entity or IsItemEntity(entity)) then return end

	local durability, stability = ix.entityplacing.GetPropHealth(entity)

	-- (each line can be turned off in the settings)
	if (not ix.config.Get("buildingDurabilityHud", true)) then durability = nil end
	if (not ix.config.Get("buildingStabilityHud", true)) then stability = nil end

	if (not durability and not stability) then return end

	-- Only when something happens (see buildingHudOnChange).
	if (ix.config.Get("buildingHudOnChange", false) and not HasNews(entity, durability, stability)) then return end

	local x, y = ScrW() * 0.5, ScrH() * 0.5 + ScrH() * TOP

	surface.SetFont(FONT)

	local _, height = surface.GetTextSize("A")

	if (durability) then
		draw.SimpleTextOutlined(L("entDurability", durability[1], durability[2]), FONT, x, y, DURABILITY_COLOR,
			TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP, 1, SHADOW)
		y = y + height * LINE_SPACING
	end

	if (stability) then
		draw.SimpleTextOutlined(L("entStability", stability), FONT, x, y, ix.entityplacing.GetStabilityColor(stability),
			TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP, 1, SHADOW)
	end
end

-- The entities placed from items (hlx_entity) show their durability and
-- stability as rows of their tooltip instead of under the crosshair (the
-- props keep the indicator above). hlx_entity adds the rows once the tooltip
-- is built (see its cl_hooks.lua), which keep up with the entity while it is
-- looked at.
function ix.entityplacing.AddTooltipHealth(tooltip, entity)
	if (not ix.entityplacing.DurabilityEnabled() and not ix.entityplacing.StabilityEnabled()) then return end
	if (not ix.entityplacing.IsBuilt(entity) or not IsItemEntity(entity)) then return end

	local durability, stability = ix.entityplacing.GetPropHealth(entity)

	-- (each line can be turned off in the settings)
	if (not ix.config.Get("buildingDurabilityHud", true)) then durability = nil end
	if (not ix.config.Get("buildingStabilityHud", true)) then stability = nil end

	if (not durability and not stability) then return end

	-- Only when something happens (see buildingHudOnChange): judged when the
	-- tooltip appears.
	if (ix.config.Get("buildingHudOnChange", false) and not HasNews(entity, durability, stability)) then return end

	local function Track(row, getText, getColor)
		local lastText

		row.Think = function(this)
			if (not IsValid(entity)) then return end

			local text, color = getText()

			if (not text or text == lastText) then return end

			lastText = text
			this:SetText(text)
			this:SetTextColor(color)
			this:SizeToContents()

			if (IsValid(tooltip)) then tooltip:SizeToContents() end
		end

		row:Think()
	end

	if (durability) then
		Track(tooltip:AddRow("durability"), function()
			local current = ix.entityplacing.GetPropHealth(entity)

			if (not current) then return end

			return L("entDurability", current[1], current[2]), color_white
		end)
	end

	if (stability) then
		Track(tooltip:AddRow("stability"), function()
			local _, percent = ix.entityplacing.GetPropHealth(entity)

			if (not percent) then return end

			return L("entStability", percent), color_white
		end)
	end
end

-- ---------------------------------------------------------------------------
-- Cracks: a prop nothing holds up any more (0% stability, about to collapse)
-- is drawn a second time with a crack texture over its own material.
-- ---------------------------------------------------------------------------

local CRACK_MATERIAL = Material("hlx_building/damage/cracks")
-- The cracks fade in over this long (seconds) once the prop is at 0%.
local CRACK_FADE = 0.7
-- How often the props at 0% are looked for (they change rarely).
local CRACK_SCAN_INTERVAL = 0.25

-- The props shown cracked: entity -> when it was first seen at 0%.
local cracked = {}
local nextScan = 0

hook.Add("Think", "ixEntCracks", function()
	local now = RealTime()

	if (now < nextScan) then return end

	nextScan = now + CRACK_SCAN_INTERVAL

	if (not ix.entityplacing.StabilityEnabled()) then
		cracked = {}
		return
	end

	local seen = {}

	for _, entity in ipairs(ents.FindByClass("prop_physics")) do
		if (entity:GetNWBool("constructed", false) and entity:GetNWInt("ixStab", 100) <= 0) then
			seen[entity] = cracked[entity] or now
		end
	end

	cracked = seen
end)

hook.Add("PostDrawOpaqueRenderables", "ixEntCracks", function(drawingDepth, drawingSkybox)
	if (drawingDepth or drawingSkybox or next(cracked) == nil) then return end

	local now = RealTime()

	for entity, since in pairs(cracked) do
		if (IsValid(entity) and not entity:IsDormant()) then
			render.SetBlend(math.Clamp((now - since) / CRACK_FADE, 0, 1))
			render.ModelMaterialOverride(CRACK_MATERIAL)
			entity:DrawModel()
			render.ModelMaterialOverride(nil)
			render.SetBlend(1)
		end
	end
end)
