local _, ns = ...

local Store = {}
ns.Store = Store

local DB_VERSION = 3
local STORE_ENCODING_B64 = "b64"
local STORE_ENCODING_NONE = "none"
local PLAN_LIMIT = 512
local RECEIVED_LIMIT = 200

-- the live cache always exists; disk persistence is opt in through the settings
Store.received = {}
local receivedLoaded = false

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
			received = {},
		}
	elseif PhotoFingerDB.version ~= DB_VERSION then
		PhotoFingerDB.version = DB_VERSION
		PhotoFingerDB.settings = PhotoFingerDB.settings or {}
		PhotoFingerDB.layout = PhotoFingerDB.layout or {}
	end

	if type(PhotoFingerDB.received) ~= "table" then
		PhotoFingerDB.received = {}
	end
	if PhotoFingerDB.profile and not ns.Util.IsGuid(PhotoFingerDB.profile.gid) then
		PhotoFingerDB.profile.gid = ns.Util.NewGuid()
	end
	return PhotoFingerDB
end

function Store.ensureProfileGuid(profile)
	if type(profile) ~= "table" then
		return nil
	end
	if not ns.Util.IsGuid(profile.gid) then
		profile.gid = ns.Util.NewGuid()
	end
	return profile.gid
end

-- SavedVariables holds printable text only: the serialized image is compressed with
-- the local capability and then put through our base64 layer. The logged channel encoder was the
-- first choice, but its escape tables are a channel encoding, and at least one Deflate payload
-- came back corrupted in game; base64 has no escape characters and no decode-stage ordering to
-- get wrong. The record says which encoding it uses so the older logged records can still load.
function Store.encode(img, desc, opts)
	opts = opts or {}
	local serialized, serializeError = ns.Image.serialize(img)
	if not serialized then
		return nil, serializeError
	end
	-- the plan is kept printable in SavedVariables as well: the editor stores newlines as escaped
	-- text, and a raw newline from an older caller or a hand edited record is folded through the
	-- same PF normalizer the editor uses, so a stored record does not need a private format layer.
	if desc ~= nil then
		if ns.PF then
			desc = ns.PF.normalizePlan(desc, PLAN_LIMIT)
		else
			desc = ns.Util.oneLine(desc, PLAN_LIMIT)
		end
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
		gid = opts.gid or ns.Util.NewGuid(),
		image = encoded,
		enc = STORE_ENCODING_B64,
		sum = ns.Codec.ChecksumHex(serialized),
		desc = desc,
		updated = opts.updated or ns.Util.stamp(),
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
	local current = Store.profile()
	local encoded, encodeError = Store.encode(img, desc)
	if not encoded then
		return nil, encodeError
	end
	if current and ns.Util.IsGuid(current.gid) and current.sum == encoded.sum
		and (current.desc or "") == (encoded.desc or "") then
		encoded.gid = current.gid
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

function Store.profilePF()
	local profile = Store.profile()
	if not profile then
		return nil, "no profile stored"
	end

	local img, record = Store.decode(profile)
	if not img then
		return nil, record
	end

	return ns.PF.fromImage(img, record.desc, {
		name = "You",
		gid = record.gid,
		when = record.updated,
		sum = record.sum,
		source = "profile",
	})
end

function Store.setProfilePF(pf)
	if not pf then
		return nil, "no PhotoFinger to store"
	end

	pf = ns.PF.fromEntry(pf)
	if not pf then
		return nil, "not a PhotoFinger"
	end
	if not pf.image then
		return nil, "that PhotoFinger has no image"
	end

	return Store.setProfile(pf.image, pf:planText())
end

function Store.lookupPF(name)
	return ns.PF.fromEntry(Store.lookup(name))
end

