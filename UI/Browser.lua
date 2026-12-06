local _, ns = ...

local Browser = {}
ns.Browser = Browser

local WIDTH = 400
local PADDING = 12
local HEADER = 26
local FOOTER = 26
local ROW_H = 34
local VISIBLE_ROWS = 6
local MAX_ROWS = 64
local SCROLLBAR = 24

Browser.ROW_H = ROW_H
Browser.VISIBLE_ROWS = VISIBLE_ROWS
Browser.MAX_ROWS = MAX_ROWS

local frame, scrollFrame, scrollChild, title, statusLine
local viewButton, copyButton, requestButton, deleteButton
local rows = {}
local shown = {}
local selectedKey = nil

--------------------------------------------------------------------------------
-- rows

local function rowWidth()
	return WIDTH - PADDING * 2 - SCROLLBAR
end

local function makeRow(index)
	local row = CreateFrame("Button", nil, scrollChild)
	row:SetSize(rowWidth(), ROW_H)
	row:SetPoint("TOPLEFT", scrollChild, "TOPLEFT", 0, -(index - 1) * ROW_H)

	local highlight = row:CreateTexture(nil, "BACKGROUND")
	highlight:SetAllPoints(row)
	highlight:SetColorTexture(0.2, 0.4, 0.8, 0.35)
	highlight:Hide()

	local name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	name:SetPoint("TOPLEFT", 8, -4)

	local meta = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	meta:SetPoint("TOPLEFT", 8, -20)

	row.highlight = highlight
	row.nameLine = name
	row.metaLine = meta
	row.index = index
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row:SetScript("OnClick", function(_, button)
		Browser.selectEntry(shown[row.index])
		if button == "RightButton" then
			Browser.view()
		end
	end)

	rows[index] = row
	return row
end

local function describe(entry)
	local what = entry.image and ns.Image.describe(entry.image) or "plan only"
	if ns.advanced() then
		return string.format("%s  %s  %s", what, entry.sum or "no checksum",
			ns.Util.formatStamp(entry.when))
	end
	return string.format("%s  %s", what, ns.Util.formatStamp(entry.when))
end

local function hasImage(key)
	local entry = ns.Store.received[key]
	return entry ~= nil and entry.image ~= nil
end

local function paintRow(index)
	local row = rows[index] or makeRow(index)
	local entry = shown[index]

	row:Show()
	row.nameLine:SetText(entry.name or "")
	row.metaLine:SetText(describe(entry))
	if entry.key == selectedKey then
		row.highlight:Show()
	else
		row.highlight:Hide()
	end

	return row
end

local function hideFrom(index)
	for i = index, #rows do
		local row = rows[i]
		if not row then
			break
		end
		row:Hide()
	end
end

--------------------------------------------------------------------------------
-- window

