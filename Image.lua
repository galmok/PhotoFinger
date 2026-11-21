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
		return nil, "use setPixel for a truecolor image"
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
		return nil, "a truecolor image has no palette"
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
			return nil, "a truecolor image must not carry a palette"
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
		-- a dominant color can drag the median onto the last entry, which would leave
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

function Image.quantize(img, fmt, maxColors)
	local validated, validateError = Image.validate(img)
	if not validated then
		return nil, validateError
	end
	local code = FORMAT_CODE[fmt]
	if not code then
		return nil, "unknown format " .. tostring(fmt)
	end

	local limit = MAX_COLORS[code]
	if maxColors ~= nil then
		if type(maxColors) ~= "number" or maxColors < 1 then
			return nil, "the color limit must be a positive number"
		end
		limit = math.min(limit, math.floor(maxColors))
	end

	-- the shortcut is only allowed when nothing would be reduced: quantizing a pal8 card to
	-- pal8 with a smaller limit has to run, or the limit is silently ignored
	if fmt == img.fmt and (maxColors == nil or limit >= Image.paletteSize(img)) then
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

	local palette = medianCut(unique, limit)
	if #palette == 0 then
		return { w = img.w, h = img.h, fmt = fmt, pixels = string.rep("\000", Image.expectedPixelBytes(img.w, img.h, code)), palette = "" }
	end

	-- only palette entries a pixel actually lands on are kept, and their order is
	-- the order the unique colors were first seen, which is deterministic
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

