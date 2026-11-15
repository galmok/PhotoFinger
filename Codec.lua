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

local function rawCompress(data, capability, filter, level)
	local ok, compressed, compressError = pcall(lib.Compress, lib, data, capability or 1, filter, level)
	if not ok then
		return nil, tostring(compressed)
	end
	if not compressed then
		return nil, tostring(compressError or "no compressed data")
	end
	return compressed
end

local function rawDecompress(data)
	local ok, back, decompressError = pcall(lib.Decompress, lib, data)
	if not ok then
		return nil, tostring(back)
	end
	if type(back) ~= "string" then
		return nil, tostring(decompressError or back or "no decompressed data")
	end
	return back
end

-- a diagnostic route for the codec probe: this bypasses the safe round trip and hands back
-- exactly the candidate LibCompress selected for this capability and prefilter.
function Codec.CompressRaw(data, capability, filter, level)
	return rawCompress(data, capability, filter, level)
end

local function normalizeFilter(filter)
	if filter == nil or filter == false or filter == 0 then
		return "none"
	end
	return filter
end

local function compressionLabel(capability, filter)
	return tostring(capability) .. ":" .. tostring(normalizeFilter(filter))
end

local function alternativeCandidates(capability, filter)
	local originalId = compressionLabel(capability, filter)
	local list, seen = {}, {}

	local function add(capabilityChoice, filterChoice)
		local id = compressionLabel(capabilityChoice, filterChoice)
		if id ~= originalId and not seen[id] then
			seen[id] = true
			list[#list + 1] = { capability = capabilityChoice, filter = filterChoice }
		end
	end

	add(capability, "sub")
	add(capability, "rle")
	add(capability, "none")
	add(1, "none")
	add(1, "sub")
	add(1, "rle")
	return list
end

local function failureReason(reasons)
	local reason = table.concat(reasons, "; ")
	if #reason > 512 then
		reason = reason:sub(1, 512)
	end
	return "compression did not round trip: " .. reason
end

-- capability is what the receiving peer was reported to understand, never "max" on the
-- wire. "max" is only correct when there is no peer at all, e.g. SavedVariables.
--
-- On 12.1.5, C_EncodingUtil can produce a raw Deflate stream it cannot read back for this exact
-- editor payload. The direct probe proved base64 and the logged encoder are not the cause.
-- A candidate is only accepted when this client can decompress it back to the original bytes, so
-- a prefiltered Deflate candidate is preferred when raw Deflate is poisoned by the client API.
function Codec.Compress(data, capability, filter, level)
	local original, originalError = rawCompress(data, capability, filter, level)
	if original then
		local back, decompressError = rawDecompress(original)
		if back == data then
			return original
		end
		originalError = decompressError or (tostring(#back) .. " bytes out, wanted " ..
			tostring(#data) .. " bytes")
	end

	local reasons = { compressionLabel(capability, filter) .. ": " .. tostring(originalError) }
	local best, bestLength
	for _, candidate in ipairs(alternativeCandidates(capability, filter)) do
		local compressed, compressError = rawCompress(data, candidate.capability, candidate.filter, level)
		if not compressed then
			reasons[#reasons + 1] = compressionLabel(candidate.capability, candidate.filter) ..
				": " .. tostring(compressError)
		else
			local back, decompressError = rawDecompress(compressed)
			if back == data then
				if not bestLength or #compressed < bestLength then
					best, bestLength = compressed, #compressed
				end
			else
				reasons[#reasons + 1] = compressionLabel(candidate.capability, candidate.filter) ..
					": " .. tostring(decompressError or (tostring(#back) .. " bytes out, wanted " ..
						tostring(#data) .. " bytes"))
			end
		end
	end

	if best then
		return best
	end
	return nil, failureReason(reasons)
end

function Codec.Decompress(data)
	return rawDecompress(data)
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

--------------------------------------------------------------------------------
-- base64
--
-- A fourth alphabet, and deliberately not one of the three above. Those exist to get bytes
-- through a channel: the addon table escapes with \001, a control character, and the logged
-- table escapes every non printable byte, which costs up to 100% on binary data. Neither is a
-- format a person or another program is meant to hold: a browser page, a text file and a
-- paste box all want a small set of characters that survives a clipboard, a text editor and a
-- SavedVariables string unchanged. Base64 is that set, and it is the one a browser produces
-- with btoa and a command line produces with base64 or certutil -encode.
--
-- Pure arithmetic, no bit library: the client has one, but nothing else in the add-on needs it
-- and the local Lua is not the client's Lua.

local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_PAD = 61 -- "="
local B64_LIMIT = 65536 -- the same 64 KB ceiling Comm puts on a payload

local b64Value

local function charOf(index)
	return string.sub(B64_CHARS, index + 1, index + 1)
end

function Codec.ToBase64(data)
	if type(data) ~= "string" then
		return nil, "expected a string, got " .. type(data)
	end
	if #data > B64_LIMIT then
		return nil, "input is longer than " .. B64_LIMIT .. " bytes"
	end
	if #data == 0 then
		return ""
	end

	local out, n = {}, 0
	local i, len = 1, #data
	while i + 2 <= len do
		local a, b, c = string.byte(data, i, i + 2)
		local v = a * 65536 + b * 256 + c
		n = n + 1
		out[n] = charOf(math.floor(v / 262144)) .. charOf(math.floor(v / 4096) % 64)
			.. charOf(math.floor(v / 64) % 64) .. charOf(v % 64)
		i = i + 3
	end

	local left = len - i + 1
	if left == 1 then
		local a = string.byte(data, i)
		local v = a * 65536
		n = n + 1
		out[n] = charOf(math.floor(v / 262144)) .. charOf(math.floor(v / 4096) % 64) .. "=="
	elseif left == 2 then
		local a, b = string.byte(data, i, i + 1)
		local v = a * 65536 + b * 256
		n = n + 1
		out[n] = charOf(math.floor(v / 262144)) .. charOf(math.floor(v / 4096) % 64)
			.. charOf(math.floor(v / 64) % 64) .. "="
	end

	return table.concat(out)
end

function Codec.FromBase64(text, limit)
	if type(text) ~= "string" then
		return nil, "expected a string, got " .. type(text)
	end
	if b64Value == nil then
		b64Value = {}
		for i = 1, 64 do
			b64Value[string.byte(B64_CHARS, i)] = i - 1
		end
	end
	local ceiling = limit or B64_LIMIT

	-- whitespace is layout and carries no information: the page wraps lines and a text editor
	-- or a chat log may rewrap them at any width. No goto here: the client is Lua 5.1 and 5.1
	-- has no goto, while the local Lua happily accepts it.
	local values, count, pads = {}, 0, 0
	local padded = false
	for i = 1, #text do
		local byte = string.byte(text, i)
		local value = b64Value[byte]
		if value ~= nil then
			if padded then
				return nil, "base64 character after padding"
			end
			count = count + 1
			values[count] = value
		elseif byte == B64_PAD then
			padded = true
			pads = pads + 1
		elseif byte ~= 9 and byte ~= 10 and byte ~= 13 and byte ~= 32 then
			return nil, "byte " .. byte .. " is not a base64 character"
		end
	end

	if count % 4 == 1 then
		return nil, "base64 length is " .. count .. ", which cannot be a whole number of groups"
	end
	if pads > 2 then
		return nil, pads .. " padding characters, at most two are allowed"
	end
	if count + pads == 0 then
		return ""
	end
	if (count + pads) % 4 ~= 0 then
		return nil, "base64 is not a whole number of groups"
	end
	-- count * 6 bits, and the padding is only there to complete a group: the byte count comes
	-- from the value characters alone
	local produced = math.floor(count * 3 / 4)
	if produced > ceiling then
		return nil, "decoded length " .. produced .. " is longer than " .. ceiling .. " bytes"
	end

	local out, n = {}, 0
	for i = 1, count, 4 do
		local a = values[i]
		local b = values[i + 1] or 0
		local c = values[i + 2] or 0
		local d = values[i + 3] or 0
		local v = a * 262144 + b * 4096 + c * 64 + d
		n = n + 1
		out[n] = string.char(math.floor(v / 65536))
		if n < produced then
			n = n + 1
			out[n] = string.char(math.floor(v / 256) % 256)
		end
		if n < produced then
			n = n + 1
			out[n] = string.char(v % 256)
		end
	end

	return table.concat(out)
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

	-- RFC 4648 vectors: an implementation of base64 that disagrees with the rest of the world
	-- is only noticed when somebody else's tool cannot read our file
	local vectors = {
		{ "", "" },
		{ "f", "Zg==" },
		{ "fo", "Zm8=" },
		{ "foo", "Zm9v" },
		{ "foob", "Zm9vYg==" },
		{ "fooba", "Zm9vYmE=" },
		{ "foobar", "Zm9vYmFy" },
		{ "\000\001\002", "AAEC" },
		{ "\255\254\253", "//79" },
	}
	for _, vector in ipairs(vectors) do
		local encoded, encodeError = Codec.ToBase64(vector[1])
		check("codec/base64 encodes " .. string.format("%q", vector[1]),
			encoded == vector[2], tostring(encoded or encodeError))
		local back, decodeError = Codec.FromBase64(vector[2])
		check("codec/base64 decodes " .. string.format("%q", vector[2]),
			back == vector[1], tostring(back or decodeError))
	end

	local B64_ALLOWED = {}
	for i = 1, #("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=") do
		B64_ALLOWED[string.byte("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=", i)] = true
	end
	local function onlyBase64(text)
		for i = 1, #text do
			if not B64_ALLOWED[string.byte(text, i)] then
				return false, "byte " .. string.byte(text, i) .. " at " .. i
			end
		end
		return true
	end

	for _, sample in ipairs(samples) do
		local encoded, encodeError = Codec.ToBase64(sample[2])
		if not encoded then
			check("codec/base64/" .. sample[1], false, encodeError)
		else
			local clean, why = onlyBase64(encoded)
			check("codec/base64/" .. sample[1] .. " stays inside the alphabet", clean, why)
			check("codec/base64/" .. sample[1] .. " is a whole number of groups",
				#encoded % 4 == 0, tostring(#encoded))
			local back, decodeError = Codec.FromBase64(encoded)
			check("codec/base64/" .. sample[1] .. " round trip", back == sample[2],
				tostring(back and #back or decodeError))
			local rewrapped = encoded:gsub("(.{17})", "%1\n")
			local unwrapped, wrapError = Codec.FromBase64(rewrapped)
			check("codec/base64/" .. sample[1] .. " survives a rewrapped copy",
				unwrapped == sample[2], tostring(unwrapped and #unwrapped or wrapError))
		end
	end

	check("codec/base64 refuses a character outside the alphabet",
		(Codec.FromBase64("YQ=b")) == nil, "decoded it")
	check("codec/base64 refuses text that cannot be a whole group",
		(Codec.FromBase64("YQA")) == nil, "decoded it")
	check("codec/base64 refuses padding in the middle",
		(Codec.FromBase64("Y=9v")) == nil, "decoded it")
	check("codec/base64 needs no padding to be believed", Codec.FromBase64("YQ==") == "a",
		"refused valid padding")
	check("codec/base64 refuses too much padding",
		Codec.FromBase64("Zm8===") == nil, "accepted it")
	check("codec/base64 refuses more than the ceiling",
		(Codec.FromBase64(string.rep("AAAA", 16385), 4096)) == nil, "decoded it")
	check("codec/base64 encodes nothing into nothing", Codec.ToBase64("") == "", "not empty")
	check("codec/base64 refuses a number", (Codec.ToBase64(42)) == nil, "encoded it")

	local probe = Codec.probeText()
	check("codec/the codec probe builds a stage report",
		type(probe) == "string" and probe:find("raw decompress directly", 1, true) ~= nil,
		tostring(probe))
end

local CODEC_NAMES = {
	[1] = "store", [2] = "LZW", [3] = "Huffman",
	[4] = "Deflate", [5] = "Zlib", [6] = "Gzip",
}

local function lowSix(value)
	return value - math.floor(value / 64) * 64
end

local function headerName(data)
	local header = data and string.byte(data, 1, 1) or 0
	local codec = lowSix(header)
	return header, codec, CODEC_NAMES[codec] or "unknown"
end

local function firstNul(data)
	if type(data) ~= "string" then
		return "not a string"
	end
	local where = data:find(string.char(0), 1, true)
	return where or "none"
end

local function roundTripText(original, back, errorText)
	if back == original then
		return "same bytes"
	end
	if back == nil then
		return "nil: " .. tostring(errorText or "no result")
	end
	return "wrong: got " .. tostring(#back) .. " bytes, wanted " .. tostring(#original)
end

function Codec.probeText()
	local lines = {}
	local function line(format, ...)
		lines[#lines + 1] = string.format(format, ...)
	end

	line("PhotoFinger codec probe, client %s", GetBuildInfo())
	line("library capability %s, zlib codecs %s", tostring(Codec.capability),
		tostring(lib.HAS_ZLIB_CODECS or false))

	if not ns.Image then
		line("ns.Image is not loaded, so the exact editor payload cannot be built")
		return table.concat(lines, "\n")
	end

	local card = ns.Image.new(32, 32, "pal8")
	if not card then
		line("Image.new failed")
		return table.concat(lines, "\n")
	end

	local palette = {}
	for index = 1, 32 do
		palette[index] = { (index * 8) % 256, (255 - index * 4) % 256, (index * 12) % 256 }
	end
	local paletteOk, paletteWhy = ns.Image.setPalette(card, palette)
	local indexOk, indexWhy = ns.Image.setIndex(card, 133, 7)
	line("probe card: palette %s (%s), painted index %s (%s)",
		tostring(paletteOk), tostring(paletteWhy), tostring(indexOk), tostring(indexWhy))

	local tidy, tidyWhy = ns.Image.defragment(card)
	if not tidy then
		line("defragment failed: %s", tostring(tidyWhy))
		return table.concat(lines, "\n")
	end

	local bytes, serializeWhy = ns.Image.serialize(tidy)
	if not bytes then
		line("serialize failed: %s", tostring(serializeWhy))
		return table.concat(lines, "\n")
	end

	line("image: %s sum %s", ns.Image.describe(tidy), ns.Image.checksumHex(tidy))
	line("serialized canonical bytes: %d, first NUL at %s", #bytes, tostring(firstNul(bytes)))

	local artifacts = { bytes = bytes, tidy = tidy }
	line("")
	line("manual variables are set by /pf codecprobe or /pf codecvars:")
	line("  PhotoFingerProbe.bytes")
	line("  PhotoFingerProbe.max_none, PhotoFingerProbe.max_sub, PhotoFingerProbe.max_rle")
	line("  payload after header: PhotoFingerProbe.max_none:sub(2)")

	local probes = {
		{ "cap1 none", 1, "none" },
		{ "max none", "max", "none" },
		{ "max sub", "max", "sub" },
		{ "max rle", "max", "rle" },
		{ "max auto", "max", "auto" },
	}

	for _, probe in ipairs(probes) do
		local label, capability, filter = probe[1], probe[2], probe[3]
		line("")
		line("probe %s", label)

		local raw, rawWhy = Codec.CompressRaw(bytes, capability, filter)
		if not raw then
			line("raw compress failed: %s", tostring(rawWhy))
		else
			local key = label:gsub(" ", "_")
			local payload = raw:sub(2)
			artifacts[key] = raw
			artifacts[key .. "_payload"] = payload
			artifacts[key .. "_base64"] = Codec.ToBase64(payload) or "encode failed"

			local header, codec, codecName = headerName(raw)
			line("raw LibCompress: length %d, header %d, codec %d (%s), first NUL in payload %s",
				#raw, header, codec, codecName, tostring(firstNul(payload)))
			line("payload base64: %s", tostring(artifacts[key .. "_base64"]))

			local directBack, directWhy = rawDecompress(raw)
			line("raw decompress directly: %s", roundTripText(bytes, directBack, directWhy))

			local b64, b64Why = Codec.ToBase64(raw)
			if not b64 then
				line("base64 encode failed: %s", tostring(b64Why))
			else
				local b64Back, b64BackWhy = Codec.FromBase64(b64)
				if b64Back == raw then
					local afterBase64, afterBase64Why = rawDecompress(b64Back)
					line("base64 stage: encoded %d characters, decoded back to the raw bytes, decompress %s",
						#b64, roundTripText(bytes, afterBase64, afterBase64Why))
				else
					line("base64 stage: encoded %d characters, but FromBase64 did not return the raw bytes: %s",
						#b64, roundTripText(raw, b64Back, b64BackWhy))
				end
			end

			local logged, loggedWhy = Codec.EncodeLogged(raw)
			if not logged then
				line("logged encode failed: %s", tostring(loggedWhy))
			else
				local loggedBack, loggedBackWhy = Codec.DecodeLogged(logged)
				if loggedBack == raw then
					local afterLogged, afterLoggedWhy = rawDecompress(loggedBack)
					line("logged stage: encoded %d characters, decoded back to the raw bytes, decompress %s",
						#logged, roundTripText(bytes, afterLogged, afterLoggedWhy))
				else
					line("logged stage: encoded %d characters, but DecodeLogged did not return the raw bytes: %s",
						#logged, roundTripText(raw, loggedBack, loggedBackWhy))
				end
			end

			local safe, safeWhy = Codec.Compress(bytes, capability, filter)
			if not safe then
				line("safe wrapper failed: %s", tostring(safeWhy))
			else
				local safeHeader, safeCodec, safeCodecName = headerName(safe)
				local safeBack, safeWhy2 = rawDecompress(safe)
				line("safe wrapper: length %d, header %d, codec %d (%s), decompress %s",
					#safe, safeHeader, safeCodec, safeCodecName,
					roundTripText(bytes, safeBack, safeWhy2))
			end
		end
	end

	return table.concat(lines, "\n"), artifacts
end

ns.RegisterCommand("codecprobe",
	"probe the failing editor payload through LibCompress, base64 and logged encoding",
	function()
		local text, artifacts = Codec.probeText()
		if artifacts then
			_G.PhotoFingerProbe = artifacts
		end
		if ns.Report then
			local shown, why = ns.Report.open(text)
			if not shown then
				ns.Util.Errorf("the report window failed: %s", tostring(why))
				ns.Util.Print(text)
			end
		else
			ns.Util.Print(text)
		end
	end, true)

ns.RegisterCommand("codecvars",
	"store the codecprobe payload and raw Deflate candidates in PhotoFingerProbe",
	function()
		local text, artifacts = Codec.probeText()
		if not artifacts then
			ns.Util.Errorf("codec probe built no variables: %s", text)
			return
		end
		_G.PhotoFingerProbe = artifacts
		ns.Util.Printf("PhotoFingerProbe: %d original bytes, none %d, sub %d, rle %d bytes",
			#artifacts.bytes,
			#(artifacts.max_none_payload or ""),
			#(artifacts.max_sub_payload or ""),
			#(artifacts.max_rle_payload or ""))
		ns.Util.Printf("PhotoFingerProbe.max_none_base64: %s",
			tostring(artifacts.max_none_base64 or "nil"))
		ns.Util.Printf("PhotoFingerProbe.max_rle_base64: %s",
			tostring(artifacts.max_rle_base64 or "nil"))
	end, true)

ns.RegisterTests("codec", Codec.selfTest)