local function build()
	if frame then
		return
	end

	frame = CreateFrame("Frame", "PhotoFingerBrowser", UIParent, "BackdropTemplate")
	frame:SetSize(WIDTH, HEADER + FOOTER + PADDING * 2 + VISIBLE_ROWS * ROW_H)
	frame:SetPoint("CENTER")
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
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

	title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", PADDING + 2, -(PADDING + 2))
	title:SetPoint("TOPRIGHT", -(PADDING + 34), -(PADDING + 2))
	title:SetJustifyH("CENTER")
	title:SetText("Received PhotoFingers")

	local closeButton = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	closeButton:SetSize(24, 24)
	closeButton:SetPoint("TOPRIGHT", -(PADDING - 4), -(PADDING - 4))
	closeButton:SetScript("OnClick", function()
		Browser.close()
	end)

	scrollFrame = CreateFrame("ScrollFrame", "PhotoFingerBrowserScrollFrame", frame,
		"UIPanelScrollFrameTemplate")
	scrollFrame:SetPoint("TOPLEFT", PADDING, -(PADDING + HEADER))
	-- the template puts its scrollbar just outside the right edge of the scroll
	-- frame, so the frame is pulled in by that much or the bar lands off the window
	scrollFrame:SetPoint("BOTTOMRIGHT", -(PADDING + SCROLLBAR), PADDING + FOOTER)

	scrollChild = CreateFrame("Frame", nil, scrollFrame)
	scrollChild:SetWidth(rowWidth())
	scrollChild:SetHeight(0)
	scrollFrame:SetScrollChild(scrollChild)

	viewButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	viewButton:SetSize(64, 22)
	viewButton:SetPoint("BOTTOMLEFT", PADDING, PADDING)
	viewButton:SetText("View")
	viewButton:SetScript("OnClick", function()
		local ok, why = Browser.view()
		if not ok then
			ns.Util.Errorf("%s", tostring(why))
		end
	end)

	copyButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	copyButton:SetSize(64, 22)
	copyButton:SetPoint("BOTTOMLEFT", viewButton, "BOTTOMRIGHT", 4, 0)
	copyButton:SetText("Copy")
	copyButton:SetScript("OnClick", function()
		local pf, second = Browser.copySelected("all")
		if not pf then
			ns.Util.Errorf("%s", tostring(second))
			return
		end
		ns.Util.Printf("copied %s as your PhotoFinger: %s, sum %s.",
			tostring(second),
			tostring(pf and pf:describe() or "saved"),
			tostring(pf and pf:checksum() or "?"))
	end)

	requestButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	requestButton:SetSize(96, 22)
	requestButton:SetPoint("BOTTOMLEFT", copyButton, "BOTTOMRIGHT", 4, 0)
	requestButton:SetText("Re-request")
	requestButton:SetScript("OnClick", function()
		local entry = Browser.selected()
		local id, why = Browser.rerequest()
		if not id then
			ns.Util.Errorf("%s", tostring(why))
		elseif entry then
			ns.Util.Printf("requested a PhotoFinger from %s.", entry.name)
		end
	end)

	deleteButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	deleteButton:SetSize(64, 22)
	deleteButton:SetPoint("BOTTOMLEFT", requestButton, "BOTTOMRIGHT", 4, 0)
	deleteButton:SetText("Delete")
	deleteButton:SetScript("OnClick", function()
		local name = Browser.deleteSelected()
		if not name then
			ns.Util.Errorf("nothing is selected")
		else
			ns.Util.Printf("deleted %s.", name)
		end
	end)

	statusLine = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	statusLine:SetPoint("BOTTOMRIGHT", -PADDING - 2, PADDING + 4)
end

--------------------------------------------------------------------------------
-- public

function Browser.isOpen()
	return frame ~= nil and frame:IsShown()
end

function Browser.entries()
	return shown
end

function Browser.rowCount()
	return #shown
end

function Browser.selected()
	if selectedKey == nil then
		return nil
	end
	return ns.Store.received[selectedKey]
end

function Browser.frame()
	return frame
end

function Browser.scrollHeight()
	return scrollChild:GetHeight()
end

-- what a row actually says, for the checks and for anything that needs to audit
-- the list without reading widgets
function Browser.rowText(index)
	local row = rows[index]
	if not row then
		return nil
	end
	return row.nameLine:GetText(), row.metaLine:GetText()
end

