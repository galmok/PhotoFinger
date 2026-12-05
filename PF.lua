local _, ns = ...

local PF = {}
ns.PF = PF
PF.__index = PF

local PLAN_LIMIT = 512

-- the stored plan is always the printable wire form: real newlines become two-byte escapes and
-- a literal backslash becomes two backslashes. This makes the same normaliser available to the
-- editor, Comm and the store, so "what the user typed" and "what is stored" cannot quietly drift.
function PF.normalizePlan(text, limit)
	return ns.Util.planEncode(ns.Util.planDecode(text), limit or PLAN_LIMIT)
end

function PF.imageChecksum(image)
	if not image then
		return nil
	end
	local bytes, serializeError = ns.Image.serialized(image)
	if not bytes then
		return nil, serializeError
	end
	return ns.Codec.ChecksumHex(bytes)
end

function PF.canonicalImageBytes(image, keepUnused)
	if not image then
		return nil
	end

	local img = image
	if not keepUnused then
		local clean = ns.Image.defragment(image)
		if clean then
			img = clean
		end
	end
	return ns.Image.serialized(img)
end

function PF.imagesEqual(a, b, keepUnused)
	if a == nil or b == nil then
		return false
	end
	if a == b then
		return true
	end

	local aBytes = PF.canonicalImageBytes(a, keepUnused)
	local bBytes = PF.canonicalImageBytes(b, keepUnused)
	return aBytes ~= nil and bBytes ~= nil and aBytes == bBytes
end

-- identity is content, not the name under which a card arrived and not the time it was seen.
-- Two different received PhotoFingers may be identical, and two PF records with the same pixels
-- and the same plan are the same card even if every metadata field differs.
function PF.matchesImagePlan(image, plan, otherImage, otherPlan)
	if PF.normalizePlan(plan) ~= PF.normalizePlan(otherPlan) then
		return false
	end

	if image == nil or otherImage == nil then
		return image == nil and otherImage == nil
	end

	return PF.imagesEqual(image, otherImage)
end

function PF.new(image, desc, opts)
	opts = opts or {}

	local self = setmetatable({
		image = image,
		desc = PF.normalizePlan(desc, opts.planLimit),
		key = opts.key,
		name = opts.name,
		gid = opts.gid,
		when = opts.when or opts.updated,
		sum = opts.sum,
		source = opts.source,
	}, PF)

	if self.sum == nil then
		self.sum = PF.imageChecksum(self.image)
	end
	return self
end

function PF.fromImage(image, desc, opts)
	return PF.new(image, desc, opts)
end

function PF.is(value)
	return type(value) == "table" and getmetatable(value) == PF
end

function PF.fromEntry(entry)
	if PF.is(entry) then
		return entry
	end
	if type(entry) ~= "table" then
		return nil, "not a PhotoFinger entry"
	end

	return PF.new(entry.image, entry.desc, {
		key = entry.key,
		name = entry.name,
		gid = entry.gid,
		when = entry.when or entry.updated,
		sum = entry.sum,
		source = entry.source or "received",
	})
end

function PF:hasImage()
	return self.image ~= nil
end

function PF:planText()
	return self.desc
end

function PF:description()
	return ns.Util.planDecode(self.desc)
end

function PF:displayName()
	return self.name or self.key or ""
end

function PF:updated()
	return self.when
end

function PF:checksum()
	return self.sum or PF.imageChecksum(self.image)
end

function PF:describe()
	return self.image and ns.Image.describe(self.image) or "plan only"
end

function PF:canonicalBytes(keepUnused)
	return PF.canonicalImageBytes(self.image, keepUnused)
end

function PF.equals(a, b)
	if not a or not b then
		return false
	end

	if not PF.is(a) then
		a = PF.fromEntry(a)
	end
	if not PF.is(b) then
		b = PF.fromEntry(b)
	end
	if not a or not b then
		return false
	end

	return PF.matchesImagePlan(a.image, a.desc, b.image, b.desc)
end

function PF.matches(pf, image, planText)
	if not PF.is(pf) then
		pf = PF.fromEntry(pf)
	end
	if not pf then
		return false
	end
	return PF.matchesImagePlan(pf.image, pf.desc, image, planText)
end

-- editing is always done on a copy: received cards are immutable, and a saved profile can be
-- reopened by the viewer, browser or tooltip while the editor holds its own working copy.
function PF.copyForEditing(source)
	local pf = source
	if not PF.is(pf) then
		pf = PF.fromEntry(pf)
	end
	if not pf then
		return nil, "not a PhotoFinger"
	end
	if not pf.image then
		return nil, "that PhotoFinger has no image"
	end

	local copied, copyError = ns.Image.copy(pf.image)
	if not copied then
		return nil, copyError
	end

	return PF.new(copied, pf.desc, {
		key = pf.key,
		name = pf.name,
		gid = pf.gid,
		when = pf.when,
		sum = pf.sum,
		source = "edit",
	})
