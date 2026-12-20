-- The hammer's tools, the server's side (see sh_toolgun.lua): the client asks
-- for a tool in the hammer's menu, the server checks it, makes sure the
-- toolgun that carries the tools is there, and puts the hammer in tool mode.

local PLUGIN = PLUGIN
local tg = ix.entityplacing.toolgun

util.AddNetworkString("ixToolSelect")
util.AddNetworkString("ixToolFine")
util.AddNetworkString("ixToolLimit")
util.AddNetworkString("ixToolMaxes")
util.AddNetworkString("ixToolSetLimit")
util.AddNetworkString("ixToolResetLimits")

-- The limit each tool counts against (see tg.GetLimitType): learned when a tool
-- asks the sandbox for one with the hammer in its tool mode, and told to the
-- players (all of it to one that joins, the new one to everybody).
hook.Add("PlayerCheckLimit", "ixHammerToolLimit", function(client, limit)
	local mode = tg.GetActiveMode(client)

	if (mode == "" or not isstring(limit)) then return end

	if (tg.limitOf[mode] ~= limit) then
		tg.limitOf[mode] = limit

		net.Start("ixToolLimit")
			net.WriteString(mode)
			net.WriteString(limit)
		net.Broadcast()
	end

	-- What a tool places also counts against the character's limit of
	-- entities (maxCharacterEntities): the tool's own limit (an Expression 2:
	-- 5, say) still applies, but with the entities at their maximum nothing
	-- more is placed, whatever the tool's limit says. (Constraints are not
	-- entities placed in the world.)
	if (limit == "constraints" or limit == "ropeconstraints") then return end

	local character = client:GetCharacter()

	if (not character) then return end

	local kind = limit == "props" and "props" or "entities"
	local count = ix.entityplacing.CountOwned(character:GetID(), kind)
	local max = ix.entityplacing.GetLimit(kind)

	if (count >= max) then
		client:NotifyLocalized(kind == "props" and "entMaxPropsReached" or "entMaxReached", count, max)

		return false
	end
end)

hook.Add("PlayerLoadedCharacter", "ixHammerToolLimitSync", function(client)
	for tool, limit in pairs(tg.limitOf) do
		net.Start("ixToolLimit")
			net.WriteString(tool)
			net.WriteString(limit)
		net.Send(client)
	end
end)

-- What only the client knows: E held (the fine grid of the tools), and whether
-- the tool shows a ghost (no ghost, no grid).
net.Receive("ixToolFine", function(len, client)
	local fine, ghost = net.ReadBool(), net.ReadBool()
	local width, length = net.ReadFloat(), net.ReadFloat()
	local shiftX, shiftY = net.ReadFloat(), net.ReadFloat()
	local yaw = net.ReadFloat()
	local axis = tg.AXES[net.ReadUInt(2)] or "z"
	local mode, weapon = tg.GetActiveMode(client)

	if (mode ~= "" and IsValid(weapon)) then
		weapon.ToolFine, weapon.ToolHasGhost = fine, ghost
		weapon.ToolAxis = axis

		-- (how far the ghost was turned with the wheel)
		weapon.ToolYaw = (yaw == yaw and math.abs(yaw) <= 720) and yaw % 360 or 0

		-- The ghost's size on the grid: numbers a client can make up.
		if (width == width and length == length and width >= 1 and length >= 1 and width <= 4096 and length <= 4096) then
			weapon.ToolFootW, weapon.ToolFootL = width, length
		else
			weapon.ToolFootW, weapon.ToolFootL = nil, nil
		end

		if (shiftX == shiftX and shiftY == shiftY and math.abs(shiftX) <= 4096 and math.abs(shiftY) <= 4096) then
			weapon.ToolShiftX, weapon.ToolShiftY = shiftX, shiftY
		else
			weapon.ToolShiftX, weapon.ToolShiftY = nil, nil
		end
	end
end)

local SELECT_COOLDOWN = 0.3

-- Whether the toolgun has this tool (its mode), by the tools that were loaded.
function tg.Exists(tool)
	local stored = weapons.GetStored("gmod_tool")

	return stored ~= nil and istable(stored.Tool) and istable(stored.Tool[tool])
