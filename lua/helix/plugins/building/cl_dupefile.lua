-- The hammer's full duplications, the client's side (see sh_dupefile.lua):
-- saving a selection asks the server to copy it and keeps the file it sends
-- back with the duplication; choosing a duplication to place sends its file up.

local PLUGIN = PLUGIN
local dupefile = ix.entityplacing.dupefile

-- Saves waiting for the server's file: token -> what to save.
local pending = {}
local nextToken = 0

-- Asks for a duplication of `entities` to be copied (the server adds what is
-- tied to them), and saves it with `name` when the server's answer is there:
-- the list of its props and where it was made (ixDupeSet), then its file.
-- `done(entry, reason)` is called after.
function PLUGIN:SaveFullDuplication(name, entities, done)
	nextToken = (nextToken % 65000) + 1

	pending[nextToken] = {name = name, done = done, time = CurTime()}

	net.Start("ixDupeCopy")
		net.WriteUInt(nextToken, 16)
		net.WriteUInt(#entities, 10)

		for _, entity in ipairs(entities) do
			net.WriteEntity(entity)
		end
	net.SendToServer()
end

-- The props of the duplication being saved, measured from its anchor, as the
-- server saw them (their colors and materials included).
net.Receive("ixDupeSet", function()
	local token = net.ReadUInt(16)
	local count = net.ReadUInt(8)
	local props = {}

	for index = 1, count do
		local model, pos, ang, skin = net.ReadString(), net.ReadVector(), net.ReadAngle(), net.ReadUInt(8)
		local red, green, blue, alpha = net.ReadUInt(8), net.ReadUInt(8), net.ReadUInt(8), net.ReadUInt(8)
		local material = net.ReadString()

		props[index] = {
			model = model, pos = pos, ang = ang, skin = skin, material = material ~= "" and material or nil,
			color = (red ~= 255 or green ~= 255 or blue ~= 255 or alpha ~= 255) and {red, green, blue, alpha} or nil
		}
	end

	local origin = {pos = net.ReadVector(), ang = net.ReadAngle(), map = net.ReadString()}
	local job = pending[token]

	if (job) then job.props, job.origin = props, origin end
end)

dupefile.OnReceive(dupefile.CHANNEL_COPY, function(_, token, data)
	local job = pending[token]

	pending[token] = nil

	if (not job) then return end

	if (not job.props) then
		job.done(nil, "failed")
		return
	end

	local entry, reason = PLUGIN.dupeStore.Save(job.name, job.props, job.origin, data)

	job.done(entry, reason)
end)

-- Saves that never got their file (the server refused: it said why) are
-- forgotten.
timer.Create("ixDupePendingClean", 30, 0, function()
	for token, job in pairs(pending) do
		if (CurTime() - job.time > 120) then pending[token] = nil end
	end
end)

-- The upload of the file of the duplication chosen: its number, whether the
-- server has checked it (ready), the file (to send again if it was lost).
local upload

local function Send(entry)
	upload = upload or {id = 0}
	upload.id = (upload.id % 65000) + 1
	upload.entry, upload.ready, upload.failed, upload.time = entry, false, false, CurTime()

	dupefile.Send(nil, dupefile.CHANNEL_UPLOAD, upload.id, entry.file)
end

-- Sends the file of a duplication up (it is checked and kept by the server
-- until something else is chosen).
function PLUGIN:UploadDuplicationFile(entry)
	if (not entry or not entry.file) then
		upload = nil
		return
	end

	upload = nil
	Send(entry)
	upload.tries = 1
end

net.Receive("ixDupeReady", function()
	local id, success = net.ReadUInt(16), net.ReadBool()

	if (not upload or upload.id ~= id) then return end

	upload.ready, upload.failed = success, not success
end)

-- Whether the duplication chosen can be pasted now: it has no file, or the
-- server has it (checked). A file that took too long is sent again.
function PLUGIN:IsDuplicationReady()
	if (not upload) then return true end
	if (upload.ready) then return true end

	-- (still going up: nothing is lost, the wait starts when it is all sent)
	if (dupefile.IsSending(dupefile.CHANNEL_UPLOAD)) then upload.time = CurTime() end

	if (not upload.failed and CurTime() - upload.time > 12 and upload.tries < 3) then
		local tries = upload.tries

		Send(upload.entry)
		upload.tries = tries + 1
	end

	return false, upload.failed
end

-- No more waiting for a duplication when something else is chosen.
function PLUGIN:ForgetDuplicationFile()
	upload = nil
end
