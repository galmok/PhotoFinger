local _, ns = ...

local Image = {}
ns.Image = Image

Image.MIN_DIM = 1
Image.MAX_DIM = 64
Image.TRANSPARENT = 0

local FORMAT_CODE = { rgb24 = 1, pal8 = 2, pal4 = 3 }
local FORMAT_NAME = { [1] = "rgb24", [2] = "pal8", [3] = "pal4" }
local MAX_COLORS = { [2] = 255, [3] = 15 }

local function colorKey(r, g, b)
	return r * 65536 + g * 256 + b
end

function Image.formats()
	local names = {}
	for _, name in pairs(FORMAT_NAME) do
		names[#names + 1] = name
	end
	table.sort(names)
	return names
end

function Image.expectedPixelBytes(w, h, code)
	local count = w * h
	if code == 3 then
		return math.ceil(count / 2)
	end
	return count * (code == 1 and 3 or 1)
end

function Image.new(w, h, fmt)
	local code = FORMAT_CODE[fmt]
	if not code then
		return nil, "unknown format " .. tostring(fmt)
	end
	if type(w) ~= "number" or type(h) ~= "number" then
		return nil, "dimensions must be numbers"
	end
	w, h = math.floor(w), math.floor(h)
	if w < Image.MIN_DIM or w > Image.MAX_DIM or h < Image.MIN_DIM or h > Image.MAX_DIM then
		return nil, "dimensions must be between " .. Image.MIN_DIM .. " and " .. Image.MAX_DIM
	end

	local count = w * h
	if code == 1 then
		return { w = w, h = h, fmt = fmt, pixels = string.rep("\000\000\000", count), palette = nil }
	elseif code == 2 then
		return { w = w, h = h, fmt = fmt, pixels = string.rep("\000", count), palette = "" }
	end
	return { w = w, h = h, fmt = fmt, pixels = string.rep("\000", math.ceil(count / 2)), palette = "" }
end

function Image.copy(img)
	return { w = img.w, h = img.h, fmt = img.fmt, pixels = img.pixels, palette = img.palette }
end

function Image.pixelCount(img)
	return img.w * img.h
end

function Image.paletteSize(img)
	if not img.palette then
		return 0
	end
	return math.floor(#img.palette / 3)
end

function Image.paletteColor(img, index)
	if not img.palette or index < 1 or index > Image.paletteSize(img) then
		return nil
	end
	local offset = (index - 1) * 3
	return string.byte(img.palette, offset + 1, offset + 3)
end

function Image.indexAt(img, i)
	if img.fmt == "pal8" then
		return string.byte(img.pixels, i)
	end
	local byte = string.byte(img.pixels, math.floor((i - 1) / 2) + 1)
	if (i - 1) % 2 == 0 then
		return math.floor(byte / 16)
	end
	return byte % 16
end

-- returns nil for a transparent pixel
function Image.colorAt(img, i)
	if img.fmt == "rgb24" then
		local offset = (i - 1) * 3
		return string.byte(img.pixels, offset + 1, offset + 3)
	end
	local index = Image.indexAt(img, i)
	if index == Image.TRANSPARENT then
		return nil
	end
	return Image.paletteColor(img, index)
end

function Image.setPixel(img, i, r, g, b)
	if img.fmt ~= "rgb24" then
		return nil, "use setIndex for a paletted image"
	end
	local offset = (i - 1) * 3
	img.pixels = img.pixels:sub(1, offset)
		.. string.char(math.floor(r), math.floor(g), math.floor(b))
		.. img.pixels:sub(offset + 4)
	return true
end

function Image.setIndex(img, i, index)
	if img.fmt == "rgb24" then
		return nil, "use setPixel for a truecolour image"
	end
	if index < 0 or index > MAX_COLORS[FORMAT_CODE[img.fmt]] then
		return nil, "index " .. index .. " is out of range for " .. img.fmt
	end
	if index > Image.paletteSize(img) then
		return nil, "index " .. index .. " is outside the current palette"
	end
	if img.fmt == "pal8" then
		img.pixels = img.pixels:sub(1, i - 1) .. string.char(index) .. img.pixels:sub(i + 1)
		return true
	end

	local byteIndex = math.floor((i - 1) / 2) + 1
	local byte = string.byte(img.pixels, byteIndex)
	if (i - 1) % 2 == 0 then
		byte = index * 16 + (byte % 16)
	else
		byte = math.floor(byte / 16) * 16 + index
	end
	img.pixels = img.pixels:sub(1, byteIndex - 1) .. string.char(byte) .. img.pixels:sub(byteIndex + 1)
	return true
end

-- colors is a table of {r, g, b} or a packed string of triples
function Image.setPalette(img, colors)
	local code = FORMAT_CODE[img.fmt]
	if not code or code == 1 then
		return nil, "a truecolour image has no palette"
	end

	local packed
	if type(colors) == "string" then
		packed = colors
	else
		local out = {}
		for i = 1, #colors do
			local entry = colors[i]
			out[#out + 1] = string.char(math.floor(entry[1]), math.floor(entry[2]), math.floor(entry[3]))
		end
		packed = table.concat(out)
	end

	if #packed % 3 ~= 0 then
		return nil, "palette is not a multiple of three"
	end
	if math.floor(#packed / 3) > MAX_COLORS[code] then
		return nil, "too many palette entries for " .. img.fmt
	end
	img.palette = packed
	return true
end

function Image.validate(img)
	if type(img) ~= "table" then
		return nil, "not an image"
	end
	local code = FORMAT_CODE[img.fmt]
	if not code then
		return nil, "unknown format " .. tostring(img.fmt)
	end
	if type(img.w) ~= "number" or type(img.h) ~= "number"
		or img.w < Image.MIN_DIM or img.w > Image.MAX_DIM
		or img.h < Image.MIN_DIM or img.h > Image.MAX_DIM then
		return nil, "bad dimensions"
	end
	if type(img.pixels) ~= "string" or #img.pixels ~= Image.expectedPixelBytes(img.w, img.h, code) then
		return nil, "pixel data does not match the dimensions"
	end

	if code == 1 then
		if img.palette then
			return nil, "a truecolour image must not carry a palette"
		end
		return img
	end

	if type(img.palette) ~= "string" or #img.palette % 3 ~= 0 then
		return nil, "bad palette"
	end
	local size = Image.paletteSize(img)
	if size > MAX_COLORS[code] then
		return nil, "too many palette entries"
	end
	local total = img.w * img.h
	for i = 1, total do
		if Image.indexAt(img, i) > size then
			return nil, "pixel " .. i .. " points past the palette"
		end
	end
	return img
end

function Image.serialize(img)
	local validated, validateError = Image.validate(img)
	if not validated then
		return nil, validateError
	end
	local code = FORMAT_CODE[img.fmt]
	if code == 1 then
		return string.char(code, img.w, img.h) .. img.pixels
	end
	return string.char(code, img.w, img.h, Image.paletteSize(img)) .. img.palette .. img.pixels
end

function Image.deserialize(bytes)
	if type(bytes) ~= "string" or #bytes < 3 then
		return nil, "image is too short"
	end
	local code, w, h = string.byte(bytes, 1, 3)
	local fmt = FORMAT_NAME[code]
	if not fmt then
		return nil, "unknown format code " .. tostring(code)
	end
	if w < Image.MIN_DIM or w > Image.MAX_DIM or h < Image.MIN_DIM or h > Image.MAX_DIM then
		return nil, "dimensions out of range"
	end

	local palette, offset
	if code == 1 then
		palette, offset = nil, 4
	else
		if #bytes < 4 then
			return nil, "image is too short"
		end
		local colors = string.byte(bytes, 4)
		if colors > MAX_COLORS[code] then
			return nil, "too many palette entries"
		end
		offset = 5 + colors * 3
		if #bytes < offset then
			return nil, "palette is truncated"
		end
		palette = string.sub(bytes, 5, offset - 1)
	end

	local needed = Image.expectedPixelBytes(w, h, code)
	if #bytes ~= offset + needed - 1 then
		return nil, "pixel data length does not match the header"
	end

	return Image.validate({ w = w, h = h, fmt = fmt, pixels = string.sub(bytes, offset), palette = palette })
end

local function channelValue(color, channel)
	return channel == 1 and color[1] or (channel == 2 and color[2] or color[3])
end

-- total order with the split channel first, so the palette never depends on
-- traversal order or on table.sort stability
local function compareForSplit(channel)
	return function(a, b)
		for step = 0, 2 do
			local wrapped = channel + step
			if wrapped > 3 then
				wrapped = wrapped - 3
			end
			local x, y = channelValue(a, wrapped), channelValue(b, wrapped)
			if x ~= y then
				return x < y
			end
		end
		return a[4] > b[4]
	end
end

local function widestChannel(box)
	local bestChannel, bestRange = nil, 0
	for channel = 1, 3 do
		local low, high = 255, 0
		for i = 1, #box do
			local value = channelValue(box[i], channel)
			if value < low then low = value end
			if value > high then high = value end
		end
		if high - low > bestRange then
			bestChannel, bestRange = channel, high - low
		end
	end
	return bestChannel, bestRange
end

local function medianCut(colors, limit)
	local boxes = { colors }
	while #boxes < limit do
		local target, targetChannel, targetRange = nil, nil, 0
		for i = 1, #boxes do
			local channel, range = widestChannel(boxes[i])
			if channel and range > targetRange then
				target, targetChannel, targetRange = boxes[i], channel, range
			end
		end
		if not target then
			break
		end

		table.sort(target, compareForSplit(targetChannel))
		local total = 0
		for i = 1, #target do
			total = total + target[i][4]
		end
		local seen, split = 0, #target
		for i = 1, #target do
			seen = seen + target[i][4]
			if seen * 2 >= total then
				split = i
				break
			end
		end
		-- a dominant colour can drag the median onto the last entry, which would leave
		-- the right half empty and stall the split loop
		if split >= #target then
			split = #target - 1
		end

		local left, right = {}, {}
		for i = 1, split do
			left[#left + 1] = target[i]
		end
		for i = split + 1, #target do
			right[#right + 1] = target[i]
		end
		if #right == 0 then
			break
		end
		for i = 1, #boxes do
			if boxes[i] == target then
				boxes[i] = left
				table.insert(boxes, right)
				break
			end
		end
	end

	local palette = {}
	for i = 1, #boxes do
		local box = boxes[i]
		local total, r, g, b = 0, 0, 0, 0
		for j = 1, #box do
			local color = box[j]
			total = total + color[4]
			r = r + color[1] * color[4]
			g = g + color[2] * color[4]
			b = b + color[3] * color[4]
		end
		if total > 0 then
			palette[#palette + 1] = {
				math.floor(r / total + 0.5),
				math.floor(g / total + 0.5),
				math.floor(b / total + 0.5),
			}
		end
	end
	return palette
end

local function nearestIndex(palette, r, g, b)
	local best, bestDistance = 1, nil
	for i = 1, #palette do
		local entry = palette[i]
		local dr, dg, db = entry[1] - r, entry[2] - g, entry[3] - b
		local distance = dr * dr + dg * dg + db * db
		if not bestDistance or distance < bestDistance then
			best, bestDistance = i, distance
		end
	end
	return best
end

function Image.quantize(img, fmt)
	local validated, validateError = Image.validate(img)
	if not validated then
		return nil, validateError
	end
	local code = FORMAT_CODE[fmt]
	if not code then
		return nil, "unknown format " .. tostring(fmt)
	end
	if fmt == img.fmt then
		return Image.copy(img)
	end

	local total = img.w * img.h
	local unique, keyed = {}, {}
	for i = 1, total do
		local r, g, b = Image.colorAt(img, i)
		if r then
			local key = colorKey(r, g, b)
			local entry = keyed[key]
			if not entry then
				entry = { r, g, b, 0 }
				keyed[key] = entry
				unique[#unique + 1] = entry
			end
			entry[4] = entry[4] + 1
		end
	end

	local palette = medianCut(unique, MAX_COLORS[code])
	if #palette == 0 then
		return { w = img.w, h = img.h, fmt = fmt, pixels = string.rep("\000", Image.expectedPixelBytes(img.w, img.h, code)), palette = "" }
	end

	-- only palette entries a pixel actually lands on are kept, and their order is
	-- the order the unique colours were first seen, which is deterministic
	local paletteOut, entryIndex, wireFor = {}, {}, {}
	for i = 1, #unique do
		local color = unique[i]
		local entry = palette[nearestIndex(palette, color[1], color[2], color[3])]
		local entryKey = colorKey(entry[1], entry[2], entry[3])
		local wire = entryIndex[entryKey]
		if not wire then
			paletteOut[#paletteOut + 1] = entry
			wire = #paletteOut
			entryIndex[entryKey] = wire
		end
		wireFor[colorKey(color[1], color[2], color[3])] = wire
	end

	local paletteBytes = {}
	for i = 1, #paletteOut do
		local entry = paletteOut[i]
		paletteBytes[#paletteBytes + 1] = string.char(entry[1], entry[2], entry[3])
	end

	local out = {}
	if code == 2 then
		for i = 1, total do
			local r, g, b = Image.colorAt(img, i)
			out[i] = string.char(r and wireFor[colorKey(r, g, b)] or Image.TRANSPARENT)
		end
	else
		local bytes = math.ceil(total / 2)
		for index = 1, bytes do
			local high, low = 0, 0
			local first = index * 2 - 1
			local second = index * 2
			local r, g, b = Image.colorAt(img, first)
			if r then high = wireFor[colorKey(r, g, b)] end
			if second <= total then
				r, g, b = Image.colorAt(img, second)
				if r then low = wireFor[colorKey(r, g, b)] end
			end
			out[index] = string.char(high * 16 + low)
		end
	end

	return Image.validate({
		w = img.w, h = img.h, fmt = fmt,
		pixels = table.concat(out),
		palette = table.concat(paletteBytes),
	})
end

function Image.serialized(img)
	local validated, validateError = Image.validate(img)
	if not validated then
		return nil, validateError
	end
	return Image.serialize(img)
end

function Image.checksum(img)
	local serialized, serializeError = Image.serialized(img)
	if not serialized then
		return nil, serializeError
	end
	return ns.Codec.Checksum(serialized)
end

function Image.checksumHex(img)
	local serialized, serializeError = Image.serialized(img)
	if not serialized then
		return nil, serializeError
	end
	return ns.Codec.ChecksumHex(serialized)
end

function Image.describe(img)
	return string.format("%dx%d %s", img.w, img.h, img.fmt)
end

-- deterministic artwork, so the editor estimate and the selftest are reproducible
function Image.testCard(w, h)
	local img, err = Image.new(w, h, "rgb24")
	if not img then
		return nil, err
	end
	local bytes = {}
	local n = 0
	for y = 0, h - 1 do
		for x = 0, w - 1 do
			local r, g, b
			if x == 0 or y == 0 or x == w - 1 or y == h - 1 then
				r, g, b = 255, 255, 255
			elseif x == y then
				r, g, b = 0, 0, 0
			elseif (x + y) % 8 == 0 then
				r, g, b = 20, 40, 120
			elseif x * 3 < w then
				r, g, b = 200, 60, 60
			elseif x * 3 < w * 2 then
				r, g, b = 60, 180, 60
			else
				r, g, b = 60, 60, 190
			end
			n = n + 1
			bytes[n] = string.char(r, g, b)
		end
	end
	img.pixels = table.concat(bytes)
	return img
end

local TEST_PALETTE = {
	{ 255, 255, 255 }, { 0, 0, 0 }, { 200, 60, 60 }, { 60, 180, 60 },
	{ 60, 60, 190 }, { 20, 40, 120 }, { 250, 220, 40 }, { 120, 30, 140 },
}

function Image.selfTest(check)
	for _, fmt in ipairs(Image.formats()) do
		local img, err = Image.new(4, 3, fmt)
		check("image/new " .. fmt, img ~= nil, err)
		if img then
			check("image/new " .. fmt .. " pixel length",
				#img.pixels == Image.expectedPixelBytes(4, 3, FORMAT_CODE[fmt]),
				#img.pixels .. " bytes")
			local serialized, serializeError = Image.serialize(img)
			check("image/serialize " .. fmt, serialized ~= nil, serializeError)
			if serialized then
				local back, deserializeError = Image.deserialize(serialized)
				check("image/deserialize " .. fmt, back ~= nil, deserializeError)
				if back then
					check("image/round trip " .. fmt, Image.serialize(back) == serialized, "bytes differ")
				end
			end
		end
	end

	check("image/rejects zero width", Image.new(0, 1, "rgb24") == nil, "accepted")
	check("image/rejects an oversized width", Image.new(Image.MAX_DIM + 1, 1, "rgb24") == nil, "accepted")
	check("image/rejects an unknown format", Image.new(1, 1, "rgb96") == nil, "accepted")

	for _, fmt in ipairs(Image.formats()) do
		local one = Image.new(1, 1, fmt)
		if one and one.palette then
			Image.setPalette(one, { { 10, 20, 30 } })
			Image.setIndex(one, 1, 1)
		elseif one and fmt == "rgb24" then
			Image.setPixel(one, 1, 10, 20, 30)
		end
		local serialized = one and Image.serialize(one)
		local back = serialized and Image.deserialize(serialized)
		check("image/1x1 " .. fmt, back ~= nil and Image.serialize(back) == serialized, "round trip failed")
	end

	local truecolour = Image.new(4, 1, "rgb24")
	Image.setPixel(truecolour, 1, 1, 2, 3)
	Image.setPixel(truecolour, 4, 250, 251, 252)
	check("image/setPixel keeps the first pixel",
		select(1, Image.colorAt(truecolour, 1)) == 1, "wrong red")
	check("image/setPixel keeps the last pixel",
		select(3, Image.colorAt(truecolour, 4)) == 252, "wrong blue")

	local eightBit = Image.new(4, 1, "pal8")
	Image.setPalette(eightBit, TEST_PALETTE)
	for index = 1, #TEST_PALETTE do
		Image.setIndex(eightBit, index, index)
	end
	local eightBitOk = true
	for index = 1, #TEST_PALETTE do
		if Image.indexAt(eightBit, index) ~= index then
			eightBitOk = false
		end
	end
	check("image/pal8 index round trip", eightBitOk, "index mismatch")
	check("image/pal8 rejects an out of range index",
		Image.setIndex(eightBit, 1, #TEST_PALETTE + 1) == nil, "accepted")

	local fourBit = Image.new(4, 1, "pal4")
	local fifteen = {}
	for index = 1, 15 do
		fifteen[index] = { index * 10, index * 15, index * 5 }
	end
	Image.setPalette(fourBit, fifteen)
	local fourBitOk = true
	for index = 1, 4 do
		Image.setIndex(fourBit, index, 16 - index)
	end
	for index = 1, 4 do
		if Image.indexAt(fourBit, index) ~= 16 - index then
			fourBitOk = false
		end
	end
	check("image/pal4 nibble round trip", fourBitOk, "nibble mismatch")
	check("image/pal4 rejects index 16", Image.setIndex(fourBit, 1, 16) == nil, "accepted")

	local odd = Image.new(3, 1, "pal4")
	Image.setPalette(odd, { { 255, 0, 0 }, { 0, 255, 0 }, { 0, 0, 255 } })
	Image.setIndex(odd, 1, 1)
	Image.setIndex(odd, 2, 2)
	Image.setIndex(odd, 3, 3)
	check("image/pal4 pads the trailing nibble with transparent",
		string.byte(odd.pixels, 2) % 16 == Image.TRANSPARENT, string.byte(odd.pixels, 2))

	local transparent = Image.new(2, 1, "pal8")
	Image.setPalette(transparent, { { 9, 9, 9 } })
	Image.setIndex(transparent, 1, Image.TRANSPARENT)
	Image.setIndex(transparent, 2, 1)
	check("image/transparent pixel has no colour", Image.colorAt(transparent, 1) == nil, "returned a colour")
	check("image/opaque pixel keeps its colour", Image.colorAt(transparent, 2) == 9, "wrong red")

	local dangling = { w = 1, h = 1, fmt = "pal8", pixels = "\004", palette = "\001\002\003" }
	check("image/validate rejects an index past the palette", Image.validate(dangling) == nil, "accepted")

	check("image/deserialize rejects a bad format code", Image.deserialize("\009\001\001") == nil, "accepted")
	check("image/deserialize rejects a short header", Image.deserialize("\001\001") == nil, "accepted")
	check("image/deserialize rejects oversized dimensions", Image.deserialize("\001\065\001") == nil, "accepted")
	check("image/deserialize rejects a length mismatch",
		Image.deserialize(string.char(1, 2, 2) .. "\000\000\000") == nil, "accepted")
	check("image/deserialize rejects an oversized palette",
		Image.deserialize(string.char(3, 1, 1, 16) .. string.rep("\000", 48) .. "\000") == nil, "accepted")
	check("image/deserialize rejects a truncated palette",
		Image.deserialize(string.char(2, 1, 1, 4) .. "\000\000") == nil, "accepted")

	local card = Image.testCard(16, 16)
	check("image/testCard is deterministic",
		Image.serialize(card) == Image.serialize(Image.testCard(16, 16)), "bytes differ")

	local pal8, pal8Error = Image.quantize(card, "pal8")
	check("image/quantize to pal8", pal8 ~= nil, pal8Error)
	if pal8 then
		check("image/pal8 palette is pruned to the colours in use",
			Image.paletteSize(pal8) == 6, Image.paletteSize(pal8))
		check("image/pal8 quantize is deterministic",
			Image.serialize(pal8) == Image.serialize(Image.quantize(card, "pal8")), "bytes differ")
		local reserialized = Image.serialize(pal8)
		local back = Image.deserialize(reserialized)
		check("image/pal8 survives a round trip", back ~= nil and Image.serialize(back) == reserialized, "round trip failed")
	end

	local pal4, pal4Error = Image.quantize(card, "pal4")
	check("image/quantize to pal4", pal4 ~= nil, pal4Error)
	if pal4 then
		check("image/pal4 palette stays within 15", Image.paletteSize(pal4) <= 15, Image.paletteSize(pal4))
		local reserialized = Image.serialize(pal4)
		local back = Image.deserialize(reserialized)
		check("image/pal4 survives a round trip", back ~= nil and Image.serialize(back) == reserialized, "round trip failed")
	end

	local mixed = Image.new(4, 1, "pal8")
	Image.setPalette(mixed, { { 250, 10, 10 }, { 10, 250, 10 }, { 10, 10, 250 } })
	Image.setIndex(mixed, 1, Image.TRANSPARENT)
	Image.setIndex(mixed, 2, 1)
	Image.setIndex(mixed, 3, Image.TRANSPARENT)
	Image.setIndex(mixed, 4, 3)
	local down, downError = Image.quantize(mixed, "pal4")
	check("image/pal8 downgrades to pal4", down ~= nil, downError)
	if down then
		check("image/quantize keeps transparent pixels transparent",
			Image.indexAt(down, 1) == Image.TRANSPARENT and Image.indexAt(down, 3) == Image.TRANSPARENT,
			"transparency lost")
		check("image/quantize keeps opaque pixels opaque",
			Image.indexAt(down, 2) ~= Image.TRANSPARENT and Image.indexAt(down, 4) ~= Image.TRANSPARENT,
			"pixel lost")
	end

	check("image/quantize to the same format is a copy",
		Image.serialize(Image.quantize(card, "rgb24")) == Image.serialize(card), "bytes differ")

	local flat = Image.new(32, 32, "rgb24")
	flat.pixels = string.rep("\010\020\030", 32 * 32)
	local flatPal8 = Image.quantize(flat, "pal8")
	check("image/flat image gets a single colour palette",
		flatPal8 ~= nil and Image.paletteSize(flatPal8) == 1,
		flatPal8 and Image.paletteSize(flatPal8) or "quantize failed")

	local noise = Image.new(32, 32, "rgb24")
	noise.pixels = ns.Util.Noise(32 * 32 * 3, 4242)
	local noiseSerialized = Image.serialize(noise)
	check("image/noise round trip", Image.serialize(Image.deserialize(noiseSerialized)) == noiseSerialized, "bytes differ")
	local noisePal4 = Image.quantize(noise, "pal4")
	check("image/noise quantizes to pal4", noisePal4 ~= nil, "quantize failed")
	if noisePal4 then
		check("image/noise pal4 stays inside the palette", Image.validate(noisePal4) ~= nil, "invalid image")
	end

	local allTransparent = Image.new(4, 4, "pal4")
	local emptyPal4 = Image.quantize(allTransparent, "pal4")
	check("image/fully transparent image quantizes", emptyPal4 ~= nil, "quantize failed")
	if emptyPal4 then
		check("image/fully transparent image stays transparent",
			Image.indexAt(emptyPal4, 7) == Image.TRANSPARENT, "not transparent")
	end

	check("image/checksum is stable", Image.checksum(card) == Image.checksum(Image.testCard(16, 16)))
	local other = Image.copy(card)
	Image.setPixel(other, 1, 1, 1, 1)
	check("image/checksum follows the pixels", Image.checksum(card) ~= Image.checksum(other), "same sum")
	check("image/checksum hex is eight characters", #Image.checksumHex(card) == 8, Image.checksumHex(card))

	local flatSerialized = Image.serialize(flat)
	local flatCompressed = ns.Codec.Compress(flatSerialized, "max", "auto")
	check("image/flat payload compresses",
		flatCompressed ~= nil and #flatCompressed < #flatSerialized / 4,
		flatCompressed and (#flatCompressed .. " of " .. #flatSerialized) or "compress failed")

	check("image/describe formats the header", Image.describe(card) == "16x16 rgb24", Image.describe(card))
end

ns.RegisterTests("image", Image.selfTest)
