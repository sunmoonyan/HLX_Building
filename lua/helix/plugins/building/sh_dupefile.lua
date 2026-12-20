-- The hammer's full duplications: what is selected (props, and what the tools
-- placed: Wiremod's gadgets, an Expression 2 with its code, balloons...) is
-- copied by the server with the engine's own duplicator, which keeps colors,
-- materials, bodygroups, constraints and the wires, and put in a file the
-- client keeps with the duplication (cl_duplicator_data.lua). Placing the
-- duplication sends that file back; the server checks it and pastes it.
--
-- What stays on the client is the list of props (for the menu, the preview and
-- the ghost on the grid), measured from the anchor; the file is the server's
-- (sv_dupefile.lua), signed so that only what it made is accepted back.

ix.config.Add("buildingDupeClasses", "prop_physics,gmod_*", "The kinds of entity a duplication of the hammer may hold, separated by commas; a * stands for any ending (gmod_* is every gadget of the sandbox and Wiremod: what the tools place). Only what a tool placed (and the player may use) goes through for the others than props. Others are left out of the duplication when it is pasted.", nil, {
	category = "Building"
})

ix.entityplacing.dupefile = ix.entityplacing.dupefile or {}

local dupefile = ix.entityplacing.dupefile

-- The most entities a duplication holds: no limit of its own (a player can
-- save as many as they have, and place them within their limit of props), only
-- what the messages can carry.
function dupefile.MaxEntities()
	return ix.entityplacing.MAX_DUPE_PROPS or 255
end

-- The class patterns allowed, worked out again when the setting changes.
local patternsFor, patterns

