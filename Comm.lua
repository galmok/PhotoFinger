local _, ns = ...

local Comm = {}
ns.Comm = Comm

local VERSION = 3
local MAX_MESSAGE = 255
local ID_LEN = 8
local GUID_LEN = ns.Util.GUID_LEN
local MAX_CHUNK = 244
local MAX_PAYLOAD = 65536
local MAX_CHUNKS = 1024
local MAX_INBOUND = 2
local TIMEOUT = 30
local REPLY_COOLDOWN = 2
local MAX_PLAN = 512
local MAX_PLAN_PIECE = 200
local DUPLICATE_WINDOW = 300
local ROSTER_CACHE = 5

Comm.capability = ns.Codec.capability
Comm.limits = {
	MAX_CHUNK = MAX_CHUNK,
	MAX_PAYLOAD = MAX_PAYLOAD,
	MAX_CHUNKS = MAX_CHUNKS,
	MAX_INBOUND = MAX_INBOUND,
	MAX_PLAN = MAX_PLAN,
	TIMEOUT = TIMEOUT,
}

Comm.stats = {
	sent = 0, received = 0,
	bytesSent = 0, bytesReceived = 0,
	ok = 0, failed = 0, duplicates = 0, unchanged = 0,
	malformed = 0, dropped = 0, refused = 0, sendFailed = 0,
	reasons = {},
}

local requests = {}
local responses = {}
local lastReply = {}
local recentSums = {}
local queuedRequests = {}

local function dispatch(event, ...)
	if ns.addon and ns.addon.Dispatch then
		ns.addon.Dispatch(event, ...)
	end
end

--------------------------------------------------------------------------------
-- transport

-- Blizzard's prefix allowance is 10 messages with a 1/s refill, although the documented
-- whisper exemption outside instances means this add-on can be faster while open world.
-- CTL handles global bytes; this bucket keeps PhotoFinger's own message count sane.
local LIMITER_BURST = 10
local limiter = { tokens = LIMITER_BURST, at = nil, bypass = false }

local function limiterRate()
	if _G.IsInInstance then
		local ok, inInstance = pcall(_G.IsInInstance)
		if ok and inInstance then
			return 1
		end
	end
	return 4
end

local function limiterAllows()
	if limiter.bypass then
		return true
	end
	local now = GetTime()
	if not limiter.at then
		limiter.at = now
	end
	limiter.tokens = math.min(LIMITER_BURST, limiter.tokens + (now - limiter.at) * limiterRate())
	limiter.at = now
	if limiter.tokens < 1 then
		return false
	end
	limiter.tokens = limiter.tokens - 1
	return true
end

local function ctl()
	-- Other addons can replace the global ChatThrottleLib table with a newer copy
	-- after PhotoFinger has already loaded. Resolve the current global each send so
	-- an old cached reference does not keep running the old queue.
	local current = _G.ChatThrottleLib or ns.addon.CTL
	ns.addon.CTL = current
	return current
end

local function defaultTransport(target, message, logged)
	local lib = ctl()
	if not lib then
		return false, "ChatThrottleLib is not loaded"
	end
	if logged and not lib.SendAddonMessageLogged then
		return false, "this ChatThrottleLib has no logged channel"
	end
	local method = logged and lib.SendAddonMessageLogged or lib.SendAddonMessage
	local ok, err = pcall(method, lib, "BULK", ns.prefix, message, "WHISPER", target, "PhotoFinger:" .. target)
	if not ok then
		return false, tostring(err)
	end
	return true
end

Comm.transport = defaultTransport

Comm.COMBAT_MODES = { "silent", "busy", "answer" }
Comm.COMBAT_MODE_DEFAULT = "busy"

local function combatMode()
	local value = Comm.COMBAT_MODE_DEFAULT
	if ns.Store ~= nil and ns.Store.setting ~= nil then
		value = ns.Store.setting("combatAnswerMode", Comm.COMBAT_MODE_DEFAULT) or value
	end
	for _, known in ipairs(Comm.COMBAT_MODES) do
		if known == value then
			return value
		end
	end
	return Comm.COMBAT_MODE_DEFAULT
end

function Comm.combatAnswerMode()
	return combatMode()
end

function Comm.setCombatAnswerMode(mode)
	for _, known in ipairs(Comm.COMBAT_MODES) do
		if known == mode then
			ns.Store.setSetting("combatAnswerMode", mode)
			if mode == "answer" then
				Comm.flushQueued()
			end
			return true
		end
	end
	return false
end

local function sendRestricted()
	if ns.addon.OutgoingRestricted() then
		return true
	end
	return ns.addon.InCombat() and combatMode() == "silent"
end

local function requestRestricted()
	if ns.addon.OutgoingRestricted() then
		return true
	end
	return ns.addon.InCombat() and combatMode() ~= "answer"
end

local function emit(target, message, logged)
	if type(message) ~= "string" or message == "" then
		return false, "no frame to send"
	end
	if #message > MAX_MESSAGE then
		return false, "frame is " .. #message .. " bytes, the limit is " .. MAX_MESSAGE
	end
	if ns.Util.ContainsByte(message, 0) then
		return false, "frame contains NUL"
	end
	if ns.addon.OutgoingRestricted() then
		return false, "outgoing addon messages are restricted"
	end
	if sendRestricted() then
		return false, "combat answer mode is silent"
	end
	if not limiterAllows() then
		return false, "internal limiter"
	end

	local ok, why = Comm.transport(target, message, logged)
	if not ok then
		Comm.stats.sendFailed = Comm.stats.sendFailed + 1
		return false, why
	end
	Comm.stats.sent = Comm.stats.sent + 1
	Comm.stats.bytesSent = Comm.stats.bytesSent + #message
	return true
end

--------------------------------------------------------------------------------
-- frames

