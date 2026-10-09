-- Minimal WoW API surface so Core, Util and Codec can be loaded under plain Lua.
-- The in game /pf selftest run is still the one that covers C_EncodingUtil,
-- ChatThrottleLib and the real widget behaviour.

unpack = table.unpack
loadstring = load
strmatch = string.match
strsplit = function(sep, s, limit)
	local out, pos = {}, 1
	while true do
		local found = string.find(s, sep, pos, true)
		if not found then
			out[#out + 1] = string.sub(s, pos)
			break
		end
		out[#out + 1] = string.sub(s, pos, found - 1)
		pos = found + #sep
	end
	return unpack(out)
end
strtrim = function(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end
sort = table.sort
tinsert = table.insert
tremove = table.remove
wipe = function(t) for k in pairs(t) do t[k] = nil end end

UIParent = {}
SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(self, text) print(text) end }
C_ChatInfo = { RegisterAddonMessagePrefix = function(prefix) return true end }

-- the harness has no roster and no timer: policy is overridden by the inject
-- scenarios, and timeouts are exercised in game
C_Timer = { After = function(delay, callback) end, NewTicker = function(delay, callback) end }
C_FriendList = { GetFriendInfo = function(name) return nil end }
function IsInRaid() return false end
function IsInParty() return false end
function IsInGuild() return false end
function GetNumGroupMembers() return 0 end
function GetNumGuildMembers() return 0 end
function GetGuildRosterInfo(index) return nil end
function UnitName(unitId) return nil end

-- Lua 5.1 reads patterns as C strings and truncates them at an embedded NUL, while
-- modern Lua does not. Emulate the old behaviour so pattern bugs fail here too.
do
	local function truncate(pattern, plain)
		if type(pattern) == "string" and not plain then
			local cut = pattern:find("\000", 1, true)
			if cut then
				return pattern:sub(1, cut - 1)
			end
		end
		return pattern
	end

	local find, match, gmatch, gsub = string.find, string.match, string.gmatch, string.gsub
	string.find = function(s, pattern, init, plain) return find(s, truncate(pattern, plain), init, plain) end
	string.match = function(s, pattern) return match(s, truncate(pattern)) end
	string.gmatch = function(s, pattern) return gmatch(s, truncate(pattern)) end
	string.gsub = function(s, pattern, repl, count) return gsub(s, truncate(pattern), repl, count) end
end

-- WoW's 32 bit bit library
do
	local MASK = 0xFFFFFFFF
	bit = {
		band   = function(a, b) return a & b end,
		bor    = function(a, b) return a | b end,
		bxor   = function(a, b) return a ~ b end,
		bnot   = function(a) return (~a) & MASK end,
		lshift = function(a, n) return (a << n) & MASK end,
		rshift = function(a, n) return (a & MASK) >> n end,
	}
end

local widgetMethods = {
	RegisterEvent = true, UnregisterEvent = true, RegisterAllEvents = true,
	SetScript = true, Show = true, Hide = true, IsShown = true,
}

local function newWidget()
	return setmetatable({}, {
		__index = function(self, key)
			if not widgetMethods[key] then return nil end
			if key == "SetScript" then
				return function(_, script, handler) rawset(self, script, handler) end
			end
			return function() end
		end,
	})
end

function CreateFrame(frameType, name, parent, template)
	return newWidget()
end

function GetTime() return os.clock() end
function GetBuildInfo() return "12.1.0", 120100, "Release", "2026-10-04", 43000 end
function debugprofilestop() return os.clock() * 1000 end
time = os.time
date = os.date