local function GetPatterns()
	local setting = tostring(ix.config.Get("buildingDupeClasses", "prop_physics,gmod_*") or "")

	if (patternsFor ~= setting) then
		patternsFor, patterns = setting, {}

		for word in string.gmatch(setting, "[^,%s]+") do
			patterns[#patterns + 1] = "^" .. string.gsub(string.lower(word), "[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*") .. "$"
		end
	end

	return patterns
end

-- Whether a duplication of the hammer may hold an entity of this class.
function dupefile.IsClassAllowed(class)
	class = string.lower(tostring(class or ""))

	for _, pattern in ipairs(GetPatterns()) do
		if (string.find(class, pattern)) then return true end
	end

	return false
end

-- Whether what the tools placed can be part of a duplication.
function dupefile.Enabled()
	return true
end

-- ---- sending a file in pieces (a message holds 64 KB, and a file can be many
-- times that), both ways.
--
-- Net messages are reliable: what is sent faster than the other side (or its
-- connection) takes it piles up in the engine's buffer, and when that buffer
-- is full the player is kicked ("reliable channel overflow"). So a file does
-- not go out as fast as the game ticks: only a few pieces (WINDOW) are in
-- flight at once, and the next one goes when the receiver has acknowledged one
-- (ixDupeAck). A transfer that makes no progress for TIMEOUT seconds is given
-- up, so a lost player never keeps a queue growing.

local CHUNK = 12000 -- bytes
local MAX_CHUNKS = 300
local WINDOW = 3 -- pieces sent and not acknowledged yet
local GAP = 0.02 -- seconds between two pieces
local TIMEOUT = 15 -- seconds without an acknowledgement
local STALE = 30 -- seconds after which an unfinished incoming file is forgotten
local MAX_PER_SECOND = 60 -- pieces a player may send to the server in a second

dupefile.MAX_FILE = CHUNK * MAX_CHUNKS
-- What a file may grow to once decompressed (the server checks it before the
-- signature: the file is the client's until then).
dupefile.MAX_DECOMPRESSED = 16 * 1024 * 1024

-- The files that go, one list per player on the server (the client has its own).
local queues = {}
-- The files that come: [who][channel] = {id, total, count, parts, time}
local incoming = {}
-- What is done with a file that came whole: channel -> function(client, id, data)
local handlers = {}
-- The pieces a player sent in the current second (server): [client] = {time, count}
local budget = {}

dupefile.CHANNEL_COPY = 1 -- the server's copy, down to the client that asked
dupefile.CHANNEL_UPLOAD = 2 -- the duplication chosen, up to the server

if (SERVER) then
	util.AddNetworkString("ixDupeChunk")
	util.AddNetworkString("ixDupeAck")
end

function dupefile.OnReceive(channel, callback)
	handlers[channel] = callback
end

-- Whether a file of this channel is still going to `target` (the server) or
-- from the server (the client, `target` nil).
function dupefile.IsSending(channel, target)
	local queue = queues[SERVER and target or "server"]

	if (not queue) then return false end

	for _, job in ipairs(queue) do
		if (job.channel == channel) then return true end
	end

	return false
end

-- Sends `data` (a string) on a channel, with a number the other side can tell
-- it by. A file of the same channel still going to the same player is dropped.
function dupefile.Send(target, channel, id, data)
	if (not isstring(data) or #data == 0 or #data > dupefile.MAX_FILE) then return false end

	local key = SERVER and target or "server"
	local queue = queues[key] or {nextTime = 0}

	queues[key] = queue

	for index = #queue, 1, -1 do
		if (queue[index].channel == channel) then table.remove(queue, index) end
	end

	queue[#queue + 1] = {
		channel = channel, id = id, data = data, total = math.ceil(#data / CHUNK), index = 0, acks = 0,
		target = target, progress = SysTime()
	}

	return true
end

-- The receiver says a piece arrived: the sender may send another.
net.Receive("ixDupeAck", function(length, client)
	local channel = net.ReadUInt(3)
	local id = net.ReadUInt(16)
	local queue = queues[SERVER and client or "server"]

	if (not queue) then return end

	for _, job in ipairs(queue) do
		if (job.channel == channel and job.id == id) then
			-- (never more than what was sent)
			job.acks = math.min(job.acks + 1, job.index)
			job.progress = SysTime()

			return
		end
	end
end)

hook.Add("Think", "ixDupeTransfer", function()
	local now = SysTime()

	for key, queue in pairs(queues) do
		local job = queue[1]

		if (SERVER and not IsValid(key)) then
			queues[key] = nil
		elseif (job) then
			if (now - job.progress > TIMEOUT) then
				-- (nobody answers: the file is given up)
				table.remove(queue, 1)
			elseif (job.acks >= job.total) then
				table.remove(queue, 1)
			elseif (job.index < job.total and job.index - job.acks < WINDOW and queue.nextTime <= now) then
				local first = job.index * CHUNK + 1
				local piece = string.sub(job.data, first, first + CHUNK - 1)

				net.Start("ixDupeChunk")
					net.WriteUInt(job.channel, 3)
					net.WriteUInt(job.id, 16)
					net.WriteUInt(job.index, 10)
					net.WriteUInt(job.total, 10)
					net.WriteUInt(#piece, 16)
					net.WriteData(piece, #piece)

				if (SERVER) then net.Send(job.target) else net.SendToServer() end

				job.index = job.index + 1
				queue.nextTime = now + GAP
			end
		elseif (not SERVER) then
			queues[key] = nil
		end
	end
end)

net.Receive("ixDupeChunk", function(length, client)
	if (SERVER and not IsValid(client)) then return end

	local channel = net.ReadUInt(3)
	local id = net.ReadUInt(16)
	local index = net.ReadUInt(10)
	local total = net.ReadUInt(10)
	local size = net.ReadUInt(16)

	if (size > CHUNK or total < 1 or total > MAX_CHUNKS or index >= total) then return end

	-- A player doesn't send pieces faster than the transfer asks (server).
	if (SERVER) then
		local now = SysTime()
		local bucket = budget[client]

		if (not bucket or now - bucket.time >= 1) then
			bucket = {time = now, count = 0}
			budget[client] = bucket
		end

		bucket.count = bucket.count + 1

		if (bucket.count > MAX_PER_SECOND) then return end
	end

	local piece = net.ReadData(size)

	if (not isstring(piece) or #piece ~= size) then return end

	local who = SERVER and client or "server"
	local now = SysTime()

	incoming[who] = incoming[who] or {}

	local state = incoming[who][channel]

	-- (a new file, or what was left of one that never finished)
	if (not state or state.id ~= id or state.total ~= total or now - state.time > STALE) then
		state = {id = id, total = total, count = 0, parts = {}}
		incoming[who][channel] = state
	end

	state.time = now

	if (state.parts[index] == nil) then
		state.parts[index] = piece
		state.count = state.count + 1
	end

	-- The next piece can come.
	net.Start("ixDupeAck")
		net.WriteUInt(channel, 3)
		net.WriteUInt(id, 16)

	if (SERVER) then net.Send(client) else net.SendToServer() end

	if (state.count < total) then return end

	incoming[who][channel] = nil

	local handler = handlers[channel]

	if (handler) then handler(client, id, table.concat(state.parts, "", 0, total - 1)) end
end)

if (SERVER) then
	hook.Add("PlayerDisconnected", "ixDupeTransferClean", function(client)
		queues[client] = nil
		incoming[client] = nil
		budget[client] = nil
	end)
end
