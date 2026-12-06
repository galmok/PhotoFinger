local _, ns = ...

local Viewer = {}
ns.Viewer = Viewer

local PF = ns.PF

local MIN_ZOOM = 1
local MAX_ZOOM = 16
local DEFAULT_ZOOM = 8
local POOL_CAP = 4096
local PADDING = 12
local HEADER = 26
local FOOTER = 46
local PLAN_LINE_HEIGHT = 10
local PLAN_MAX_ROWS = 5

Viewer.MIN_ZOOM = MIN_ZOOM
Viewer.MAX_ZOOM = MAX_ZOOM
Viewer.POOL_CAP = POOL_CAP
Viewer.PLAN_MAX_ROWS = PLAN_MAX_ROWS
Viewer.PLAN_LINE_HEIGHT = PLAN_LINE_HEIGHT

local frame, content, title, planLine, statusLine, zoomInButton, zoomOutButton
local textures = {}
local poolSize = 0
local zoom = DEFAULT_ZOOM
local shown = nil
local shownIndex = 0

local function planForDisplay(text)
	return ns.Util.planDecode(text or "")
end

local function planRows(text)
	return math.min(PLAN_MAX_ROWS, math.max(1, ns.Util.planLineCount(text)))
end

local function footerHeight(rows)
	return FOOTER + (rows - 1) * PLAN_LINE_HEIGHT
end

function Viewer.planDisplay(text)
	return planForDisplay(text)
end

function Viewer.planRowCount(text)
	return planRows(text)
end

function Viewer.footerHeight(text)
	return footerHeight(planRows(text))
end

--------------------------------------------------------------------------------
-- run length encoding

-- Consecutive same colour pixels in a row become one texture. Runs never span a
-- row, and transparent pixels produce nothing at all, which is what keeps a
-- 64x64 image inside a sane texture count.
function Viewer.runs(img)
	local runs = {}
	local count = 0
	for y = 0, img.h - 1 do
		local rowStart = y * img.w
		local x = 0
		while x < img.w do
			local r, g, b = ns.Image.colorAt(img, rowStart + x + 1)
			if not r then
				x = x + 1
			else
				local length = 1
				while x + length < img.w do
					local r2, g2, b2 = ns.Image.colorAt(img, rowStart + x + length + 1)
					if r2 ~= r or g2 ~= g or b2 ~= b then
						break
					end
					length = length + 1
				end
				count = count + 1
				runs[count] = { x = x, y = y, w = length, r = r, g = g, b = b }
				x = x + length
			end
		end
	end
	return runs, count
end

--------------------------------------------------------------------------------
-- widgets

local function acquireTexture(index)
	if textures[index] then
		return textures[index]
	end
	if poolSize >= POOL_CAP then
		return nil
	end
	poolSize = poolSize + 1
	textures[poolSize] = content:CreateTexture(nil, "ARTWORK")
	textures[poolSize]:SetDrawLayer("ARTWORK")
	return textures[poolSize]
end

local function releaseFrom(index)
	for i = index, poolSize do
		local texture = textures[i]
		if texture then
			texture:Hide()
			texture:ClearAllPoints()
		end
	end
end

local function refreshZoomButtons()
	if not zoomInButton then
		return
	end
	zoomInButton:SetEnabled(zoom < MAX_ZOOM)
	zoomOutButton:SetEnabled(zoom > MIN_ZOOM)
end

