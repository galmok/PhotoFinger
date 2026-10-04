local _, ns = ...

local Codec = {}
ns.Codec = Codec

local lib = LibStub:GetLibrary("LibCompress")

Codec.capability = lib.COMPRESS_CAPABILITY or 1
Codec.addonEncoder = lib:GetAddonEncodeTable()
Codec.loggedEncoder = lib:GetLoggedEncodeTable()

function Codec.Capability()
	return Codec.capability
end

-- capability is what the receiving peer was reported to understand, never "max" on the
-- wire. "max" is only correct when there is no peer at all, e.g. SavedVariables.
function Codec.Compress(data, capability, filter, level)
	return lib:Compress(data, capability or 1, filter, level)
end

function Codec.Decompress(data)
	return lib:Decompress(data)
end

local function transform(encoder, method, data)
	if not encoder then
		return nil, "no encoder for this channel"
	end
	if type(data) ~= "string" then
		return nil, "expected a string, got " .. type(data)
	end
	local ok, result = pcall(encoder[method], encoder, data)
	if not ok then
		return nil, tostring(result)
	end
	if type(result) ~= "string" then
		return nil, method .. " produced no result"
	end
	return result
end

function Codec.Encode(data)
	return transform(Codec.addonEncoder, "Encode", data)
end

function Codec.Decode(text)
	return transform(Codec.addonEncoder, "Decode", text)
end

function Codec.EncodeLogged(data)
	return transform(Codec.loggedEncoder, "Encode", data)
end

function Codec.DecodeLogged(text)
	return transform(Codec.loggedEncoder, "Decode", text)
end

function Codec.Checksum(data)
	return lib:fcs32String(data)
end

function Codec.ChecksumHex(data)
	return lib:fcs32Hex(data)
end

local CAPABILITIES = { 1, "max" }
local FILTERS = { "none", "sub", "rle", "auto" }

function Codec.SelfTest()
	local passed, failed = 0, 0
	local problems = {}

	local function check(name, ok, detail)
		if ok then
			passed = passed + 1
		else
			failed = failed + 1
			problems[#problems + 1] = string.format("%s: %s", name, tostring(detail or "no detail"))
		end
	end

	local samples = {
		{ "empty", "" },
		{ "onebyte", "\001" },
		{ "nul", "\000" },
		{ "flat4096", string.rep("\042", 4096) },
		{ "noise4096", ns.Util.Noise(4096, 7) },
		{ "text2400", string.rep("PhotoFinger ", 200) },
	}

	for _, sample in ipairs(samples) do
		for _, capability in ipairs(CAPABILITIES) do
			for _, filter in ipairs(FILTERS) do
				if capability ~= 1 or filter == "none" then
					local label = sample[1] .. "/cap" .. tostring(capability) .. "/" .. filter
					local compressed, err = Codec.Compress(sample[2], capability, filter)
					if not compressed then
						check(label, false, err)
					else
						local back, decodeError = Codec.Decompress(compressed)
						check(label, back == sample[2], decodeError or "round trip returned " .. tostring(back and #back or "nil"))
					end
				end
			end
		end
	end

	for _, sample in ipairs(samples) do
		local encoded, encodeError = Codec.Encode(sample[2])
		if not encoded then
			check("encode/" .. sample[1], false, encodeError)
		else
			check("encode/" .. sample[1] .. " has no NUL", not ns.Util.ContainsByte(encoded, 0), "NUL in the payload")
			local back, decodeError = Codec.Decode(encoded)
			check("decode/" .. sample[1], back == sample[2], decodeError or "round trip mismatch")
		end

		local logged, loggedError = Codec.EncodeLogged(sample[2])
		if not logged then
			check("logged/" .. sample[1], false, loggedError)
		else
			local printable, why = ns.Util.PrintableOnly(logged)
			check("logged/" .. sample[1] .. " is printable ASCII", printable, why)
			local back, decodeError = Codec.DecodeLogged(logged)
			check("logged/" .. sample[1] .. " round trip", back == sample[2], decodeError or "round trip mismatch")
		end
	end

	local payload = ns.Util.Noise(512, 99)

	local capabilityOne = Codec.Compress(payload, 1)
	if not capabilityOne then
		check("capability 1 compresses", false, "no result")
	else
		local codecId = bit.band(capabilityOne:byte(1), 63)
		check("capability 1 stays inside the pure Lua codecs", codecId >= 1 and codecId <= 3, "codec id " .. codecId)
	end

	local compressed = Codec.Compress(payload, "max", "auto")
	if not compressed then
		check("worst case noise compresses", false, "no result")
	else
		local encoded = Codec.Encode(compressed)
		local middle = math.floor(#encoded / 2)
		local corrupted = encoded:sub(1, middle - 1) .. "\002" .. encoded:sub(middle + 1)
		local decoded = Codec.Decode(corrupted)
		local okCall, back = pcall(Codec.Decompress, decoded)
		check("corrupt payload does not raise", okCall, back)
		if okCall then
			check("corrupt payload is detected", back == nil or back ~= payload, "corrupt data decoded to the original")
		end
	end

	local sum = Codec.Checksum(payload)
	check("checksum is a number", type(sum) == "number", type(sum))
	check("checksum is stable", Codec.Checksum(payload) == sum)
	check("checksum follows the payload", Codec.Checksum(payload .. "!") ~= sum)
	local hex = Codec.ChecksumHex(payload)
	check("checksum hex is eight characters", type(hex) == "string" and #hex == 8, tostring(hex))
	check("checksum hex matches the number", hex == string.format("%08x", sum), tostring(hex))

	check("capability floor is at least 1", Codec.capability >= 1, tostring(Codec.capability))

	return passed, failed, problems
end

ns.RegisterCommand("selftest", "run the codec selftest", function()
	local started = ns.Util.Now()
	local passed, failed, problems = Codec.SelfTest()
	for _, line in ipairs(problems) do
		ns.Util.Errorf("%s", line)
	end
	ns.Util.Printf("%d passed, %d failed in %d ms", passed, failed, math.floor(ns.Util.Now() - started))
end)
