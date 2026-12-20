AddCSLuaFile()

-- The spray can. C opens its menu (cl_paint.lua): a tab for the color and a tab
-- for the materials (the can has two modes, the one of the tab last used).
-- Left click (held) on one of the player's own props changes its color - or
-- puts the material chosen on it, in the materials mode - (and can cost money:
-- sv_paint.lua); Shift + left click (held) tags walls and
-- props with graffiti instead (sv_graffiti.lua). Right click (held) rubs the
-- paint that dripped off with a rag; on a prop of their own (any prop, for
-- administrators) it erases the paint on it, and for administrators it erases
-- all paint on the walls too.
--
-- The can, its animations, sounds and the way it sprays are a port of the
-- Workshop addon "[SANDBOX] Spray Paint Can" by renchdedsex (weapon_zspray),
-- adapted; see sh_graffiti.lua.

SWEP.IsPainter = true

SWEP.PrintName = "Spray can"
SWEP.Author = "renchdedsex (port), Sunshi"
SWEP.Purpose = "Changing the color or the material of your props, and tagging walls."
SWEP.Instructions = "Context menu (C): Choose a color or a material.\nLeft click (hold): Paint your prop.\nShift + left click (hold): Tag.\nRight click (hold): Wipe the drips off with a rag."
SWEP.Category = "Helix"
SWEP.Spawnable = true
SWEP.AdminOnly = true
SWEP.Drop = false

SWEP.ViewModel = "models/weapons/z_city/c_spraypaint.mdl"
SWEP.WorldModel = "models/props/graffiti-swep-1.mdl"
-- The model only holds the can and the rag; the arms are the player's own
-- hands, driven by its bones.
SWEP.UseHands = true
SWEP.ViewModelFOV = 62
SWEP.HoldType = "slam"
SWEP.Slot = 0
SWEP.SlotPos = 3
SWEP.DrawAmmo = false
SWEP.DrawCrosshair = true
SWEP.AutoSwitchTo = false
SWEP.AutoSwitchFrom = false

SWEP.Primary.ClipSize = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic = true
SWEP.Primary.Ammo = "none"
SWEP.Secondary.ClipSize = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic = true
SWEP.Secondary.Ammo = "none"

-- Seconds between two dots of paint; how far a prop can be painted; the rag.
local DOT_DELAY = 0.04
local PROP_RANGE = 250
local PROP_DELAY = 0.35
local WIPE_RANGE = 48
local WIPE_RADIUS = 5
local WIPE_DELAY = 0.08
local SPRAY_SOUND = "graffiti-swep/spraying_long.mp3"
-- spraying_long.mp3 is the original spraying.mp3 (7.6 s, steady hiss)
-- repeated with smooth crossfades into one 3 minute sound, because an mp3 has
-- no loop point. If the button is held longer than that, the sound is stopped
-- and started again (SprayLoopThink).
local SPRAY_LENGTH = 183.5
local SPRAY_VOLUME = 0.7
local WIPE_SOUND = "physics/cardboard/cardboard_box_scrape_smooth_loop1.wav"

-- View model placement: the animations face +X like any viewmodel, so no
-- rotation is needed. Offsets in units (forward, right, up), angles in degrees.
SWEP.ViewForward, SWEP.ViewRight, SWEP.ViewUp = -11.5, 0, 5.5
SWEP.ViewPitch, SWEP.ViewYaw, SWEP.ViewRoll = 0, 0, 0

-- The nozzle, in the space of the arms model's bone "spray" and of a can prop.
local NOZZLE_BONE = Vector(-0.6, 0.1, 8.0)
local NOZZLE_PROP = Vector(-0.33, 0.11, 9.42)

-- The can in the right hand (third person), relative to ValveBiped.Bip01_R_Hand.
SWEP.WMPos = Vector(3.5, -1.8, 0)
SWEP.WMAng = Angle(0, 0, 180)

-- The sequences of the arms model and how long they play.
local SEQ_TIME = {draw = 0.75, idle = 2, startsh = 0.27, stopsh = 0.27,
	wipe_in = 0.25, wipe = 0.6, wipe_out = 0.3, rag_out = 0.5, rag_in = 0.5}

