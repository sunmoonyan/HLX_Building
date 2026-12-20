
local PLUGIN = PLUGIN

-- The on-screen interface of the tool is in cl_interface.lua.

-- Mouse wheel while placing turns the object instead of cycling weapons.
-- Returns true when the wheel notch was used here. While an object is being
-- placed the wheel is always the tool's: R cancels, which is how you leave.
function PLUGIN:HandleBuildingWheel(client, bind, pressed)
	if (not pressed) then return end

	bind = bind:lower()

	local direction

	if (bind:find("invprev", 1, true)) then
		direction = 1
	elseif (bind:find("invnext", 1, true)) then
		direction = -1
	else
		return
	end

	local weapon = client:GetActiveWeapon()

	-- A tool of the hammer that shows a ghost: the wheel turns it (and what
	-- the tool places), as it turns a prop.
	if (IsValid(weapon) and weapon:GetClass() == "ix_hammer" and weapon.InToolMode and weapon:InToolMode()
	and weapon.ToolHasGhost and ix.entityplacing.toolgun) then
		ix.entityplacing.toolgun.ScrollYaw(weapon, direction, client:KeyDown(IN_SPEED))

		local selector = ix.plugin.Get("wepselect")

		if (selector) then selector.alpha = 0 end

		return true
	end

	if (not ix.entityplacing.IsBuildingTool(weapon)) then return end
	if (not client:GetLocalVar("furniture", false)) then return end

	-- Shift: turn in clean steps (0, 45, 90...) instead of freely.
	weapon:ScrollRotate(direction, client:KeyDown(IN_SPEED))

	-- If the weapon selector was open, close it.
	local selector = ix.plugin.Get("wepselect")

	if (selector) then
		selector.alpha = 0
	end

	return true
end

-- The other keys while placing, read as binds (so they work whether or not
-- the weapon is raised) and swallowed so they do nothing else:
--   left click   place the object
--   right click  cancel
--   R            turn about the next axis
--   E            the fine grid while held (SWEP:IsFineHeld); the bind
--                is swallowed so E doesn't "use" what's in front.
-- Only the press acts; the release is swallowed too.
function PLUGIN:HandleBuildingKeys(client, bind, pressed)
	bind = bind:lower()

	-- (attack2 first: "+attack" is part of "+attack2")
	local action

	if (bind:find("+attack2", 1, true)) then
		action = "CancelPlacing"
	elseif (bind:find("+attack", 1, true)) then
		action = "PlaceFurniture"
	elseif (bind:find("+reload", 1, true)) then
		action = "CycleAxis"
	elseif (not bind:find("+use", 1, true)) then
		return
	end

	local weapon = client:GetActiveWeapon()

	-- A tool of the hammer with a ghost: Shift + R turns the wheel about the
	-- next axis (without Shift it is the tool's own reload).
	if (action == "CycleAxis" and IsValid(weapon) and weapon:GetClass() == "ix_hammer" and weapon.InToolMode and weapon:InToolMode()
	and weapon.ToolHasGhost and client:KeyDown(IN_SPEED)) then
		if (pressed) then weapon:CycleToolAxis() end

		return true
	end

	if (not ix.entityplacing.IsBuildingTool(weapon)) then return end
	if (not client:GetLocalVar("furniture", false)) then return end

	if (pressed and action) then
		weapon[action](weapon)
	end

	return true
end

function PLUGIN:PlayerBindPress(client, bind, pressed)
	return self:HandleBuildingWheel(client, bind, pressed) or self:HandleBuildingKeys(client, bind, pressed)
end

-- Helix's weapon selector answers the wheel from its own plugin hook, and
-- those all run in no fixed order: if it ran first, it would swallow the
-- notch before the code above saw it. So its hook is wrapped to let the
-- building tool have the wheel first. Safe to call any number of times: a
-- hook that's already wrapped is left alone, and a reloaded selector (a new
-- function) is wrapped again.
local wrappers = setmetatable({}, {__mode = "k"})

function PLUGIN:InstallSelectorWrapper()
	local selector = ix.plugin.Get("wepselect")
	local cache = HOOKS_CACHE and HOOKS_CACHE["PlayerBindPress"]

	if (not selector or not cache or not isfunction(cache[selector])) then return end
	if (wrappers[cache[selector]]) then return end

	local original = cache[selector]

	local function wrapper(plugin, client, bind, pressed, ...)
		if (PLUGIN:HandleBuildingWheel(client, bind, pressed)) then
			return true
		end

		return original(plugin, client, bind, pressed, ...)
	end

	wrappers[wrapper] = true
	cache[selector] = wrapper
end

-- (installed from InitializedPlugins, in sh_plugin.lua)

-- The building tools' notifications make no sound (config buildingSilentNotices):
-- Helix's notice panel plays "Helix.Notify" when it is made, from LocalPlayer(),
-- so while one of our phrases (they all start with "ent") is being shown, that
-- player's EmitSound is shadowed by a function that does nothing, then put back.
-- Helix's own notices, and everyone else's, keep their sound.
if (not ix.util.NotifyLocalizedBuildingBase) then
	ix.util.NotifyLocalizedBuildingBase = ix.util.NotifyLocalized
end

function ix.util.NotifyLocalized(message, ...)
	local client = LocalPlayer()
	local silent = IsValid(client) and isstring(message) and string.sub(message, 1, 3) == "ent"
		and ix.config.Get("buildingSilentNotices", true)

	if (silent) then client.EmitSound = function() end end

	local ok, err = pcall(ix.util.NotifyLocalizedBuildingBase, message, ...)

	if (silent) then client.EmitSound = nil end

	if (not ok) then error(err, 0) end
end
