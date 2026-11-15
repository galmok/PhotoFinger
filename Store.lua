local _, ns = ...

local Store = {}
ns.Store = Store

local DB_VERSION = 1
local STORE_ENCODING_B64 = "b64"
local PLAN_LIMIT = 512

-- received PhotoFingers are never written to disk
Store.received = {}

function Store.key(name)
	if type(name) ~= "string" then
		return nil
	end
	local trimmed = strtrim(name)
	if trimmed == "" then
		return nil
	end
	return trimmed:lower()
end

-- the pre-rewrite add-on saved one raw rgb24 bitmap under its own SavedVariables name
function Store.migrate()
	local legacy = _G.PhotofingerSavedBitmapData
	if type(legacy) ~= "string" then
		return nil
	end
	local side = math.floor(math.sqrt(#legacy / 3))
	if side < 1 or side * side * 3 ~= #legacy then
		return nil
	end
	local img = ns.Image.validate({ w = side, h = side, fmt = "rgb24", pixels = legacy, palette = nil })
	if not img then
		return nil
	end
	_G.PhotofingerSavedBitmapData = nil
	return Store.encode(img, nil)
end

function Store.init()
	if not PhotoFingerDB then
		local migrated = Store.migrate()
		PhotoFingerDB = {
			version = DB_VERSION,
			profile = migrated,
			settings = {},
			layout = {},
		}
	elseif PhotoFingerDB.version ~= DB_VERSION then
		PhotoFingerDB.version = DB_VERSION
		PhotoFingerDB.settings = PhotoFingerDB.settings or {}
		PhotoFingerDB.layout = PhotoFingerDB.layout or {}
	end
	return PhotoFingerDB
end

-- SavedVariables holds printable text only: the serialized image is compressed with
-- the local capability and then put through our base64 layer. The logged channel encoder was the
-- first choice, but its escape tables are a channel encoding, and at least one Deflate payload
-- came back corrupted in game; base64 has no escape characters and no decode-stage ordering to
-- get wrong. The record says which encoding it uses so the older logged records can still load.
function Store.encode(img, desc)
	local serialized, serializeError = ns.Image.serialize(img)
	if not serialized then
		return nil, serializeError
	end
	-- the plan is kept printable in SavedVariables as well: the editor stores newlines as escaped
	-- text, and a raw newline from an older caller or a hand edited record is folded to a space
	if desc ~= nil then
		desc = ns.Util.oneLine(desc, PLAN_LIMIT)
	end
	local compressed, compressError = ns.Codec.Compress(serialized, "max", "auto")
	if not compressed then
		return nil, compressError
	end
	local encoded, encodeError = ns.Codec.ToBase64(compressed)
	if not encoded then
		return nil, encodeError
	end

	return {
		w = img.w,
		h = img.h,
		fmt = img.fmt,
		image = encoded,
		enc = STORE_ENCODING_B64,
		sum = ns.Codec.ChecksumHex(serialized),
		desc = desc,
		updated = ns.Util.stamp(),
	}
end

function Store.decode(profile)
	if type(profile) ~= "table" then
		return nil, "no profile stored"
	end
	if type(profile.image) ~= "string" or profile.image == "" then
		return nil, "profile carries no image"
	end

	local decoded, decodeError
	if profile.enc == STORE_ENCODING_B64 then
		decoded, decodeError = ns.Codec.FromBase64(profile.image)
	else
		decoded, decodeError = ns.Codec.DecodeLogged(profile.image)
	end
	if not decoded then
		return nil, decodeError
	end
	local decompressed, decompressError = ns.Codec.Decompress(decoded)
	if not decompressed then
		return nil, decompressError
	end
	local img, imageError = ns.Image.deserialize(decompressed)
	if not img then
		return nil, imageError
	end
	if profile.sum and profile.sum ~= ns.Codec.ChecksumHex(decompressed) then
		return nil, "stored image does not match its checksum"
	end
	return img, profile
end

function Store.profile()
	return Store.init().profile
end

function Store.setProfile(img, desc)
	local encoded, encodeError = Store.encode(img, desc)
	if not encoded then
		return nil, encodeError
	end
	-- the record is read back before it replaces the profile: a card that cannot be decoded from
	-- what was just written is not a saved PhotoFinger, and saying so now is worth more than a
	-- broken profile at the next login. The codec that gets chosen depends on the payload, and the
	-- zlib family only runs on a client that has C_EncodingUtil, so this is the check that cannot
	-- be made offline
	local back, backError = Store.decode(encoded)
	if not back then
		return nil, "the record just written does not read back: " .. tostring(backError)
	end
	Store.init().profile = encoded
	return encoded
end

function Store.profileImage()
	return Store.decode(Store.profile())
end

function Store.description()
	local profile = Store.profile()
	return profile and profile.desc
end

function Store.setting(key, default)
	local settings = Store.init().settings
	if settings[key] == nil then
		return default
	end
	return settings[key]
end

function Store.setSetting(key, value)
	Store.init().settings[key] = value
	return value
end

function Store.remember(name, img, desc)
	local key = Store.key(name)
	if not key then
		return nil, "no sender name"
	end
	if desc ~= nil then
		desc = ns.Util.oneLine(desc, PLAN_LIMIT)
	end
	local serialized = ns.Image.serialize(img)
	Store.received[key] = {
		key = key,
		name = strtrim(name),
		image = img,
		desc = desc,
		sum = serialized and ns.Codec.ChecksumHex(serialized),
		when = ns.Util.stamp(),
	}
	-- the Browser listens for this so a finished transfer appears without a reopen
	ns.addon.Dispatch("PhotoFingerReceived", Store.received[key])
	return Store.received[key]
end

function Store.lookup(name)
	local key = Store.key(name)
	if not key then
		return nil
	end
	return Store.received[key]
end

function Store.purge()
	local count = 0
	for _ in pairs(Store.received) do
		count = count + 1
	end
	for key in pairs(Store.received) do
		Store.received[key] = nil
	end
	return count
end

function Store.forget(name)
	local key = Store.key(name)
	if not key or not Store.received[key] then
		return false
	end
	Store.received[key] = nil
	return true
end

-- newest first, with the name as the tiebreak so the order never depends on the
-- traversal order of pairs
function Store.order()
	local order = {}
	for _, entry in pairs(Store.received) do
		order[#order + 1] = entry
	end
	table.sort(order, function(a, b)
		if (a.when or 0) ~= (b.when or 0) then
			return (a.when or 0) > (b.when or 0)
		end
		return (a.name or "") < (b.name or "")
	end)
	return order
end

ns.RegisterCommand("profile", "show the stored profile", function()
	local profile = Store.profile()
	if not profile then
		ns.Util.Print("no profile stored yet.")
		return
	end
	local img, err = Store.decode(profile)
	if not img then
		ns.Util.Errorf("the stored profile is unreadable: %s", tostring(err))
		return
	end
	ns.Util.Printf("%s, sum %s, %d bytes stored, updated %s",
		ns.Image.describe(img), profile.sum or "?", #profile.image, ns.Util.formatStamp(profile.updated))
	if profile.desc and profile.desc ~= "" then
		ns.Util.Printf("plan: %s", ns.Util.planDecode(profile.desc))
	end
end)

-- the words a person types for a format, which are the words the editor prints: a truecolor profile
-- has to be reachable from chat, because it is the only way to look at the color ladder without a
-- second account or a paste that does not exist yet
local TESTCARD_FORMAT = {
	pal8 = "pal8", ["8-bit"] = "pal8",
	pal4 = "pal4", ["4-bit"] = "pal4",
	rgb24 = "rgb24", rgb = "rgb24", truecolor = "rgb24",
}

ns.RegisterCommand("testcard",
	"store a generated test image as the profile [size] [pal8|pal4|truecolor]", function(input)
	local size, fmt, unknown = 32, "pal8", nil
	for token in tostring(input or ""):gmatch("%S+") do
		local number = tonumber(token)
		local named = TESTCARD_FORMAT[token:lower()]
		if number then
			size = number
		elseif named then
			fmt = named
		else
			unknown = token
		end
	end
	if unknown then
		ns.Util.Errorf("%s is not a size or a format: try pal8, pal4 or truecolor.", unknown)
		return
	end
	if size < ns.Image.MIN_DIM or size > ns.Image.MAX_DIM then
		ns.Util.Errorf("size must be between %d and %d.", ns.Image.MIN_DIM, ns.Image.MAX_DIM)
		return
	end
	local card, err = ns.Image.testCard(size, size)
	if not card then
		ns.Util.Errorf("%s", tostring(err))
		return
	end
	if fmt ~= "rgb24" then
		local stepped, stepError = ns.Image.quantize(card, fmt)
		if not stepped then
			ns.Util.Errorf("%s", tostring(stepError))
			return
		end
		card = stepped
	end
	local profile, encodeError = Store.setProfile(card,
		"PhotoFinger test card " .. size .. "x" .. size)
	if not profile then
		ns.Util.Errorf("%s", tostring(encodeError))
		return
	end
	ns.Util.Printf("stored %s, sum %s, %d bytes.", ns.Image.describe(card), profile.sum,
		#profile.image)
end, true)

ns.RegisterCommand("purge", "drop every received PhotoFinger from memory", function()
	ns.Util.Print("dropped %d received PhotoFinger(s).", Store.purge())
end)

function Store.selfTest(check)
	local savedDB = _G.PhotoFingerDB
	local savedLegacy = _G.PhotofingerSavedBitmapData

	local function restore()
		_G.PhotoFingerDB = savedDB
		_G.PhotofingerSavedBitmapData = savedLegacy
	end

	local ok, err = pcall(function()
		_G.PhotoFingerDB = nil
		_G.PhotofingerSavedBitmapData = nil

		local db = Store.init()
		check("store.init creates the database", type(db) == "table" and db.version == DB_VERSION, "no database")
		check("store.init leaves an empty profile", db.profile == nil, "unexpected profile")

		local card = ns.Image.testCard(16, 16)
		local stored, encodeError = Store.setProfile(card, "hello")
		check("store.setProfile stores a profile", stored ~= nil, encodeError)

		local img, profile = Store.decode(Store.profile())
		check("store.decode returns an image", img ~= nil, profile)
		if img then
			local before = ns.Image.serialize(card)
			local after = ns.Image.serialize(img)
			check("store round trip is lossless", before == after, "pixels differ")
			check("store keeps the description", profile.desc == "hello", tostring(profile.desc))
			check("store keeps the checksum", profile.sum == ns.Codec.ChecksumHex(before), tostring(profile.sum))
			check("stored profile is printable text", ns.Util.PrintableOnly(stored.image), "binary in SavedVariables")
			check("store/a new profile carries its own encoding field",
				stored.enc == "b64", tostring(stored.enc))
		end

		-- the shape the editor saves: a 32x32 8-bit card whose palette is mostly unused colors. The
		-- codec and prefilter LibCompress picks depends on the payload, and the zlib family only runs
		-- where C_EncodingUtil exists, so a payload like this one can only be proven in game. This is
		-- the check that names it as a store failure when it is not
		local wide = ns.Image.new(32, 32, "pal8")
		local widePalette = {}
		for wideEntry = 1, 32 do
			widePalette[wideEntry] = {
				(wideEntry * 8) % 256, (255 - wideEntry * 4) % 256, (wideEntry * 12) % 256,
			}
		end
		ns.Image.setPalette(wide, widePalette)
		ns.Image.setIndex(wide, 133, 7)
		local wideRecord, wideWhy = Store.setProfile(wide, "wide")
		local wideBack, wideNote = nil, wideWhy
		if wideRecord then
			wideBack, wideNote = Store.decode(wideRecord)
		end
		check("store/a 32x32 8-bit card with mostly unused colors reads back",
			wideRecord ~= nil and wideBack ~= nil
			and ns.Image.serialize(wide) == ns.Image.serialize(wideBack),
			tostring(wideNote))

		local tidy, tidyWhy = ns.Image.defragment(wide)
		local tidyRecord, tidyBack, tidyNote = nil, nil, tidyWhy
		if tidy then
			tidyRecord, tidyNote = Store.setProfile(tidy, "tidy")
			if tidyRecord then
				tidyBack, tidyNote = Store.decode(tidyRecord)
			end
		end
		check("store/the defragmented card the editor saves reads back",
			tidyRecord ~= nil and tidy ~= nil and tidyBack ~= nil
			and ns.Image.serialize(tidy) == ns.Image.serialize(tidyBack),
			tostring(tidyNote))

		local tampered = { w = 16, h = 16, fmt = "pal8", image = Store.profile().image, sum = "00000000" }
		local tamperedImage, tamperedError = Store.decode(tampered)
		check("store rejects a wrong checksum", tamperedImage == nil, tamperedError or "accepted anyway")

		local junk = { w = 16, h = 16, fmt = "pal8", image = "not a stored image" }
		check("store rejects junk", Store.decode(junk) == nil, "accepted junk")

		check("store rejects a missing profile", Store.decode(nil) == nil, "accepted nil")

		-- the testcard command is the only way a truecolor or 4-bit profile gets into the add-on
		-- without a second account, so the words a person types are checked against the format that
		-- ends up stored. The chat functions are muted and put back by identity, because the user
		-- reads whatever a suite prints
		local testcard = ns.Commands.testcard
		local said = {}
		local plainPrintf, plainPrint, plainErrorf = ns.Util.Printf, ns.Util.Print, ns.Util.Errorf
		local function drive(argument)
			local saidBefore = #said
			ns.Util.Printf = function(format, ...)
				said[#said + 1] = string.format(format, ...)
			end
			ns.Util.Print = function(text)
				said[#said + 1] = tostring(text)
			end
			ns.Util.Errorf = function(format, ...)
				said[#said + 1] = "error: " .. string.format(format, ...)
			end
			local ran, why = pcall(testcard.handler, argument)
			ns.Util.Printf, ns.Util.Print, ns.Util.Errorf = plainPrintf, plainPrint, plainErrorf
			return ran, why, said[saidBefore + 1]
		end

		local ranFour, fourWhy = drive("16 4-bit")
		local fourProfile = Store.profile()
		check("store/the testcard command stores the format the words ask for",
			ranFour and fourProfile ~= nil and fourProfile.fmt == "pal4",
			tostring(fourProfile and fourProfile.fmt) .. " " .. tostring(fourWhy))
		local ranTrue, trueWhy = drive("16 truecolor")
		local trueProfile = Store.profile()
		check("store/a truecolor profile can be stored, because the ladder starts there",
			ranTrue and trueProfile ~= nil and trueProfile.fmt == "rgb24",
			tostring(trueProfile and trueProfile.fmt) .. " " .. tostring(trueWhy))
		local ranBad, _, badLine = drive("16 nonsense")
		check("store/the testcard command names a word it does not know",
			ranBad and tostring(badLine):find("not a size or a format", 1, true) ~= nil,
			tostring(badLine))
		local ranSize, _, sizeLine = drive("999")
		check("store/the testcard command still refuses an illegal size",
			ranSize and tostring(sizeLine):find("between", 1, true) ~= nil, tostring(sizeLine))
		check("store/the testcard checks put the chat functions back",
			ns.Util.Printf == plainPrintf and ns.Util.Print == plainPrint
			and ns.Util.Errorf == plainErrorf, "a muted function was left installed")

		_G.PhotoFingerDB = nil
		local legacy = string.rep("\255\000\000", 32 * 32)
		_G.PhotofingerSavedBitmapData = legacy
		local migrated = Store.init()
		check("store migrates the old bitmap", migrated.profile ~= nil, "no migrated profile")
		local migratedImage = Store.decode(migrated.profile)
		if migratedImage then
			check("migration keeps the size", migratedImage.w == 32 and migratedImage.h == 32, ns.Image.describe(migratedImage))
			check("migration keeps the format", migratedImage.fmt == "rgb24", migratedImage.fmt)
		else
			check("migration decodes", false, "unreadable migrated profile")
		end
		check("migration clears the old variable", _G.PhotofingerSavedBitmapData == nil, "still set")

		local existing = 0
		for _ in pairs(Store.received) do
			existing = existing + 1
		end

		Store.remember("Galmk", card, "plan")
		check("store.lookup is case insensitive", Store.lookup("galmk") ~= nil, "not found")
		check("store.lookup trims", Store.lookup("  GALMK  ") ~= nil, "not found")
		check("store.remember keeps the description", Store.lookup("galmk").desc == "plan", "wrong description")

		-- stamp() is whole seconds, so pin the timestamps: the order must come from
		-- the data, never from a clock tick or from pairs traversal. The positions are
		-- relative because the cache may already hold entries from an earlier suite.
		Store.lookup("galmk").when = 1000
		local later = Store.remember("Bert", card, "later")
		later.when = 2000
		local position = {}
		for index, entry in ipairs(Store.order()) do
			position[entry.name] = index
		end
		check("store.order is newest first",
			position["Bert"] ~= nil and position["Galmk"] ~= nil
				and position["Bert"] < position["Galmk"],
			"Bert at " .. tostring(position["Bert"]) .. ", Galmk at " .. tostring(position["Galmk"]))
		check("store.order lists every entry", #Store.order() == existing + 2, #Store.order())
		check("store.forget removes one entry", Store.forget("galmk") == true, "not removed")
		check("store.forget leaves the rest", Store.lookup("bert") ~= nil, "removed the wrong entry")
		check("store.forget on an unknown name is false", Store.forget("nobody") == false, "claimed success")

		check("store.purge clears the cache", Store.purge() == existing + 1, Store.purge() .. " of " .. (existing + 1))
		check("store.lookup after purge is empty", Store.lookup("galmk") == nil, "still there")
		check("store stamp survives a session", ns.Util.stamp() > 1000000000, ns.Util.stamp())
	end)

	restore()
	if not ok then
		check("store suite did not raise", false, err)
	end
end

ns.RegisterTests("store", Store.selfTest)
