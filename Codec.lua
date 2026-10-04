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

function Codec.selfTest(check)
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
					local label = "codec/" .. sample[1] .. "/cap" .. tostring(capability) .. "/" .. filter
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
			check("codec/encode/" .. sample[1], false, encodeError)
		else
			check("codec/encode/" .. sample[1] .. " has no NUL", not ns.Util.ContainsByte(encoded, 0), "NUL in the payload")
			local back, decodeError = Codec.Decode(encoded)
			check("codec/decode/" .. sample[1], back == sample[2], decodeError or "round trip mismatch")
		end

		local logged, loggedError = Codec.EncodeLogged(sample[2])
		if not logged then
			check("codec/logged/" .. sample[1], false, loggedError)
		else
			local printable, why = ns.Util.PrintableOnly(logged)
			check("codec/logged/" .. sample[1] .. " is printable ASCII", printable, why)
			local back, decodeError = Codec.DecodeLogged(logged)
			check("codec/logged/" .. sample[1] .. " round trip", back == sample[2], decodeError or "round trip mismatch")
		end
	end

	local payload = ns.Util.Noise(512, 99)

	local capabilityOne = Codec.Compress(payload, 1)
	if not capabilityOne then
		check("codec/capability 1 compresses", false, "no result")
	else
		local codecId = bit.band(capabilityOne:byte(1), 63)
		check("codec/capability 1 stays inside the pure Lua codecs", codecId >= 1 and codecId <= 3, "codec id " .. codecId)
	end

	local compressed = Codec.Compress(payload, "max", "auto")
	if not compressed then
		check("codec/worst case noise compresses", false, "no result")
	else
		local encoded = Codec.Encode(compressed)
		local middle = math.floor(#encoded / 2)
		local corrupted = encoded:sub(1, middle - 1) .. "\002" .. encoded:sub(middle + 1)
		local decoded = Codec.Decode(corrupted)
		local okCall, back = pcall(Codec.Decompress, decoded)
		check("codec/corrupt payload does not raise", okCall, back)
		if okCall then
			check("codec/corrupt payload is detected", back == nil or back ~= payload, "corrupt data decoded to the original")
		end
	end

	local sum = Codec.Checksum(payload)
	check("codec/checksum is a number", type(sum) == "number", type(sum))
	check("codec/checksum is stable", Codec.Checksum(payload) == sum)
	check("codec/checksum follows the payload", Codec.Checksum(payload .. "!") ~= sum)
	local hex = Codec.ChecksumHex(payload)
	check("codec/checksum hex is eight characters", type(hex) == "string" and #hex == 8, tostring(hex))
	check("codec/checksum hex matches the number", hex == string.format("%08x", sum), tostring(hex))

	check("codec/capability floor is at least 1", Codec.capability >= 1, tostring(Codec.capability))
end

ns.RegisterTests("codec", Codec.selfTest)