local function build()
	if frame then
		return
	end

	frame = CreateFrame("Frame", "PhotoFingerViewer", UIParent, "BackdropTemplate")
	frame:SetSize(300, 300)
	frame:SetPoint("CENTER")
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:EnableMouseWheel(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:SetBackdrop(ns.dialogBackdrop)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	-- both windows share a stratum, so whichever was clicked last is the one on top
	frame:SetScript("OnMouseDown", function(self)
		self:Raise()
	end)

	-- the image area is bounded by a header band and a footer band, so nothing
	-- ever lands on top of the picture
	content = CreateFrame("Frame", nil, frame)
	content:SetPoint("TOPLEFT", PADDING, -(PADDING + HEADER))
	content:SetPoint("BOTTOMRIGHT", -PADDING, PADDING + FOOTER)

	-- an anchor given with only offsets is relative to the same corner of the
	-- parent, so a header must hang from TOPLEFT: BOTTOMLEFT with a negative y puts
	-- the text under the window instead of inside it
	title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", PADDING + 2, -(PADDING + 2))
	title:SetPoint("TOPRIGHT", -(PADDING + 34), -(PADDING + 2))
	title:SetJustifyH("CENTER")
	title:SetWordWrap(false)

	local closeButton = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	closeButton:SetSize(24, 24)
	closeButton:SetPoint("TOPRIGHT", -(PADDING - 4), -(PADDING - 4))
	closeButton:SetScript("OnClick", function()
		Viewer.close()
	end)

	planLine = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	planLine:SetPoint("BOTTOMLEFT", PADDING + 2, PADDING + 4)
	planLine:SetPoint("BOTTOMRIGHT", -PADDING - 2, PADDING + 4)
	planLine:SetJustifyH("LEFT")
	planLine:SetWordWrap(true)
	planLine:SetHeight(PLAN_LINE_HEIGHT)

	zoomOutButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	zoomOutButton:SetSize(28, 22)
	zoomOutButton:SetText("-")
	zoomOutButton:SetScript("OnClick", Viewer.zoomOut)

	zoomInButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	zoomInButton:SetSize(28, 22)
	zoomInButton:SetText("+")
	zoomInButton:SetScript("OnClick", Viewer.zoomIn)

	statusLine = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	statusLine:SetJustifyH("RIGHT")
	statusLine:SetWordWrap(false)

	-- the wheel zooms; paging stays on /pf next and /pf prev, because one wheel
	-- cannot serve both without the user guessing which one it is
	frame:SetScript("OnMouseWheel", function(_, delta)
		Viewer.setZoom(zoom + (delta > 0 and 1 or -1))
	end)
end

-- the footer band is sized from the decoded plan, so a five line card pushes the zoom buttons and
-- the status line upward instead of writing over them
local function relayoutFooter(text)
	local rows = planRows(text)
	planLine:ClearAllPoints()
	planLine:SetPoint("BOTTOMLEFT", PADDING + 2, PADDING + 4)
	planLine:SetPoint("BOTTOMRIGHT", -PADDING - 2, PADDING + 4)
	if type(planLine.SetHeight) == "function" then
		planLine:SetHeight(rows * PLAN_LINE_HEIGHT)
	end
	zoomOutButton:ClearAllPoints()
	zoomOutButton:SetPoint("BOTTOMLEFT", planLine, "TOPLEFT", 0, 4)
	zoomInButton:ClearAllPoints()
	zoomInButton:SetPoint("BOTTOMLEFT", zoomOutButton, "BOTTOMRIGHT", 4, 0)
	statusLine:ClearAllPoints()
	statusLine:SetPoint("BOTTOMRIGHT", planLine, "TOPRIGHT", -2, 4)
	return rows
end

-- The frame sizes itself to the image at the current zoom. There is no resize
-- grip: SetResizable alone would not give one, and a resized frame would clip the
-- content, which is anchored to the frame, not scaled with it.
local function fit(w, h, rows)
	local height = h * zoom + PADDING * 2 + HEADER + footerHeight(rows or 1)
	frame:SetSize(w * zoom + PADDING * 2, height)
	content:ClearAllPoints()
	content:SetPoint("TOPLEFT", PADDING, -(PADDING + HEADER))
	content:SetPoint("BOTTOMRIGHT", -PADDING, PADDING + footerHeight(rows or 1))
end

local function statusText(img, runCount)
	if ns.advanced() then
		return string.format("%s  %dx zoom  %d runs", ns.Image.describe(img), zoom, runCount)
	end
	return string.format("%s  %dx zoom", ns.Image.describe(img), zoom)
end

local function paint(img)
	local runs, count = Viewer.runs(img)
	if count > poolSize and count > POOL_CAP then
		return false, count
	end

	for i = 1, count do
		local run = runs[i]
		local texture = acquireTexture(i)
		if not texture then
			-- hide everything, including what was already placed: half an image on
			-- screen is worse than none
			releaseFrom(1)
			return false, count
		end
		texture:ClearAllPoints()
		texture:SetColorTexture(run.r / 255, run.g / 255, run.b / 255, 1)
		texture:SetSize(run.w * zoom, zoom)
		texture:SetPoint("BOTTOMLEFT", content, "TOPLEFT", run.x * zoom, -(run.y + 1) * zoom)
		texture:Show()
	end

	releaseFrom(count + 1)
	return true, count
end

--------------------------------------------------------------------------------
-- public

function Viewer.isOpen()
	return frame ~= nil and frame:IsShown()
end

function Viewer.current()
	return shown
end

function Viewer.show(name)
	local entry = ns.Store.lookup(name)
	if not entry then
		return nil, "nothing received from " .. tostring(name)
	end
	return Viewer.showEntry(entry)
end

function Viewer.showPF(pf, entry)
	if not pf then
		return nil, "nothing to show"
	end

	local image = pf.image
	local name = pf.name or pf.key or ""
	local desc = pf.desc
	if PF and PF.is(pf) then
		image = pf.image
		name = pf:displayName()
		desc = pf:planText()
	end
	if not image then
		return nil, "that PhotoFinger has no image"
	end
	if ns.addon.Locked() then
		return nil, "the client is not accepting addon messages right now"
	end

	build()

	local ok, runCount = paint(image)
	if not ok then
		ns.Util.Errorf("that image needs %d textures, the pool holds %d.", runCount, POOL_CAP)
		return nil, "too many runs"
	end

	shown = entry or pf
	shownIndex = entry and Viewer.indexOf(entry) or 0
	local shownPlan = planForDisplay(desc)
	title:SetText(name)
	planLine:SetText(shownPlan)
	statusLine:SetText(statusText(image, runCount))
	local rows = relayoutFooter(desc)
	fit(image.w, image.h, rows)
	refreshZoomButtons()

	frame:Show()
	frame:Raise()
	return true
end

function Viewer.showProfile()
	local pf = ns.Store.profilePF()
	if not pf then
		return nil, "no profile stored"
	end
	return Viewer.showPF(pf)
end

function Viewer.showEntry(entry)
	if not entry then
		return nil, "nothing to show"
	end
	if not entry.image then
		return nil, "that PhotoFinger has no image"
	end
	if PF then
		return Viewer.showPF(PF.fromEntry(entry), entry)
	end
	return Viewer.showPF(entry, entry)
end

function Viewer.setZoom(value)
	if type(value) ~= "number" then
		return
	end
	value = math.floor(value)
	if value < MIN_ZOOM then
		value = MIN_ZOOM
	end
	if value > MAX_ZOOM then
		value = MAX_ZOOM
	end
	if value == zoom then
		return
	end
	zoom = value
	refreshZoomButtons()

	if shown then
		local ok, runCount = paint(shown.image)
		if ok then
			local rows = relayoutFooter(shown.desc)
			fit(shown.image.w, shown.image.h, rows)
			statusLine:SetText(statusText(shown.image, runCount))
		end
	end
end

function Viewer.zoom()
	return zoom
end

function Viewer.zoomIn()
	Viewer.setZoom(zoom + 1)
end

function Viewer.zoomOut()
	Viewer.setZoom(zoom - 1)
end

-- the window itself, so the Browser and the inspect surface can raise or reuse it
function Viewer.frame()
	return frame
end

function Viewer.showStatus(message)
	if type(message) ~= "string" or not frame or not statusLine or not frame:IsShown() then
		return false
	end
	statusLine:SetText(message)
	return true
end

function Viewer.step(delta)
	if not shown then
		return
	end
	local order = Viewer.receivedOrder()
	if #order < 2 then
		return
	end
	shownIndex = shownIndex + (delta > 0 and 1 or -1)
	if shownIndex < 1 then
		shownIndex = #order
	end
	if shownIndex > #order then
		shownIndex = 1
	end
	Viewer.showEntry(order[shownIndex])
end

function Viewer.receivedOrder()
	local order = {}
	for _, entry in ipairs(ns.Store.order()) do
		if entry.image then
			order[#order + 1] = entry
		end
	end
	return order
end

-- 0 when the entry is not a received one, e.g. the local profile
function Viewer.indexOf(entry)
	local order = Viewer.receivedOrder()
	for i = 1, #order do
		if order[i] == entry then
			return i
		end
	end
	return 0
end

function Viewer.poolSize()
	return poolSize
end

function Viewer.close()
	if frame then
		frame:Hide()
	end
	shown = nil
end

--------------------------------------------------------------------------------
-- commands

ns.RegisterCommand("view", "show a received PhotoFinger, or your own profile", function(input)
	if input == "" or input == "me" then
		local ok, why = Viewer.showProfile()
		if not ok then
			ns.Util.Errorf("%s", tostring(why))
		end
		return
	end
	local opened, shownWhy = Viewer.show(input)
	if not opened then
		ns.Util.Errorf("%s", tostring(shownWhy))
	end
end)

ns.RegisterCommand("zoom", "set the pixel size, 1 to 16", function(input)
	local value = tonumber(input)
	if not value then
		ns.Util.Printf("zoom is %d (range %d to %d).", zoom, MIN_ZOOM, MAX_ZOOM)
		return
	end
	Viewer.setZoom(value)
end)

ns.RegisterCommand("next", "show the next received PhotoFinger", function()
	Viewer.step(1)
end)

ns.RegisterCommand("prev", "show the previous received PhotoFinger", function()
	Viewer.step(-1)
end)

--------------------------------------------------------------------------------
-- checks

function Viewer.selfTest(check)
	local flat = ns.Image.new(8, 4, "pal8")
	ns.Image.setPalette(flat, { { 10, 20, 30 } })
	for i = 1, 32 do
		ns.Image.setIndex(flat, i, 1)
	end
	local runs, count = Viewer.runs(flat)
	check("viewer/flat image is one run per row", count == 4, count)
	check("viewer/flat run spans the row", runs[1].w == 8 and runs[1].x == 0, runs[1].w)
	check("viewer/flat runs are stacked", runs[4].y == 3, runs[4].y)

	local stripes = ns.Image.new(8, 2, "pal8")
	ns.Image.setPalette(stripes, { { 255, 0, 0 }, { 0, 255, 0 } })
	for y = 0, 1 do
		for x = 0, 7 do
			ns.Image.setIndex(stripes, y * 8 + x + 1, (x % 2) + 1)
		end
	end
	local stripeRuns, stripeCount = Viewer.runs(stripes)
	check("viewer/alternating pixels give one run per pixel", stripeCount == 16, stripeCount)
	local spansRow = false
	for i = 1, stripeCount do
		if stripeRuns[i].w > 1 then
			spansRow = true
		end
	end
	check("viewer/alternating runs are single pixels", not spansRow, "a run spans two pixels")

	local empty = ns.Image.new(6, 6, "pal8")
	local emptyCount = select(2, Viewer.runs(empty))
	check("viewer/transparent image has no runs", emptyCount == 0, emptyCount)

	local edges = ns.Image.new(4, 2, "pal8")
	ns.Image.setPalette(edges, { { 1, 2, 3 }, { 4, 5, 6 } })
	ns.Image.setIndex(edges, 1, 1)
	ns.Image.setIndex(edges, 2, 1)
	ns.Image.setIndex(edges, 3, 2)
	ns.Image.setIndex(edges, 4, 2)
	ns.Image.setIndex(edges, 5, 2)
	ns.Image.setIndex(edges, 6, 2)
	ns.Image.setIndex(edges, 7, 1)
	ns.Image.setIndex(edges, 8, 1)
	local edgeRuns, edgeCount = Viewer.runs(edges)
	check("viewer/row boundary splits a run", edgeCount == 4, edgeCount)
	check("viewer/the second row starts a new run",
		edgeRuns[3].x == 0 and edgeRuns[3].y == 1 and edgeRuns[3].w == 2,
		edgeRuns[3].x .. "," .. edgeRuns[3].y .. "," .. edgeRuns[3].w)

	local crossed = 0
	for i = 1, edgeCount do
		if edgeRuns[i].x + edgeRuns[i].w > edges.w then
			crossed = crossed + 1
		end
	end
	check("viewer/no run crosses the row end", crossed == 0, crossed .. " runs cross")

	local card = ns.Image.testCard(32, 32)
	local cardRuns, cardCount = Viewer.runs(card)
	check("viewer/test card stays inside the pool", cardCount <= Viewer.POOL_CAP, cardCount)
	check("viewer/run count is below the pixel count", cardCount < 32 * 32, cardCount)
	local covered = 0
	for i = 1, cardCount do
		covered = covered + cardRuns[i].w
	end
	check("viewer/runs cover every opaque pixel", covered == 32 * 32, covered)

	local noise = ns.Image.new(16, 16, "rgb24")
	noise.pixels = ns.Util.Noise(16 * 16 * 3, 31337)
	local noiseCount = select(2, Viewer.runs(noise))
	check("viewer/noise worst case is one run per pixel", noiseCount == 16 * 16, noiseCount)

	-- this is what POOL_CAP is sized against: a MAX_DIM noise image is the legal
	-- worst case, and it must still render rather than be refused
	local worst = ns.Image.new(ns.Image.MAX_DIM, ns.Image.MAX_DIM, "rgb24")
	worst.pixels = ns.Util.Noise(ns.Image.MAX_DIM * ns.Image.MAX_DIM * 3, 7)
	local worstCount = select(2, Viewer.runs(worst))
	check("viewer/the pool covers the worst case at MAX_DIM",
		worstCount <= Viewer.POOL_CAP, worstCount .. " runs against a pool of " .. Viewer.POOL_CAP)

	check("viewer/zoom starts inside the range",
		Viewer.zoom() >= Viewer.MIN_ZOOM and Viewer.zoom() <= Viewer.MAX_ZOOM, Viewer.zoom())
	Viewer.setZoom(-5)
	check("viewer/zoom clamps low", Viewer.zoom() == Viewer.MIN_ZOOM, Viewer.zoom())
	Viewer.setZoom(999)
	check("viewer/zoom clamps high", Viewer.zoom() == Viewer.MAX_ZOOM, Viewer.zoom())

	-- a stored plan carries escaped newlines; the window decodes them, and the footer band
	-- grows only far enough to hold the decoded text
	check("viewer/a stored escaped newline decodes for display",
		Viewer.planDisplay("one\\ntwo") == "one\ntwo", "|" .. Viewer.planDisplay("one\\ntwo") .. "|")
	check("viewer/a stored plan reports its display row count",
		Viewer.planRowCount("one\\ntwo") == 2, Viewer.planRowCount("one\\ntwo"))
	check("viewer/an empty plan keeps one footer row",
		Viewer.footerHeight("") == Viewer.footerHeight("one"),
		Viewer.footerHeight("") .. " against " .. Viewer.footerHeight("one"))
	check("viewer/a second plan row grows the footer band",
		Viewer.footerHeight("one\\ntwo") == Viewer.footerHeight("one") + Viewer.PLAN_LINE_HEIGHT,
		Viewer.footerHeight("one\\ntwo") .. " against " .. Viewer.footerHeight("one"))
	check("viewer/the footer stops at PLAN_MAX_ROWS",
		Viewer.footerHeight("a\\nb\\nc\\nd\\ne\\nf")
			== Viewer.footerHeight("a") + (Viewer.PLAN_MAX_ROWS - 1) * Viewer.PLAN_LINE_HEIGHT,
		Viewer.footerHeight("a\\nb\\nc\\nd\\ne\\nf"))

	-- the widget path. The shim only implements the methods the add-on actually
	-- calls, so a typo here raises instead of silently doing nothing.
	local entry = { name = "Tester", image = ns.Image.testCard(16, 16), desc = "hello" }
	local expected = select(2, Viewer.runs(entry.image))
	local poolBefore = Viewer.poolSize()
	local opened = Viewer.showEntry(entry)
	check("viewer/showEntry opens", opened == true, tostring(opened))
	check("viewer/the frame is shown", Viewer.isOpen() == true, Viewer.isOpen())
	check("viewer/the shown entry is remembered", Viewer.current() == entry, tostring(Viewer.current()))
	check("viewer/the pool covers the run count", Viewer.poolSize() == math.max(poolBefore, expected),
		Viewer.poolSize() .. " textures against " .. expected .. " runs and " .. poolBefore
			.. " existing textures")

	local poolAfter = Viewer.poolSize()
	Viewer.setZoom(2)
	check("viewer/the zoom took", Viewer.zoom() == 2, Viewer.zoom())
	check("viewer/repainting at another zoom does not grow the pool",
		Viewer.poolSize() == poolAfter, Viewer.poolSize())

	check("viewer/a smaller image is accepted", Viewer.showEntry(
		{ name = "Small", image = ns.Image.testCard(4, 4), desc = "" }) == true, "rejected")
	check("viewer/a smaller image reuses the pool", Viewer.poolSize() == poolAfter, Viewer.poolSize())

	-- the controls the user actually touches. GetScript is the only supported way
	-- back to a script the client installed, in game and out
	local window = Viewer.frame()
	local wheel = window:GetScript("OnMouseWheel")
	check("viewer/the wheel handler is installed", wheel ~= nil, "no OnMouseWheel script")
	Viewer.setZoom(8)
	local wheelZoom = Viewer.zoom()
	if wheel then
		wheel(window, 1)
		check("viewer/the wheel zooms in", Viewer.zoom() == wheelZoom + 1, Viewer.zoom())
		wheel(window, -1)
		check("viewer/the wheel zooms out", Viewer.zoom() == wheelZoom, Viewer.zoom())
	end
	Viewer.zoomIn()
	check("viewer/the plus button zooms in", Viewer.zoom() == wheelZoom + 1, Viewer.zoom())
	Viewer.zoomOut()
	Viewer.zoomOut()
	check("viewer/the minus button zooms out", Viewer.zoom() == wheelZoom - 1, Viewer.zoom())
	Viewer.setZoom(Viewer.MAX_ZOOM)
	Viewer.zoomIn()
	check("viewer/zoom in stops at the ceiling", Viewer.zoom() == Viewer.MAX_ZOOM, Viewer.zoom())
	Viewer.setZoom(Viewer.MIN_ZOOM)
	Viewer.zoomOut()
	check("viewer/zoom out stops at the floor", Viewer.zoom() == Viewer.MIN_ZOOM, Viewer.zoom())

	check("viewer/an entry with no image is refused",
		Viewer.showEntry({ name = "Bare" }) == nil, "accepted")

	-- paging through received entries; the cache is restored afterwards so the
	-- other suites keep their assumptions about it
	local saved = {}
	for key, value in pairs(ns.Store.received) do
		saved[key] = value
	end
	wipe(ns.Store.received)
	local alpha = ns.Store.remember("Alpha", ns.Image.testCard(4, 4), "a")
	local beta = ns.Store.remember("Beta", ns.Image.testCard(4, 4), "b")
	-- stamp() is whole seconds, so two remembers can land in the same one and make
	-- the ordering check depend on a clock tick; pin them instead
	alpha.when, beta.when = 1000, 2000
	local order = Viewer.receivedOrder()
	check("viewer/received entries are listed", #order == 2, #order)
	check("viewer/the list is newest first",
		order[1].name == "Beta" and order[2].name == "Alpha",
		order[1].name .. " then " .. order[2].name)
	Viewer.showEntry(order[1])
	check("viewer/the shown entry is located in the list",
		Viewer.indexOf(order[1]) == 1, Viewer.indexOf(order[1]))
	check("viewer/the profile is not in the list", Viewer.indexOf(entry) == 0, Viewer.indexOf(entry))
	Viewer.step(1)
	check("viewer/step advances", Viewer.current() == order[2],
		tostring(Viewer.current() and Viewer.current().name))
	Viewer.step(-1)
	check("viewer/step goes back", Viewer.current() == order[1],
		tostring(Viewer.current() and Viewer.current().name))

	Viewer.close()
	check("viewer/close hides the frame", Viewer.isOpen() == false, Viewer.isOpen())
	check("viewer/close clears the shown entry", Viewer.current() == nil, tostring(Viewer.current()))

	wipe(ns.Store.received)
	for key, value in pairs(saved) do
		ns.Store.received[key] = value
	end
	Viewer.setZoom(8)
end

ns.RegisterTests("viewer", Viewer.selfTest)