function Browser.refresh()
	local all = ns.Store.order()
	shown = {}
	for i = 1, math.min(#all, MAX_ROWS) do
		shown[i] = all[i]
	end

	-- drop a selection whose entry vanished before anything is painted, or a stale
	-- key would light up a row that no longer belongs to it
	if selectedKey and not ns.Store.received[selectedKey] then
		selectedKey = nil
	end

	-- shown is populated even before the window exists, so rowCount and entries are
	-- usable without opening it; painting needs the widgets
	if not frame then
		return
	end

	for i = 1, #shown do
		paintRow(i)
	end
	hideFrom(#shown + 1)

	-- the child height is the arithmetic that drives the scrollbar; the template
	-- computes the scroll range from it, so do not set the range by hand
	scrollChild:SetHeight(#shown * ROW_H)

	if #all > #shown then
		statusLine:SetText(string.format("%d received, showing %d", #all, #shown))
	else
		statusLine:SetText(string.format("%d received", #all))
	end

	local hasSelection = selectedKey ~= nil
	viewButton:SetEnabled(hasSelection and hasImage(selectedKey))
	copyButton:SetEnabled(hasSelection)
	requestButton:SetEnabled(hasSelection)
	deleteButton:SetEnabled(hasSelection)
end

function Browser.select(name)
	local entry = ns.Store.lookup(name)
	if not entry then
		return false
	end
	return Browser.selectEntry(entry)
end

function Browser.selectEntry(entry)
	if not entry then
		return false
	end
	selectedKey = entry.key
	Browser.refresh()
	return true
end

function Browser.view()
	local entry = Browser.selected()
	if not entry then
		return nil, "nothing is selected"
	end
	if not entry.image then
		return nil, "that PhotoFinger has no image"
	end
	return ns.Viewer.showEntry(entry)
end

function Browser.rerequest()
	local entry = Browser.selected()
	if not entry then
		return nil, "nothing is selected"
	end
	local target = ns.Util.playerTarget(entry.name) or entry.name
	local id, why = ns.Comm.request(target)
	if not id then
		return nil, why
	end
	return id
end

function Browser.deleteSelected()
	local entry = Browser.selected()
	if not entry then
		return nil, "nothing is selected"
	end
	local name = entry.name
	ns.Store.forget(name)
	selectedKey = nil
	Browser.refresh()
	return name
end

function Browser.copySelected(mode)
	local entry = Browser.selected()
	if not entry then
		return nil, "nothing is selected"
	end
	local saved, why = ns.Store.copyReceivedAsOwn(entry.name, mode or "all")
	if not saved then
		return nil, why
	end
	return ns.Store.profilePF(), entry.name
end

function Browser.showStatus(message)
	if not frame or not statusLine or not Browser.isOpen() then
		return false
	end
	if type(message) ~= "string" or message == "" then
		Browser.refresh()
		return true
	end
	statusLine:SetText(message)
	return true
end

function Browser.open(name)
	build()
	if name and name ~= "" then
		Browser.select(name)
	else
		Browser.refresh()
	end
	frame:Show()
	frame:Raise()
	return true
end

function Browser.close()
	if frame then
		frame:Hide()
	end
end

ns.addon.Subscribe("PhotoFingerReceived", function()
	if Browser.isOpen() then
		Browser.refresh()
	end
end)

--------------------------------------------------------------------------------
-- commands

ns.RegisterCommand("browse", "list the received PhotoFingers", function(input)
	Browser.open(input)
end)

--------------------------------------------------------------------------------
-- checks

local function browserCopyChecks(check)
	local db = ns.Store.init()
	local savedProfile = db and db.profile
	local savedReceived = {}
	for key, value in pairs(ns.Store.received) do
		savedReceived[key] = value
	end

	local ran, why = pcall(function()
		local pf, copiedName, copyError = Browser.copySelected("text")
		local profile = ns.Store.profile()
		check("browser/copySelected copies text from the selected entry",
			pf ~= nil and copiedName ~= nil and profile ~= nil
				and profile.desc == "text only",
			tostring(copyError))
		local stored = ns.Store.profilePF()
		check("browser/copySelected leaves a readable profile",
			stored ~= nil and stored:planText() == "text only", "profile unreadable")
	end)

	if db then
		db.profile = savedProfile
	end
	wipe(ns.Store.received)
	for key, value in pairs(savedReceived) do
		ns.Store.received[key] = value
	end
	check("browser/copy checks put the profile and list back",
		ns.Store.profile() == savedProfile and ns.Store.lookup("gamma") ~= nil,
		"state was left changed")
	if not ran then
		check("browser/the copy checks did not raise", false, why)
	end
end

function Browser.selfTest(check)
	local saved = {}
	for key, value in pairs(ns.Store.received) do
		saved[key] = value
	end
	-- advanced is a persisted user setting and this suite paints with it twice, so it is
	-- pinned and restored: the first version left it off, which quietly turned the user's
	-- development mode off as a side effect of /pf selftest
	local savedAdvanced = ns.Store.setting("advanced", false)
	ns.Store.setSetting("advanced", false)
	wipe(ns.Store.received)
	selectedKey = nil
	-- /pf browse may already have opened the window in the harness, so start from a
	-- known state rather than assuming nobody opened it
	Browser.close()

	local card = ns.Image.testCard(8, 8)
	local first = ns.Store.remember("Alpha", card, "first plan")
	local second = ns.Store.remember("Beta", card, "second plan")
	-- pinned relative to now rather than absolute: an absolute stamp lands in 1970 and a
	-- failure detail then reads like a data bug, while receive order still has to be pinned
	-- because Store.remember stamps with whole seconds
	local base = ns.Util.stamp()
	first.when, second.when = base - 3600, base - 1800

	local safe, why = pcall(Browser.refresh)
	check("browser/refresh before the window exists is safe", safe, why)
	check("browser/entries are listed before opening", Browser.rowCount() == 2, Browser.rowCount())
	check("browser/the window is not open yet", Browser.isOpen() == false, Browser.isOpen())

	Browser.open()
	check("browser/the window opens", Browser.isOpen() == true, Browser.isOpen())
	check("browser/both entries are listed", Browser.rowCount() == 2, Browser.rowCount())
	check("browser/the list is newest first",
		Browser.entries()[1].name == "Beta" and Browser.entries()[2].name == "Alpha",
		Browser.entries()[1].name .. " then " .. Browser.entries()[2].name)
	-- the client adjusts the scroll child by a fraction of a pixel, so geometry is
	-- compared with a tolerance rather than exactly
	local height = Browser.scrollHeight()
	check("browser/the scroll child is as tall as the rows",
		math.abs(height - 2 * Browser.ROW_H) < 0.01, height)

	local name, meta = Browser.rowText(1)
	check("browser/the row shows the sender name", name == "Beta", tostring(name))
	check("browser/the row shows the size and format",
		meta ~= nil and meta:find("8x8", 1, true) ~= nil, tostring(meta))
	check("browser/the row does not show the plan text",
		meta ~= nil and not meta:find("second plan", 1, true), tostring(meta))

	ns.Store.setSetting("advanced", true)
	Browser.refresh()
	local advancedMeta = select(2, Browser.rowText(1))
	ns.Store.setSetting("advanced", false)
	Browser.refresh()
	-- the assertion is about the checksum being there and not being there, not about the
	-- length: a baseline that already carries it means the pin above failed, and a length
	-- compare calls that a pass
	local sum = tostring(Browser.entries()[1].sum)
	check("browser/advanced mode adds the checksum",
		advancedMeta ~= nil and meta ~= nil
		and advancedMeta:find(sum, 1, true) ~= nil
		and meta:find(sum, 1, true) == nil,
		tostring(meta) .. " / " .. tostring(advancedMeta))

	check("browser/select by name works", Browser.select("alpha") == true, "not selected")
	check("browser/the selection is reported",
		Browser.selected() ~= nil and Browser.selected().name == "Alpha",
		tostring(Browser.selected() and Browser.selected().name))
	check("browser/select on an unknown name is false", Browser.select("nobody") == false, "selected anyway")

	local opened = Browser.view()
	check("browser/view opens the viewer", opened == true, tostring(opened))
	check("browser/the viewer shows the selected entry",
		ns.Viewer.current() == Browser.selected(), "wrong entry")

	local before = Browser.rowCount()
	local deleted = Browser.deleteSelected()
	check("browser/delete returns the name it removed", deleted == "Alpha", tostring(deleted))
	check("browser/delete drops a row", Browser.rowCount() == before - 1, Browser.rowCount())
	check("browser/delete clears the selection", Browser.selected() == nil, "still selected")
	check("browser/delete leaves the other entry",
		Browser.rowCount() == 1 and Browser.entries()[1].name == "Beta", Browser.rowCount())

	check("browser/delete with nothing selected is refused",
		Browser.deleteSelected() == nil, "deleted anyway")
	check("browser/view with nothing selected is refused",
		Browser.view() == nil, "viewed anyway")

	local planOnly = ns.Store.remember("Gamma", nil, "text only")
	planOnly.when = 3000
	Browser.refresh()
	check("browser/a plan only entry is listed", Browser.rowCount() == 2, Browser.rowCount())
	Browser.select("gamma")
	local refused, reason = Browser.view()
	check("browser/view refuses a plan only entry", refused == nil, reason or "viewed it")

	check("browser/gamma is selected for the copy check", Browser.select("gamma") == true,
		"not selected")
	browserCopyChecks(check)

	Browser.close()
	check("browser/close hides the window", Browser.isOpen() == false, Browser.isOpen())
	ns.Viewer.close()

	wipe(ns.Store.received)
	for key, value in pairs(saved) do
		ns.Store.received[key] = value
	end
	selectedKey = nil
	ns.Store.setSetting("advanced", savedAdvanced)
	check("browser/the suite leaves the development mode it found",
		ns.Store.setting("advanced", false) == savedAdvanced,
		tostring(ns.Store.setting("advanced", false)))
end

ns.RegisterTests("browser", Browser.selfTest)
