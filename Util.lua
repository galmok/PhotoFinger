local _, ns = ...

local Util = {}
ns.Util = Util

local PREFIX = "|cff3399ffPhotoFinger|r "

function Util.Print(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. table.concat(parts, " "))
end

function Util.Printf(fmt, ...)
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. string.format(fmt, ...))
end

function Util.Errorf(fmt, ...)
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

function Util.PrintableOnly(bytes)
	for i = 1, #bytes do
		local value = bytes:byte(i)
		if value < 32 or value > 126 then
			return false, "byte " .. i .. " is " .. value
		end
	end
	return true
end

function Util.Now()
	if _G.debugprofilestop then
		return _G.debugprofilestop()
	end
	return GetTime() * 1000
end

-- GetTime() resets every session, so anything that outlives a reload needs server time
function Util.stamp()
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