end

function PF.copyAsOwn(source)
	local pf = source
	if not PF.is(pf) then
		pf = PF.fromEntry(pf)
	end
	if not pf then
		return nil, "not a PhotoFinger"
	end

	local copied = PF.new(pf.image, pf.desc, {
		name = pf.name,
		when = ns.Util.stamp(),
		source = "own-copy",
	})
	if copied.image then
		copied.sum = pf.sum or PF.imageChecksum(copied.image)
	end
	return copied
end

function PF.selfTest(check)
	local base = ns.Image.new(16, 16, "pal8")
	ns.Image.setPalette(base, {
		{ 10, 20, 30 },
		{ 200, 10, 10 },
		{ 0, 255, 0 },
	})
	ns.Image.setIndex(base, 1, 1)

	local raw = PF.new(base, "one\ntwo", { name = "A", when = 10 })
	check("pf/new escapes a raw newline into the stored plan", raw.desc == "one\\ntwo", raw.desc)
	check("pf/description decodes the stored plan", raw:description() == "one\ntwo", raw:description())

	local escaped = PF.new(base, "one\\ntwo")
	check("pf/escaped plan text stays stable", escaped.desc == "one\\ntwo", escaped.desc)
	check("pf/PF objects report as PF objects", PF.is(raw) and not PF.is(base), "wrong object test")

	local twin = PF.new(ns.Image.copy(base), "one\\ntwo", { name = "B", when = 20 })
	check("pf/equal image and plan compare equal", PF.equals(raw, twin) and raw:equals(twin), "not equal")
	check("pf/name and timestamp do not decide identity", PF.equals(raw, twin), "metadata made them differ")

	local gidA, gidB = ns.Util.NewGuid(), ns.Util.NewGuid()
	local withGid = PF.new(ns.Image.copy(base), "one\\ntwo", { name = "G", gid = gidA })
	check("pf/gid is carried on a PF", withGid.gid == gidA, tostring(withGid.gid))
	local otherGid = PF.new(ns.Image.copy(base), "one\\ntwo", { name = "H", gid = gidB })
	check("pf/gid does not decide identity", PF.equals(withGid, otherGid), "a guid made cards differ")

	local other = ns.Image.copy(base)
	ns.Image.setIndex(other, 1, 2)
	check("pf/different pixels do not compare equal", not PF.equals(raw, PF.new(other, "one\\ntwo")), "equal anyway")
	check("pf/different plan text does not compare equal", not PF.equals(raw, PF.new(base, "changed")), "equal anyway")
	check("pf/matches catches a changed image", raw:matches(base, "one\\ntwo") == true
		and raw:matches(other, "one\\ntwo") == false, "wrong match")
	check("pf/matches catches a changed plan", raw:matches(base, "changed") == false
		and raw:matches(base, "one\\ntwo") == true, "wrong plan match")

	local unused = ns.Image.new(16, 16, "pal8")
	ns.Image.setPalette(unused, {
		{ 10, 20, 30 },
		{ 200, 10, 10 },
		{ 0, 255, 0 },
	})
	ns.Image.setIndex(unused, 1, 1)
	local tidy, dropped = ns.Image.defragment(unused)
	check("pf/defragmenting an unused color does not change equality",
		tidy ~= nil and dropped == 2 and PF.equals(PF.new(unused, "same"), PF.new(tidy, "same")),
		tostring(dropped))

	local edited = PF.copyForEditing(raw)
	check("pf/copyForEditing copies the image", edited ~= nil and edited.image ~= base,
		tostring(edited and edited.image))
	if edited then
		ns.Image.setIndex(edited.image, 1, 2)
		check("pf/copying for editing does not write the source card",
			ns.Image.indexAt(base, 1) == 1 and ns.Image.indexAt(edited.image, 1) == 2,
			tostring(ns.Image.indexAt(base, 1)) .. " against " .. tostring(ns.Image.indexAt(edited.image, 1)))
	end

	local entry = PF.fromEntry({
		key = "peer",
		name = "Peer",
		image = base,
		desc = "one\\ntwo",
		when = 30,
	})
	check("pf/a received entry becomes a PF",
		entry ~= nil and entry.name == "Peer" and entry.image == base and entry:updated() == 30,
		tostring(entry and entry.name))

	local planOnly = PF.fromEntry({ key = "note", name = "Note", desc = "note text" })
	check("pf/a plan-only entry remains a PF",
		planOnly ~= nil and planOnly.image == nil and planOnly:describe() == "plan only",
		planOnly and planOnly:describe())
end

ns.RegisterTests("pf", PF.selfTest)