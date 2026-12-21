
AddCSLuaFile()

if (CLIENT) then
	SWEP.PrintName = "Construction"
	SWEP.Slot = 0
	SWEP.SlotPos = 1
	SWEP.DrawAmmo = false
	SWEP.DrawCrosshair = true
end

SWEP.Category = "Helix"
SWEP.Author = "pedro.santos53"
SWEP.Instructions = "Left click: Place object.\nRight click: Cancel.\nMouse wheel: Rotate object (hold Shift for precise 45 degree steps).\nReload (R): Change the rotation axis (X, Y, Z).\nHold Shift: Precision (lock the grid).\nHold E: Fine grid."
SWEP.Purpose = "Placing selected furniture from your inventory into the world."
SWEP.Drop = false

SWEP.ViewModelFOV = 45
SWEP.ViewModelFlip = false
SWEP.AnimPrefix	 = "rpg"

SWEP.Spawnable = true
SWEP.AdminOnly = true

SWEP.ViewTranslation = 4

SWEP.Primary.ClipSize = -1
SWEP.Primary.DefaultClip = -1
SWEP.Primary.Automatic = false
SWEP.Primary.Ammo = ""
SWEP.Primary.Damage = 0
SWEP.Primary.Delay = 0.5

SWEP.Secondary.ClipSize = -1
SWEP.Secondary.DefaultClip = 0
SWEP.Secondary.Automatic = true
SWEP.Secondary.Ammo = ""
SWEP.Secondary.Delay = 0.5

SWEP.ViewModel = Model("models/weapons/c_arms_citizen.mdl")
SWEP.WorldModel = ""

SWEP.UseHands = false
SWEP.LowerAngles = Angle(0, 5, -14)
SWEP.LowerAngles2 = Angle(0, 5, -19)

SWEP.FireWhenLowered = true
SWEP.HoldType = "fist"

-- How the object is turned, relative to the grid it lands on: an Angle
-- (pitch, yaw, roll), made when first needed. The mouse wheel turns it about
-- one axis at a time, R picks which: Z is the vertical (yaw), Y tilts it
-- forward/back (pitch), X sideways (roll). Z is the start.
SWEP.RotationAxis = "z"
SWEP.RotationAxes = {"x", "y", "z"}
local AXIS_FIELDS = { x = "r", y = "p", z = "y" }

-- Mouse wheel rotation: degrees per notch, and the step used with Shift.
SWEP.RotateStep = 5
SWEP.RotateSnapStep = 45

-- How fast the ghost glides to its new position and angle: the fraction of
-- the remaining distance covered per second (capped at 1 per frame).
SWEP.SmoothSpeed = 18

-- The shortest wait between two props placed in a row with the hammer.
SWEP.SeriesDelay = 0.3

-- luacheck: globals ACT_VM_FISTS_DRAW ACT_VM_FISTS_HOLSTER
ACT_VM_FISTS_DRAW = 3
ACT_VM_FISTS_HOLSTER = 2

function SWEP:Initialize()
	self:SetHoldType(self.HoldType)

	self.lastHand = 0
end

if (CLIENT) then
	function SWEP:PreDrawViewModel(viewModel, weapon, client)
		local hands = player_manager.TranslatePlayerHands(player_manager.TranslateToPlayerModelName(client:GetModel()))

		if (hands and hands.model) then
			viewModel:SetModel(hands.model)
			viewModel:SetSkin(hands.skin)
			viewModel:SetBodyGroups(hands.body)
		end
	end

	function SWEP:DoDrawCrosshair(x, y)
		surface.SetDrawColor(255, 255, 255, 66)
		surface.DrawRect(x - 2, y - 2, 4, 4)
	end
end

function SWEP:Deploy()
	if (!IsValid(self:GetOwner())) then
		return
	end

	self:ReleaseGhostEntity()
	return true
end

-- How opaque the ghost is, 0 to 255.
SWEP.GhostAlpha = 240

-- A ghost is only a picture: its physics object (a client prop has one) is
-- turned off so it can't collide with the map or with other ghosts - it is
-- moved every frame, through other props, and each overlap would make an
-- impact sound - nor fall, nor be pushed.
function SWEP:SilenceGhost( ghost )
	local physObject = IsValid( ghost ) and ghost:GetPhysicsObject()

	if ( IsValid( physObject ) ) then
		physObject:EnableCollisions( false )
		physObject:EnableGravity( false )
		physObject:EnableMotion( false )
		physObject:Sleep()
	end