end

-- Puts the hammer in hand back to placing props (a prop was picked).
function tg.LeaveToolMode(client)
	local mode, hammer = tg.GetActiveMode(client)

	if (mode ~= "" and IsValid(hammer)) then hammer:SetToolMode("") end
end

-- The player's toolgun for the tools: the one they have (given by a flag, say),
-- or a hidden one given now.
function tg.EnsureEngine(client)
	local engine = tg.GetEngine(client)

	if (engine) then return engine end

	engine = client:Give("gmod_tool")

	if (IsValid(engine)) then
		engine:SetNW2Bool(tg.ENGINE_KEY, true)

		return engine
	end
end

-- The toolgun given to carry the tools becomes an ordinary one (the player
-- asked for the toolgun itself): it can be chosen and thinks by itself.
function tg.ReleaseEngine(client)
	-- Only an administrator can take the real toolgun in hand: for the others
	-- the tools are the hammer's, each one checked (tg.CanUse). Without this,
	-- `gmod_tool <tool>` or `gm_giveswep gmod_tool` in the console would hand
	-- them the toolgun with every tool, whatever they are allowed.
	if (not IsValid(client) or not client:IsAdmin()) then return end

	local weapon = client:GetWeapon("gmod_tool")

	if (IsValid(weapon) and tg.IsEngine(weapon)) then
		weapon:SetNW2Bool(tg.ENGINE_KEY, false)
	end
end

hook.Add("PlayerGiveSWEP", "ixHammerToolgunGiven", function(client, class)
	if (class == "gmod_tool") then tg.ReleaseEngine(client) end
end)