function SWEP:SetupDataTables()
	self:NetworkVar("Bool", 0, "Spraying")
	self:NetworkVar("Bool", 1, "Wiping")
	self:NetworkVar("Bool", 2, "RagOut")
	self:NetworkVar("Int", 0, "CanModel")
	self:NetworkVar("Vector", 0, "PaintColor")
	-- The materials mode: left click puts the material chosen on the prop
	-- instead of the color (`Chosen`: one is picked, `PaintMaterial` its path).
	self:NetworkVar("Bool", 3, "MaterialMode")
	self:NetworkVar("Bool", 4, "Chosen")
	self:NetworkVar("String", 0, "PaintMaterial")
end

function SWEP:Initialize()
	self:SetHoldType(self.HoldType)

	self.PaintState = {}

	if (SERVER) then
		local models = ix.entityplacing.graffiti.CAN_MODELS
		local index = math.random(#models)

		self:SetPaintColor(Vector(255, 255, 255))
		self:SetCanModel(index)
		self:SetModel(models[index])
	end
end

function SWEP:GetRGB()
	local color = self:GetPaintColor()

	return Color(color.x, color.y, color.z)
end

function SWEP:CanModelPath()
	local models = ix.entityplacing.graffiti.CAN_MODELS

	return models[self:GetCanModel()] or models[1]
end

-- ---------------------------------------------------------------- view model animation
function SWEP:VMAnim(sequence)
	local owner = self:GetOwner()

	if (not IsValid(owner) or not owner:IsPlayer()) then return end

	local viewModel = owner:GetViewModel()

	if (not IsValid(viewModel)) then return end

	local id = viewModel:LookupSequence(sequence)

	if (not id or id < 0) then return end

	viewModel:SendViewModelMatchingSequence(id)

	local duration = viewModel:SequenceDuration(id)
	local wanted = SEQ_TIME[sequence] or duration

	if (wanted > 0) then viewModel:SetPlaybackRate(duration / wanted) end

	self.AnimSeq = sequence
	self.AnimEnd = CurTime() + wanted
end

function SWEP:Busy()
	return (self.BusyUntil or 0) > CurTime() or self.WipeStage ~= nil
end

function SWEP:Deploy()
	self:SetHoldType(self.HoldType)

	if (SERVER) then
		self:VMAnim("draw")
		self.BusyUntil = CurTime() + SEQ_TIME.draw
		self:EmitSound("physics/metal/soda_can_impact_soft1.wav", 55)
	end

	return true
end

function SWEP:Holster()
	if (SERVER) then
		self:StopSpray(true)
		self:StopWipe(true)
	end

	if (CLIENT) then self:RestoreViewModel() end

	return true
end

function SWEP:OnDrop()
	self:StopSpray(true)
	self:StopWipe(true)
end

function SWEP:OnRemove()
	self:StopSprayLoop()

	if (self.WipeLoop) then self.WipeLoop:Stop() end

	if (CLIENT) then
		self:RestoreViewModel()

		if (IsValid(self.CanMdl)) then self.CanMdl:Remove() end
	end
end

-- The mouse buttons are read in Think (they are held).
function SWEP:PrimaryAttack() end
function SWEP:SecondaryAttack() end
function SWEP:Reload() end

-- ---------------------------------------------------------------- spray sound (plays until you stop)
function SWEP:StartSprayLoop()
	self:StopSprayLoop()

	self.SprayLoop = CreateSound(self, SPRAY_SOUND)
	self.SprayLoop:PlayEx(SPRAY_VOLUME, 100)
	self.SprayLoopAt = CurTime()
end

function SWEP:StopSprayLoop()
	if (self.SprayLoop) then
		self.SprayLoop:Stop()
		self.SprayLoop = nil
	end

	self.SprayGapUntil = nil
end

-- Called while spraying. The sound is minutes long, so this only does
-- something after a very long spray: the old copy is stopped just before it
-- ends and a new one is started a moment later.
function SWEP:SprayLoopThink()
	local now = CurTime()

	if (self.SprayGapUntil) then
		if (now >= self.SprayGapUntil) then self:StartSprayLoop() end

		return
	end

	if (not self.SprayLoop) then
		self:StartSprayLoop()
		return
	end

	if (now - (self.SprayLoopAt or now) >= SPRAY_LENGTH - 0.4) then
		self.SprayLoop:Stop()
		self.SprayLoop = nil
		self.SprayGapUntil = now + 0.15
	end
end

function SWEP:StopSpray(silent)
	if (not self:GetSpraying()) then return end

	self:SetSpraying(false)
	self:StopSprayLoop()

	if (not silent) then
		self:VMAnim("stopsh")
		self.BusyUntil = CurTime() + SEQ_TIME.stopsh
	end
end

function SWEP:StartSpray()
	if (self:GetSpraying()) then return end

	self:SetSpraying(true)
	self:VMAnim("startsh")
	self:StartSprayLoop()
end

function SWEP:StopWipe(silent)
	if (self.WipeLoop) then self.WipeLoop:Stop() end

	self:SetWiping(false)

	if (silent) then
		self.WipeStage = nil
		self:SetRagOut(false)
	end
end

if (SERVER) then
	-- The rag: out -> hand to the wall -> rubbing -> hand back -> rag away.
	function SWEP:WipeThink()
		local owner = self:GetOwner()
		local held = owner:KeyDown(IN_ATTACK2)
		local now = CurTime()
		local stage = self.WipeStage

		if (stage == nil) then
			if (held and not self:GetSpraying() and (self.BusyUntil or 0) <= now) then
				self:SetRagOut(true)
				self:VMAnim("rag_out")
				self.WipeStage, self.WipeT = "out", now + SEQ_TIME.rag_out
			end

			return
		end

		if (stage == "out" and now >= self.WipeT) then
			if (held) then
				self:VMAnim("wipe_in")
				self.WipeStage, self.WipeT = "in", now + SEQ_TIME.wipe_in
			else
				self:VMAnim("rag_in")
				self.WipeStage, self.WipeT = "away", now + SEQ_TIME.rag_in
			end
		elseif (stage == "in" and now >= self.WipeT) then
			self:VMAnim("wipe")
			self:SetWiping(true)
			self.WipeStage = "loop"
		elseif (stage == "loop") then
			if (not held) then
				self:StopWipe()
				self:VMAnim("wipe_out")
				self.WipeStage, self.WipeT = "back", now + SEQ_TIME.wipe_out

				return
			end

			-- Keep looping.
			if (self.AnimEnd and now >= self.AnimEnd) then self:VMAnim("wipe") end

			if ((self.NextWipe or 0) > now) then return end

			self.NextWipe = now + WIPE_DELAY

			local graffiti = ix.entityplacing.graffiti
			local start, aim = graffiti.AimRay(owner, WIPE_RANGE)
			local trace = util.TraceLine({start = start, endpos = start + aim, filter = owner, mask = MASK_SOLID})
			local rubbing = trace.Hit and not trace.HitSky

			if (rubbing) then
				-- The hand moves in circles around the aim point.
				local angles = trace.HitNormal:Angle()
				local t = now * math.pi * 2 / 0.6
				local where = trace.HitPos + angles:Right() * math.cos(t) * 2.5 + angles:Up() * math.sin(t) * 1.5

				local target = trace.Entity

				if (IsValid(target) and not trace.HitWorld and not target:IsPlayer() and not target:IsNPC()) then
					-- A prop: its paint goes, if it's the player's own (or
					-- they are an administrator).
					if (owner:IsAdmin() or ix.entityplacing.OwnsProp(target, owner)) then
						graffiti.EraseAt(where, WIPE_RADIUS, target)
					end
				elseif (owner:IsAdmin()) then
					graffiti.EraseAt(where, WIPE_RADIUS)
				else
					graffiti.WipeAt(where, WIPE_RADIUS)
				end
			end

			self.WipeLoop = self.WipeLoop or CreateSound(self, WIPE_SOUND)

			if (rubbing) then
				if (not self.WipeLoop:IsPlaying()) then self.WipeLoop:PlayEx(0.25, 135) end
			elseif (self.WipeLoop:IsPlaying()) then
				self.WipeLoop:Stop()
			end
		elseif (stage == "back" and now >= self.WipeT) then
			self:VMAnim("rag_in")
			self.WipeStage, self.WipeT = "away", now + SEQ_TIME.rag_in
		elseif (stage == "away" and now >= self.WipeT) then
			self:SetRagOut(false)
			self.WipeStage = nil
			self:VMAnim("idle")
		end
	end

	function SWEP:Think()
		local owner = self:GetOwner()

		if (not IsValid(owner) or not owner:IsPlayer()) then return end

		-- Every weapon a player carries thinks, not only the one in hand.
		if (owner:GetActiveWeapon() ~= self) then return end

		local now = CurTime()

		self:WipeThink()

		if (owner:Alive() and owner:KeyDown(IN_ATTACK) and not self:Busy()) then
			if ((self.NextDot or 0) <= now) then
				self.NextDot = now + DOT_DELAY
				self:SprayTick(owner)
			end
		elseif (self:GetSpraying()) then
			self:StopSpray()
		end

		-- Back to the idle loop after the one-shot animations.
		if (not self:GetSpraying() and self.WipeStage == nil and self.AnimSeq ~= "idle" and (self.AnimEnd or 0) <= now) then
			self:VMAnim("idle")
		end
	end

	-- One step of spraying. With Shift: a tag on whatever is aimed at. Without:
	-- the color of the player's own prop (tried every PROP_DELAY, it can cost
	-- money). It sprays (sound, mist) as long as it has something to paint.
	function SWEP:SprayTick(owner)
		local graffiti, paint = ix.entityplacing.graffiti, ix.entityplacing.paint
		local now = CurTime()
		local start, aim = graffiti.AimRay(owner, PROP_RANGE)
		local trace = util.TraceLine({start = start, endpos = start + aim, filter = owner, mask = MASK_SHOT})
		local spraying = false

		if (owner:KeyDown(IN_SPEED)) then
			local distance = trace.Fraction * PROP_RANGE
			local victim = trace.Entity

			if (ix.config.Get("buildingGraffitiEnabled", true) and trace.Hit and not trace.HitSky and distance <= graffiti.TAG_RANGE
			and not (IsValid(victim) and (victim:IsPlayer() or victim:IsNPC() or victim:IsNextBot()))) then
				spraying = true

				graffiti.PaintSurface(self.PaintState, trace, self:GetRGB(), distance, DOT_DELAY)
			else
				self.PaintState.last = nil
			end
		else
			local target = trace.Entity

			self.PaintState.last = nil

			if (IsValid(target) and ix.entityplacing.paint.IsPaintable(target)) then
				spraying = true

				if ((self.NextProp or 0) <= now) then
					local result

					if (self:GetMaterialMode()) then
						if (self:GetChosen()) then
							result = paint.TryMaterial(owner, target, self:GetPaintMaterial())
						else
							-- Nothing picked yet: told, not often.
							result = "none"
							owner:NotifyLocalized("entPaintPickMaterial")
						end
					else
						local color = self:GetPaintColor()

						result = paint.TryColor(owner, target, math.Clamp(math.floor(color.x), 0, 255), math.Clamp(math.floor(color.y), 0, 255), math.Clamp(math.floor(color.z), 0, 255))
					end

					-- A prop that isn't theirs (or that can't be paid for) is
					-- told once, not every time.
					self.NextProp = now + ((result == "painted" or result == "same") and PROP_DELAY or 1.5)

					if (result ~= "painted" and result ~= "same") then spraying = false end
				end
			end
		end

		if (spraying) then
			self:StartSpray()
			self:SprayLoopThink()
		elseif (self:GetSpraying()) then
			self:StopSpray()
		end
	end