end

-- Every ghost made, whoever made it (weak: gone with the entity). Only one
-- ghost can be out at a time: a second one - from a copy of the weapon that
-- was made again on the client, say - would stay where it was made, never
-- moved, so a new ghost takes the others away.
local liveGhosts = setmetatable( {}, { __mode = "k" } )

local function RemoveOtherGhosts( keep )
	for ghost in pairs( liveGhosts ) do
		if ( ghost ~= keep ) then
			if ( IsValid( ghost ) ) then ghost:Remove() end
			liveGhosts[ghost] = nil
		end
	end
end

function SWEP:MakeGhostFurniture( model, pos, angle )

	util.PrecacheModel( model )

	if ( SERVER && !game.SinglePlayer() ) then return end
	if ( CLIENT && game.SinglePlayer() ) then return end

	if ( !IsFirstTimePredicted() ) then return end

	self:ReleaseGhostEntity()
	RemoveOtherGhosts()

	-- util.IsValidProp() only accepts models compiled as physics props, which
	-- excludes plain pickup-item models (e.g. models/items/hevsuit.mdl) used
	-- by deployable entity items. This ghost is a non-solid visual-only
	-- preview, so just make sure the model itself is a real, loadable model.
	if ( !ix.entityplacing.CanGhostModel( model ) ) then return end

	if ( CLIENT ) then
		self.GhostEntity = ents.CreateClientProp( model )
	else
		self.GhostEntity = ents.Create( "prop_physics" )
	end

	if ( !IsValid( self.GhostEntity ) ) then
		self.GhostEntity = nil
		return
	end

	liveGhosts[ self.GhostEntity ] = true

	-- A new object starts unturned.
	self.furnitureAngles = nil

	self.GhostEntity:SetModel( model )
	self.GhostEntity:SetPos( pos )
	self.GhostEntity:SetAngles( angle )
	self.GhostEntity:Spawn()

	self.GhostEntity:SetSolid( SOLID_VPHYSICS )
	self.GhostEntity:SetMoveType( MOVETYPE_NONE )
	self.GhostEntity:SetNotSolid( true )
	self:SilenceGhost( self.GhostEntity )
	self.GhostEntity:SetRenderMode( RENDERMODE_TRANSALPHA )
	-- The model as it is (its own materials, no tint), only a little see-through.
	self.GhostEntity:SetColor( Color( 255, 255, 255, self.GhostAlpha ) )

end

function SWEP:ReleaseGhostEntity()

	self.GridResult = nil
	self.PlaceOrigin, self.PlaceAngles, self.SmoothOrigin = nil, nil, nil
	self.GridLock, self.LockHit = nil, nil

	if ( self.GhostEntity ) then
		if ( !IsValid( self.GhostEntity ) ) then self.GhostEntity = nil return end
		self.GhostEntity:Remove()
		self.GhostEntity = nil
	end

	if ( self.GhostEntities ) then

		for k,v in pairs( self.GhostEntities ) do
			if ( IsValid( v ) ) then v:Remove() end
			self.GhostEntities[ k ] = nil
		end

		self.GhostEntities = nil
	end

	if ( self.GhostOffset ) then

		for k,v in pairs( self.GhostOffset ) do
			self.GhostOffset[ k ] = nil
		end

	end

end