function Store.copyReceivedAsOwn(name, mode)
	local entry = Store.lookup(name)
	if not entry then
		return nil, "nothing received from " .. tostring(name)
	end

	local pf = ns.PF.fromEntry(entry)
	if not pf then
		return nil, "that received entry is not readable"
	end

	mode = string.lower(tostring(mode or "all"))
	if mode == "img" or mode == "picture" then
		mode = "image"
	elseif mode == "both" or mode == "everything" then
		mode = "all"
	end
	if mode ~= "image" and mode ~= "text" and mode ~= "all" then
		return nil, "copy mode must be image, text or all"
	end

	local rawProfile = Store.profile()
	local currentPF = Store.profilePF()
	if rawProfile and not currentPF then
		return nil, "the stored profile cannot be read"
	end

	local newImage = currentPF and currentPF.image
	local newDesc = currentPF and currentPF:planText() or ""

	if mode == "image" and not pf.image then
		return nil, "no image received from " .. tostring(name)
	end
	if (mode == "all" or mode == "image") and pf.image then
		newImage = ns.Image.copy(pf.image)
	end
	if mode == "all" or mode == "text" then
		newDesc = pf:planText()
	end

	if not newImage then
		local blank = ns.Image.new(32, 32, "pal8")
		if not blank then
			return nil, "cannot make a blank PhotoFinger for that copy"
		end
		newImage = blank
	end

	local copiedPF = ns.PF.new(newImage, newDesc, { source = "own-copy" })
	if currentPF and ns.PF.equals(copiedPF, currentPF) then
		return nil, "that is already your PhotoFinger"
	end

	return Store.setProfile(newImage, newDesc)
end

function Store.setting(key, default)
	local settings = Store.init().settings
	if settings[key] == nil then
		return default
	end
	return settings[key]
end

function Store.persistEnabled()
	return Store.setting("persistReceived", false) == true
end

function Store.setSetting(key, value)
	Store.init().settings[key] = value
	if key == "persistReceived" and value ~= nil then
		Store.syncReceivedPersistence(value and true or false)
	end
	return value
end

local function receivedKeyFor(entry, key)
	return (entry and entry.key) or Store.key(entry and entry.name) or key
end

local function receivedRecord(entry, key)
	if type(entry) ~= "table" then
		return nil, "no received entry"
	end

	local entryKey = receivedKeyFor(entry, key)
	if not entryKey then
		return nil, "no received key"
	end

	if entry.image then
		local record, encodeError = Store.encode(entry.image, entry.desc, {
			gid = entry.gid,
			updated = entry.when,
		})
		if not record then
			return nil, encodeError
		end
		record.key = entryKey
		record.name = entry.name
		record.when = entry.when
		return record
	end

	return {
		key = entryKey,
		name = entry.name,
		gid = entry.gid,
		desc = entry.desc,
		sum = entry.sum,
		enc = STORE_ENCODING_NONE,
		when = entry.when,
	}
end

function Store.decodeReceived(record)
	if type(record) ~= "table" then
		return nil, "not a received record"
	end

	local img
	if record.enc ~= STORE_ENCODING_NONE then
		local decoded, why = Store.decode(record)
		if not decoded then
			return nil, why
		end
		img = decoded
		record = why
	end

	return ns.PF.fromEntry({
		key = record.key,
		name = record.name,
		gid = record.gid,
		image = img,
		desc = record.desc,
		sum = record.sum,
		when = record.when or record.updated,
		source = "stored",
	})
end

function Store.saveReceived(key, entry)
	local db = Store.init()
	if not Store.persistEnabled() then
		return nil, "received storage is disabled"
	end

	local record, why = receivedRecord(entry, key)
	if not record then
		return nil, why
	end

	db.received[record.key] = record
	return record
end

function Store.deleteReceived(key)
	local db = Store.init()
	if type(db.received) ~= "table" or db.received[key] == nil then
		return false
	end
	db.received[key] = nil
	return true
end

