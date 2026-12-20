
AddCSLuaFile()

-- The hammer: a variant of the construction tool (ix_building) that isn't
-- used up. It places props with the same grid, ghost and keys, but the props
-- come from a menu (C) laid out like the spawn menu's prop list instead of the
-- inventory, and it deletes the player's own props (hold left click).
--
-- Everything about placing is inherited from ix_building; what's here is what
-- differs: the tool stays in hand, and when nothing is being placed it's the
-- tool that deletes.

SWEP.Base = "ix_building"

if (CLIENT) then
	SWEP.PrintName = "Hammer"
	SWEP.Slot = 0
	SWEP.SlotPos = 2
	SWEP.DrawAmmo = false
	SWEP.DrawCrosshair = true
end

-- The model of the hammer (its files are in this addon's models/ and
-- materials/ folders, sent to the players by sv_hooks.lua). It is only a world
-- model: held in the hand in third person, and drawn by hand in first person
-- (see ViewModelDrawn) over a hidden viewmodel.
SWEP.WorldModel = Model("models/weapons/w_buzzhammer.mdl")
SWEP.HoldType = "melee"

SWEP.Category = "Helix"
SWEP.Author = "Sunshi"
SWEP.Instructions = "Context menu (C): Choose a prop or a tool.\nLeft click: Place the prop.\nRight click: Cancel.\nMouse wheel: Rotate (hold Shift for precise 45 degree steps).\nReload (R): Change the rotation axis.\nHold Shift: Precision (lock the grid).\nHold E: Fine grid.\nH (a duplication that remembers its place): Put it back where it was made.\nHold left click on your props: Delete them one after the other, faster and faster."
SWEP.Purpose = "Choosing props from a menu, placing them on a grid and deleting your own."
SWEP.Drop = false

SWEP.Spawnable = true
SWEP.AdminOnly = true

-- How long left click must be held on a prop to delete it (at the start), how
-- far away that prop can be, and how the deletion speeds up while the button
-- stays down: from the first deletion on, from 1x to MaxSpeed times as fast
-- over SpeedRamp seconds.
SWEP.DeleteTime = 0.5
SWEP.DeleteRange = 250
SWEP.MaxSpeed = 5
SWEP.SpeedRamp = 3

-- The swing when a prop is placed or broken. The server starts it (the prop
-- really is placed or deleted) through two networked values the clients read:
-- when it started, and which one (1 placing, 2 breaking).
function SWEP:SetupDataTables()
	self:NetworkVar("Float", 0, "SwingStart")
	self:NetworkVar("Int", 0, "SwingKind")
	-- The tool the hammer works as ("" = it places props): see sh_toolgun.lua.
	self:NetworkVar("String", 0, "ToolMode")
end

-- ---------------------------------------------------------------------------
-- Tool mode: the hammer works as the toolgun, with the tools the toolgun has
-- (the real toolgun, hidden in the player's weapons, holds them: sh_toolgun.lua).

function SWEP:InToolMode()
	return self:GetToolMode() ~= ""
end

function SWEP:GetToolEngine()
	local owner = self:GetOwner()

	if (IsValid(owner)) then return ix.entityplacing.toolgun.GetEngine(owner) end
end

-- A click (1 left, 2 right, 3 reload) of the tool: as the toolgun does it
-- (gmod_tool/shared.lua), except the point aimed at is on the grid.
function SWEP:ToolFire(kind)
	local owner = self:GetOwner()
	local engine = self:GetToolEngine()
	local mode = self:GetToolMode()

	if (not IsValid(owner) or not engine or mode == "") then return end

	local tool = engine:GetToolObject(mode)

	if (not tool) then return end

	-- Shift + right click leaves tool mode (the hammer as it was: the menu,
	-- deleting); it is not the tool's own right click.
	if (kind == 2 and owner:KeyDown(IN_SPEED)) then
		if (SERVER and owner:KeyPressed(IN_ATTACK2)) then self:SetToolMode("") end

		return
	end

	-- Tools that aren't automatic act once per press.
	if (kind == 1 and not tool.LeftClickAutomatic and not owner:KeyPressed(IN_ATTACK)) then return end
	if (kind == 2 and not tool.RightClickAutomatic and not owner:KeyPressed(IN_ATTACK2)) then return end
	if (kind == 3 and not owner:KeyPressed(IN_RELOAD)) then return end

	-- Shift + R turns the ghost about another axis (CycleToolAxis): it is not
	-- the tool's reload.
	if (kind == 3 and self.ToolHasGhost and owner:KeyDown(IN_SPEED)) then return end

	local trace = engine:DoToolTrace()

	if (not trace) then return end

	-- Too far: nothing is done there (the reach of the tools, see sh_toolgun.lua).
	if (trace.HitPos:DistToSqr(owner:GetShootPos()) > ix.entityplacing.toolgun.GetReach() ^ 2) then return end

	ix.entityplacing.toolgun.UpdateGrid(self, owner)

	trace = ix.entityplacing.toolgun.SnapTrace(owner, trace)
	engine.Mode = mode

	tool:CheckObjects()

	if (not tool:Allowed()) then return end
	if (not gamemode.Call("CanTool", owner, trace, mode, tool, kind)) then return end

	local function Click()
		if (kind == 1) then
			return tool:LeftClick(trace)
		elseif (kind == 2) then
			return tool:RightClick(trace)
		end

		return tool:Reload(trace)
	end

	local worked

	if (SERVER) then
		-- What the click makes is the player's (owner, turned like the ghost,
		-- durability, price).
		local made
		local toolgun = ix.entityplacing.toolgun

		worked, made = toolgun.RunCapturing(Click)

		if (not toolgun.Process(owner, self, mode, made)) then return end
	else
		worked = Click()
	end

	if (not worked) then return end

	-- (no shot sound or animation of the toolgun: the hammer swings and strikes.
	-- What a tool placed sounded as it is made of; any other use - a rope, a
	-- weld, a constraint, nothing placed at all - gets the generic impact, so
	-- every use of the hammer is heard. Held clicks of automatic tools are not
	-- a drum roll.)
	if (SERVER and (self.ixNextToolSound or 0) <= CurTime() and self.ixToolPlacedAt ~= CurTime()) then
		self.ixNextToolSound = CurTime() + 0.15

		sound.Play("Default.ImpactHard", trace.HitPos or owner:GetShootPos(), 75, 100, 1)
	end

	self:Swing("place")