end

if (SERVER) then return end

-- ---------------------------------------------------------------- client: view model, world model, mist, HUD
function SWEP:GetViewModelPosition(pos, ang)
	pos = pos + ang:Forward() * self.ViewForward + ang:Right() * self.ViewRight + ang:Up() * self.ViewUp
	ang = Angle(ang.p, ang.y, ang.r)
	ang:RotateAroundAxis(ang:Up(), self.ViewYaw)
	ang:RotateAroundAxis(ang:Right(), self.ViewPitch)
	ang:RotateAroundAxis(ang:Forward(), self.ViewRoll)

	return pos, ang
end

local RAG_BONES = {"rag", "rag_tail"}

function SWEP:PreDrawViewModel(viewModel)
	-- The three can wraps.
	viewModel:SetSkin(self:GetCanModel() - 1)
	ix.entityplacing.graffiti.PaintModel(viewModel, self:GetRGB())

	local out = self:GetRagOut()

	for _, name in ipairs(RAG_BONES) do
		local bone = viewModel:LookupBone(name)

		if (bone) then viewModel:ManipulateBoneScale(bone, out and Vector(1, 1, 1) or Vector(0, 0, 0)) end
	end
end

-- The view model is shared with other weapons: undo the changes.
function SWEP:PostDrawViewModel(viewModel)
	viewModel:SetSkin(0)
	viewModel:SetSubMaterial()

	for _, name in ipairs(RAG_BONES) do
		local bone = viewModel:LookupBone(name)

		if (bone) then viewModel:ManipulateBoneScale(bone, Vector(1, 1, 1)) end
	end