function Store.loadReceived(force)
	if receivedLoaded and not force then
		return 0
	end
	receivedLoaded = true

	local db = Store.init()
	if not Store.persistEnabled() then
		return 0
	end

	local loaded = 0
	for key, record in pairs(db.received or {}) do
		local entry, why = Store.decodeReceived(record)
		if entry then
			local entryKey = receivedKeyFor(entry, key)
			entry.key = entryKey
			Store.received[entryKey] = entry
			loaded = loaded + 1
		else
			db.received[key] = nil
		end
	end
	return loaded
end

function Store.syncReceivedPersistence(value)
	local db = Store.init()
	if value then
		if type(db.received) ~= "table" then
			db.received = {}
		end
		Store.loadReceived(true)
		for key, entry in pairs(Store.received) do
			Store.saveReceived(key, entry)
		end
	else
		db.received = {}
	end
	return value
end

function Store.enforceReceivedLimit()
	local ordered = Store.order()
	if #ordered <= RECEIVED_LIMIT then
		return 0
	end

	local dropped = 0
	for i = RECEIVED_LIMIT + 1, #ordered do
		local entry = ordered[i]
		local key = receivedKeyFor(entry)
		if key then
			Store.received[key] = nil
			Store.deleteReceived(key)
			dropped = dropped + 1
		end
	end
	return dropped
end

function Store.remember(name, img, desc, gid)
	local key = Store.key(name)
	if not key then
		return nil, "no sender name"
	end
	if desc ~= nil then
		if ns.PF then
			desc = ns.PF.normalizePlan(desc, PLAN_LIMIT)
		else
			desc = ns.Util.oneLine(desc, PLAN_LIMIT)
		end
	end
	local serialized = ns.Image.serialize(img)
	local entry = {
		key = key,
		name = strtrim(name),
		gid = gid,
		image = img,
		desc = desc,
		sum = serialized and ns.Codec.ChecksumHex(serialized),
		when = ns.Util.stamp(),
	}
	-- received cache records are the PhotoFinger object layer, while still keeping the plain
	-- name/image/desc/sum/when fields the Browser, Viewer and chat commands already read.
	if ns.PF then
		entry = ns.PF.fromEntry(entry)
	end
	Store.received[key] = entry
	if Store.persistEnabled() then
		Store.saveReceived(key, entry)
	end
	Store.enforceReceivedLimit()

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
	Store.init().received = {}
	return count
end

function Store.forget(name)
	local key = Store.key(name)
	if not key then
		return false
	end

	local existed = Store.received[key] ~= nil
	Store.received[key] = nil
	return Store.deleteReceived(key) or existed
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

ns.RegisterCommand("purge", "drop every received PhotoFinger", function()
	ns.Util.Print("dropped %d received PhotoFinger(s).", Store.purge())
end)

local COPY_MODES = {
	all = true, text = true, image = true, img = true, picture = true,
	both = true, everything = true,
}

ns.RegisterCommand("copy", "copy a received PhotoFinger as your own: copy <name> [image|text|all]", function(input)
	local argument = strtrim(input or "")
	if argument == "" then
		ns.Util.Errorf("usage: /pf copy <name> [image|text|all]")
		return
	end

	local name, mode = argument, "all"
	local head, tail = argument:match("^(.-)%s+([%a]+)$")
	if head and tail and COPY_MODES[tail:lower()] then
		name = strtrim(head)
		mode = tail
	end

	local saved, why = Store.copyReceivedAsOwn(name, mode)
	if not saved then
		ns.Util.Errorf("%s", tostring(why))
		return
	end
	local pf = Store.profilePF()
	ns.Util.Printf("copied %s as your PhotoFinger: %s, sum %s.",
		tostring(name),
		tostring(pf and pf:describe() or "saved"),
		tostring(pf and pf:checksum() or "?"))
end)

function Store.start()
	local db = Store.init()
	return db, Store.loadReceived()
end

