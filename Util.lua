local _, ns = ...

local Util = {}
ns.Util = Util

local PREFIX = "|cff3399ffPhotoFinger|r "

function Util.Print(...)
	if ns.selfTesting then
		return
	end
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. table.concat(parts, " "))
end

function Util.Printf(fmt, ...)
	if ns.selfTesting then
		return
	end
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. string.format(fmt, ...))
end

function Util.Errorf(fmt, ...)
	if ns.selfTesting then
		return
	end
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. "|cffff4422" .. string.format(fmt, ...) .. "|r")
end

function Util.Split(text, sep)
	sep = sep or " "
	local out = {}
	local pos = 1
	while true do
		local found = string.find(text, sep, pos, true)
		if not found then
			out[#out + 1] = string.sub(text, pos)
			break
		end
		out[#out + 1] = string.sub(text, pos, found - 1)
		pos = found + #sep
	end
	return out
end

function Util.Hex(bytes)
	local out = {}
	for i = 1, #bytes do
		out[i] = string.format("%02x", bytes:byte(i))
	end
	return table.concat(out)
end

function Util.Unhex(hex)
	if #hex % 2 ~= 0 then
		return nil, "hex string has an odd length"
	end
	local out = {}
	local n = 0
	for i = 1, #hex, 2 do
		local value = tonumber(hex:sub(i, i + 1), 16)
		if not value then
			return nil, "not a hex pair at offset " .. i
		end
		n = n + 1
		out[n] = string.char(value)
	end
	return table.concat(out)
end

-- deterministic filler for the selftest, so a failure can be reproduced
function Util.Noise(count, seed)
	local state = seed or 1
	local out = {}
	for i = 1, count do
		state = (state * 16807) % 2147483647
		out[i] = string.char(state % 256)
	end
	return table.concat(out)
end

function Util.ContainsByte(bytes, wanted)
	for i = 1, #bytes do
		if bytes:byte(i) == wanted then
			return true
		end
	end
	return false
end

Util.GUID_LEN = 16

local GUID_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local guidSeeded = false
local guidState
local guidState2

local function safeFloor(value)
	if type(value) ~= "number" then
		return 0
	end
	if math.floor then
		return math.floor(value)
	end
	return value
end

local function guidSeed()
	local seed = 0
	if _G.GetTime then
		local ok, now = pcall(_G.GetTime)
		if ok then
			seed = seed + safeFloor((now or 0) * 1000)
		end
	end
	if _G.time then
		local ok, now = pcall(_G.time)
		if ok then
			seed = seed + safeFloor(now)
		end
	end
	if _G.debugprofilestop then
		local ok, now = pcall(_G.debugprofilestop)
		if ok then
			seed = seed + safeFloor(now)
		end
	end
	seed = seed % 2147483647
	return seed
end

local function seedGuid()
	if guidSeeded then
		return
	end
	guidSeeded = true

	local seed = guidSeed()
	if _G.math and type(_G.math.randomseed) == "function" then
		pcall(_G.math.randomseed, seed)
	end

	guidState = seed
	guidState2 = (seed + 12345) % 2147483647
end

local function guidNext()
	seedGuid()
	guidState = (guidState * 1103515245 + 12345) % 2147483647
	guidState2 = (guidState2 * 69069 + 7) % 2147483647
	return guidState + guidState2
end

local function guidRandom(max)
	if _G.math and _G.math.random then
		local ok, value = pcall(_G.math.random, 1, max)
		if ok then
			value = safeFloor(value)
			if value >= 1 and value <= max then
				return value
			end
		end
	end

	local value = safeFloor(guidNext() % max) + 1
	if value < 1 or value > max then
		return 1
	end
	return value
end

function Util.NewGuid(length)
	seedGuid()

	length = length or Util.GUID_LEN
	local out = {}
	for i = 1, length do
		local pick = guidRandom(#GUID_ALPHABET)
		out[i] = GUID_ALPHABET:sub(pick, pick)
	end
	return table.concat(out)
end

function Util.IsGuid(value, length)
	length = length or Util.GUID_LEN
	if type(value) ~= "string" or #value ~= length then
		return false
	end
	for i = 1, length do
		if string.find(GUID_ALPHABET, value:sub(i, i), 1, true) == nil then
			return false
		end
	end
	return true
end

function Util.PrintableOnly(bytes)
	for i = 1, #bytes do
		local value = bytes:byte(i)
		if value < 32 or value > 126 then
			return false, "byte " .. i .. " is " .. value
		end
	end
	return true
end

-- The description travels as UTF-8 and the protocol caps it in **bytes**, so a cut that lands
-- inside a code point makes the client print a broken glyph. Decimal constants throughout: hex
-- escapes do not exist in the client's Lua.
local function codePointBytes(byte)
	if byte < 128 then
		return 1
	end
	if byte < 192 then
		-- a stray continuation byte: count it as whole, so a cut never moves backwards
		return 1
	end
	if byte < 224 then
		return 2
	end
	if byte < 240 then
		return 3
	end
	return 4
end

-- the longest prefix that is at most limit bytes and never cuts a code point
function Util.utf8Cut(bytes, limit)
	if type(bytes) ~= "string" or type(limit) ~= "number" or limit < 0 then
		return ""
	end
	local at = 1
	while at <= #bytes do
		local width = codePointBytes(bytes:byte(at))
		if at + width - 1 > limit then
			break
		end
		at = at + width
	end
	return bytes:sub(1, at - 1)
end

-- pieces of at most piece bytes, each one whole code points, so every frame carries text the
-- client can print on its own
function Util.utf8Split(bytes, piece)
	local out = {}
	if type(bytes) ~= "string" or bytes == "" then
		return out
	end
	if type(piece) ~= "number" or piece < 1 then
		piece = 1
	end
	local start, at = 1, 1
	while at <= #bytes do
		local width = codePointBytes(bytes:byte(at))
		if at + width - start > piece then
			out[#out + 1] = bytes:sub(start, at - 1)
			start = at
		end
		at = at + width
	end
	out[#out + 1] = bytes:sub(start)
	return out
end

-- true when every code point in bytes is complete: the check on both ends of a cut or a split
function Util.utf8Clean(bytes)
	if type(bytes) ~= "string" then
		return false, "not a string"
	end
	local at = 1
	while at <= #bytes do
		local byte = bytes:byte(at)
		local width = codePointBytes(byte)
		if byte >= 128 and byte < 192 then
			return false, "byte " .. at .. " starts a continuation sequence"
		end
		if at + width - 1 > #bytes then
			return false, "byte " .. at .. " starts a code point that is cut off"
		end
		for i = 2, width do
			local follow = bytes:byte(at + i - 1)
			if follow < 128 or follow >= 192 then
				return false, "byte " .. (at + i - 1) .. " is not a continuation byte"
			end
		end
		at = at + width
	end
	return true
end

-- one printable line: control bytes (newline and tab among them) become spaces, and the byte
-- ceiling is honoured on a code point boundary. Plan text now carries newlines as escapes, but
-- the channel itself still cannot see a raw control byte, and older records may still hold one.
function Util.oneLine(text, limit)
	local bytes = tostring(text or "")
	local out = {}
	for i = 1, #bytes do
		local value = bytes:byte(i)
		if value < 32 or value == 127 then
			out[i] = " "
		else
			out[i] = bytes:sub(i, i)
		end
	end
	local line = table.concat(out)
	if type(limit) == "number" then
		line = Util.utf8Cut(line, limit)
	end
	return line
end

local PLAN_ESCAPES = {
	["\\"] = "\\\\",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}

local PLAN_UNESCAPES = {
	["\\"] = "\\",
	["n"] = "\n",
	["r"] = "\r",
	["t"] = "\t",
}

-- the plan travels as one printable line on the wire, so a user visible newline becomes a two
-- byte escape and a literal backslash becomes two backslashes. Other control bytes stay spaces:
-- the wire is printable, and a tab or NUL in somebody's clipboard text is not a feature.
function Util.planEncode(text, limit)
	local bytes = tostring(text or "")
	local out, at = {}, 1
	local used = 0
	while at <= #bytes do
		local width = codePointBytes(bytes:byte(at))
		local raw = bytes:sub(at, at + width - 1)
		local value = bytes:byte(at)
		local piece = PLAN_ESCAPES[raw]
		if not piece then
			if value < 32 or value == 127 then
				piece = " "
			else
				piece = raw
			end
		end
		if type(limit) == "number" and used + #piece > limit then
			break
		end
		out[#out + 1] = piece
		used = used + #piece
		at = at + width
	end
	return table.concat(out)
end

-- the inverse of planEncode. A trailing or unknown backslash is left alone rather than dropped,
-- because malformed input should be visible instead of silently changing the user's words.
function Util.planDecode(text)
	local bytes = tostring(text or "")
	local out, at = {}, 1
	while at <= #bytes do
		local byte = bytes:byte(at)
		local width = codePointBytes(byte)
		local raw = bytes:sub(at, at + width - 1)
		if raw == "\\" and at < #bytes then
			local following = bytes:sub(at + 1, at + 1)
			if PLAN_UNESCAPES[following] then
				out[#out + 1] = PLAN_UNESCAPES[following]
				at = at + 2
			else
				out[#out + 1] = raw
				at = at + 1
			end
		else
			out[#out + 1] = raw
			at = at + width
		end
	end
	return table.concat(out)
end

function Util.planLineCount(text)
	local decoded = Util.planDecode(text)
	if decoded == "" then
		return 1
	end
	local count = 1
	for i = 1, #decoded do
		if decoded:byte(i) == 10 then
			count = count + 1
		end
	end
	return count
end

local function regionalUniqueNames(api)
	local check = (api or _G).RegionalUniqueNamesEnabled
	return type(check) == "function" and check() == true
end

function Util.regionalUniqueNames(api)
	return regionalUniqueNames(api)
end

local function untilDash(name)
	local dash = string.find(name, "-", 1, true)
	if dash then
		return string.sub(name, 1, dash - 1)
	end
	return name
end

local function trimmed(name)
	local trim = _G.strtrim
	if type(trim) ~= "function" then
		return name
	end
	return trim(name)
end

-- The string handed to SendChatMessage/ChatThrottleLib as the whisper target. Retail keeps
-- realm suffixes alone, because a hyphen is how cross-realm targets are addressed. WoW Forever
-- has regional two-name characters, where Blizzard expects the two names as one target with a
-- space; a user typed hyphen is normalized to that space.
function Util.playerTarget(name, api)
	if type(name) ~= "string" then
		return nil
	end

	local target = trimmed(name)
	if target == "" then
		return nil
	end

	if regionalUniqueNames(api) then
		local dash = string.find(target, "-", 1, true)
		if dash then
			target = string.sub(target, 1, dash - 1) .. " " .. string.sub(target, dash + 1)
		end
		target = trimmed(string.gsub(target, "%s+", " "))
		if target == "" then
			return nil
		end
	end

	return target
end

-- The name used for storage and menu lookup. It is deliberately not always the whisper target:
-- retail realm suffixes are reduced here so the same character is one stored card, while Forever
-- full two-name characters keep both names.
function Util.playerLookup(name, api)
	if type(name) ~= "string" then
		return nil
	end

	if regionalUniqueNames(api) then
		return Util.playerTarget(name, api)
	end

	local display = trimmed(untilDash(name))
	if display == "" then
		return nil
	end
	return display
end

-- Friendly/unit lookup. `UnitName` answers the short retail name, while Forever exposes the
-- second name through `UnitNameUnmodified` (and usually the unit functions as a pair). Use the
-- fuller API when it exists rather than pretending a Forever surname is a realm.
function Util.unitLookup(unit, api)
	api = api or _G
	if type(unit) ~= "string" or unit == "" then
		return nil
	end

	local getName = api.UnitNameUnmodified
	if type(getName) ~= "function" then
		getName = api.UnitName
	end
	if type(getName) ~= "function" then
		return nil
	end

	local first, second = getName(unit)
	if type(first) ~= "string" or first == "" then
		return nil
	end

	if regionalUniqueNames(api) then
		if type(second) == "string" and second ~= "" then
			first = first .. " " .. second
		end
		return Util.playerTarget(first, api)
	end

	return Util.playerLookup(first, api)
end

function Util.Now()
	if _G.debugprofilestop then
		return _G.debugprofilestop()
	end
	return GetTime() * 1000
end

-- GetTime() resets every session, so anything that outlives a reload needs wall time. Prefer the
-- realm clock when present; it is the only clock the add-on has that two clients should agree on.
function Util.stamp()
	if _G.GetServerTime then
		local ok, server = pcall(_G.GetServerTime)
		if ok and type(server) == "number" and server > 0 then
			return math.floor(server)
		end
	end
	if _G.time then
		return math.floor(_G.time())
	end
	return math.floor(GetTime())
end

function Util.formatStamp(stamp)
	if type(stamp) ~= "number" or stamp <= 0 then
		return "unknown"
	end
	if not _G.date then
		return tostring(stamp)
	end
	local ok, text = pcall(_G.date, "%Y-%m-%d %H:%M", stamp)
	if not ok or type(text) ~= "string" then
		return tostring(stamp)
	end
	return text
end

function Util.Bytes(count)
	if count < 1024 then
		return string.format("%d B", count)
	end
	return string.format("%.1f KiB", count / 1024)
end

Util.CONVERTER_URL = "https://galmok.github.io/PhotoFinger/"

local function optionalCall(widget, method, ...)
	if type(widget) ~= "table" or type(widget[method]) ~= "function" then
		return false
	end
	return pcall(widget[method], widget, ...)
end

local function optionalScript(widget, name, handler)
	return optionalCall(widget, "SetScript", name, handler)
end

local function newURLLabel(parent, opts, url)
	if type(parent.CreateFontString) ~= "function" then
		return nil
	end

	local ok, label = pcall(parent.CreateFontString, parent, nil, "OVERLAY")
	if not ok or type(label) ~= "table" then
		return nil
	end

	local font = _G[opts.font1 or "GameFontHighlightSmall"]
		or _G[opts.font2 or "GameFontHighlight"]
		or _G[opts.font3 or "GameFontNormal"]
	if font then
		optionalCall(label, "SetFontObject", font)
	end
	optionalCall(label, "SetPoint", "TOPLEFT", opts.anchorParent or parent, "TOPLEFT",
		opts.labelX or 0, opts.labelY or 0)
	optionalCall(label, "SetText", opts.labelText or ("Web converter for " .. url))
	optionalCall(label, "Show")
	return label
end

local function newURLEditBox(parent, opts)
	local ok, editBox = pcall(CreateFrame, "EditBox", nil, parent, opts.template or "InputBoxTemplate")
	if not ok or type(editBox) ~= "table" then
		ok, editBox = pcall(CreateFrame, "EditBox", nil, parent)
	end
	if not ok or type(editBox) ~= "table" then
		return nil
	end
	optionalCall(editBox, "Show")
	return editBox
end

function Util.createURLBox(parent, url, opts)
	url = url or Util.CONVERTER_URL
	if type(parent) ~= "table" or type(url) ~= "string" or url == "" then
		return nil, nil
	end
	opts = opts or {}

	local label = newURLLabel(parent, opts, url)
	local editBox = newURLEditBox(parent, opts)
	if not editBox then
		return label, nil
	end

	optionalCall(editBox, "SetSize", opts.width or 320, opts.height or 20)
	local font = _G[opts.font1 or "GameFontHighlightSmall"]
		or _G[opts.font2 or "GameFontHighlight"]
		or _G[opts.font3 or "GameFontNormal"]
	if font then
		optionalCall(editBox, "SetFontObject", font)
	end
	if label then
		optionalCall(editBox, "SetPoint", "TOPLEFT", label, "BOTTOMLEFT", opts.boxX or 0,
			opts.boxY or -4)
	else
		optionalCall(editBox, "SetPoint", "TOPLEFT", opts.anchorParent or parent, "TOPLEFT",
			opts.labelX or 0, (opts.labelY or 0) - 18)
	end
	optionalCall(editBox, "SetAutoFocus", false)
	optionalCall(editBox, "SetText", url)
	optionalCall(editBox, "SetCursorPosition", 0)

	optionalScript(editBox, "OnEditFocusGained", function(self)
		optionalCall(self, "HighlightText")
	end)
	optionalScript(editBox, "OnMouseUp", function(self)
		optionalCall(self, "HighlightText")
	end)
	optionalScript(editBox, "OnTextChanged", function(self, userInput)
		if userInput then
			optionalCall(self, "SetText", url)
			optionalCall(self, "SetCursorPosition", 0)
			optionalCall(self, "HighlightText")
		end
	end)
	optionalScript(editBox, "OnEscapePressed", function(self)
		optionalCall(self, "ClearFocus")
	end)
	optionalScript(editBox, "OnEnterPressed", function(self)
		optionalCall(self, "ClearFocus")
	end)

	return label, editBox
end