end

function SWEP:RestoreViewModel()
	local owner = self:GetOwner()
	local viewModel = IsValid(owner) and owner:GetViewModel() or nil

	if (IsValid(viewModel)) then
		viewModel:SetSkin(0)
		viewModel:SetSubMaterial()

		for _, name in ipairs(RAG_BONES) do
			local bone = viewModel:LookupBone(name)

			if (bone) then viewModel:ManipulateBoneScale(bone, Vector(1, 1, 1)) end
		end
	end
end

function SWEP:GetCanMdl()
	local path = self:CanModelPath()

	if (not IsValid(self.CanMdl)) then
		self.CanMdl = ClientsideModel(path, RENDERGROUP_OPAQUE)

		if (not IsValid(self.CanMdl)) then return end

		self.CanMdl:SetNoDraw(true)
	elseif (self.CanMdl:GetModel() ~= path) then
		self.CanMdl:SetModel(path)
	end

	return self.CanMdl
end

function SWEP:DrawWorldModel()
	local model = self:GetCanMdl()

	if (not IsValid(model)) then
		self:DrawModel()
		return
	end

	local owner = self:GetOwner()
	local pos, ang = self:GetPos(), self:GetAngles()

	if (IsValid(owner)) then
		local bone = owner:LookupBone("ValveBiped.Bip01_R_Hand")
		local matrix = bone and owner:GetBoneMatrix(bone)

		if (matrix) then
			pos, ang = LocalToWorld(self.WMPos, self.WMAng, matrix:GetTranslation(), matrix:GetAngles())
		end
	end

	model:SetPos(pos)
	model:SetAngles(ang)
	model:SetupBones()
	ix.entityplacing.graffiti.PaintModel(model, self:GetRGB())
	model:DrawModel()