-- How far from the eyes the ghost can be aimed: by the size of the prop (the
-- hammer's duplications go by the size of the whole group).
function SWEP:GetReach( ent )
	return ix.grid.GetReach( ent )
end

-- The boxes (world mins, maxs) of the props about to be placed where the
-- ghost is, for the stability check (the hammer's duplications give all of
-- theirs). Nil when this tool places no constructed props. The second value
-- is whether they have to be held up (false: only kept from under the player).
function SWEP:GetPlacementBoxes( ent )
	local furniture = self:GetOwner():GetLocalVar( "furniture", false )

	if ( !istable( furniture ) ) then return end

	-- (an item's entity only needs to be held up when entities have a
	-- stability: hlx_entity's entityStability; under the player it never goes)
	if ( furniture.class and !furniture.free and !( ix.entityplacing.ItemEntityStability and ix.entityplacing.ItemEntityStability() ) ) then
		return { ix.entityplacing.GetModelBox( ent:GetModel(), self.PlaceOrigin, self.PlaceAngles ) }, false
	end

	return { ix.entityplacing.GetModelBox( ent:GetModel(), self.PlaceOrigin, self.PlaceAngles ) }, true
end

-- Whether placing here is refused because nothing would hold the prop up
-- (stability on, and it would be at 0%): kept in `PlaceUnstable`, which the
-- grid drawing shows in red and the click respects.
--  - Checked again when the spot changes (at most every PLACE_CHECK_MIN, more
--    spaced the more props there are to check) and now and then (the props
--    around can change: one just placed shows up a moment later).
--  - Green at once, red only once the spot has been judged unstable for
--    PLACE_RED_DELAY without moving: aiming across the void, or at a prop
--    that has not arrived yet, doesn't flash red.
local PLACE_CHECK_MIN = 0.05
local PLACE_CHECK_INTERVAL = 0.15
local PLACE_RED_DELAY = 0.15

function SWEP:UpdatePlacementCheck( ent )
	if ( !CLIENT ) then return end

	if ( !IsValid( ent ) or ent:GetNoDraw() or !self.PlaceOrigin or !self.PlaceAngles
	or !( ix.entityplacing.StabilityEnabled() or ix.entityplacing.UnderPlayerEnabled() ) ) then
		self.PlaceUnstable, self.PlaceCheckOrigin, self.PlaceUnstableSince = false, nil, nil
		return
	end

	local now = CurTime()
	local origin, angles = self.PlaceOrigin, self.PlaceAngles
	local moved = !self.PlaceCheckOrigin or self.PlaceCheckOrigin:DistToSqr( origin ) >= 0.01 or self.PlaceCheckAngles != angles

	if ( moved ) then
		-- a new spot: it starts green again, and is judged afresh
		if ( now < ( self.PlaceCheckTime or 0 ) ) then return end

		self.PlaceUnstableSince = nil
	elseif ( now < ( self.PlaceCheckTime or 0 ) ) then
		-- the same spot, not yet time to look again
		if ( self.PlaceUnstableSince and !self.PlaceUnstable and now - self.PlaceUnstableSince >= PLACE_RED_DELAY ) then
			self.PlaceUnstable = true
		end

		return
	end

	local boxes, needsSupport = self:GetPlacementBoxes( ent )
	-- (refused too when it would be under the player)
	local unstable = boxes != nil and ( ( needsSupport != false and !ix.entityplacing.CanPlaceStably( boxes ) ) or ix.entityplacing.AnyUnderPlayer( self:GetOwner(), boxes ) )

	self.PlaceCheckOrigin, self.PlaceCheckAngles = Vector( origin ), Angle( angles )
	self.PlaceCheckTime = now + ( moved and PLACE_CHECK_MIN + ( boxes and #boxes or 1 ) * 0.002 or PLACE_CHECK_INTERVAL )

	if ( !unstable ) then
		self.PlaceUnstable, self.PlaceUnstableSince = false, nil
		return
	end

	self.PlaceUnstableSince = self.PlaceUnstableSince or now
	self.PlaceUnstable = now - self.PlaceUnstableSince >= PLACE_RED_DELAY
end

-- Where the prop's origin finally goes: `origin`, turned by `angles` on the
-- grid `result`. Nothing to change for one prop; the hammer's duplications use
-- it to keep every prop of the group above the surface.
function SWEP:AdjustPlacement( origin, angles, result )
	return origin
end

-- Flat props (posters, signs, plates): the side of the model that is thin is
-- turned onto the wall instead of lying across it, so the prop sticks flat to
-- the wall whatever way the model was made. The player's own turn (wheel, R)
-- comes on top of it, turning the prop on the wall (180 degrees about the
-- wall's up flips it if the front faces the wrong way). Props with some
-- thickness, and anything on a floor or a ceiling, are left as they are.
local FLAT_RATIO = 0.3
local FLAT_MAX = 16

function SWEP:GetAdaptedAngles( ent, normal )
	local user = self:GetRelativeAngles()

	if ( !normal or !ix.grid.IsWall( normal ) or !ix.config.Get( "buildingWallAdapt", true ) ) then return user end

	local furniture = self:GetOwner():GetLocalVar( "furniture", false )

	if ( !istable( furniture ) or !furniture.free or furniture.dupe ) then return user end

	local model = ent:GetModel()

	self.AdaptCache = self.AdaptCache or {}

	local base = self.AdaptCache[model]

	if ( base == nil ) then
		base = false

		local size = ent:OBBMaxs() - ent:OBBMins()
		local axes = { { "x", size.x }, { "y", size.y }, { "z", size.z } }

		table.sort( axes, function( a, b ) return a[2] < b[2] end )

		-- (the thinnest side is much thinner than the other two)
		if ( axes[1][2] <= FLAT_MAX and axes[1][2] <= axes[2][2] * FLAT_RATIO ) then
			local thin = axes[1][1]

			if ( thin == "x" ) then
				-- (the model's forward goes up)
				base = Vector( 0, 0, 1 ):AngleEx( Vector( -1, 0, 0 ) )
			elseif ( thin == "y" ) then
				-- (the model's side goes up)
				base = Vector( 1, 0, 0 ):AngleEx( Vector( 0, -1, 0 ) )
			end
			-- (thin in Z: its up is already the wall's)
		end

		self.AdaptCache[model] = base
	end

	if ( !base ) then return user end

	local _, angles = LocalToWorld( vector_origin, base, vector_origin, user )

	return angles
end

function SWEP:UpdateGhostEntity( ent, client )
	if ( !ent or !ent:IsValid() ) then return end

	-- The prop's turn is relative to whatever grid it lands on: the world's,
	-- a wall's, or the top of the prop it's aimed at (whose own turn it
	-- follows, so a prop on a rotated plate stays aligned with the plate's
	-- lines). Any angle: its footprint on the grid is the box that encloses
	-- the turned prop, and it rests on its lowest point - the real bottom of
	-- its mesh, not its hull's (the hull sits a little below the visible
	-- model, which is what made a prop float above its support).
	-- E held: the fine grid (very fine subdivision). Alt: center the prop on a
	-- grid crossing instead of fitting its edges to the lines.
	local modes = { fine = self:IsFineHeld(), vertex = client:KeyDown( IN_WALK ) }

	local eye, aim = client:GetShootPos(), client:GetAimVector()
	local reach = self:GetReach( ent )
	local locking = client:KeyDown( IN_SPEED )

	-- Letting go of the key ends what it did.
	if ( !locking ) then self.GridLock, self.LockHit = nil, nil end

	-- Pressing it takes hold of what's aimed at right now: Shift locks the
	-- grid (its plane, carried on past the edge of the prop it's on).
	local current = self.GridResult

	if ( current and !ent:GetNoDraw() ) then
		if ( locking and !self.GridLock ) then
			self.GridLock = { frame = ix.grid.UnboundedFrame( current.frame ), normal = current.normal, localZ = current.localZ }
			self.LockHit = ix.grid.FrameToWorld( current.frame, current.centerX, current.centerY, current.localZ )
		end
	end

	-- The surface aimed at (to turn a flat prop onto a wall, see
	-- GetAdaptedAngles): the locked plane's, or what's under the crosshair.
	local surface

	if ( self.GridLock ) then
		surface = self.GridLock.normal
	else
		local look = util.TraceLine({ start = eye, endpos = eye + aim * reach, filter = client })

		if ( look.Hit and !look.Entity:IsPlayer() ) then surface = look.HitNormal end
	end

	local relativeAngles = self:GetAdaptedAngles( ent, surface )
	local width, length, bottom = ix.grid.GetOrientedExtent( ent, relativeAngles )

	-- Where the prop goes and which grid it lands on - kept on the weapon
	-- so the grid drawing shows exactly this same result.
	local result

	if ( self.GridLock ) then
		-- Shift: the aim slides over the locked plane, wherever it's looking
		-- (within reach). Looking off it, or too far, leaves the prop where
		-- it last was.
		local lock = self.GridLock

		self.LockHit = ix.grid.TracePlane( lock.frame, lock.localZ, lock.normal, eye, aim, reach ) or self.LockHit
		result = ix.grid.ResolveOnFrame( lock.frame, self.LockHit, lock.normal, lock.localZ, width, length, modes )
	else
		local trace = util.TraceLine({
			start = eye,
			-- The bigger the prop, the farther it can be aimed.
			endpos = eye + aim * reach,
			filter = client
		})

		if ( !trace.Hit or trace.Entity:IsPlayer() ) then
			self.GridResult = nil
			self.PlaceOrigin, self.PlaceAngles, self.SmoothOrigin = nil, nil, nil
			self.PlaceUnstable = false
			ent:SetNoDraw( true )
			return
		end

		result = ix.grid.Resolve( trace.Entity, trace.HitPos, trace.HitNormal, width, length, modes )
	end

	result.modes = modes
	result.locked = self.GridLock != nil
	self.GridResult = result

	-- How the prop must be turned, and where its origin must end up (on the
	-- snapped cell, its lowest point on the surface).
	local _, targetAngles = LocalToWorld( vector_origin, relativeAngles, vector_origin, result.frame.angles )
	local hullCenter = ( ent:OBBMins() + ent:OBBMaxs() ) * 0.5
	local origin = ix.grid.GetPlacementOrigin( result, hullCenter, relativeAngles, bottom )

	-- (a weapon placing more than this one prop moves the whole thing)
	origin = self:AdjustPlacement( origin, targetAngles, result )

	-- The exact final placement: what a click sends to the server, whatever
	-- the ghost happens to be showing in the middle of a glide.
	self.PlaceAngles = targetAngles
	self.PlaceOrigin = origin

	-- What's shown: the ghost glides to it instead of jumping from cell to
	-- cell. It starts right on it when it first appears.
	if ( !self.SmoothOrigin or ent:GetNoDraw() ) then
		self.SmoothOrigin = Vector( origin )
		self.SmoothAngles = Angle( targetAngles )
	else
		local fraction = math.Clamp( FrameTime() * self.SmoothSpeed, 0, 1 )

		self.SmoothOrigin = LerpVector( fraction, self.SmoothOrigin, origin )
		self.SmoothAngles = LerpAngle( fraction, self.SmoothAngles, targetAngles )
	end

	ent:SetAngles( self.SmoothAngles )
	ent:SetPos( self.SmoothOrigin )
	ent:SetNoDraw( false )

	self:UpdatePlacementCheck( ent )
end

function SWEP:Think()
	local owner = self:GetOwner()

	if (!IsValid(owner) or !IsValid(owner:GetActiveWeapon()) or owner:GetActiveWeapon():GetClass() != "ix_building") then
		self:ReleaseGhostEntity()
		self:Remove()
		return
	end

	self:TrackFurniture(owner)
end

-- Keeps the ghost in step with the object the player is placing: made when
-- there is one, moved every tick, gone when there isn't. Returns whether an
-- object is being placed.
function SWEP:TrackFurniture( owner )
	-- Only the weapon the player holds has a ghost: another copy of it (the
	-- same class) lets its own go and does nothing.
	if (owner:GetActiveWeapon() ~= self) then
		self:ReleaseGhostEntity()
		return false
	end

	local furniture = owner:GetLocalVar("furniture", nil)
	local wantModel = istable(furniture) and furniture.model or nil

	if (wantModel) then
		-- Only (re)build the ghost when the desired model actually changes.
		-- The old check compared a model string against a table every tick,
		-- so it rebuilt the client prop every single frame.
		if (!IsValid(self.GhostEntity) or self.GhostEntity:GetModel() != wantModel) then
			self:MakeGhostFurniture(wantModel, Vector(0, 0, 0), Angle(0, 0, 0))
		end

		self:UpdateGhostEntity(self.GhostEntity, owner)
	else
		self:ReleaseGhostEntity()
	end

	return wantModel != nil
end

function SWEP:Holster()
	if (!IsFirstTimePredicted() or CLIENT) then
		return
	end
	
	self:ReleaseGhostEntity()
	return true
end

function SWEP:OnRemove()
	self:ReleaseGhostEntity()
end

-- Controls: left click places the object (see PlaceFurniture), right click
-- cancels (CancelPlacing), the mouse wheel turns it (ScrollRotate) about the
-- axis R picks (CycleAxis); Shift held is the precision mode (it locks the grid,
-- shows the middle of the prop's grid, and the wheel turns in 45 degree steps);
-- E held is the fine grid. They're
-- read by the PlayerBindPress hook in cl_hooks.lua.

function SWEP:GetRelativeAngles()
	self.furnitureAngles = self.furnitureAngles or Angle( 0, 0, 0 )

	return self.furnitureAngles
end

-- R: turn about the next axis (X, Y, Z, X...).
function SWEP:CycleAxis()
	local axes = self.RotationAxes

	for index, axis in ipairs( axes ) do
		if ( axis == self.RotationAxis ) then
			self.RotationAxis = axes[ index % #axes + 1 ]

			return
		end
	end

	self.RotationAxis = axes[ 1 ]
end

-- Whether a key is being typed into something (the chat, a text field) or a
-- menu is up: then the placing keys aren't read.
local function KeysAreTaken()
	return vgui.GetKeyboardFocus() != nil or gui.IsGameUIVisible()
end

-- E held: the fine grid (see UpdateGhostEntity).
-- E is bound to "use", and that bind is swallowed while placing (so E doesn't
-- also use what's in front of the player), which leaves the use button
-- unpressed: the key itself is read.
function SWEP:IsFineHeld()
	if ( !CLIENT or KeysAreTaken() ) then
		return false
	end

	local key = input.LookupBinding( "+use" )

	return key != nil and input.IsKeyDown( input.GetKeyCode( key ) )
end

-- One notch of the wheel, about the current axis. Free: SWEP.RotateStep
-- degrees. With `snap`: on to the next multiple of SWEP.RotateSnapStep in
-- that direction (0, 45, 90...), so a clean angle is always reachable
-- whatever the free turn left behind. direction: 1 or -1.
function SWEP:ScrollRotate( direction, snap )
	local angles = self:GetRelativeAngles()
	local field = AXIS_FIELDS[ self.RotationAxis ] or "y"
	local yaw = angles[ field ] or 0

	if (snap) then
		local step = self.RotateSnapStep
		local steps = yaw / step

		if (direction > 0) then
			yaw = (math.floor(steps + 1e-6) + 1) * step
		else
			yaw = (math.ceil(steps - 1e-6) - 1) * step
		end
	else
		yaw = yaw + direction * self.RotateStep
	end

	angles[ field ] = yaw % 360
end

-- Left click: place the object where the ghost is. Called from the +attack
-- bind (PlayerBindPress in cl_hooks.lua), clientside only - the server gets
-- the CreateFurniture message.
function SWEP:PlaceFurniture()
	if (!CLIENT) then
		return
	end

	local furniture = self:GetOwner():GetLocalVar("furniture", false)

	if ((self.placeTime or 0) < CurTime()) and furniture and IsValid(self.GhostEntity) then
		if (self:RefuseUnstable()) then return end

		-- The exact target, not wherever the ghost is in its glide.
		net.Start("CreateFurniture")
			net.WriteString( self.GhostEntity:GetModel() )
			net.WriteVector( self.PlaceOrigin or self.GhostEntity:GetPos() )
			net.WriteAngle( self.PlaceAngles or self.GhostEntity:GetAngles() )
			net.WriteBool( self.GhostEntity:GetNoDraw() )
		net.SendToServer()

		if ( istable( furniture ) and furniture.free ) then
			-- A prop from the hammer's menu: the ghost stays, with its turn
			-- and height, for the next one.
			self.placeTime = CurTime() + self.SeriesDelay
		else
			self:ReleaseGhostEntity()

			self.placeTime = CurTime() + 2
		end
	end
end

-- A click where nothing would hold the prop up: refused, with a sound and a
-- message. Returns whether it was refused.
function SWEP:RefuseUnstable()
	if (!self.PlaceUnstable) then return false end

	self.placeTime = CurTime() + 0.6
	surface.PlaySound("buttons/button10.wav")

	-- Why: under the player, or nothing to hold it up.
	local boxes = IsValid(self.GhostEntity) and self:GetPlacementBoxes(self.GhostEntity)
	local under = boxes and ix.entityplacing.AnyUnderPlayer(self:GetOwner(), boxes)

	ix.util.NotifyLocalized(under and "entUnderPlayer" or "entUnstablePlace")

	return true
end

-- The clicks are read as binds (cl_hooks.lua), which works whether or not
-- the weapon is raised; the weapon's own attack functions do nothing.
function SWEP:PrimaryAttack()
end

function SWEP:SecondaryAttack()
end

-- Right click: cancel placing. The server drops the placing state and, for
-- the one-shot tool, the tool.
function SWEP:CancelPlacing()
	if (CLIENT and self:GetOwner():GetLocalVar("furniture", false)) then
		net.Start("CancelFurniture")
		net.SendToServer()

		self:ReleaseGhostEntity()
	end
end

-- R is the rotation axis (CycleAxis), not the weapon's reload.
function SWEP:Reload()
end