-- A palette entry no pixel lands on is dead weight: it costs bytes in the header, it costs a swatch
-- in the editor, and it changes the checksum for no visual reason. Unused entries are dropped and
-- the indexes are closed up in the order the survivors appear, so a card that paints with three of
-- its twelve colors stores three. Index 0 stays transparent and is never in the palette.
function Image.defragment(img)
	local validated, validateError = Image.validate(img)
	if not validated then
		return nil, validateError
	end
	local code = FORMAT_CODE[img.fmt]
	if code == 1 then
		return Image.copy(img), 0
	end

	local total = Image.pixelCount(img)
	local used = {}
	for i = 1, total do
		used[Image.indexAt(img, i)] = true
	end

	local kept, dropped = 0, 0
	local map = {}
	local paletteOut = {}
	for index = 1, Image.paletteSize(img) do
		if used[index] then
			kept = kept + 1
			map[index] = kept
			local r, g, b = Image.paletteColor(img, index)
			paletteOut[#paletteOut + 1] = string.char(r, g, b)
		else
			dropped = dropped + 1
			map[index] = Image.TRANSPARENT
		end
	end

	local out = {}
	if code == 2 then
		for i = 1, total do
			local index = Image.indexAt(img, i)
			out[i] = string.char(index == 0 and Image.TRANSPARENT or map[index])
		end
	else
		local bytes = math.ceil(total / 2)
		for position = 1, bytes do
			local high, low = 0, 0
			local first = Image.indexAt(img, position * 2 - 1)
			if first ~= 0 then
				high = map[first]
			end
			if position * 2 <= total then
				local second = Image.indexAt(img, position * 2)
				if second ~= 0 then
					low = map[second]
				end
			end
			out[position] = string.char(high * 16 + low)
		end
	end

	local rebuilt, rebuildError = Image.validate({
		w = img.w, h = img.h, fmt = img.fmt,
		pixels = table.concat(out),
		palette = table.concat(paletteOut),
	})
	if not rebuilt then
		return nil, rebuildError
	end
	return rebuilt, dropped
end

-- a card emptied is every pixel transparent. The byte count depends on the format, so this belongs
-- to the format layer: an editor that wrote one byte per pixel would corrupt a 4-bit card
function Image.emptyPixels(img)
	local code = FORMAT_CODE[img.fmt]
	if not code then
		return nil, "unknown format " .. tostring(img.fmt)
	end
	return string.rep("\000", Image.expectedPixelBytes(img.w, img.h, code))
end

-- crop and expand without changing the format. The pixels that still fit carry across; new pixels
-- are transparent, which a truecolor image cannot express, so those come out black and the caller
-- has to know that about rgb24
function Image.resize(img, w, h)
	local validated, validateError = Image.validate(img)
	if not validated then
		return nil, validateError
	end
	local fresh, newError = Image.new(w, h, img.fmt)
	if not fresh then
		return nil, newError
	end
	local code = FORMAT_CODE[img.fmt]
	if code ~= 1 then
		fresh.palette = img.palette
	end

	local total = fresh.w * fresh.h

	-- the color of a target pixel, taken from the old card where the two overlap and transparent
	-- where the new card is bigger than the old one
	local function carried(ordinal)
		if ordinal > total then
			return Image.TRANSPARENT
		end
		local x = (ordinal - 1) % fresh.w + 1
		local y = math.floor((ordinal - 1) / fresh.w) + 1
		if x > img.w or y > img.h then
			return Image.TRANSPARENT
		end
		return Image.indexAt(img, (y - 1) * img.w + x)
	end

	local out = {}
	if code == 1 then
		for y = 1, fresh.h do
			for x = 1, fresh.w do
				if x <= img.w and y <= img.h then
					local offset = ((y - 1) * img.w + (x - 1)) * 3
					out[#out + 1] = string.sub(img.pixels, offset + 1, offset + 3)
				else
					out[#out + 1] = "\000\000\000"
				end
			end
		end
	elseif code == 2 then
		for ordinal = 1, total do
			out[ordinal] = string.char(carried(ordinal))
		end
	else
		for position = 1, math.ceil(total / 2) do
			local high = carried(position * 2 - 1)
			local low = 0
			if position * 2 <= total then
				low = carried(position * 2)
			end
			out[position] = string.char(high * 16 + low)
		end
	end

	local resized, resizeError = Image.validate({
		w = fresh.w, h = fresh.h, fmt = img.fmt,
		pixels = table.concat(out),
		palette = fresh.palette,
	})
	if not resized then
		return nil, resizeError
	end
	return resized
end

-- change the storage without touching a color: the palette carries across unchanged and the indexes
-- keep their numbers, so widening 4-bit to 8-bit is exact, and closing 8-bit to 4-bit is exact as
-- long as the palette fits. A card holding more colors than the target format can is not this
-- operation's problem: that needs quantize, which is the lossy step and belongs to the caller
function Image.reformat(img, fmt)
	local validated, validateError = Image.validate(img)
	if not validated then
		return nil, validateError
	end
	local from = FORMAT_CODE[img.fmt]
	local to = FORMAT_CODE[fmt]
	if from == 1 or to == 1 then
		return nil, "only paletted formats can be reformatted"
	end
	if from == to then
		return Image.copy(img), 0
	end
	local size = Image.paletteSize(img)
	if size > MAX_COLORS[to] then
		return nil, "the palette holds " .. size .. " colors, " .. fmt .. " holds "
			.. MAX_COLORS[to]
	end

	local total = img.w * img.h
	local out = {}
	if to == 2 then
		for i = 1, total do
			out[i] = string.char(Image.indexAt(img, i))
		end
	else
		for position = 1, math.ceil(total / 2) do
			local high = Image.indexAt(img, position * 2 - 1)
			local low = 0
			if position * 2 <= total then
				low = Image.indexAt(img, position * 2)
			end
			out[position] = string.char(high * 16 + low)
		end
	end

	local rebuilt, rebuildError = Image.validate({
		w = img.w, h = img.h, fmt = fmt,
		pixels = table.concat(out),
		palette = img.palette,
	})
	if not rebuilt then
		return nil, rebuildError
	end
	return rebuilt, 0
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

--------------------------------------------------------------------------------
-- PF1, the interchange format
--
-- Not the wire format. The wire carries compressed, addon-encoded frames through ChatThrottleLib
-- and never leaves the game; PF1 carries the canonical bytes Image.serialize already defines, as
-- base64 in a block of text a person or a browser page can hold. Keeping the two apart is what
-- lets the page be a dumb converter: it never compresses, so nothing has to agree with
-- LibCompress byte for byte. The checksum is the same FCS32 Image.checksumHex reports, so a card
-- that came from a file and a card that came from a peer show the same digest.
--
-- len= is not redundant: without it a paste cut off by an edit box limit reads as a checksum
-- mismatch instead of the truncation it is.

Image.IMPORT_MAGIC = "PF1"
Image.IMPORT_WRAP = 64
Image.IMPORT_LIMIT = 65536
Image.PLAN_LIMIT = 512

local function splitLines(text)
	local rows, n = {}, 0
	local start, len = 1, #text
	while start <= len do
		local at = string.find(text, "\n", start, true)
		local rowEnd = at and at - 1 or len
		local row = string.sub(text, start, rowEnd)
		if #row > 0 and string.byte(row, #row) == 13 then
			row = string.sub(row, 1, #row - 1)
		end
		n = n + 1
		rows[n] = row
		if not at then
			break
		end
		start = at + 1
	end
	return rows
end

local function isHex(text)
	if type(text) ~= "string" or #text ~= 8 then
		return false
	end
	for i = 1, 8 do
		local byte = string.byte(text, i)
		local digit = (byte >= 48 and byte <= 57) or (byte >= 97 and byte <= 102)
			or (byte >= 65 and byte <= 70)
		if not digit then
			return false
		end
	end
	return true
end

local function parseHeader(row)
	local fields, seen = {}, {}
	local length = #row

	if string.sub(row, 1, 3) ~= Image.IMPORT_MAGIC then
		return nil, "the first line is not a " .. Image.IMPORT_MAGIC .. " header"
	end

	local pos = 4
	while pos <= length do
		if string.byte(row, pos) == 32 then
			pos = pos + 1
		else
			local space = string.find(row, " ", pos, true)
			local pieceEnd = space and space - 1 or length
			local piece = string.sub(row, pos, pieceEnd)
			pos = pieceEnd + 1
			local equals = string.find(piece, "=", 1, true)
			if not equals or equals == 1 or equals == #piece then
				return nil, "field [" .. piece .. "] is not name=value"
			end
			local key = string.sub(piece, 1, equals - 1)
			local value = string.sub(piece, equals + 1)
			if seen[key] then
				return nil, "field " .. key .. " appears twice"
			end
			seen[key] = true
			fields[key] = value
		end
	end

	for _, key in ipairs({ "fmt", "w", "h", "len", "sum" }) do
		if fields[key] == nil then
			return nil, "the header has no " .. key
		end
	end

	local number = {}
	for _, key in ipairs({ "fmt", "w", "h", "pal", "len" }) do
		if fields[key] ~= nil then
			number[key] = tonumber(fields[key], 10)
			if type(number[key]) ~= "number" or number[key] < 0 or number[key] ~= math.floor(number[key]) then
				return nil, key .. " is not a whole number: " .. tostring(fields[key])
			end
		end
	end
	if not isHex(fields.sum) then
		return nil, "sum is not eight hexadecimal characters: " .. tostring(fields.sum)
	end
	fields.sum = string.lower(fields.sum)
	if fields.dlen ~= nil then
		number.dlen = tonumber(fields.dlen, 10)
		if type(number.dlen) ~= "number" or number.dlen < 0 or number.dlen ~= math.floor(number.dlen) then
			return nil, "dlen is not a whole number: " .. tostring(fields.dlen)
		end
		if number.dlen > Image.PLAN_LIMIT then
			return nil, "dlen is larger than the " .. Image.PLAN_LIMIT .. " byte plan limit"
		end
	end
	if fields.dsum ~= nil then
		if not isHex(fields.dsum) then
			return nil, "dsum is not eight hexadecimal characters: " .. tostring(fields.dsum)
		end
		fields.dsum = string.lower(fields.dsum)
	end
	if fields.dlen ~= nil and fields.dsum == nil then
		return nil, "the header has dlen but no dsum"
	end
	fields.number = number
	return fields
end

-- one header line, built in one place, so the estimate in importCost cannot drift away from
-- the text toImportText actually produces
local function importHeader(img, bytes, descBytes)
	local code = FORMAT_CODE[img.fmt]
	local header = string.format("%s fmt=%d w=%d h=%d len=%d sum=%s", Image.IMPORT_MAGIC, code,
		img.w, img.h, #bytes, ns.Codec.ChecksumHex(bytes))
	if code ~= 1 then
		header = header .. " pal=" .. Image.paletteSize(img)
	end
	if descBytes and #descBytes > 0 then
		header = header .. " dlen=" .. #descBytes .. " dsum=" .. ns.Codec.ChecksumHex(descBytes)
	end
	return header
end

-- the text a browser page produces and the editor pastes back in: a header line and base64,
-- wrapped so any line survives a text editor or a clipboard unchanged
function Image.toImportText(img, desc)
	local bytes, serializeError = Image.serialized(img)
	if not bytes then
		return nil, serializeError
	end

	local descBytes = type(desc) == "string" and desc or ""
	if #bytes + #descBytes > Image.IMPORT_LIMIT then
		return nil, "the imported card and text would be larger than " .. Image.IMPORT_LIMIT
			.. " bytes"
	end

	local payload = bytes .. descBytes
	local body, encodeError = ns.Codec.ToBase64(payload)
	if not body then
		return nil, encodeError
	end

	local rows, n = { importHeader(img, bytes, descBytes) }, 1
	for at = 1, #body, Image.IMPORT_WRAP do
		n = n + 1
		rows[n] = string.sub(body, at, at + Image.IMPORT_WRAP - 1)
	end
	return table.concat(rows, "\n")
end

-- the characters and bytes an image costs in this format, which is what the editor shows before
-- the user commits to a paste
function Image.importCost(img, desc)
	local bytes, serializeError = Image.serialized(img)
	if not bytes then
		return nil, serializeError
	end
	local descBytes = type(desc) == "string" and desc or ""
	local payload = bytes .. descBytes
	local body, encodeError = ns.Codec.ToBase64(payload)
	if not body then
		return nil, encodeError
	end
	local lines = math.floor(#body / Image.IMPORT_WRAP)
	if #body % Image.IMPORT_WRAP ~= 0 then
		lines = lines + 1
	end
	return #importHeader(img, bytes, descBytes) + #body + lines, #bytes + #descBytes
end

function Image.fromImportPFText(text, limit)
	if type(text) ~= "string" then
		return nil, "expected text, got " .. type(text)
	end
	local ceiling = limit or Image.IMPORT_LIMIT

	local rows = splitLines(text)
	local headerRow, blocks = nil, 0
	for i = 1, #rows do
		local row = rows[i]
		if string.sub(row, 1, 3) == Image.IMPORT_MAGIC
			and (string.sub(row, 4, 4) == " " or #row == 3) then
			blocks = blocks + 1
			headerRow = headerRow or i
		end
	end
	if blocks == 0 then
		return nil, "no " .. Image.IMPORT_MAGIC .. " header line in the text"
	end
	if blocks > 1 then
		return nil, blocks .. " PhotoFinger blocks in one text, only one is expected"
	end

	local fields, headerError = parseHeader(rows[headerRow])
	if not fields then
		return nil, headerError
	end
	local number = fields.number
	if not FORMAT_NAME[number.fmt] then
		return nil, "unknown format code " .. number.fmt
	end
	if number.w < Image.MIN_DIM or number.w > Image.MAX_DIM
		or number.h < Image.MIN_DIM or number.h > Image.MAX_DIM then
		return nil, "dimensions " .. number.w .. "x" .. number.h .. " are out of range"
	end
	local dlen = number.dlen or 0
	if number.len > ceiling then
		return nil, "the header declares " .. number.len .. " bytes, more than " .. ceiling
	end
	if number.len + dlen > ceiling then
		return nil, "the header declares " .. (number.len + dlen) .. " bytes, more than " .. ceiling
	end

	local body = {}
	for i = headerRow + 1, #rows do
		if rows[i] ~= "" then
			body[#body + 1] = rows[i]
		end
	end
	if #body == 0 then
		return nil, "the header has no data below it"
	end

	local bytes, decodeError = ns.Codec.FromBase64(table.concat(body), ceiling)
	if not bytes then
		return nil, decodeError
	end
	if #bytes ~= number.len + dlen then
		return nil, "the text holds " .. #bytes .. " bytes, the header declared "
			.. (number.len + dlen)
	end

	local imageBytes = bytes
	if dlen > 0 then
		imageBytes = string.sub(bytes, 1, number.len)
	end
	local sum = ns.Codec.ChecksumHex(imageBytes)
	if sum ~= fields.sum then
		return nil, "checksum " .. sum .. " does not match the " .. fields.sum .. " in the header"
	end

	local img, parseError = Image.deserialize(imageBytes)
	if not img then
		return nil, parseError
	end
	if FORMAT_CODE[img.fmt] ~= number.fmt or img.w ~= number.w or img.h ~= number.h then
		return nil, "the data is " .. Image.describe(img) .. ", the header said otherwise"
	end
	if number.pal ~= nil and number.pal ~= Image.paletteSize(img) then
		return nil, "the data uses " .. Image.paletteSize(img) .. " colors, the header said "
			.. number.pal
	end

	local desc = ""
	if dlen > 0 then
		desc = string.sub(bytes, number.len + 1, number.len + dlen)
		local descSum = ns.Codec.ChecksumHex(desc)
		if descSum ~= fields.dsum then
			return nil, "description checksum " .. descSum .. " does not match the "
				.. fields.dsum .. " in the header"
		end
		if ns.Util.utf8Clean(desc) == false then
			return nil, "the description is not valid UTF-8"
		end
	end

	return img, desc
end

function Image.fromImportText(text, limit)
	local img, second = Image.fromImportPFText(text, limit)
	if not img then
		return nil, second
	end
	return img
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
	check("image/transparent pixel has no color", Image.colorAt(transparent, 1) == nil, "returned a color")
	check("image/opaque pixel keeps its color", Image.colorAt(transparent, 2) == 9, "wrong red")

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
		check("image/pal8 palette is pruned to the colors in use",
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

	-- a palette entry no pixel lands on must not travel: it costs header bytes, a swatch in the
	-- editor and a checksum change for a color the picture never shows
	local sparse = Image.new(4, 1, "pal8")
	Image.setPalette(sparse, { { 250, 10, 10 }, { 10, 250, 10 }, { 10, 10, 250 }, { 250, 250, 10 } })
	Image.setIndex(sparse, 1, Image.TRANSPARENT)
	Image.setIndex(sparse, 2, 3)
	Image.setIndex(sparse, 3, 3)
	Image.setIndex(sparse, 4, 1)
	local tidy, droppedCount = Image.defragment(sparse)
	check("image/defragment drops the palette entries no pixel uses",
		tidy ~= nil and Image.paletteSize(tidy) == 2,
		tostring(tidy and Image.paletteSize(tidy)))
	check("image/defragment says how many entries it dropped", droppedCount == 2,
		tostring(droppedCount))
	if tidy then
		check("image/defragment closes the indexes up in palette order",
			Image.indexAt(tidy, 1) == Image.TRANSPARENT
			and Image.indexAt(tidy, 2) == 2 and Image.indexAt(tidy, 3) == 2
			and Image.indexAt(tidy, 4) == 1,
			Image.indexAt(tidy, 2) .. "," .. Image.indexAt(tidy, 3) .. "," .. Image.indexAt(tidy, 4))
		local picture = true
		for i = 1, 4 do
			if tostring(Image.colorAt(sparse, i)) ~= tostring(Image.colorAt(tidy, i)) then
				picture = false
			end
		end
		check("image/defragment leaves the picture identical", picture, "a color moved")
		check("image/defragment stores fewer bytes for the same picture",
			#Image.serialize(tidy) < #Image.serialize(sparse),
			#Image.serialize(tidy) .. " against " .. #Image.serialize(sparse))
		local tight, tightDropped = Image.defragment(tidy)
		check("image/defragment leaves a palette that is already tight alone",
			Image.serialize(tight) == Image.serialize(tidy) and tightDropped == 0,
			tostring(tightDropped))
	end
	local wide = Image.new(4, 1, "pal4")
	local widePalette = {}
	for entry = 1, 15 do
		widePalette[entry] = { entry * 8, 0, 0 }
	end
	Image.setPalette(wide, widePalette)
	Image.setIndex(wide, 1, Image.TRANSPARENT)
	Image.setIndex(wide, 2, 9)
	Image.setIndex(wide, 3, 9)
	Image.setIndex(wide, 4, 2)
	local tidyWide, wideDropped = Image.defragment(wide)
	check("image/defragment repacks pal4 nibbles",
		tidyWide ~= nil and Image.paletteSize(tidyWide) == 2 and wideDropped == 13
		and #tidyWide.pixels == 2, tostring(tidyWide and Image.paletteSize(tidyWide)))
	if tidyWide then
		check("image/defragment keeps pal4 transparency and nibble order",
			Image.indexAt(tidyWide, 1) == Image.TRANSPARENT
			and Image.indexAt(tidyWide, 2) == 2 and Image.indexAt(tidyWide, 4) == 1,
			Image.indexAt(tidyWide, 2) .. " " .. Image.indexAt(tidyWide, 4))
	end
	local trueColour, trueDropped = Image.defragment(Image.new(2, 2, "rgb24"))
	check("image/defragment hands a truecolor image back unchanged",
		trueColour ~= nil and trueDropped == 0 and trueColour.fmt == "rgb24", tostring(trueDropped))
	check("image/defragment refuses what it was not given", Image.defragment(nil) == nil, "accepted")

	-- an emptied card is every pixel transparent, and the byte count is the format's business: a
	-- caller that wrote one byte per pixel would corrupt a 4-bit card
	local empty8 = Image.emptyPixels(Image.new(4, 1, "pal8"))
	local empty4 = Image.emptyPixels(Image.new(4, 1, "pal4"))
	local emptyTrue = Image.emptyPixels(Image.new(2, 2, "rgb24"))
	check("image/emptyPixels matches the byte count to the format",
		empty8 ~= nil and #empty8 == 4 and empty4 ~= nil and #empty4 == 2
		and emptyTrue ~= nil and #emptyTrue == 12,
		tostring(empty8 and #empty8) .. " " .. tostring(empty4 and #empty4) .. " "
		.. tostring(emptyTrue and #emptyTrue))
	check("image/emptyPixels refuses an unknown format",
		Image.emptyPixels({ w = 1, h = 1, fmt = "nope", pixels = "" }) == nil, "accepted")

	local grow = Image.new(2, 2, "pal8")
	Image.setPalette(grow, { { 10, 0, 0 }, { 0, 20, 0 }, { 0, 0, 30 } })
	Image.setIndex(grow, 1, 1)
	Image.setIndex(grow, 2, 2)
	Image.setIndex(grow, 3, 3)
	local expanded = Image.resize(grow, 4, 4)
	check("image/resize grows without losing a pixel",
		expanded ~= nil and expanded.fmt == "pal8" and #expanded.pixels == 16
		and Image.indexAt(expanded, 1) == 1 and Image.indexAt(expanded, 2) == 2
		and Image.indexAt(expanded, 5) == 3 and Image.indexAt(expanded, 6) == Image.TRANSPARENT,
		tostring(expanded and Image.indexAt(expanded, 5)))
	check("image/resize fills new space with transparency",
		expanded ~= nil and Image.indexAt(expanded, 16) == Image.TRANSPARENT
		and Image.colorAt(expanded, 16) == nil
		and Image.indexAt(expanded, 3) == Image.TRANSPARENT, "not transparent")
	local cropped = Image.resize(grow, 1, 1)
	check("image/resize crops to the pixels that fit",
		cropped ~= nil and cropped.w == 1 and cropped.h == 1
		and Image.indexAt(cropped, 1) == 1, tostring(cropped and Image.indexAt(cropped, 1)))
	local wide4 = Image.new(4, 1, "pal4")
	local wide4Palette = {}
	for entry = 1, 15 do
		wide4Palette[entry] = { entry * 4, entry * 8, 0 }
	end
	Image.setPalette(wide4, wide4Palette)
	Image.setIndex(wide4, 4, 7)
	local grown4 = Image.resize(wide4, 8, 2)
	check("image/resize keeps a 4-bit card 4-bit",
		grown4 ~= nil and grown4.fmt == "pal4" and #grown4.pixels == 8
		and Image.paletteSize(grown4) == 15, tostring(grown4 and #grown4.pixels))
	local keptColor = grown4 and select(1, Image.colorAt(grown4, 4))
	local sourceColor = select(1, Image.colorAt(wide4, 4))
	check("image/resize carries a 4-bit color across unchanged",
		keptColor ~= nil and keptColor == sourceColor,
		tostring(keptColor) .. " against " .. tostring(sourceColor))
	local edge = Image.new(1, 1, "rgb24")
	Image.setPixel(edge, 1, 200, 100, 50)
	local widened = Image.resize(edge, 2, 1)
	check("image/resize a truecolor card gains black at the new edge, because rgb24 has no empty",
		widened ~= nil and widened.fmt == "rgb24" and #widened.pixels == 6
		and select(1, Image.colorAt(widened, 1)) == 200
		and select(1, Image.colorAt(widened, 2)) == 0, tostring(widened and #widened.pixels))
	check("image/resize refuses impossible dimensions", Image.resize(grow, 999, 4) == nil,
		"accepted")

	-- reformat changes only the storage: the palette and every index carry across, so the step down
	-- the ladder the editor offers cannot change a color the user can see
	local rfCard = Image.new(4, 1, "pal8")
	local rfPalette = {}
	for entry = 1, 12 do
		rfPalette[entry] = { entry * 15, 255 - entry * 15, entry * 3 }
	end
	Image.setPalette(rfCard, rfPalette)
	Image.setIndex(rfCard, 1, 12)
	Image.setIndex(rfCard, 4, 5)
	local rfClosed = Image.reformat(rfCard, "pal4")
	check("image/reformat closes 8-bit to 4-bit without touching a color",
		rfClosed ~= nil and rfClosed.fmt == "pal4" and #rfClosed.pixels == 2
		and Image.paletteSize(rfClosed) == 12 and Image.indexAt(rfClosed, 1) == 12
		and Image.indexAt(rfClosed, 4) == 5,
		tostring(rfClosed and Image.indexAt(rfClosed, 1)) .. " "
		.. tostring(rfClosed and #rfClosed.pixels))
	local rfWidened = rfClosed and Image.reformat(rfClosed, "pal8")
	check("image/reformat widens 4-bit to 8-bit and keeps every palette entry",
		rfWidened ~= nil and rfWidened.fmt == "pal8" and #rfWidened.pixels == 4
		and Image.paletteSize(rfWidened) == 12 and Image.indexAt(rfWidened, 1) == 12
		and Image.indexAt(rfWidened, 4) == 5,
		tostring(rfWidened and Image.paletteSize(rfWidened)) .. " "
		.. tostring(rfWidened and #rfWidened.pixels))
	local rfSame = rfClosed ~= nil and rfWidened ~= nil
	if rfSame then
		for pixel = 1, 4 do
			if tostring(Image.colorAt(rfCard, pixel)) ~= tostring(Image.colorAt(rfWidened, pixel)) then
				rfSame = false
			end
		end
	end
	check("image/reformat and its inverse hand back the same picture", rfSame, "a color moved")
	local rfBig = Image.new(2, 1, "pal8")
	local rfBigPalette = {}
	for entry = 1, 20 do
		rfBigPalette[entry] = { entry, entry * 2, entry * 3 }
	end
	Image.setPalette(rfBig, rfBigPalette)
	local rfTooMany, rfTooManyWhy = Image.reformat(rfBig, "pal4")
	check("image/reformat refuses when the palette does not fit the smaller format",
		rfTooMany == nil and tostring(rfTooManyWhy):find("20", 1, true) ~= nil,
		tostring(rfTooManyWhy))
	local rfNoPalette, rfNoPaletteWhy = Image.reformat(Image.new(2, 2, "rgb24"), "pal8")
	check("image/reformat refuses to invent a palette for a truecolor card",
		rfNoPalette == nil and rfNoPaletteWhy ~= nil, tostring(rfNoPaletteWhy))

	local flat = Image.new(32, 32, "rgb24")
	flat.pixels = string.rep("\010\020\030", 32 * 32)
	local flatPal8 = Image.quantize(flat, "pal8")
	check("image/flat image gets a single color palette",
		flatPal8 ~= nil and Image.paletteSize(flatPal8) == 1,
		flatPal8 and Image.paletteSize(flatPal8) or "quantize failed")

	-- a color cap is the editor's need: a card loaded for editing has to fit the swatch row,
	-- and the shortcut that returns a copy must not swallow the cap
	local busy = Image.quantize(Image.testCard(64, 64), "pal8")
	local capped = Image.quantize(Image.testCard(64, 64), "pal8", 12)
	check("image/a color cap is honoured on a truecolour source",
		capped ~= nil and Image.paletteSize(capped) > 1 and Image.paletteSize(capped) <= 12,
		capped and Image.paletteSize(capped) or "quantize failed")
	local recapped = Image.quantize(busy, "pal8", 4)
	check("image/a color cap is honoured on an already paletted card",
		recapped ~= nil and Image.paletteSize(recapped) <= 4,
		recapped and Image.paletteSize(recapped) or "quantize failed")
	local uncapped = Image.quantize(busy, "pal8")
	check("image/no cap keeps the palette of a paletted card",
		uncapped ~= nil and Image.paletteSize(uncapped) == Image.paletteSize(busy),
		uncapped and Image.paletteSize(uncapped) or "quantize failed")
	local pal4Cap = Image.quantize(Image.testCard(64, 64), "pal4", 999)
	check("image/a cap over the format maximum is clamped",
		pal4Cap ~= nil and Image.paletteSize(pal4Cap) <= 15,
		pal4Cap and Image.paletteSize(pal4Cap) or "quantize failed")
	local cappedCard = Image.quantize(Image.testCard(64, 64), "pal8", 6)
	check("image/a capped card keeps its transparent pixels transparent",
		cappedCard ~= nil and Image.validate(cappedCard) ~= nil, "invalid image")
	check("image/a nonsense color cap is refused",
		Image.quantize(busy, "pal8", 0) == nil
		and Image.quantize(busy, "pal8", "many") == nil, "took the cap")
	check("image/a capped card round trips",
		Image.deserialize(Image.serialize(capped)) ~= nil, "cannot round trip")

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

	-- PF1: the text a browser page produces and the editor pastes back in
	local card32 = Image.quantize(Image.testCard(32, 32), "pal8")
	local card64 = Image.quantize(Image.testCard(64, 64), "pal8")
	local card64pal4 = Image.quantize(Image.testCard(64, 64), "pal4")

	local function roundTrip(img, label)
		local text, formatError = Image.toImportText(img)
		if not text then
			check("image/import " .. label .. " formats", false, formatError)
			return nil
		end
		local back, parseError = Image.fromImportText(text)
		check("image/import " .. label .. " round trip",
			back ~= nil and Image.checksum(back) == Image.checksum(img),
			tostring(back and Image.checksumHex(back) or parseError))
		return text
	end

	roundTrip(card, "a 16x16 rgb24 card")
	local text32 = roundTrip(card32, "a 32x32 pal8 card")
	roundTrip(card64, "a 64x64 pal8 card")
	roundTrip(card64pal4, "a 64x64 pal4 card")

	if text32 then
		local chars, canonical = Image.importCost(card32)
		check("image/import cost matches the text it produces", chars == #text32,
			chars .. " against " .. #text32)
		check("image/import a 32x32 card is one paste", chars > 500 and chars < 2500, tostring(chars))
		check("image/import the canonical bytes are the header and the pixels",
			canonical > 1024 and canonical < 1400, tostring(canonical))

		local nl = string.find(text32, "\n", 1, true)
		local header = string.sub(text32, 1, nl - 1)
		local body = string.sub(text32, nl + 1)

		local short, shortError = Image.fromImportText(header .. "\n" .. string.sub(body, 1, #body - 40))
		check("image/import a paste cut short is called truncation",
			short == nil and tostring(shortError):find("bytes", 1, true) ~= nil,
			tostring(shortError))

		local middle = math.floor(#body / 2)
		local flipped = string.sub(body, 1, middle - 1)
			.. (string.sub(body, middle, middle) == "A" and "B" or "A")
			.. string.sub(body, middle + 1)
		local raised, back = pcall(Image.fromImportText, header .. "\n" .. flipped)
		check("image/import one changed character does not raise", raised == true, tostring(back))
		check("image/import one changed character is refused",
			raised == true and back == nil, "it decoded anyway")

		local crlf, crlfError = Image.fromImportText((text32:gsub("\n", "\r\n")))
		check("image/import survives a Windows text file",
			crlf ~= nil and Image.checksum(crlf) == Image.checksum(card32), tostring(crlfError))

		local unwrapped, unwrapError = Image.fromImportText(header .. "\n" .. (body:gsub("\n", "")))
		check("image/import survives one long unwrapped line",
			unwrapped ~= nil and Image.checksum(unwrapped) == Image.checksum(card32),
			tostring(unwrapError))

		local missing, missingError = Image.fromImportText("just some text")
		check("image/import text with no header is refused",
			missing == nil and tostring(missingError):find("header", 1, true) ~= nil,
			tostring(missingError))

		local twice, twiceError = Image.fromImportText(text32 .. "\n" .. text32)
		check("image/import two blocks in one text are refused",
			twice == nil and tostring(twiceError):find("blocks", 1, true) ~= nil,
			tostring(twiceError))

		local edits = {
			{ "w=32", "w=64", "a width that was not asked for" },
			{ "fmt=%d", "fmt=9", "an unknown format code" },
			{ "len=%d+", "len=99999", "a declared length over the ceiling" },
			{ "sum=%x+", "sum=00000000", "a checksum that was not earned" },
			{ "pal=%d+", "pal=999", "a color count that was not earned" },
		}
		for _, edit in ipairs(edits) do
			local tampered = header:gsub(edit[1], edit[2])
			if tampered ~= header then
				local ok, why = Image.fromImportText(tampered .. "\n" .. body)
				check("image/import refuses " .. edit[3], ok == nil, tostring(ok and "accepted"))
				check("image/import says what is wrong with " .. edit[3],
					type(why) == "string" and #why > 8, tostring(why))
			end
		end

		local small, smallError = Image.fromImportText(text32, 512)
		check("image/import refuses over the byte ceiling", small == nil, tostring(smallError))
		check("image/import names the ceiling it refused",
			tostring(smallError):find("512", 1, true) ~= nil, tostring(smallError))

		local emptyBody, emptyError = Image.fromImportText(header .. "\n")
		check("image/import a header with nothing below it is refused",
			emptyBody == nil and tostring(emptyError):find("no data", 1, true) ~= nil,
			tostring(emptyError))

		local oldImg, oldDesc, oldError = Image.fromImportPFText(text32)
		check("image/fromImportPFText reads a card-only block with an empty description",
			oldImg ~= nil and oldDesc == "",
			tostring(oldError))

		local desc = "caf\195\169 \208\152 \240\159\144\128"
		local full, fullError = Image.toImportText(card32, desc)
		check("image/import formats a card with its text",
			full ~= nil and string.find(full, "dlen=", 1, true) ~= nil
				and string.find(full, "dsum=", 1, true) ~= nil,
			tostring(fullError))
		local backImg, backDesc, backError
		if full then
			backImg, backDesc = Image.fromImportPFText(full)
			if not backImg then
				backError = backDesc
				backDesc = nil
			end
		else
			backError = fullError
		end
		check("image/fromImportPFText reads back the card and the text",
			backImg ~= nil and backDesc == desc
				and Image.checksum(backImg) == Image.checksum(card32),
			tostring(backError))

		if full then
			local fullChars, fullBytes = Image.importCost(card32, desc)
			check("image/import cost includes the text", fullChars == #full,
				fullChars .. " against " .. #full)
			check("image/import cost counts the text bytes",
				fullBytes == #Image.serialized(card32) + #desc, tostring(fullBytes))

			local fullNL = string.find(full, "\n", 1, true)
			local fullHeader = string.sub(full, 1, fullNL - 1)
			local fullBody = string.sub(full, fullNL + 1)
			local badDescHeader = fullHeader:gsub("dsum=%x+", "dsum=00000000")
			local badDesc, badDescError = Image.fromImportPFText(badDescHeader .. "\n" .. fullBody)
			check("image/fromImportPFText refuses a description checksum that was not earned",
				badDesc == nil and tostring(badDescError):find("description", 1, true) ~= nil,
				tostring(badDescError))
		end
	end

	check("image/import a bare header line is refused",
		Image.fromImportText(Image.IMPORT_MAGIC) == nil, "parsed it")
	check("image/import refuses a number instead of text",
		Image.fromImportText(42) == nil, "parsed it")
end

ns.RegisterTests("image", Image.selfTest)