local function control(opcode, fields)
	local parts = { opcode, "v=" .. VERSION }
	for i = 1, #(fields or {}) do
		if fields[i] then
			parts[#parts + 1] = fields[i]
		end
	end
	return table.concat(parts, " ")
end

-- "<OP> v=3 k=v k=v"; returns the opcode, the fields and the byte offset just
-- past the last parsed field
local function parseFrame(message)
	local opcode = message:sub(1, 1)
	local fields = {}
	local pos = 3
	while pos <= #message do
		local equals = message:find("=", pos, true)
		if not equals then
			break
		end
		local key = message:sub(pos, equals - 1)
		if key == "" or ns.Util.ContainsByte(key, 32) then
			break
		end
		local space = message:find(" ", equals, true)
		if not space then
			fields[key] = message:sub(equals + 1)
			pos = #message + 1
			break
		end
		fields[key] = message:sub(equals + 1, space - 1)
		pos = space + 1
	end
	return opcode, fields, pos
end

-- the index has to avoid NUL as well, so it is a base 255 pair rather than a
-- plain big endian 16 bit integer, which would put a zero byte in every frame
local function encodeIndex(index)
	local zero = index - 1
	return string.char(math.floor(zero / 255) + 1, (zero % 255) + 1)
end

local function decodeIndex(high, low)
	return (high - 1) * 255 + (low - 1) + 1
end

local function buildData(id, index, payload)
	return "D" .. id .. encodeIndex(index) .. payload
end

local function parseData(message)
	if #message < 11 then
		return nil
	end
	local high, low = string.byte(message, 10, 11)
	return message:sub(2, 2 + ID_LEN - 1), decodeIndex(high, low), message:sub(12)
end

local function splitBytes(bytes, piece)
	local out = {}
	local total = #bytes
	if total == 0 then
		return out
	end
	local count = math.ceil(total / piece)
	for i = 1, count do
		out[i] = bytes:sub((i - 1) * piece + 1, i * piece)
	end
	return out
end

local idCounter = 0

local function validGid(value)
	return ns.Util.IsGuid(value, GUID_LEN)
end

local function newId()
	idCounter = idCounter + 1
	local seed = math.floor((GetTime() or 0) * 1000) + idCounter
	seed = seed % 2147483647
	if seed == 0 then
		seed = 1
	end
	local out = {}
	for i = 1, ID_LEN do
		seed = (seed * 16807) % 2147483647
		out[i] = string.format("%x", seed % 16)
	end
	return table.concat(out)
end

--------------------------------------------------------------------------------
-- policy

-- the gate, /pf policy and the options panel all speak the same five values, so the
-- values and the default live in one place rather than in three string literals
Comm.POLICY_DEFAULT = "group+guild+friends"
Comm.POLICIES = { "group+guild+friends", "friends", "group", "guild", "everyone" }

local function lower(name)
	return name:lower()
end

local function shortName(name, api)
	return ns.Util.playerLookup(name, api) or name
end

local function addUnique(list, seen, value)
	if type(value) ~= "string" or value == "" or seen[value] then
		return
	end
	seen[value] = true
	list[#list + 1] = value
end

local function addNameForm(list, seen, value)
	if type(value) ~= "string" or value == "" then
		return
	end
	addUnique(list, seen, value)
	addUnique(list, seen, lower(value))
end

local function addFullNameForm(list, seen, value, api)
	addNameForm(list, seen, value)
	addNameForm(list, seen, ns.Util.playerTarget(value, api))
	addNameForm(list, seen, ns.Util.playerLookup(value, api))
end

local function nameForms(name, api)
	local list, seen = {}, {}
	addFullNameForm(list, seen, name, api)
	return list
end

local function friendInfoForms(info, api)
	local list, seen = {}, {}
	if type(info) == "string" then
		addFullNameForm(list, seen, info, api)
		return list
	end
	if type(info) ~= "table" then
		return list
	end

	local name = type(info.name) == "string" and info.name or nil
	addFullNameForm(list, seen, name, api)
	addFullNameForm(list, seen, info.fullName, api)
	addFullNameForm(list, seen, info.playerName, api)

	if name and type(info.secondName) == "string" and info.secondName ~= "" then
		addFullNameForm(list, seen, name .. " " .. info.secondName, api)
		addFullNameForm(list, seen, name .. "-" .. info.secondName, api)
	end

	local server = nil
	if type(info.server) == "string" and info.server ~= "" then
		server = info.server
	elseif type(info.realm) == "string" and info.realm ~= "" then
		server = info.realm
	end
	if name and server then
		addFullNameForm(list, seen, name .. "-" .. server, api)
	end

	return list
end

local function formsMatch(leftForms, rightForms)
	for _, left in ipairs(leftForms) do
		for _, right in ipairs(rightForms) do
			if left == right then
				return true
			end
		end
	end
	return false
end

local function checkedCount(func)
	if type(func) ~= "function" then
		return nil
	end
	local ok, count = pcall(func)
	if not ok then
		return nil
	end
	return count
end

local function countText(func)
	local count = checkedCount(func)
	if count == nil then
		return "none"
	end
	return tostring(count)
end

local BNET_SCAN_LIMIT = 500

local function addTaggedNameForm(list, seen, value, api)
	addFullNameForm(list, seen, value, api)
	if type(value) == "string" then
		local hash = string.find(value, "#", 1, true)
		if hash and hash > 1 then
			addFullNameForm(list, seen, string.sub(value, 1, hash - 1), api)
		end
	end
end

local function bnetGameForms(game, api, list, seen)
	if type(game) ~= "table" then
		return
	end

	addFullNameForm(list, seen, game.name, api)
	addFullNameForm(list, seen, game.characterName, api)
	addFullNameForm(list, seen, game.playerName, api)

	local server = nil
	if type(game.realmName) == "string" and game.realmName ~= "" then
		server = game.realmName
	elseif type(game.serverName) == "string" and game.serverName ~= "" then
		server = game.serverName
	elseif type(game.realm) == "string" and game.realm ~= "" then
		server = game.realm
	end

	if type(game.name) == "string" and game.name ~= "" and server then
		addFullNameForm(list, seen, game.name .. "-" .. server, api)
	end
end

local function bnetAccountForms(account, api)
	local list, seen = {}, {}
	if type(account) ~= "table" then
		return list
	end

	addTaggedNameForm(list, seen, account.accountName, api)
	addTaggedNameForm(list, seen, account.battleTag, api)
	addTaggedNameForm(list, seen, account.name, api)
	addTaggedNameForm(list, seen, account.fullName, api)
	bnetGameForms(account.gameAccountInfo, api, list, seen)
	if type(account.gameAccounts) == "table" then
		for _, game in ipairs(account.gameAccounts) do
			bnetGameForms(game, api, list, seen)
		end
	end

	return list
end

local function bnetFriendCount()
	local func = _G.C_BattleNet and _G.C_BattleNet.GetFriendAccountInfo
	if type(func) ~= "function" then
		return nil
	end

	local count = checkedCount(_G.C_BattleNet.GetFriendNumAccounts)
	count = tonumber(count)
	if count then
		return count
	end

	local total = 0
	local blanks = 0
	for i = 1, BNET_SCAN_LIMIT do
		local ok, account = pcall(func, i)
		if not ok or account == nil then
			blanks = blanks + 1
			if blanks >= 5 then
				return total
			end
		else
			total = total + 1
			blanks = 0
		end
	end
	return total
end

function Comm.isFriend(name, api)
	if type(name) ~= "string" or name == "" then
		return false
	end

	local candidates = nameForms(name, api)

	if _G.C_FriendList and C_FriendList.GetFriendInfo then
		for _, candidate in ipairs(candidates) do
			local ok, info = pcall(C_FriendList.GetFriendInfo, candidate)
			if ok and info then
				return true
			end
		end
	end

	-- Older client surfaces still expose `GetFriendInfo` as a global, and some friend
	-- entries only become visible through the global friend functions in a probe.
	local legacyGetFriendInfo = _G.GetFriendInfo
	if type(legacyGetFriendInfo) == "function" then
		for _, candidate in ipairs(candidates) do
			local ok, info = pcall(legacyGetFriendInfo, candidate)
			if ok and info then
				return true
			end
		end
	end

	if _G.IsRealFriend then
		for _, candidate in ipairs(candidates) do
			local ok, result = pcall(IsRealFriend, candidate)
			if ok and result then
				return true
			end
		end
	end

	-- Blizzard's by-name lookup is picky about the exact form stored in the friend list:
	-- retail cross-realm entries carry the realm, WoW Forever entries use two names, the
	-- chat sender string is not always the same spelling, and some clients expose parts of
	-- a friend entry as separate fields. Scanning the list gives the friends policy another
	-- chance before it refuses.
	if _G.C_FriendList and C_FriendList.GetNumFriends and C_FriendList.GetFriendInfoByIndex then
		local count = checkedCount(C_FriendList.GetNumFriends)
		if count then
			for i = 1, count do
				local ok, info = pcall(C_FriendList.GetFriendInfoByIndex, i)
				if ok and formsMatch(candidates, friendInfoForms(info, api)) then
					return true
				end
			end
		end
	end

	local legacyCount = _G.GetNumFriends
	local legacyFriendInfo = _G.GetFriendInfoByIndex
	if type(legacyCount) == "function" and type(legacyFriendInfo) == "function" then
		local count = checkedCount(legacyCount)
		if count then
			for i = 1, count do
				local ok, info = pcall(legacyFriendInfo, i)
				if ok and formsMatch(candidates, friendInfoForms(info, api)) then
					return true
				end
			end
		end
	end

	-- Battle.net friends can be absent from the `C_FriendList` surface depending on the
	-- client and friend-list state, so scan the game-client names of Battle.net friends
	-- too. Some clients have `GetFriendAccountInfo` without a count function, so scan a
	-- bounded list when necessary.
	local battleNet = _G.C_BattleNet
	if battleNet and type(battleNet.GetFriendAccountInfo) == "function" then
		local func = battleNet.GetFriendAccountInfo
		local count = tonumber(checkedCount(battleNet.GetFriendNumAccounts))
		local limit = count or BNET_SCAN_LIMIT
		if limit > BNET_SCAN_LIMIT then
			limit = BNET_SCAN_LIMIT
		end
		local blanks = 0
		for i = 1, limit do
			local ok, account = pcall(func, i)
			if not ok or account == nil then
				blanks = blanks + 1
				if blanks >= 5 then
					break
				end
			else
				blanks = 0
				if formsMatch(candidates, bnetAccountForms(account, api)) then
					return true
				end
			end
		end
	end

	return false
end

local rosterCache = { at = nil, names = nil }

local function rosterNames()
	local now = GetTime()
	if rosterCache.names and now - rosterCache.at < ROSTER_CACHE then
		return rosterCache.names
	end

	local names = {}
	local function add(name)
		local display = shortName(name)
		if type(display) ~= "string" or display == "" then
			return
		end
		names[lower(display)] = true
	end

	local inRaid = _G.IsInRaid and IsInRaid()
	local members = _G.GetNumGroupMembers and GetNumGroupMembers() or 0
	for i = 1, members do
		add(ns.Util.unitLookup(inRaid and ("raid" .. i) or ("party" .. i)))
	end

	if _G.IsInGuild and IsInGuild() and _G.GetNumGuildMembers then
		local ok, count = pcall(GetNumGuildMembers, true)
		if ok and count then
			for i = 1, count do
				local name = GetGuildRosterInfo(i)
				if type(name) == "string" then
					add(name)
				end
			end
		end
	end

	rosterCache.names = names
	rosterCache.at = now
	return names
end

function Comm.allowed(sender)
	if type(sender) ~= "string" or sender == "" then
		return false
	end
	local policy = ns.Store.setting("policy", Comm.POLICY_DEFAULT)
	if policy == "everyone" then
		return true
	end
	if policy == "friends" then
		return Comm.isFriend(sender)
	end

	local names = rosterNames()
	local wanted = shortName(sender)
	local allowed = names[lower(sender)] or names[lower(wanted)]
	if policy == "group" or policy == "guild" then
		return allowed and true or false
	end
	if allowed or Comm.isFriend(sender) then
		return true
	end
	return false
end

--------------------------------------------------------------------------------
-- shared helpers

local function refuse(target, id, reason)
	Comm.stats.refused = Comm.stats.refused + 1
	Comm.stats.reasons[reason] = (Comm.stats.reasons[reason] or 0) + 1
	return emit(target, control("N", { "t=" .. id, "r=" .. reason }))
end

local function countInbound()
	local count = 0
	for _, req in pairs(requests) do
		if req.parts then
			count = count + 1
		end
	end
	return count
end

local function scheduleTimeout(kind, id)
	if not (_G.C_Timer and C_Timer.After) then
		return
	end
	C_Timer.After(TIMEOUT, function()
		if kind == "request" then
			local req = requests[id]
			if req then
				refuse(req.from, id, "timeout")
				requests[id] = nil
				Comm.stats.failed = Comm.stats.failed + 1
				dispatch("PhotoFingerTimedOut", req.from)
			end
		elseif kind == "response" then
			responses[id] = nil
		end
	end)
end

--------------------------------------------------------------------------------
-- responder: answering a query

local function planLine(desc)
	if type(desc) ~= "string" then
		return ""
	end
	-- one printable line, cut in bytes on a code point boundary. Newlines are already escaped in
	-- stored plan text, but older records and other callers can still hand over a raw control byte.
	return ns.Util.oneLine(desc, MAX_PLAN)
end

local function planPieces(desc)
	local line = planLine(desc)
	if line == "" then
		return {}
	end
	return ns.Util.utf8Split(line, MAX_PLAN_PIECE)
end

local function sendPlan(target, id, pieces)
	for i = 1, #pieces do
		emit(target, control("T", { "t=" .. id, "i=" .. i }) .. " " .. pieces[i], true)
	end
end

function Comm.transferEstimate(img, desc, peerCapability)
	if not img then
		return nil, "no image to send"
	end

	local serialized, why = ns.Image.serialize(img)
	if not serialized then
		return nil, why
	end

	local capability = math.min(tonumber(peerCapability) or Comm.capability, Comm.capability)
	if capability < 1 then
		capability = 1
	end

	local compressed = ns.Codec.Compress(serialized, capability, "auto")
	if not compressed then
		return nil, "the image cannot be compressed"
	end

	local encoded = ns.Codec.Encode(compressed)
	if not encoded then
		return nil, "the image cannot be encoded"
	end

	local chunks = math.ceil(#encoded / MAX_CHUNK)
	local pieces = planPieces(desc or "")
	local id = string.rep("x", ID_LEN)
	local gid = string.rep("g", GUID_LEN)
	local wireBytes = #encoded + (ID_LEN + 3) * chunks

	wireBytes = wireBytes + #control("S", {
		"t=" .. id,
		"c=" .. capability,
		"n=" .. chunks,
		"len=" .. #encoded,
		"gid=" .. gid,
	})
	wireBytes = wireBytes + #control("H", {
		"t=" .. id,
		"w=" .. img.w,
		"h=" .. img.h,
		"fmt=" .. img.fmt,
		"sum=" .. ns.Codec.ChecksumHex(serialized),
		"gid=" .. gid,
		"n=" .. chunks,
		"len=" .. #encoded,
		"c=" .. capability,
		"p=" .. #pieces,
	})
	for i = 1, #pieces do
		wireBytes = wireBytes + #control("T", { "t=" .. id, "i=" .. i }) + 1 + #pieces[i]
	end

	return {
		capability = capability,
		serialized = #serialized,
		compressed = #compressed,
		encoded = #encoded,
		chunks = chunks,
		planPieces = #pieces,
		controls = 2,
		messages = chunks + 2 + #pieces,
		wireBytes = wireBytes,
		over = (#encoded > MAX_PAYLOAD or chunks > MAX_CHUNKS),
	}
end

local function onQuery(sender, fields)
	local id = fields.t
	if type(id) ~= "string" or #id ~= ID_LEN then
		Comm.stats.malformed = Comm.stats.malformed + 1
		return
	end
	if fields.v ~= tostring(VERSION) then
		return refuse(sender, id, "version")
	end
	if not Comm.allowed(sender) then
		if ns.advanced and ns.advanced() then
			ns.Util.Printf("policy refused a request from %s", tostring(sender))
		end
		return refuse(sender, id, "policy")
	end

	local key = lower(sender)
	local now = GetTime()
	if lastReply[key] and now - lastReply[key] < REPLY_COOLDOWN then
		return refuse(sender, id, "rate")
	end
	lastReply[key] = now

	if sendRestricted() then
		return refuse(sender, id, "locked")
	end
	if ns.addon.InCombat() and combatMode() == "busy" then
		return refuse(sender, id, "combat")
	end

	if fields.gid ~= nil and not validGid(fields.gid) then
		return refuse(sender, id, "guid")
	end

	local profile = ns.Store.profile()
	if not profile then
		return refuse(sender, id, "unknown")
	end
	local gid = ns.Store.ensureProfileGuid(profile)

	if validGid(fields.gid) and fields.gid == gid then
		emit(sender, control("U", { "t=" .. id }))
		return
	end

	local img = ns.Store.decode(profile)
	if not img then
		return refuse(sender, id, "unknown")
	end

	local pieces = planPieces(profile.desc)
	local planLen = #planLine(profile.desc)

	if fields.p == "1" then
		if #pieces == 0 then
			return refuse(sender, id, "unknown")
		end
		responses[id] = { target = sender, started = now, planOnly = true }
		emit(sender, control("S", {
			"t=" .. id,
			"c=" .. Comm.capability,
			"n=" .. #pieces,
			"len=" .. planLen,
			"gid=" .. gid,
		}))
		sendPlan(sender, id, pieces)
		return
	end

	local peerCapability = tonumber(fields.c) or 1
	if peerCapability < 1 then
		peerCapability = 1
	end
	local capability = math.min(peerCapability, Comm.capability)

	local serialized = ns.Image.serialize(img)
	local compressed = ns.Codec.Compress(serialized, capability, "auto")
	local encoded = compressed and ns.Codec.Encode(compressed)
	if not encoded then
		return refuse(sender, id, "size")
	end

	local chunks = splitBytes(encoded, MAX_CHUNK)
	if #encoded > MAX_PAYLOAD or #chunks > MAX_CHUNKS then
		return refuse(sender, id, "size")
	end

	responses[id] = { target = sender, started = now, chunks = #chunks }
	emit(sender, control("S", {
		"t=" .. id,
		"c=" .. capability,
		"n=" .. #chunks,
		"len=" .. #encoded,
		"gid=" .. gid,
	}))
	emit(sender, control("H", {
		"t=" .. id,
		"w=" .. img.w,
		"h=" .. img.h,
		"fmt=" .. img.fmt,
		"sum=" .. (profile.sum or ns.Image.checksumHex(img)),
		"gid=" .. gid,
		"n=" .. #chunks,
		"len=" .. #encoded,
		"c=" .. capability,
		"p=" .. #pieces,
	}))

	for i = 1, #chunks do
		if not emit(sender, buildData(id, i, chunks[i])) then
			responses[id] = nil
			return refuse(sender, id, "busy")
		end
	end

	sendPlan(sender, id, pieces)
end

--------------------------------------------------------------------------------
-- requester: receiving a PhotoFinger

local function finishRequest(req)
	local id = req.id
	local expected = req.header.n
	local payload = table.concat(req.parts, "", 1, expected)

	if #payload ~= req.header.len then
		refuse(req.from, id, "sum")
		requests[id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		dispatch("PhotoFingerRefused", req.from, "sum")
		return
	end

	local decoded = ns.Codec.Decode(payload)
	local decompressed = decoded and ns.Codec.Decompress(decoded)
	local img = decompressed and ns.Image.deserialize(decompressed)
	if not img then
		refuse(req.from, id, "sum")
		requests[id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		dispatch("PhotoFingerRefused", req.from, "sum")
		return
	end

	local sum = ns.Codec.ChecksumHex(decompressed)
	if sum ~= req.header.sum then
		refuse(req.from, id, "sum")
		requests[id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		dispatch("PhotoFingerRefused", req.from, "sum")
		return
	end

	emit(req.from, control("K", { "t=" .. id }))

	local duplicate = recentSums[sum] and (GetTime() - recentSums[sum]) < DUPLICATE_WINDOW
	recentSums[sum] = GetTime()
	if duplicate then
		Comm.stats.duplicates = Comm.stats.duplicates + 1
	end

	local desc = req.text and table.concat(req.text, "") or nil
	if desc == "" then
		desc = nil
	end
	ns.Store.remember(req.from, img, desc, req.header.gid or req.gid)
	requests[id] = nil
	Comm.stats.ok = Comm.stats.ok + 1
	return img, sum, duplicate
end

local function maybeFinish(req)
	if not req.header then
		return
	end
	local wantText = req.header.p or 0
	if req.got == req.header.n and req.textCount == wantText then
		finishRequest(req)
	end
end

local function onStart(sender, fields)
	local req = requests[fields.t]
	if not req or req.from ~= sender then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end
	local n, len = tonumber(fields.n), tonumber(fields.len)
	if not n or not len or n < 0 or n > MAX_CHUNKS or len > MAX_PAYLOAD then
		refuse(sender, req.id, "size")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end
	if fields.gid ~= nil and not validGid(fields.gid) then
		refuse(sender, req.id, "guid")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end
	req.phase = "announced"
	req.expectedPieces = n
	req.gid = fields.gid
	dispatch("PhotoFingerProgress", sender,
		string.format("PhotoFinger from %s: %d data chunks announced", tostring(sender), n))
end

local function onHeader(sender, fields)
	local req = requests[fields.t]
	if not req or req.from ~= sender then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end

	local n, len = tonumber(fields.n), tonumber(fields.len)
	local w, h = tonumber(fields.w), tonumber(fields.h)
	local p = tonumber(fields.p) or 0
	if not n or not len or not w or not h then
		Comm.stats.malformed = Comm.stats.malformed + 1
		return
	end
	if n < 1 or n > MAX_CHUNKS or len > MAX_PAYLOAD then
		refuse(sender, req.id, "size")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end
	if w < ns.Image.MIN_DIM or w > ns.Image.MAX_DIM or h < ns.Image.MIN_DIM or h > ns.Image.MAX_DIM then
		refuse(sender, req.id, "size")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end
	if type(fields.sum) ~= "string" or #fields.sum ~= 8 then
		refuse(sender, req.id, "sum")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end
	if not validGid(fields.gid) then
		refuse(sender, req.id, "guid")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end
	if req.gid ~= nil and req.gid ~= fields.gid then
		refuse(sender, req.id, "guid")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end
	if p > MAX_CHUNKS then
		refuse(sender, req.id, "size")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end
	if countInbound() >= MAX_INBOUND then
		refuse(sender, req.id, "busy")
		requests[req.id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end

	req.header = {
		w = w, h = h, fmt = fields.fmt, sum = fields.sum, gid = fields.gid,
		n = n, len = len, capability = tonumber(fields.c) or 1, p = p,
	}
	req.parts = {}
	req.got = 0
	req.text = {}
	req.textCount = 0
	req.phase = "image"
	dispatch("PhotoFingerProgress", sender,
		string.format("%s: %dx%d %s, %d chunks", tostring(sender), w, h, tostring(fields.fmt), n))
end

local function onData(sender, message)
	local id, index, payload = parseData(message)
	if not id then
		Comm.stats.malformed = Comm.stats.malformed + 1
		return
	end
	local req = requests[id]
	if not req or req.from ~= sender or not req.parts then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end
	if index < 1 or index > req.header.n or req.parts[index] then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end
	if #payload > MAX_CHUNK then
		refuse(sender, id, "size")
		requests[id] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		return
	end

	req.parts[index] = payload
	req.got = req.got + 1
	if req.header then
		dispatch("PhotoFingerProgress", sender,
			string.format("%s: image chunks %d/%d", tostring(sender), req.got, req.header.n))
	end
	maybeFinish(req)
end

local function onText(sender, fields, message)
	local pos
	_, _, pos = parseFrame(message)
	local id = fields.t
	local req = requests[id]
	if not req or req.from ~= sender then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end
	local index = tonumber(fields.i)
	if not index or index < 1 then
		Comm.stats.malformed = Comm.stats.malformed + 1
		return
	end

	local want = req.planOnly and req.expectedPieces or (req.header and req.header.p) or 0
	if index > want then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end
	if not req.text then
		req.text = {}
		req.textCount = 0
	end
	if req.text[index] then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end

	req.text[index] = message:sub(pos)
	req.textCount = req.textCount + 1
	dispatch("PhotoFingerProgress", sender,
		string.format("%s: plan pieces %d/%d", tostring(sender), req.textCount, want))

	if req.planOnly then
		if req.textCount == req.expectedPieces then
			local desc = table.concat(req.text, "")
			ns.Store.remember(req.from, nil, desc, req.gid)
			requests[id] = nil
			Comm.stats.ok = Comm.stats.ok + 1
		end
	else
		maybeFinish(req)
	end
end

local function onOk(sender, fields)
	local response = responses[fields.t]
	if not response or response.target ~= sender then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end
	responses[fields.t] = nil
end

local function onUnchanged(sender, fields)
	local req = requests[fields.t]
	if not req or req.from ~= sender then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end
	requests[fields.t] = nil
	Comm.stats.unchanged = Comm.stats.unchanged + 1
	dispatch("PhotoFingerUnchanged", req.from)
end

local function onNot(sender, fields)
	local reason = fields.r or "unknown"
	Comm.stats.reasons[reason] = (Comm.stats.reasons[reason] or 0) + 1

	local req = requests[fields.t]
	if req and req.from == sender then
		requests[fields.t] = nil
		Comm.stats.failed = Comm.stats.failed + 1
		dispatch("PhotoFingerRefused", req.from, reason)
		return
	end
	local response = responses[fields.t]
	if response and response.target == sender then
		responses[fields.t] = nil
	end
end

--------------------------------------------------------------------------------
-- inbound dispatch

local HANDLERS = {
	Q = onQuery,
	S = onStart,
	H = onHeader,
	T = onText,
	U = onUnchanged,
	K = onOk,
	N = onNot,
}

function Comm.receive(sender, message)
	if type(message) ~= "string" or message == "" then
		Comm.stats.malformed = Comm.stats.malformed + 1
		return
	end
	if sendRestricted() then
		Comm.stats.dropped = Comm.stats.dropped + 1
		return
	end

	Comm.stats.received = Comm.stats.received + 1
	Comm.stats.bytesReceived = Comm.stats.bytesReceived + #message

	if message:sub(1, 1) == "D" then
		onData(sender, message)
		return
	end

	local opcode, fields = parseFrame(message)
	local handler = HANDLERS[opcode]
	if not handler or type(fields.t) ~= "string" or #fields.t ~= ID_LEN then
		Comm.stats.malformed = Comm.stats.malformed + 1
		return
	end
	handler(sender, fields, message)
end

--------------------------------------------------------------------------------
-- outgoing requests

function Comm.request(name, planOnly)
	if type(name) ~= "string" or name == "" then
		return nil, "no target"
	end
	if requestRestricted() then
		queuedRequests[#queuedRequests + 1] = { name = name, planOnly = planOnly }
		return nil, "queued"
	end

	local id = newId()
	requests[id] = {
		id = id,
		from = name,
		started = GetTime(),
		phase = "query",
		planOnly = planOnly,
	}
	scheduleTimeout("request", id)

	local fields = { "t=" .. id, "c=" .. Comm.capability }
	if planOnly then
		fields[#fields + 1] = "p=1"
	end
	local last = ns.Store.lookup(name)
	if last and validGid(last.gid) then
		fields[#fields + 1] = "gid=" .. last.gid
	end
	emit(name, control("Q", fields))
	dispatch("PhotoFingerRequest", name)
	return id
end

function Comm.abortAll(reason)
	for id, req in pairs(requests) do
		refuse(req.from, id, reason)
		requests[id] = nil
	end
	for id, response in pairs(responses) do
		refuse(response.target, id, reason)
		responses[id] = nil
	end
end

function Comm.flushQueued()
	local pending = queuedRequests
	queuedRequests = {}
	for i = 1, #pending do
		Comm.request(pending[i].name, pending[i].planOnly)
	end
end

function Comm.pending()
	local outbound, inbound = 0, 0
	for _ in pairs(requests) do
		inbound = inbound + 1
	end
	for _ in pairs(responses) do
		outbound = outbound + 1
	end
	return outbound, inbound
end

ns.addon.OnLockdown(function(reason)
	if reason == "combat-start" and combatMode() ~= "answer" then
		Comm.abortAll("combat")
	elseif reason == "combat-end" then
		Comm.flushQueued()
	end
end)

ns.addon.Subscribe("CHAT_MSG_ADDON", function(event, prefix, message, channel, sender)
	if prefix ~= ns.prefix then
		return
	end
	Comm.receive(sender, message)
end)

ns.addon.Subscribe("CHAT_MSG_ADDON_LOGGED", function(event, prefix, message, channel, sender)
	if prefix ~= ns.prefix then
		return
	end
	Comm.receive(sender, message)
end)

--------------------------------------------------------------------------------
-- commands

ns.RegisterCommand("request", "ask a player for their PhotoFinger", function(input)
	if input == "" then
		ns.Util.Errorf("usage: /pf request <name>")
		return
	end
	local target = ns.Util.playerTarget(input) or input
	local id, why = Comm.request(target, false)
	if not id then
		ns.Util.Errorf("%s", tostring(why))
		return
	end
	ns.Util.Printf("asked %s (transfer %s).", target, id)
end)

ns.RegisterCommand("plan", "ask a player for just their plan text", function(input)
	if input == "" then
		ns.Util.Errorf("usage: /pf plan <name>")
		return
	end
	local target = ns.Util.playerTarget(input) or input
	local id, why = Comm.request(target, true)
	if not id then
		ns.Util.Errorf("%s", tostring(why))
		return
	end
	ns.Util.Printf("asked %s for their plan (transfer %s).", target, id)
end)

ns.RegisterCommand("who", "list the PhotoFingers held in memory", function()
	local names = {}
	for key, entry in pairs(ns.Store.received) do
		names[#names + 1] = { key = key, entry = entry }
	end
	if #names == 0 then
		ns.Util.Print("nothing received since the last purge or reload.")
		return
	end
	table.sort(names, function(a, b) return a.key < b.key end)
	for _, item in ipairs(names) do
		local entry = item.entry
		local what = entry.image and ns.Image.describe(entry.image) or "plan only"
		ns.Util.Printf("%-12s %s  sum %s  %s", entry.name, what, entry.sum or "-",
			ns.Util.planDecode(entry.desc))
	end
end)

ns.RegisterCommand("stats", "show the transfer counters", function()
	local stats = Comm.stats
	local outbound, inbound = Comm.pending()
	ns.Util.Printf("frames %d sent / %d received, %d B out / %d B in",
		stats.sent, stats.received, stats.bytesSent, stats.bytesReceived)
	ns.Util.Printf("transfers %d ok, %d unchanged, %d failed, %d duplicates, %d in flight (%d out / %d in)",
		stats.ok, stats.unchanged, stats.failed, stats.duplicates, outbound + inbound, outbound, inbound)
	ns.Util.Printf("dropped %d, malformed %d, refused %d, send failures %d",
		stats.dropped, stats.malformed, stats.refused, stats.sendFailed)
	local reasons = {}
	for reason, count in pairs(stats.reasons) do
		reasons[#reasons + 1] = reason .. "=" .. count
	end
	if #reasons > 0 then
		table.sort(reasons)
		ns.Util.Print("reasons: " .. table.concat(reasons, " "))
	end
end, true)

local function combatModeWord(word)
	if word == "silent" or word == "drop" or word == "off" or word == "no" or word == "false" then
		return "silent"
	elseif word == "busy" or word == "maybe" or word == "refuse" then
		return "busy"
	elseif word == "answer" or word == "allow" or word == "on" or word == "yes" or word == "true" then
		return "answer"
	end
	return nil
end

ns.RegisterCommand("combat", "combat answer mode: " .. table.concat(Comm.COMBAT_MODES, " "), function(input)
	local word = (input or ""):lower()
	if word == "" then
		ns.Util.Printf("combat answer mode: %s (%s).",
			Comm.combatAnswerMode(), table.concat(Comm.COMBAT_MODES, " "))
		return
	end

	local mode = combatModeWord(word)
	if not mode then
		ns.Util.Errorf("usage: /pf combat %s", table.concat(Comm.COMBAT_MODES, "|"))
		return
	end

	Comm.setCombatAnswerMode(mode)
	ns.Util.Printf("combat answer mode is now %s.", mode)
end)

ns.RegisterCommand("policy", "show or set who may ask: " .. table.concat(Comm.POLICIES, " "), function(input)
	local choices = {}
	for _, value in ipairs(Comm.POLICIES) do
		choices[value] = true
	end
	if input ~= "" and choices[input] then
		ns.Store.setSetting("policy", input)
		ns.Util.Printf("responder policy is now %s.", input)
		return
	end
	ns.Util.Printf("responder policy: %s", ns.Store.setting("policy", Comm.POLICY_DEFAULT))
	if input ~= "" then
		ns.Util.Printf("%s would be %s.", input, Comm.allowed(input) and "allowed" or "refused")
	end
end)

ns.RegisterCommand("friendcheck", "report whether a name passes the friends lookup", function(input)
	local name = input
	if name == "" then
		ns.Util.Errorf("usage: /pf friendcheck <name>")
		return
	end

	local target = ns.Util.playerTarget(name) or name
	local lookup = ns.Util.playerLookup(name) or name
	local cfFunc = _G.C_FriendList and _G.C_FriendList.GetNumFriends
	local legacyFunc = _G.GetNumFriends
	local bnetCount = bnetFriendCount()
	local counts = string.format("cf=%s legacy=%s bnet=%s",
		countText(cfFunc), countText(legacyFunc), tostring(bnetCount or "none"))

	local friend = Comm.isFriend(target)
	ns.Util.Printf("friendcheck %q: policy=%s target=%q lookup=%q friend=%s friends=%s allowed=%s",
		name,
		tostring(ns.Store.setting("policy", Comm.POLICY_DEFAULT)),
		target,
		lookup,
		tostring(friend),
		counts,
		tostring(Comm.allowed(target)))

	if friend then
		return
	end

	local cfGet = _G.C_FriendList and _G.C_FriendList.GetFriendInfoByIndex
	if type(cfGet) == "function" then
		for i = 1, 10 do
			local ok, info = pcall(cfGet, i)
			if ok then
				if type(info) == "string" then
					ns.Util.Printf("friendcheck cf %s: %q", i, info)
				elseif type(info) == "table" and type(info.name) == "string" then
					ns.Util.Printf("friendcheck cf %s: %q", i, info.name)
				end
			end
		end
	end

	local bnGet = _G.C_BattleNet and _G.C_BattleNet.GetFriendAccountInfo
	if type(bnGet) == "function" then
		local function str(value)
			return type(value) == "string" and value or ""
		end

		for i = 1, 10 do
			local ok, account = pcall(bnGet, i)
			if ok and type(account) == "table" then
				local game = account.gameAccountInfo
				local shown = table.concat({
					str(account.accountName),
					str(account.battleTag),
					str(account.name),
					type(game) == "table" and str(game.name) or "",
					type(game) == "table" and str(game.clientProgram) or "",
					type(game) == "table" and str(game.richPresence) or "",
				}, " | ")
				if shown ~= "" then
					ns.Util.Printf("friendcheck bn %s: %q", i, shown)
				end
			end
		end
	end
end, true)

--------------------------------------------------------------------------------
-- single account harness

local SIM_PEER = "Injectpeer"
local SIM_ID = "inject01"

Comm.scenarios = {
	"round", "plan", "unchanged", "corrupt", "truncated", "oversize",
	"unsolicited", "locked", "combatbusy", "combatanswer", "limiter",
}

local function freshStats()
	return {
		sent = 0, received = 0,
		bytesSent = 0, bytesReceived = 0,
		ok = 0, failed = 0, duplicates = 0, unchanged = 0,
		malformed = 0, dropped = 0, refused = 0, sendFailed = 0,
		reasons = {},
	}
end

local function corruptFrame(message)
	if message:sub(1, 1) ~= "D" or #message < 15 then
		return message
	end
	local payload = message:sub(12)
	local middle = math.floor(#payload / 2)
	return message:sub(1, 11)
		.. payload:sub(1, middle - 1)
		.. string.char((payload:byte(middle) + 1) % 256)
		.. payload:sub(middle + 1)
end

local simSent = nil

local function capture(peer, fields)
	local before = #simSent
	lastReply[lower(peer)] = nil

	local ok, err = pcall(Comm.receive, peer, control("Q", fields))
	if not ok then
		return nil, tostring(err)
	end

	local frames = {}
	for i = before + 1, #simSent do
		frames[#frames + 1] = simSent[i]
	end
	return frames
end

local function runScenario(scenario, profile)
	-- every scenario starts from a clean slate; simulate puts back whatever was
	-- there afterwards, so a kept PhotoFinger from an earlier run survives
	ns.Store.received[lower(SIM_PEER)] = nil

	if scenario == "locked" then
		local savedSetting = ns.Store.setting("combatAnswerMode", Comm.COMBAT_MODE_DEFAULT)
		ns.Store.setSetting("combatAnswerMode", "silent")
		local before = #simSent
		ns.addon.Dispatch("PLAYER_REGEN_DISABLED")
		Comm.receive(SIM_PEER, control("Q", { "t=" .. SIM_ID, "c=" .. Comm.capability }))
		ns.addon.Dispatch("PLAYER_REGEN_ENABLED")
		ns.Store.setSetting("combatAnswerMode", savedSetting)
		if #simSent > before then
			return "frames went out while outgoing messages were restricted"
		end
		if Comm.stats.dropped == 0 then
			return "the inbound frame was not dropped"
		end
		return true
	end

	if scenario == "combatbusy" or scenario == "combatanswer" then
		local savedSetting = ns.Store.setting("combatAnswerMode", Comm.COMBAT_MODE_DEFAULT)
		ns.Store.setSetting("combatAnswerMode", scenario == "combatbusy" and "busy" or "answer")
		ns.addon.Dispatch("PLAYER_REGEN_DISABLED")

		local result
		if scenario == "combatanswer" then
			local ok, inner = pcall(runScenario, "round", profile)
			if not ok then
				result = "the combat answer scenario raised: " .. tostring(inner)
			else
				result = inner
			end
		else
			local frames, err = capture(SIM_PEER, { "t=" .. SIM_ID, "c=" .. Comm.capability })
			if not frames then
				result = tostring(err)
			elseif #frames ~= 1 then
				result = "busy mode sent " .. #frames .. " frames, expected one busy refusal"
			else
				local opcode, fields = parseFrame(frames[1])
				responses[SIM_ID] = nil
				if opcode ~= "N" or fields.r ~= "combat" then
					result = "busy mode did not send N r=combat"
				else
					result = true
				end
			end
		end

		ns.addon.Dispatch("PLAYER_REGEN_ENABLED")
		ns.Store.setSetting("combatAnswerMode", savedSetting)
		return result
	end

	if scenario == "limiter" then
		local savedBypass = limiter.bypass
		local savedTokens, savedAt = limiter.tokens, limiter.at
		limiter.tokens = 8
		limiter.at = GetTime()
		limiter.bypass = false
		local accepted = 0
		for _ = 1, 30 do
			if emit(SIM_PEER, control("K", { "t=" .. SIM_ID })) then
				accepted = accepted + 1
			end
		end
		limiter.bypass = savedBypass
		limiter.tokens, limiter.at = savedTokens, savedAt
		if accepted >= 30 then
			return "the limiter never pushed back"
		end
		if accepted < 8 then
			return "the limiter only let " .. accepted .. " through, expected at least the 8 token bucket"
		end
		return true
	end

	if scenario == "unchanged" then
		local gid = profile and profile.gid
		if not validGid(gid) then
			return "the sender profile has no guid"
		end
		local uFrames, unchangedErr = capture(SIM_PEER, {
			"t=" .. SIM_ID,
			"c=" .. Comm.capability,
			"gid=" .. gid,
		})
		if not uFrames then
			return unchangedErr
		end
		responses[SIM_ID] = nil
		if #uFrames ~= 1 or uFrames[1]:sub(1, 1) ~= "U" then
			return "the sender did not answer with exactly one U frame"
		end
		requests[SIM_ID] = {
			id = SIM_ID,
			from = SIM_PEER,
			started = GetTime(),
			phase = "query",
		}
		local unchangedBefore = Comm.stats.unchanged
		Comm.receive(SIM_PEER, uFrames[1])
		if requests[SIM_ID] then
			return "the requester did not close the transfer after U"
		end
		if Comm.stats.unchanged <= unchangedBefore then
			return "U did not count as unchanged"
		end
		return true
	end

	local planOnly = scenario == "plan"
	local frames, err = capture(SIM_PEER, {
		"t=" .. SIM_ID,
		"c=" .. Comm.capability,
		planOnly and "p=1" or nil,
	})
	if not frames then
		return err
	end
	responses[SIM_ID] = nil

	if scenario == "unsolicited" then
		local before = Comm.stats.dropped
		for i = 1, #frames do
			Comm.receive(SIM_PEER, frames[i])
		end
		requests[SIM_ID] = nil
		if Comm.stats.dropped <= before then
			return "unsolicited frames were treated as if a request was outstanding"
		end
		return true
	end

	requests[SIM_ID] = {
		id = SIM_ID,
		from = SIM_PEER,
		started = GetTime(),
		phase = "query",
		planOnly = planOnly,
	}

	local mutate
	if scenario == "corrupt" then
		mutate = corruptFrame
	elseif scenario == "truncated" then
		local lastData = 0
		for i = 1, #frames do
			if frames[i]:sub(1, 1) == "D" then
				lastData = i
			end
		end
		mutate = function(message, index)
			if index == lastData then
				return nil
			end
			return message
		end
	elseif scenario == "oversize" then
		mutate = function(message)
			if message:sub(1, 1) == "H" then
				return control("H", {
					"t=" .. SIM_ID, "w=32", "h=32", "fmt=pal8", "sum=00000000",
					"n=99999", "len=999999", "c=2", "p=0",
				})
			end
			return message
		end
	end

	for i = 1, #frames do
		local message = frames[i]
		if mutate then
			message = mutate(message, i, #frames)
		end
		if message then
			Comm.receive(SIM_PEER, message)
		end
	end

	if scenario == "round" then
		local entry = ns.Store.lookup(SIM_PEER)
		if not entry or not entry.image then
			return "nothing was received"
		end
		local stored = ns.Store.decode(profile)
		if ns.Image.serialize(entry.image) ~= ns.Image.serialize(stored) then
			return "the received image is not the one that was sent"
		end
		if not entry.desc or entry.desc == "" then
			return "the plan text was lost"
		end
		if not validGid(entry.gid) then
			return "the received entry did not carry the sender guid"
		end
		local acknowledged = false
		for i = 1, #simSent do
			if simSent[i]:sub(1, 1) == "K" then
				acknowledged = true
			end
		end
		if not acknowledged then
			return "the requester never sent K"
		end
		return true
	end

	if scenario == "plan" then
		local entry = ns.Store.lookup(SIM_PEER)
		if not entry then
			return "no plan was received"
		end
		if entry.image then
			return "a plan only response carried an image"
		end
		if not entry.desc or entry.desc == "" then
			return "the plan text is empty"
		end
		if not validGid(entry.gid) then
			return "the plan only entry did not carry the sender guid"
		end
		return true
	end

	if scenario == "corrupt" then
		if ns.Store.lookup(SIM_PEER) then
			return "corrupt data was accepted"
		end
		if not Comm.stats.reasons["sum"] then
			return "no sum refusal went out"
		end
		return true
	end

	if scenario == "truncated" then
		if not requests[SIM_ID] then
			return "the transfer finished without the last chunk"
		end
		if ns.Store.lookup(SIM_PEER) then
			return "partial data was accepted"
		end
		return true
	end

	if scenario == "oversize" then
		if requests[SIM_ID] then
			return "an oversized header was accepted"
		end
		if not Comm.stats.reasons["size"] then
			return "no size refusal went out"
		end
		return true
	end

	return "unknown scenario " .. tostring(scenario)
end

local function mergeStats(into, added)
	for key, value in pairs(added) do
		if key == "reasons" then
			for reason, count in pairs(value) do
				into.reasons[reason] = (into.reasons[reason] or 0) + count
			end
		elseif type(value) == "number" then
			into[key] = (into[key] or 0) + value
		end
	end
end

function Comm.simulate(scenario, keep)
	scenario = scenario or "round"

	if not ns.Store.profile() then
		local card = ns.Image.testCard(32, 32)
		local pal8 = ns.Image.quantize(card, "pal8")
		if not pal8 then
			return false, "could not build a test image"
		end
		ns.Store.setProfile(pal8, "PhotoFinger harness plan text")
	end

	local profile = ns.Store.profile()
	local savedRequest = requests[SIM_ID]
	local savedResponse = responses[SIM_ID]
	local savedReceived = ns.Store.received[lower(SIM_PEER)]
	local savedStats = Comm.stats
	local savedBypass = limiter.bypass
	local savedTransport = Comm.transport
	local savedAllowed = Comm.allowed
	local savedSent = simSent
	local savedSums = recentSums

	Comm.stats = freshStats()
	recentSums = {}
	limiter.bypass = true
	simSent = {}
	Comm.transport = function(target, message)
		simSent[#simSent + 1] = message
		return true
	end
	Comm.allowed = function() return true end

	local ok, result = pcall(runScenario, scenario, profile)

	limiter.bypass = savedBypass
	Comm.transport = savedTransport
	Comm.allowed = savedAllowed
	simSent = savedSent
	requests[SIM_ID] = savedRequest
	responses[SIM_ID] = savedResponse

	if keep then
		mergeStats(savedStats, Comm.stats)
		Comm.stats = savedStats
		for sum, when in pairs(recentSums) do
			savedSums[sum] = when
		end
	else
		Comm.stats = savedStats
		ns.Store.received[lower(SIM_PEER)] = savedReceived
	end
	recentSums = savedSums

	if not ok then
		return false, tostring(result)
	end
	if result == true then
		return true
	end
	return false, tostring(result)
end

ns.RegisterCommand("inject", "run a protocol scenario on one account: " .. table.concat(Comm.scenarios, " ") .. " [keep]", function(input)
	local scenario, keep = input, false
	if input:sub(-5) == " keep" then
		scenario = strtrim(input:sub(1, -6))
		keep = true
	end
	if scenario == "" then
		scenario = "round"
	end

	local ok, detail = Comm.simulate(scenario, keep)
	if ok then
		ns.Util.Printf("inject %s passed%s.", scenario, keep and " (kept in memory)" or "")
	else
		ns.Util.Errorf("inject %s failed: %s", scenario, tostring(detail))
	end
end, true)

--------------------------------------------------------------------------------
-- checks

function Comm.selfTest(check)
	local savedTransport = Comm.transport
	local savedStats = Comm.stats
	local captured = {}

	Comm.stats = freshStats()
	Comm.transport = function(target, message, logged)
		captured[#captured + 1] = { target = target, message = message, logged = logged }
		return true
	end

	local frame = control("H", { "t=abcd1234", "w=32", "h=32", "fmt=pal8", "sum=deadbeef", "n=5", "len=368", "c=2", "p=1" })
	local opcode, fields = parseFrame(frame)
	check("comm/control frame opcode", opcode == "H", opcode)
	check("comm/control frame version", fields.v == "3", fields.v)
	check("comm/control frame id", fields.t == "abcd1234", fields.t)
	check("comm/control frame fmt", fields.fmt == "pal8", fields.fmt)
	check("comm/control frame sum", fields.sum == "deadbeef", fields.sum)
	check("comm/control frame len", tonumber(fields.len) == 368, fields.len)

	local payload = "\001\002hello"
	local data = buildData("abcd1234", 300, payload)
	local id, index, decodedPayload = parseData(data)
	check("comm/data frame id", id == "abcd1234", id)
	check("comm/data frame index", index == 300, index)
	check("comm/data frame payload", decodedPayload == payload, "payload mismatch")
	check("comm/data frame overhead is 11 bytes", #data - #payload == 11, #data - #payload)

	local noNul = true
	local widest
	for _, probeIndex in ipairs({ 1, 2, 255, 256, 257, 1023, 1024 }) do
		local probe = buildData("abcd1234", probeIndex, "x")
		if ns.Util.ContainsByte(probe, 0) then
			noNul = false
		end
		local roundTripped = select(2, parseData(probe))
		if roundTripped ~= probeIndex then
			widest = probeIndex .. " came back as " .. tostring(roundTripped)
		end
	end
	check("comm/data frames never contain NUL", noNul, "NUL in an index byte")
	check("comm/data index round trips", widest == nil, widest or "ok")

	local full = buildData("abcd1234", 1, string.rep("x", MAX_CHUNK))
	check("comm/a full chunk fits the message limit", #full <= MAX_MESSAGE, #full)

	captured = {}
	local accepted, why = emit("Someone", buildData("abcd1234", 1, string.rep("x", MAX_CHUNK + 20)))
	check("comm/oversized frame is refused locally", accepted == false, why or "accepted")
	check("comm/oversized frame never reaches the transport", #captured == 0, #captured .. " frames")

	captured = {}
	accepted, why = emit("Someone", "bad" .. string.char(0) .. "frame")
	check("comm/NUL frame is refused locally", accepted == false, why or "accepted")
	check("comm/NUL frame never reaches the transport", #captured == 0, #captured .. " frames")

	local bytes = string.rep("abcdefghij", 100)
	local pieces = splitBytes(bytes, MAX_CHUNK)
	check("comm/split count", #pieces == math.ceil(#bytes / MAX_CHUNK), #pieces)
	check("comm/split reassembles", table.concat(pieces, "") == bytes, "mismatch")

	local plan = string.rep("plan ", 100)
	local planParts = planPieces(plan)
	check("comm/plan reassembles", table.concat(planParts, "") == plan, "mismatch")
	local oversizedPieces = 0
	for i = 1, #planParts do
		if #planParts[i] > MAX_PLAN_PIECE then
			oversizedPieces = oversizedPieces + 1
		end
	end
	check("comm/plan pieces stay inside the message limit", oversizedPieces == 0, oversizedPieces .. " oversized pieces")
	check("comm/plan is capped at 512 characters", #table.concat(planPieces(string.rep("x", 900)), "") == MAX_PLAN, "wrong cap")

	-- a description somebody else typed: the ceiling is in **bytes** and the pieces travel in
	-- separate frames, so neither the cap nor a piece boundary may cut a code point in half, or
	-- the client prints a broken glyph
	local foreign = string.rep("caf\195\169 \208\152\208\156 \240\159\144\128 ", 60)
	local foreignPieces = planPieces(foreign)
	local foreignJoined = table.concat(foreignPieces, "")
	local brokenPieces, tooLong = 0, 0
	for _, piece in ipairs(foreignPieces) do
		if not ns.Util.utf8Clean(piece) then
			brokenPieces = brokenPieces + 1
		end
		if #piece > MAX_PLAN_PIECE then
			tooLong = tooLong + 1
		end
	end
	check("comm/a multi byte plan is capped on a code point boundary",
		#foreignJoined > 0 and #foreignJoined <= MAX_PLAN
		and ns.Util.utf8Clean(foreignJoined) == true, tostring(#foreignJoined))
	check("comm/no plan piece cuts a code point", brokenPieces == 0,
		brokenPieces .. " broken pieces")
	check("comm/no plan piece outruns the message limit", tooLong == 0, tooLong .. " oversized")
	local newlines = table.concat(planPieces("one\ntwo\tthree\r\nfour"), "")
	check("comm/a control byte in a description is sent as a space",
		newlines == "one two three  four", "|" .. newlines .. "|")
	local escaped = table.concat(planPieces(ns.Util.planEncode("one\ntwo\\three")), "")
	check("comm/an escaped newline survives as printable wire text",
		escaped == "one\\ntwo\\\\three", "|" .. escaped .. "|")
	check("comm/an escaped newline decodes for the viewer",
		ns.Util.planDecode(escaped) == "one\ntwo\\three", "|" .. ns.Util.planDecode(escaped) .. "|")
	check("comm/empty plan has no pieces", #planPieces("") == 0, "unexpected pieces")

	local wire = Comm.transferEstimate(ns.Image.testCard(32, 32), "one plan line")
	check("comm/transfer estimate counts data chunks",
		wire ~= nil and wire.chunks == math.ceil(wire.encoded / MAX_CHUNK), wire and wire.chunks or "no estimate")
	check("comm/transfer estimate counts control, data and plan messages",
		wire ~= nil and wire.messages == wire.chunks + wire.controls + wire.planPieces, wire and wire.messages or "no estimate")
	local emptyWire = Comm.transferEstimate(ns.Image.testCard(16, 16), "")
	check("comm/transfer estimate has no plan messages for an empty plan",
		emptyWire ~= nil and emptyWire.planPieces == 0, emptyWire and emptyWire.planPieces or "no estimate")

	local idA, idB = newId(), newId()
	check("comm/transfer ids differ", idA ~= idB, "same id")
	check("comm/transfer ids are the right length", #idA == ID_LEN, #idA)

	check("comm/guids are length checked", validGid(string.rep("A", GUID_LEN)) and not validGid(string.rep("A", GUID_LEN - 1)),
		"guid length accepted wrongly")
	check("comm/guids are alphabet checked", not validGid(string.rep(" ", GUID_LEN)), "space guid accepted")

	local retail = { RegionalUniqueNamesEnabled = function() return false end }
	check("comm/realm names are reduced on retail",
		shortName("Galmk-Stormrage", retail) == "Galmk", shortName("Galmk-Stormrage", retail))
	check("comm/bare names are left alone", shortName("Galmk") == "Galmk", shortName("Galmk"))

	local forever = { RegionalUniqueNamesEnabled = function() return true end }
	check("comm/forever request targets turn a typed hyphen into a space",
		ns.Util.playerTarget("Asha-Brightvale", forever) == "Asha Brightvale",
		tostring(ns.Util.playerTarget("Asha-Brightvale", forever)))
	check("comm/forever lookup names keep the surname",
		ns.Util.playerLookup("Asha-Brightvale", forever) == "Asha Brightvale",
		tostring(ns.Util.playerLookup("Asha-Brightvale", forever)))
	check("comm/forever unit names combine the surname",
		ns.Util.unitLookup("pfForever", {
			RegionalUniqueNamesEnabled = function() return true end,
			UnitNameUnmodified = function() return "Asha", "Brightvale" end,
		}) == "Asha Brightvale",
		tostring(ns.Util.unitLookup("pfForever", {
			RegionalUniqueNamesEnabled = function() return true end,
			UnitNameUnmodified = function() return "Asha", "Brightvale" end,
		})))

	local savedFriendList = _G.C_FriendList
	_G.C_FriendList = {
		GetFriendInfo = function() return nil end,
		GetNumFriends = function() return 4 end,
		GetFriendInfoByIndex = function(i)
			local list = {
				{ name = "galmk-stormrage" },
				{ name = "Asha Brightvale" },
				{ name = "Beth", secondName = "Brightvale" },
				{ name = "Cid", server = "Stormrage" },
			}
			return list[i]
		end,
	}
	check("comm/friend policy matches cross realm chat names",
		Comm.isFriend("Galmk-Stormrage", retail) == true, "cross realm friend missed")
	check("comm/friend policy matches short retail names",
		Comm.isFriend("Galmk", retail) == true, "short retail friend missed")
	check("comm/friend policy matches forever two-name friends",
		Comm.isFriend("Asha-Brightvale", forever) == true, "forever friend missed")
	check("comm/friend policy matches forever split name fields",
		Comm.isFriend("Beth-Brightvale", forever) == true, "split forever friend missed")
	check("comm/friend policy matches retail server fields",
		Comm.isFriend("Cid-Stormrage", retail) == true, "server field friend missed")
	check("comm/friend policy does not match strangers",
		Comm.isFriend("Someone", retail) == false, "stranger accepted")
	_G.C_FriendList = savedFriendList

	savedFriendList = _G.C_FriendList
	_G.C_FriendList = {
		GetFriendInfo = function() return nil end,
		GetNumFriends = function() return 0 end,
		GetFriendInfoByIndex = function() return nil end,
	}
	local savedBattleNet = _G.C_BattleNet
	_G.C_BattleNet = {
		GetFriendAccountInfo = function(i)
			local list = {
				{ gameAccountInfo = { name = "Doran Stormrage" } },
				{ gameAccounts = { { name = "Eli", realmName = "Stormrage" } } },
				{ accountName = "Fay#12345" },
			}
			return list[i]
		end,
	}
	check("comm/friend policy matches battle.net game names",
		Comm.isFriend("Doran Stormrage", retail) == true, "battle.net friend missed")
	check("comm/friend policy matches battle.net game account arrays",
		Comm.isFriend("Eli-Stormrage", retail) == true, "battle.net array friend missed")
	check("comm/friend policy matches battle.net account names without tags",
		Comm.isFriend("Fay", retail) == true, "battle.net account name missed")
	_G.C_BattleNet = savedBattleNet
	_G.C_FriendList = savedFriendList

	local combatCommand = ns.Commands.combat
	check("comm/the /pf combat command is registered",
		type(combatCommand) == "table" and type(combatCommand.handler) == "function",
		"missing")
	check("comm/the /pf combat command is not hidden behind advanced mode",
		combatCommand ~= nil and combatCommand.advanced == false, "it is development only")
	if combatCommand and combatCommand.handler then
		local savedCombatMode = ns.Store.setting("combatAnswerMode", Comm.COMBAT_MODE_DEFAULT)
		combatCommand.handler("answer")
		check("comm/the /pf combat command can choose answer",
			ns.Store.setting("combatAnswerMode", "") == "answer",
			tostring(ns.Store.setting("combatAnswerMode", "")))
		combatCommand.handler("busy")
		check("comm/the /pf combat command can choose busy",
			ns.Store.setting("combatAnswerMode", "") == "busy",
			tostring(ns.Store.setting("combatAnswerMode", "")))
		ns.Store.setSetting("combatAnswerMode", savedCombatMode)
	end

	local friendCommand = ns.Commands.friendcheck
	check("comm/the /pf friendcheck command is registered",
		type(friendCommand) == "table" and type(friendCommand.handler) == "function",
		"missing")
	check("comm/the /pf friendcheck command is development only",
		friendCommand ~= nil and friendCommand.advanced == true, "not development only")

	for _, scenario in ipairs(Comm.scenarios) do
		local ok, detail = Comm.simulate(scenario)
		check("comm/inject " .. scenario, ok, detail)
	end

	-- the same scenarios with a PhotoFinger already sitting in the received cache,
	-- which is what /pf inject round keep leaves behind
	local kept = Comm.simulate("round", true)
	check("comm/inject round keep", kept, "could not seed the cache")
	for _, scenario in ipairs(Comm.scenarios) do
		local ok, detail = Comm.simulate(scenario)
		check("comm/inject cached " .. scenario, ok, detail)
	end
	ns.Store.received[lower(SIM_PEER)] = nil

	Comm.transport = savedTransport
	Comm.stats = savedStats
end

ns.RegisterTests("comm", Comm.selfTest)