-- The player asks for a tool (`tool`), from the menu or a tool's own switch
-- (Wiremod's Shift+Q): the hammer in hand goes into tool mode with it.
-- Returns whether it did.
function tg.SelectTool(client, tool)
	if (not IsValid(client) or not client:Alive() or not client:GetCharacter()) then return end
	if ((client.ixNextToolSelect or 0) > CurTime()) then return end

	client.ixNextToolSelect = CurTime() + SELECT_COOLDOWN

	local weapon = client:GetActiveWeapon()

	if (not IsValid(weapon) or weapon:GetClass() ~= "ix_hammer") then return end

	-- "" leaves tool mode.
	if (tool == "") then
		weapon:SetToolMode("")
		return true
	end

	tool = ix.entityplacing.admin.CleanTool(tool)

	if (not tool or not ix.config.Get("buildingToolgun", true)) then return end

	if (not tg.Exists(tool)) then return end

	-- Switched off on the server (toolmode_allow_<tool> 0).
	local allowed = GetConVar("toolmode_allow_" .. tool)

	if (allowed and not allowed:GetBool()) then
		client:NotifyLocalized("entToolForbidden")
		return
	end

	if (not tg.CanUse(client, tool)) then
		client:NotifyLocalized("entToolForbidden")
		return
	end

	if (not tg.EnsureEngine(client)) then return end

	-- What was being placed is dropped.
	client:SetLocalVar("furniture")

	-- The tools read their own console variable too (the sandbox's way).
	client:ConCommand("gmod_toolmode " .. tool)
	weapon:SetToolMode(tool)

	return true
end

net.Receive("ixToolSelect", function(len, client)
	tg.SelectTool(client, net.ReadString())
end)

-- The toolgun's own command (gmod_tool <tool>, what the spawn menu and some
-- addons' switches run) with the hammer in tool mode changes the hammer's tool
-- instead of taking the toolgun in hand.
local function Original(client, command, arguments)
	local mode = arguments[1]

	if (mode == nil or GetConVarNumber("toolmode_allow_" .. mode) ~= 1) then return end

	-- The toolgun that carries the hammer's tools is not theirs to take: the
	-- tool is asked to the same permissions as from the hammer's menu.
	if (IsValid(client) and tg.IsEngine(client:GetWeapon("gmod_tool")) and not tg.CanUse(client, mode)) then
		client:NotifyLocalized("entToolForbidden")
		return
	end

	-- The player asks for the real toolgun: the one given to carry the
	-- hammer's tools becomes theirs to take in hand.
	tg.ReleaseEngine(client)

	client:ConCommand("gmod_toolmode " .. mode)
	client:SelectWeapon("gmod_tool")
end

local function InstallCommand()
	concommand.Add("gmod_tool", function(client, command, arguments)
		if (IsValid(client) and tg.GetActiveMode(client) ~= "" and arguments[1] ~= nil) then
			tg.SelectTool(client, arguments[1])
			return
		end

		Original(client, command, arguments)
	end, nil, nil, {FCVAR_SERVER_CAN_EXECUTE})
end

InstallCommand()
hook.Add("InitPostEntity", "ixHammerToolCommand", InstallCommand)

-- How many of each limit a player can have, for the limits a client has no
-- console variable for (Wiremod's): every tool's limit, as the server knows it.
local function SendMaxes(client)
	local maxes = {}
	local stored = weapons.GetStored("gmod_tool")

	for mode in pairs(stored and istable(stored.Tool) and stored.Tool or {}) do
		local limit = tg.GetLimitType(mode)
		local cvar = limit and GetConVar("sbox_max" .. limit)

		if (cvar) then maxes[limit] = cvar:GetInt() end
	end

	for _, limit in pairs(tg.limitOf) do
		local cvar = GetConVar("sbox_max" .. limit)

		if (cvar) then maxes[limit] = cvar:GetInt() end
	end

	net.Start("ixToolMaxes")
		net.WriteTable(maxes)
	net.Send(client)
end

net.Receive("ixToolMaxes", function(len, client)
	if (not IsValid(client) or (client.ixNextToolMaxes or 0) > CurTime()) then return end

	client.ixNextToolMaxes = CurTime() + 1

	SendMaxes(client)
end)

-- An administrator changes how many of a tool's things a player can have: the
-- sandbox's "sbox_max<limit>" console variable (Wiremod's too: they are the
-- same kind), kept in a file so it holds after a restart, and put back on the
-- next one. -1 is no limit.
local LIMITS_FILE = "hlx_building_limits"

local function SavedLimits()
	local saved = ix.data.Get(LIMITS_FILE, {}, true, true)

	return istable(saved) and saved or {}
end

local function ApplySavedLimits()
	for limit, value in pairs(SavedLimits()) do
		local cvar = isstring(limit) and isnumber(value) and GetConVar("sbox_max" .. limit)

		if (cvar) then cvar:SetInt(value) end
	end
end

-- (after the tools made their variables)
hook.Add("InitPostEntity", "ixHammerToolLimitsApply", function()
	timer.Simple(3, ApplySavedLimits)
end)

net.Receive("ixToolSetLimit", function(len, client)
	local limit, value = net.ReadString(), net.ReadInt(20)

	if (not IsValid(client) or not ix.entityplacing.admin.CanEdit(client)) then return end
	if ((client.ixNextToolLimitSet or 0) > CurTime()) then return end

	client.ixNextToolLimitSet = CurTime() + 0.5

	-- (nothing the client says is trusted: a name made of letters, digits and
	-- underscores, of a variable that exists)
	if (#limit > 64 or not string.match(limit, "^[%w_]+$")) then return end

	local cvar = GetConVar("sbox_max" .. limit)

	if (not cvar) then return end

	value = math.Clamp(value, -1, 100000)
	cvar:SetInt(value)

	local saved = SavedLimits()

	saved[limit] = value
	ix.data.Set(LIMITS_FILE, saved, true, true)

	SendMaxes(client)
end)

-- The limits put back to what each tool made them (an administrator's Reset of
-- the tools): the variables go back to their default and what was kept is
-- forgotten.
net.Receive("ixToolResetLimits", function(len, client)
	if (not IsValid(client) or not ix.entityplacing.admin.CanEdit(client)) then return end
	if ((client.ixNextToolLimitSet or 0) > CurTime()) then return end

	client.ixNextToolLimitSet = CurTime() + 0.5

	for limit in pairs(SavedLimits()) do
		local cvar = isstring(limit) and GetConVar("sbox_max" .. limit)

		if (cvar) then cvar:SetString(cvar:GetDefault()) end
	end

	ix.data.Set(LIMITS_FILE, {}, true, true)

	SendMaxes(client)
end)