end

-- Shift + R in tool mode, with a tool that shows a ghost: the wheel turns it
-- about the next axis (the surface's normal, then the two along it). It starts
-- over from the angle the tool puts it at.
function SWEP:CycleToolAxis()
	local axes = ix.entityplacing.toolgun.AXES
	local index = ix.entityplacing.toolgun.AxisIndex(self.ToolAxis)

	self.ToolAxis = axes[index % #axes + 1]
	self.ToolYaw, self.ToolAppliedYaw, self.ToolGhostTurned, self.ToolSmooth = 0, 0, nil, nil
end

-- (selecting props for a duplication: the clicks are the selection's)
function SWEP:PrimaryAttack()
	if (self:InToolMode() and !self.SelectMode) then self:ToolFire(1) end
end

function SWEP:SecondaryAttack()
	if (self:InToolMode() and !self.SelectMode) then self:ToolFire(2) end
end

function SWEP:Reload()
	if (self:InToolMode() and !self.SelectMode) then self:ToolFire(3) end
end

if (CLIENT) then
	-- The tool's own help and drawing, as with the toolgun.
	function SWEP:DrawHUD()
		local engine = self:GetToolEngine()

		if (self:InToolMode() and engine) then
			engine.Mode = self:GetToolMode()
			engine:DrawHUD()
		end
	end

	-- Some tools hold the player still while they work.
	function SWEP:FreezeMovement()
		local engine = self:GetToolEngine()

		if (self:InToolMode() and engine) then return engine:FreezeMovement() end

		return false
	end
end

-- First person: where the hammer is held, in units from the eye (forward,
-- right, up), how far its handle leans forward from the vertical (degrees)
-- and how big it is drawn. To move it, change these.
SWEP.ViewOffset = Vector(20, 8.5, -10.5)
SWEP.ViewTilt = 28
SWEP.ViewScale = 1.3

-- The swing: how long it lasts, and for each kind how far the head is
-- raised before the blow and how far it goes down (degrees).
SWEP.SwingDuration = 0.34
SWEP.SwingKinds = {
	[1] = {wind = 32, strike = 72},
	[2] = {wind = 48, strike = 88}
}

local function EaseOut(t) return 1 - (1 - t) * (1 - t) end
local function EaseIn(t) return t * t end
local function EaseInOut(t) return t < 0.5 and 2 * t * t or 1 - 2 * (1 - t) * (1 - t) end

-- The hammer's pose `fraction` (0 to 1) through a swing of that `kind`:
-- (pitch, forward, up). The pitch is in degrees about the hand, positive
-- raising the head backwards; forward and up are how far the hand moves.
-- Raised and drawn back, then down fast, a moment on the blow, then back.
function SWEP:GetSwingPose(fraction, kind)
	local swing = self.SwingKinds[kind] or self.SwingKinds[1]

	if (fraction <= 0 or fraction >= 1) then return 0, 0, 0 end

	local pitch, push

	if (fraction < 0.3) then
		local t = EaseOut(fraction / 0.3)

		pitch, push = swing.wind * t, -1.5 * t
	elseif (fraction < 0.45) then
		local t = EaseIn((fraction - 0.3) / 0.15)

		pitch, push = swing.wind - (swing.wind + swing.strike) * t, -1.5 + 4.5 * t
	elseif (fraction < 0.55) then
		pitch, push = -swing.strike, 3
	else
		local t = EaseInOut((fraction - 0.55) / 0.45)

		pitch, push = -swing.strike * (1 - t), 3 * (1 - t)
	end

	return pitch, push, -0.5 * push
end

-- Starts a swing (on the server, which tells the clients): the player's own
-- swing animation too, for the others to see.
function SWEP:Swing(kind)
	if (!SERVER) then return end

	self:SetSwingKind(kind == "break" and 2 or 1)
	self:SetSwingStart(CurTime())

	local owner = self:GetOwner()

	if (IsValid(owner)) then
		owner:SetAnimation(PLAYER_ATTACK1)
	end
end

-- How far through the swing it is, from 0 (just started) to 1; nil when there
-- isn't one.
function SWEP:GetSwingFraction()
	local elapsed = CurTime() - self:GetSwingStart()

	if (elapsed < 0 or elapsed >= self.SwingDuration) then return end

	return elapsed / self.SwingDuration
end

if (CLIENT) then
	-- There is no viewmodel for the hammer, only its world model: the hands
	-- are hidden and the hammer is drawn on its own in front of the eye.
	function SWEP:PreDrawViewModel(viewModel, weapon, client)
		viewModel:SetColor(Color(255, 255, 255, 1))
		viewModel:SetMaterial("Debug/hsv")
	end

	function SWEP:GetViewHammer()
		if (!IsValid(self.ViewHammer)) then
			self.ViewHammer = ClientsideModel(self.WorldModel, RENDERGROUP_VIEWMODEL)

			if (!IsValid(self.ViewHammer)) then return end

			self.ViewHammer:SetNoDraw(true)
			self.ViewHammer:SetModelScale(self.ViewScale, 0)
		end

		return self.ViewHammer
	end

	function SWEP:ViewModelDrawn(viewModel)
		local hammer = self:GetViewHammer()

		if (!IsValid(hammer)) then return end

		local eyeAngles = EyeAngles()
		local forward, right, up = eyeAngles:Forward(), eyeAngles:Right(), eyeAngles:Up()
		local pitch, push, lift = self:GetSwingPose(self:GetSwingFraction() or 0, self:GetSwingKind())

		-- As the model is drawn (its idle pose included): the handle is along Z
		-- (up), the head along X with the striking face at +X and the claw at
		-- -X. Facing the same way as the eye, it already has its face to the
		-- front; it only has to be leaned and swung about the axis going to
		-- the right.
		local angles = Angle(eyeAngles.p, eyeAngles.y, eyeAngles.r)

		angles:RotateAroundAxis(angles:Right(), pitch - self.ViewTilt)

		local sway = math.sin(CurTime() * 1.7) * 0.12
		local position = EyePos()
			+ forward * (self.ViewOffset.x + push)
			+ right * self.ViewOffset.y
			+ up * (self.ViewOffset.z + lift + sway)

		hammer:SetPos(position)
		hammer:SetAngles(angles)
		hammer:SetupBones()
		hammer:DrawModel()
	end

	-- The viewmodel is only hidden while the hammer is in hand.
	function SWEP:RestoreViewModel()
		local owner = self:GetOwner()
		local viewModel = IsValid(owner) and owner:GetViewModel() or nil

		if (IsValid(viewModel)) then
			viewModel:SetColor(Color(255, 255, 255, 255))
			viewModel:SetMaterial("")
		end

		if (IsValid(self.ViewHammer)) then
			self.ViewHammer:Remove()
		end

		self.ViewHammer = nil
	end
end

function SWEP:OnRemove()
	if (CLIENT) then self:RestoreViewModel() end
end

function SWEP:Think()
	local owner = self:GetOwner()

	if (!IsValid(owner)) then return end

	-- Every weapon a player carries thinks, not only the one in hand.
	if (owner:GetActiveWeapon() != self) then
		self:ReleaseGhostEntity()
		self:ResetDeletion()
		self:StopSelection()
		return
	end

	-- Tool mode: the tool thinks (the toolgun that holds it does that), and
	-- nothing here is placing or deleting (Shift + C leaves tool mode).
	if (self:InToolMode()) then
		self:ReleaseGhostEntity()
		self:ResetDeletion()
		self:StopSelection()

		local engine = self:GetToolEngine()

		if (engine) then
			local tool = engine:GetToolObject(self:GetToolMode())

			-- (a weapon's own tables, to hold what the tool wants)
			if (not self.ixOwnAttacks) then
				self.ixOwnAttacks = true
				self.Primary = table.Copy(self.Primary)
				self.Secondary = table.Copy(self.Secondary)
			end

			self.Primary.Automatic = tool and tool.LeftClickAutomatic or false
			self.Secondary.Automatic = tool and tool.RightClickAutomatic or false
		end

		-- The grid the tool aims at (E: fine; the server is told).
		self.ToolGridOn = true

		-- (another tool: its ghost is not turned yet)
		if (self.ToolYawMode ~= self:GetToolMode()) then
			self.ToolYawMode = self:GetToolMode()
			self.ToolYaw, self.ToolAppliedYaw, self.ToolGhostTurned, self.ToolSmooth = 0, 0, nil, nil
			self.ToolAxis = "z"
		end

		-- A grid only when the tool shows a ghost: the see-through model of
		-- what it is about to place.
		if (CLIENT) then
			self.ToolFine = self:IsFineHeld()
		end

		if (CLIENT or game.SinglePlayer()) then
			ix.entityplacing.toolgun.UpdateGhostState(self)
		end

		ix.entityplacing.toolgun.UpdateGrid(self, owner)

		-- The tool thinks here (its ghost, its stages), after the grid: it aims
		-- at the point of this very tick. Then the ghost is put exactly where the
		-- grid says (whatever way the tool placed it).
		local thinker = self:GetToolEngine()

		if (thinker) then
			ix.entityplacing.toolgun.EngineThink(thinker)

			if (CLIENT or game.SinglePlayer()) then ix.entityplacing.toolgun.AlignGhost(self) end
		end

		-- (the server can't see the ghost: it is told what it shows)
		if (CLIENT) then
			local sent = self.ToolSent or {}
			local width, length = self.ToolFootW or 0, self.ToolFootL or 0
			local shiftX, shiftY = self.ToolShiftX or 0, self.ToolShiftY or 0
			local yaw = self.ToolYaw or 0
			local axis = self.ToolAxis or "z"

			if (sent.axis ~= axis or sent.yaw ~= yaw or sent.fine ~= self.ToolFine or sent.ghost ~= self.ToolHasGhost or math.abs((sent.width or 0) - width) > 0.5
			or math.abs((sent.length or 0) - length) > 0.5 or math.abs((sent.shiftX or 0) - shiftX) > 0.5
			or math.abs((sent.shiftY or 0) - shiftY) > 0.5) then
				self.ToolSent = {axis = axis, fine = self.ToolFine, ghost = self.ToolHasGhost, width = width, length = length, shiftX = shiftX, shiftY = shiftY, yaw = yaw}

				net.Start("ixToolFine")
					net.WriteBool(self.ToolFine == true)
					net.WriteBool(self.ToolHasGhost == true)
					net.WriteFloat(width)
					net.WriteFloat(length)
					net.WriteFloat(shiftX)
					net.WriteFloat(shiftY)
					net.WriteFloat(yaw)
					net.WriteUInt(ix.entityplacing.toolgun.AxisIndex(axis), 2)
				net.SendToServer()
			end
		end

		return
	end

	-- (a tool that was in use lets go of what it holds: its ghost)
	if (self.ToolGridOn) then
		local engine = self:GetToolEngine()

		if (engine) then ix.entityplacing.toolgun.EngineThink(engine) end
	end

	-- (the grid of the tools, if there was one, is gone)
	if (self.ToolGridOn) then
		self.ToolGridOn = nil
		self.GridResult, self.ToolLock, self.ToolLockHit, self.ToolFine, self.ToolHasGhost = nil, nil, nil, nil, nil
		self.ToolGhost, self.ToolFootW, self.ToolFootL, self.ToolSent = nil, nil, nil, nil
		self.ToolShiftX, self.ToolShiftY = nil, nil
		self.ToolYaw, self.ToolAppliedYaw, self.ToolGhostTurned, self.ToolYawMode, self.ToolSmooth = nil, nil, nil, nil, nil
		self.ToolAxis = nil
	end

	local placing = self:TrackFurniture(owner)

	if (CLIENT) then
		self:TrackOriginKey(owner, placing)

		if (self.SelectMode) then
			self:TrackSelection(owner)
		else
			self:TrackDeletion(owner, placing)
		end
	end
end

-- Forgets everything about a deletion in progress, and the speed gained.
function SWEP:ResetDeletion()
	self.HoldProgress, self.HoldTarget, self.HoldLocked = nil, nil, nil
	self.HoldSince, self.HoldSpeed, self.HoldLast = nil, nil, nil
	self.DeletedProp, self.DeletedUntil = nil, nil
end

-- The speed of deletion after the button has been held for `held` seconds.
function SWEP:GetDeleteSpeed( held )
	return 1 + (self.MaxSpeed - 1) * math.Clamp( held / self.SpeedRamp, 0, 1 )
end

-- Hold left click on your own props, with nothing to place: a ring fills
-- (SWEP.HoldProgress, drawn by cl_interface.lua) and, when it's full, the
-- server is asked to delete the prop. Keep holding and the next one you look
-- at goes the same way, one after the other, faster and faster the longer the
-- button stays down (up to MaxSpeed times as fast). Letting go starts over.
-- The server checks everything again.
function SWEP:TrackDeletion( owner, placing )
	local down = owner:Alive() and input.IsMouseDown(MOUSE_LEFT)
	local free = !vgui.CursorVisible() and !gui.IsGameUIVisible()

	if (!down) then
		-- Let go: the speed is lost and the next press starts slowly again.
		self:ResetDeletion()
		return
	end

	-- A click that placed a prop, or picked one in the menu, isn't a deletion:
	-- the button has to be let go first.
	if (placing or !free) then
		self.HoldLocked = true
	end

	if (self.HoldLocked) then
		self.HoldTarget, self.HoldProgress = nil, nil
		return
	end

	local now = CurTime()

	-- The first prop takes the normal time; the speed builds after it.
	local speed = self.HoldSince and self:GetDeleteSpeed(now - self.HoldSince) or 1
	local step = (now - (self.HoldLast or now)) * speed / self.DeleteTime

	self.HoldSpeed, self.HoldLast = speed, now

	-- (props attached to another one included: see TraceProp)
	local target = ix.entityplacing.TraceProp(owner, self.DeleteRange)

	-- The prop just deleted is still there until the server's word arrives.
	if (target == self.DeletedProp and (self.DeletedUntil or 0) > now) then
		target = nil
	end

	-- (in tool mode: what the tools made too)
	if (!IsValid(target) or (target:GetClass() != "prop_physics" and !target:GetNWBool("ixToolMade", false)) or target:IsPlayer() or target:IsNPC()
	or !ix.entityplacing.OwnsProp(target, owner)) then
		target = nil
	end

	-- Looking away from the prop (or at another) starts over.
	if (!target) then
		self.HoldTarget, self.HoldProgress = nil, nil
		return
	end

	if (target != self.HoldTarget) then
		self.HoldTarget, self.HoldProgress = target, 0

		return
	end

	self.HoldProgress = math.Clamp((self.HoldProgress or 0) + step, 0, 1)

	if (self.HoldProgress >= 1) then
		net.Start("ixHammerDelete")
			net.WriteEntity(target)
		net.SendToServer()

		self.HoldSince = self.HoldSince or now
		self.DeletedProp, self.DeletedUntil = target, now + 0.5
		self.HoldTarget, self.HoldProgress = nil, nil
	end
end

-- ---------------------------------------------------------------------------
-- The duplicator (see cl_duplicator.lua for the rest of it).
--
-- Selection mode: the hammer picks props instead of placing or deleting them.
-- Left click selects the prop aimed at with everything resting on it (Alt: that
-- prop only) or, if it's already selected, unselects them; right click ends the
-- mode; C opens the window that saves the selection as a duplication.
--
-- Placing a duplication: the first prop of it is the one on the grid, with all
-- the usual controls (the ghost of the anchor); the others are ghosts that
-- follow it, and a click sends all of them to the server together.
-- ---------------------------------------------------------------------------

-- The wait between two duplications placed in a row.
SWEP.DupeDelay = 0.6
local MAX_SELECTED = 100

function SWEP:StartSelection()
	if (!CLIENT) then return end

	-- Whatever was being placed is put away.
	if (IsValid(self:GetOwner()) and self:GetOwner():GetLocalVar("furniture", nil)) then
		self:CancelPlacing()
	end

	self.SelectMode = true
	self.Selected = {}

	-- The click that chose this (in the menu) must not select something.
	self.SelectLeft = true
	self.SelectRight = true
end

function SWEP:StopSelection()
	self.SelectMode, self.Selected = false, nil
	self.SelectLeft, self.SelectRight = nil, nil
end

function SWEP:GetSelectedCount()
	return table.Count(self.Selected or {})
end

-- Left click: select (or unselect) the prop aimed at, and what's on it.
function SWEP:ClickSelect(owner)
	local target = ix.entityplacing.GetSelectableProp(owner)

	if (!IsValid(target)) then return end

	local group = owner:KeyDown(IN_WALK) and {target} or ix.entityplacing.GetConnectedProps(target, owner)

	if (self.Selected[target]) then
		for _, entity in ipairs(group) do
			self.Selected[entity] = nil
		end

		surface.PlaySound("ui/buttonrollover.wav")

		return
	end

	local added = {}

	for _, entity in ipairs(group) do
		if (!self.Selected[entity]) then added[#added + 1] = entity end
	end

	if (self:GetSelectedCount() + #added > MAX_SELECTED) then
		notification.AddLegacy(L("entDupeTooMany", MAX_SELECTED), NOTIFY_ERROR, 4)

		return
	end

	for _, entity in ipairs(added) do
		self.Selected[entity] = true
	end

	surface.PlaySound("ui/buttonclick.wav")
end

function SWEP:TrackSelection(owner)
	-- Props that are gone aren't selected any more.
	for entity in pairs(self.Selected) do
		if (!IsValid(entity)) then self.Selected[entity] = nil end
	end

	local free = owner:Alive() and !vgui.CursorVisible() and !gui.IsGameUIVisible()
	local left = free and input.IsMouseDown(MOUSE_LEFT)
	local right = free and input.IsMouseDown(MOUSE_RIGHT)

	if (left and !self.SelectLeft) then
		self:ClickSelect(owner)
	end

	if (right and !self.SelectRight) then
		self:StopSelection()
		return
	end

	self.SelectLeft, self.SelectRight = left, right
end

-- Starts placing a duplication (an entry of cl_duplicator_data.lua): its first
-- prop is what the server is told to put on the grid.
function SWEP:StartDuplication(entry)
	if (!CLIENT or !entry or #entry.props == 0) then return end

	self:StopSelection()

	self.Dupe = entry.props
	self.DupeFile = entry.file ~= nil
	self.DupeOrigin = entry.origin
	self.AtOrigin = false
	-- (the server's word that it's being placed takes a moment to arrive)
	self.DupePending = CurTime() + 1.5

	net.Start("ixHammerSelectDupe")
		net.WriteUInt(#entry.props, 8)
		net.WriteString(entry.props[1].model)
		-- (a duplication made by the server has a file)
		net.WriteBool(entry.file ~= nil)
	net.SendToServer()

	-- Its file goes up after (the server keeps it for the paste).
	local plugin = ix.plugin.Get("building")

	if (entry.file and plugin and plugin.UploadDuplicationFile) then
		plugin:UploadDuplicationFile(entry)
	end
end

function SWEP:ClearDupeGhosts()
	for _, ghost in pairs(self.DupeGhosts or {}) do
		if (IsValid(ghost)) then ghost:Remove() end
	end

	self.DupeGhosts = nil
end

function SWEP:ClearDupe()
	self.Dupe, self.DupePending = nil, nil
	self.DupeOrigin, self.AtOrigin = nil, false
	self:ClearDupeGhosts()
end

-- H, with a duplication that remembers where it was made: puts it back
-- there (press again to go back to aiming it freely). Only from near that
-- place, and on the map it was made on.
SWEP.OriginRange = 1000

function SWEP:ToggleOrigin(owner)
	if (self.AtOrigin) then
		self.AtOrigin = false
		surface.PlaySound("ui/buttonrollover.wav")

		return
	end

	local origin = self.DupeOrigin

	if (!origin) then return end

	if (origin.map and origin.map != "" and origin.map != game.GetMap()) then
		notification.AddLegacy(L("entDupeWrongMap", origin.map), NOTIFY_ERROR, 5)
		surface.PlaySound("buttons/button10.wav")

		return
	end

	local distance = owner:GetPos():Distance(origin.pos)

	if (distance > self.OriginRange) then
		notification.AddLegacy(L("entDupeNotThere", math.floor(distance)), NOTIFY_ERROR, 5)
		surface.PlaySound("buttons/button10.wav")

		return
	end

	self.AtOrigin = true
	surface.PlaySound("ui/buttonclick.wav")
end

-- Reads H while a duplication that has an original place is being placed.
function SWEP:TrackOriginKey(owner, placing)
	local held = false

	if (placing and self.Dupe and self.DupeOrigin and !self.SelectMode
	and vgui.GetKeyboardFocus() == nil and !gui.IsGameUIVisible() and !vgui.CursorVisible()) then
		held = input.IsKeyDown(KEY_H)
	end

	if (held and !self.OriginKeyHeld) then
		self:ToggleOrigin(owner)
	end

	self.OriginKeyHeld = held
end

function SWEP:ReleaseGhostEntity()
	self.AtOrigin = false
	self:ClearDupeGhosts()
	self.BaseClass.ReleaseGhostEntity(self)
end

-- A duplication is only kept while the server says one is being placed.
function SWEP:TrackFurniture(owner)
	local placing = self.BaseClass.TrackFurniture(self, owner)

	if (CLIENT and (self.DupePending or 0) < CurTime()) then
		local furniture = owner:GetLocalVar("furniture", nil)
		local isDupe = placing and istable(furniture) and furniture.dupe

		if (self.Dupe and !isDupe) then
			self:ClearDupe()
		elseif (isDupe and !self.Dupe) then
			-- The server thinks one is being placed that this client doesn't have.
			self:CancelPlacing()
		end
	end

	return placing
end

-- A ghost of the duplication as the prop it stands for looks: its color (a
-- little see-through), material and skin.
local function ApplyLook(ghost, prop, alpha)
	local color = istable(prop.color) and prop.color or {255, 255, 255}

	ghost:SetRenderMode(RENDERMODE_TRANSALPHA)
	ghost:SetColor(Color(color[1] or 255, color[2] or 255, color[3] or 255, alpha))
	ghost:SetMaterial(isstring(prop.material) and prop.material or "")
	ghost:SetSkin(prop.skin or 0)
end

-- The anchor's ghost is moved by the usual code; the rest follow it.
function SWEP:UpdateGhostEntity(ent, client)
	self.BaseClass.UpdateGhostEntity(self, ent, client)

	if (CLIENT) then
		-- Put back where it was made: no grid, no gliding - exactly there.
		local origin = self.DupeOrigin

		if (self.AtOrigin and origin and IsValid(ent)) then
			self.GridResult = nil
			self.PlaceOrigin, self.PlaceAngles = Vector(origin.pos), Angle(origin.ang)
			self.SmoothOrigin, self.SmoothAngles = Vector(origin.pos), Angle(origin.ang)

			ent:SetPos(origin.pos)
			ent:SetAngles(origin.ang)
			ent:SetNoDraw(false)
		end

		-- The main ghost looks like the duplication's first prop (and like a plain
		-- one again afterwards).
		if (IsValid(ent)) then
			if (self.Dupe and ent.ixLookFor != self.Dupe) then
				ApplyLook(ent, self.Dupe[1], self.GhostAlpha)
				ent.ixLookFor = self.Dupe
			elseif (!self.Dupe and ent.ixLookFor) then
				ApplyLook(ent, {}, self.GhostAlpha)
				ent.ixLookFor = nil
			end
		end

		self:UpdateDupeGhosts(ent)

		-- (checked again: the duplication may have been put back at its origin)
		self:UpdatePlacementCheck(ent)
	end
end

local function MakeDupeGhost(self, prop)
	local model = prop.model

	-- A model the game hasn't loaded yet is "not valid" until it is asked for;
	-- one that is on the disk (an addon's, Workshop's) is shown all the same.
	if (!ix.entityplacing.CanGhostModel(model)) then return end

	local ghost = ents.CreateClientProp(model)

	if (!IsValid(ghost)) then
		-- (a model with no physics can't be a prop: it is shown as a plain model)
		ghost = ClientsideModel(model, RENDERGROUP_TRANSLUCENT)

		if (!IsValid(ghost)) then return end

		ghost:SetNoDraw(true)
		ApplyLook(ghost, prop, self.GhostAlpha)
		self:SilenceGhost(ghost)

		return ghost
	end

	ghost:Spawn()
	ghost:SetSolid(SOLID_VPHYSICS)
	ghost:SetMoveType(MOVETYPE_NONE)
	ghost:SetNotSolid(true)
	self:SilenceGhost(ghost)
	ApplyLook(ghost, prop, self.GhostAlpha)

	return ghost
end

-- The ghosts of the duplication's other props (the first is the main ghost),
-- made when missing.
function SWEP:EnsureDupeGhosts()
	local props = self.Dupe

	if (!props) then return end

	self.DupeGhosts = self.DupeGhosts or {}

	local ghosts = self.DupeGhosts

	for index = 2, #props do
		local ghost = ghosts[index]

		if (!IsValid(ghost) or ghost:GetModel() != props[index].model) then
			if (IsValid(ghost)) then ghost:Remove() end

			ghosts[index] = MakeDupeGhost(self, props[index])
		end
	end

	return ghosts
end

-- The duplication is put down so that its lowest prop rests on the surface:
-- the first prop was the lowest when it was saved, but turned (or tilted)
-- another prop can reach lower, and would sink into the ground. Measured on
-- the real meshes, along the surface's up; the whole group is only ever raised.
-- Returns how far (0 when nothing is below the first prop).
function SWEP:GetDupeLift(origin, angles, normal)
	local props = self.Dupe

	if (!props or #props < 2) then return 0 end

	local ghosts = self:EnsureDupeGhosts()
	local lowest, anchorLowest = math.huge, nil

	for index, prop in ipairs(props) do
		local ghost = index == 1 and self.GhostEntity or ghosts[index]

		if (IsValid(ghost)) then
			local pos, ang = LocalToWorld(prop.pos, prop.ang, origin, angles)
			local mins, maxs = ix.grid.GetVisualBounds(ghost)
			local low = math.huge

			for _, x in ipairs({mins.x, maxs.x}) do
				for _, y in ipairs({mins.y, maxs.y}) do
					for _, z in ipairs({mins.z, maxs.z}) do
						local world = LocalToWorld(Vector(x, y, z), angle_zero, pos, ang)

						low = math.min(low, (world - origin):Dot(normal))
					end
				end
			end

			if (index == 1) then anchorLowest = low end

			lowest = math.min(lowest, low)
		end
	end

	if (!anchorLowest or lowest == math.huge) then return 0 end

	return math.max(anchorLowest - lowest, 0)
end

function SWEP:AdjustPlacement(origin, angles, result)
	if (CLIENT and self.Dupe and !self.AtOrigin) then
		return origin + result.normal * self:GetDupeLift(origin, angles, result.normal)
	end

	return origin
end

function SWEP:UpdateDupeGhosts(anchor)
	local props = self.Dupe

	if (!props or !IsValid(anchor)) then
		self:ClearDupeGhosts()
		return
	end

	local ghosts = self:EnsureDupeGhosts()

	for index = 2, #props do
		local ghost = ghosts[index]

		if (IsValid(ghost)) then
			ghost:SetNoDraw(anchor:GetNoDraw())

			if (!anchor:GetNoDraw()) then
				local pos, ang = LocalToWorld(props[index].pos, props[index].ang, anchor:GetPos(), anchor:GetAngles())

				ghost:SetPos(pos)
				ghost:SetAngles(ang)
			end
		end
	end
end

-- The largest dimension of the whole duplication (units): the spread of its
-- props, with their own sizes. Worked out once per duplication.
function SWEP:GetDupeSize()
	local props = self.Dupe

	if (!props) then return 0 end
	if (self.DupeSizeFor == props) then return self.DupeSize end

	local low, high

	for _, prop in ipairs(props) do
		local mins, maxs = ix.entityplacing.GetModelBounds(prop.model)
		local radius = (maxs - mins):Length() * 0.5

		if (!low) then
			low, high = Vector(prop.pos), Vector(prop.pos)
		end

		low = Vector(math.min(low.x, prop.pos.x - radius), math.min(low.y, prop.pos.y - radius), math.min(low.z, prop.pos.z - radius))
		high = Vector(math.max(high.x, prop.pos.x + radius), math.max(high.y, prop.pos.y + radius), math.max(high.z, prop.pos.z + radius))
	end

	local size = low and math.max(high.x - low.x, high.y - low.y, high.z - low.z) or 0

	self.DupeSizeFor, self.DupeSize = props, size

	return size
end

-- A duplication can be aimed as far as its whole size allows (not just its
-- first prop's), and never less than DupeMinReach: a building is put down
-- from a distance.
SWEP.DupeMinReach = 900

function SWEP:GetReach(ent)
	local reach = self.BaseClass.GetReach(self, ent)

	if (!self.Dupe) then return reach end

	local whole = ix.grid.BASE_REACH + self:GetDupeSize() * ix.config.Get("buildingReachScale", 1.5)

	return math.min(math.max(reach, whole, self.DupeMinReach), ix.grid.MAX_REACH)
end

-- The boxes of all the props of the duplication where it would be put.
function SWEP:GetPlacementBoxes(ent)
	local furniture = self:GetOwner():GetLocalVar("furniture", false)

	if (!istable(furniture) or !furniture.dupe or !self.Dupe) then
		return self.BaseClass.GetPlacementBoxes(self, ent)
	end

	local boxes = {}

	for _, prop in ipairs(self.Dupe) do
		local pos, ang = LocalToWorld(prop.pos, prop.ang, self.PlaceOrigin, self.PlaceAngles)

		boxes[#boxes + 1] = ix.entityplacing.GetModelBox(prop.model, pos, ang)
	end

	return boxes
end

-- A click with a duplication: every prop of it, where it is now, goes to the
-- server in one message (the server checks all of it).
function SWEP:PlaceFurniture()
	local owner = self:GetOwner()
	local furniture = owner:GetLocalVar("furniture", false)

	if (!istable(furniture) or !furniture.dupe or !self.Dupe) then
		return self.BaseClass.PlaceFurniture(self)
	end

	if ((self.placeTime or 0) >= CurTime() or !IsValid(self.GhostEntity) or self.GhostEntity:GetNoDraw() or !self.PlaceOrigin) then
		return
	end

	if (self:RefuseUnstable()) then return end

	-- A duplication with a file waits until the server has it.
	if (self.DupeFile) then
		local plugin = ix.plugin.Get("building")
		local ready, failed = true, false

		if (plugin and plugin.IsDuplicationReady) then ready, failed = plugin:IsDuplicationReady() end

		if (!ready) then
			if ((self.dupeWaitNotice or 0) < CurTime()) then
				self.dupeWaitNotice = CurTime() + 1.5
				notification.AddLegacy(L(failed and "entDupeFailedUpload" or "entDupeLoading"), failed and NOTIFY_ERROR or NOTIFY_HINT, 3)
			end

			return
		end
	end

	net.Start("ixHammerPaste")
		net.WriteUInt(#self.Dupe, 8)

		for _, prop in ipairs(self.Dupe) do
			local pos, ang = LocalToWorld(prop.pos, prop.ang, self.PlaceOrigin, self.PlaceAngles)

			net.WriteString(prop.model)
			net.WriteVector(pos)
			net.WriteAngle(ang)
			net.WriteUInt(prop.skin or 0, 8)
		end
	net.SendToServer()

	self.placeTime = CurTime() + self.DupeDelay

	-- Put down where it was made: not twice on the same spot.
	if (self.AtOrigin) then
		self.AtOrigin = false
	end
end

function SWEP:Holster()
	-- The tool may refuse (it is busy), and lets go of what it holds.
	if (self:InToolMode()) then
		local engine = self:GetToolEngine()
		local tool = engine and engine:GetToolObject(self:GetToolMode())

		if (tool) then
			if (tool:Holster() == false) then return false end

			tool:ReleaseGhostEntity()
			engine.current_mode = nil
		end
	end

	if (CLIENT) then self:RestoreViewModel() end

	self:ReleaseGhostEntity()
	self:ResetDeletion()
	self:StopSelection()

	return true
end
