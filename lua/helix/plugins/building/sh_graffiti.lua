
-- Graffiti: the spray can (ix_spraycan) tags walls and props when Shift is
-- held. The paint isn't made of engine decals (the engine keeps few and erases
-- old ones): every dot is a textured quad kept on the clients and drawn in
-- batched meshes; the server keeps a history and sends it to the players who
-- join later. Positions are local to the entity they were painted on (the
-- world's are in world space).
--
-- This is a port, integrated into this addon, of the Workshop addon
-- "[SANDBOX] Spray Paint Can" by renchdedsex (models, materials, sounds, and
-- the paint, drip and puddle code, adapted: names, no paint on players, no
-- per-player settings, no mixing/empty can). All credit for it goes to its
-- author.

ix.config.Add("buildingGraffitiEnabled", true, "Lets players tag walls and props with the spray can (hold Shift and left click). Tags stay until the map is cleaned up or an administrator uses ix_graffiti_clear. When disabled, the spray can only changes the color of the player's own props.", nil, {
	category = "Building"
})

ix.entityplacing.graffiti = ix.entityplacing.graffiti or {}

local G = ix.entityplacing.graffiti

-- The textures of the dots: four spots, a segment of a drip, the end of a drip
-- and a puddle.
G.DECAL_TEX = {
	"hlx_building/graffiti/spot1", "hlx_building/graffiti/spot2", "hlx_building/graffiti/spot3",
	"hlx_building/graffiti/spot4", "hlx_building/graffiti/seg", "hlx_building/graffiti/end",
	"hlx_building/graffiti/pool"
}

G.SEG, G.END, G.POOL = 5, 6, 7

-- The dots kept for the players who join later, and drawn on a client.
G.HISTORY_MAX = 40000

-- How far a tag reaches (units).
G.TAG_RANGE = 130

G.CAN_MODELS = {
	"models/props/graffiti-swep-1.mdl",
	"models/props/graffiti-swep-2.mdl",
	"models/props/graffiti-swep-3.mdl"
}

-- Where a player aims.
function G.AimRay(owner, distance)
	return owner:GetShootPos(), owner:GetAimVector() * distance
end

ix.util.Include("sv_graffiti.lua")
ix.util.Include("cl_graffiti.lua")