ns.addon.Subscribe("ADDON_LOADED", function(_, name)
	if name == ns.addonName then
		local ok, err = pcall(Store.start)
		if not ok then
			ns.Util.Errorf("could not load saved PhotoFingers: %s", tostring(err))
		end
	end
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
		check("store/a new profile carries a guid", stored and ns.Util.IsGuid(stored.gid),
			tostring(stored and stored.gid))

		local sameGuid, sameGuidWhy = Store.setProfile(card, "hello")
		check("store/saving the same profile keeps the guid",
			sameGuid ~= nil and sameGuid.gid == stored.gid,
			tostring(sameGuidWhy) .. " " .. tostring(sameGuid and sameGuid.gid))

		local changedGuid, changedGuidWhy = Store.setProfile(card, "changed")
		check("store/saving a changed plan makes a new guid",
			changedGuid ~= nil and ns.Util.IsGuid(changedGuid.gid) and changedGuid.gid ~= stored.gid,
			tostring(changedGuidWhy) .. " " .. tostring(changedGuid and changedGuid.gid))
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

		local copy = ns.Commands.copy
		check("store/the copy command is registered", copy ~= nil and copy.help ~= nil, "not registered")

		local function driveCopy(argument)
			if not copy then
				return false, "no copy command", nil
			end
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
			local ran, why = pcall(copy.handler, argument)
			ns.Util.Printf, ns.Util.Print, ns.Util.Errorf = plainPrintf, plainPrint, plainErrorf
			return ran, why, said[saidBefore + 1]
		end

		local cardSum = ns.Codec.ChecksumHex(ns.Image.serialize(card))
		local copyBase, copyWhy = Store.setProfile(card, "mine")
		check("store/copy tests start from a known profile", copyBase ~= nil, tostring(copyWhy))

		local copyPeer = Store.remember("CopyPeer", card, "mine")
		check("store/received entries are PhotoFinger objects",
			copyPeer ~= nil and ns.PF.is(copyPeer), "not a PF")

		local sameCopy, sameWhy = Store.copyReceivedAsOwn("copypeer", "all")
		check("store/copying an identical received PF says it is already yours",
			sameCopy == nil and sameWhy == "that is already your PhotoFinger",
			tostring(sameCopy) .. " " .. tostring(sameWhy))

		local textPeer = Store.remember("TextPeer", nil, "text only")
		check("store/a plan-only received entry is accepted", textPeer ~= nil, "remember refused")

		local textCopy, textWhy = Store.copyReceivedAsOwn("textpeer", "text")
		local textProfile = Store.profile()
		check("store/copying text keeps the current image and takes the received text",
			textCopy ~= nil and textProfile ~= nil and textProfile.desc == "text only"
				and textProfile.sum == cardSum,
			tostring(textWhy) .. " " .. tostring(textProfile and textProfile.desc))

		local imageCopy, imageWhy = Store.copyReceivedAsOwn("copypeer", "image")
		local currentBeforeImage = Store.profile()
		check("store/copying the same image keeps the current text and refuses as already yours",
			imageCopy == nil and imageWhy == "that is already your PhotoFinger"
				and currentBeforeImage ~= nil and currentBeforeImage.desc == "text only"
				and currentBeforeImage.sum == cardSum,
			tostring(imageCopy) .. " " .. tostring(imageWhy))

		local otherCard = ns.Image.new(16, 16, "pal8")
		local otherSum = otherCard and ns.Codec.ChecksumHex(ns.Image.serialize(otherCard))
		local imagePeer = Store.remember("ImagePeer", otherCard, "image peer")
		check("store/an image-only received entry is accepted", imagePeer ~= nil, "remember refused")

		local otherCopy, otherWhy = Store.copyReceivedAsOwn("imagepeer", "image")
		local imageProfile = Store.profile()
		check("store/copying a different image keeps the current text and takes the received image",
			otherCopy ~= nil and imageProfile ~= nil and imageProfile.desc == "text only"
				and imageProfile.sum == otherSum,
			tostring(otherWhy) .. " " .. tostring(imageProfile and imageProfile.desc))

		local ranCopy, copyCommandWhy, copyLine = driveCopy("CopyPeer all")
		check("store/the copy command copies all when asked",
			ranCopy and tostring(copyLine):find("copied CopyPeer", 1, true) ~= nil,
			tostring(copyLine) .. " " .. tostring(copyCommandWhy))
		local allProfile = Store.profile()
		check("store/the copy command default all takes the received text too",
			allProfile ~= nil and allProfile.desc == "mine", tostring(allProfile and allProfile.desc))

		local ranTextMode, _, textModeLine = driveCopy("CopyPeer text")
		check("store/the copy command reads a mode word off the end",
			ranTextMode and tostring(textModeLine):find("already your PhotoFinger", 1, true) ~= nil,
			tostring(textModeLine))

		local ranUnknown, _, unknownLine = driveCopy("Nobody all")
		check("store/the copy command names an unknown peer",
			ranUnknown and tostring(unknownLine):find("nothing received", 1, true) ~= nil,
			tostring(unknownLine))

		local guidPeer = Store.remember("GuidPeer", card, "guid test", ns.Util.NewGuid())
		check("store/received entries can carry a guid", guidPeer ~= nil and ns.Util.IsGuid(guidPeer.gid),
			tostring(guidPeer and guidPeer.gid))

		local purgeCopies = Store.purge()
		check("store/copy tests leave the received cache empty",
			purgeCopies >= 1 and Store.lookup("copypeer") == nil
				and Store.lookup("textpeer") == nil and Store.lookup("guidpeer") == nil,
			tostring(purgeCopies))
		check("store/the copy checks put the chat functions back",
			ns.Util.Printf == plainPrintf and ns.Util.Print == plainPrint
			and ns.Util.Errorf == plainErrorf, "a muted function was left installed")

		local persisted = Store.init()
		local persistBefore = Store.remember("PersistPeer", card, "persisted plan")
		check("store/persist off does not write received records",
			persisted.received["persistpeer"] == nil, "wrote anyway")

		Store.setSetting("persistReceived", true)
		check("store/persist on writes existing received records",
			persisted.received["persistpeer"] ~= nil, "not saved")

		Store.received = {}
		local reloaded = Store.loadReceived(true)
		local reloadEntry = Store.lookup("persistpeer")
		check("store/persisted received entries reload",
			reloaded == 1 and reloadEntry ~= nil, reloaded)
		check("store/persist reload keeps the image",
			reloadEntry ~= nil and reloadEntry.image ~= nil and reloadEntry.image.w == 16,
			tostring(reloadEntry and reloadEntry.image and reloadEntry.image.w))
		check("store/persist reload keeps the plan",
			reloadEntry ~= nil and reloadEntry.desc == "persisted plan",
			tostring(reloadEntry and reloadEntry.desc))

		check("store/forget deletes a persisted record",
			Store.forget("persistpeer") == true and persisted.received["persistpeer"] == nil,
			"record survived")

		Store.remember("PersistText", nil, "text only")
		Store.received = {}
		Store.loadReceived(true)
		local textReload = Store.lookup("persisttext")
		check("store/persisted plan only entries reload",
			textReload ~= nil and textReload.image == nil and textReload.desc == "text only",
			tostring(textReload and textReload.desc))
		check("store/purge clears persisted received records",
			Store.purge() >= 1 and persisted.received["persisttext"] == nil,
			"record survived")

		Store.remember("PersistOff", card, "off test")
		Store.setSetting("persistReceived", false)
		local hasSaved = false
		for _ in pairs(persisted.received or {}) do
			hasSaved = true
		end
		check("store/persist off clears saved received records", hasSaved == false, "left records")
		check("store/persist off leaves the live cache until reload",
			Store.lookup("persistoff") ~= nil, "live cache vanished")
		Store.purge()

		check("store stamp survives a session", ns.Util.stamp() > 1000000000, ns.Util.stamp())
	end)

	restore()
	if not ok then
		check("store suite did not raise", false, err)
	end
end

ns.RegisterTests("store", Store.selfTest)