end

local emitter

function SWEP:NozzlePos()
	local owner = self:GetOwner()

	if (owner == LocalPlayer() and not owner:ShouldDrawLocalPlayer()) then
		local viewModel = owner:GetViewModel()
		local bone = IsValid(viewModel) and viewModel:LookupBone("spray")
		local matrix = bone and viewModel:GetBoneMatrix(bone)

		if (matrix) then return LocalToWorld(NOZZLE_BONE, angle_zero, matrix:GetTranslation(), matrix:GetAngles()) end
	elseif (IsValid(self.CanMdl)) then
		return self.CanMdl:LocalToWorld(NOZZLE_PROP)
	end
end

function SWEP:Think()
	local owner = self:GetOwner()

	if (not IsValid(owner)) then return end

	-- The color picked in the menu goes to the server (the can holds it): if
	-- the can doesn't have it yet (it was just given, or put back in hand),
	-- it is sent again.
	if (owner == LocalPlayer() and owner:GetActiveWeapon() == self) then
		local plugin = ix.plugin.Get("building")

		if (plugin and plugin.SyncPaintColor) then plugin:SyncPaintColor(self) end
		if (plugin and plugin.SyncPaintMaterial) then plugin:SyncPaintMaterial(self) end
		if (plugin and plugin.SyncPaintMode) then plugin:SyncPaintMode(self) end
	end

	if (not self:GetSpraying()) then return end

	if ((self.NextParticle or 0) > CurTime()) then return end

	self.NextParticle = CurTime() + 0.02

	local start, aim = ix.entityplacing.graffiti.AimRay(owner, 110)
	local trace = util.TraceLine({start = start, endpos = start + aim, filter = owner})
	local pos = self:NozzlePos() or (start + aim:GetNormalized() * 12)
	local direction = (trace.HitPos - pos):GetNormalized()

	if (not emitter or not emitter:IsValid()) then emitter = ParticleEmitter(pos) end

	emitter:SetPos(pos)

	local color = self:GetRGB()
	local particle = emitter:Add("particle/particle_smokegrenade", pos)

	if (particle) then
		particle:SetVelocity(direction * math.Rand(250, 350) + owner:GetVelocity() + VectorRand() * 10)
		particle:SetDieTime(math.Rand(0.25, 0.4))
		particle:SetStartAlpha(120)
		particle:SetEndAlpha(0)
		particle:SetStartSize(0.5)
		particle:SetEndSize(math.Rand(5, 9))
		particle:SetRoll(math.Rand(0, 360))
		particle:SetColor(color.r, color.g, color.b)
		particle:SetAirResistance(300)
		particle:SetCollide(true)
	end
end
