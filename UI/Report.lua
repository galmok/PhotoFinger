local _, ns = ...

local Report = {}
ns.Report = Report

local REPORT_WIDTH = 760
local REPORT_MIN_HEIGHT = 280
local REPORT_MAX_HEIGHT = 560
local REPORT_LINE_HEIGHT = 16
local REPORT_SIDE = 20
local REPORT_TOP = 44
local REPORT_BOTTOM = 72

local frame, box, scroll, closeButton
local lastText = ""
local lastError = nil

local function applyFont(widget, ...)
	if type(widget.SetFontObject) ~= "function" then
		return
	end
	for index = 1, select("#", ...) do
		local font = _G[select(index, ...)]
		if font then
			widget:SetFontObject(font)
			return
		end
	end
end

local function build()
	if frame then
		return
	end

	frame = CreateFrame("Frame", nil, UIParent, "UIPanelDialogTemplate")
	frame:SetSize(REPORT_WIDTH, REPORT_MIN_HEIGHT)
	frame:SetPoint("CENTER")
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)

	local title = frame.Title
	if not title then
		title = frame:CreateFontString(nil, "OVERLAY")
		title:SetPoint("TOPLEFT", 20, -14)
	end
	applyFont(title, "GameFontNormalLarge", "GameFontNormal")
	title:SetText("PhotoFinger selftest report")

	local hint = frame:CreateFontString(nil, "OVERLAY")
	applyFont(hint, "GameFontHighlightSmall", "GameFontHighlight")
	hint:SetPoint("BOTTOMLEFT", 20, 16)
	hint:SetText("Ctrl+A, Ctrl+C to copy")

	scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", REPORT_SIDE, -REPORT_TOP)

	box = CreateFrame("EditBox", nil, scroll)
	applyFont(box, "GameFontMono", "GameFontHighlight", "GameFontNormal")
	if type(box.SetMultiLine) == "function" then
		box:SetMultiLine(true)
	end
	box:SetAutoFocus(false)
	if type(box.SetMaxLetters) == "function" then
		box:SetMaxLetters(0)
	end
	box:SetScript("OnEscapePressed", function()
		Report.close()
	end)
	scroll:SetScrollChild(box)

	closeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	closeButton:SetSize(90, 24)
	closeButton:SetPoint("BOTTOM", 0, 12)
	closeButton:SetText("Close")
	closeButton:SetScript("OnClick", function()
		Report.close()
	end)
end

local function lineCount(text)
	local _, breaks = text:gsub("\n", "")
	return breaks + 1
end

local function fit()
	local height = math.min(REPORT_MAX_HEIGHT,
		math.max(REPORT_MIN_HEIGHT, lineCount(lastText) * REPORT_LINE_HEIGHT + REPORT_TOP + REPORT_BOTTOM))
	frame:SetSize(REPORT_WIDTH, height)

	local viewportHeight = height - REPORT_TOP - REPORT_BOTTOM
	local viewportWidth = REPORT_WIDTH - REPORT_SIDE - REPORT_SIDE - 20
	scroll:SetSize(viewportWidth, viewportHeight)
	box:SetSize(viewportWidth, math.max(viewportHeight,
		lineCount(lastText) * REPORT_LINE_HEIGHT + 12))
end

function Report.open(text)
	if type(text) == "string" and text ~= "" then
		lastText = text
	end
	if lastText == "" then
		return nil, "there is no report to show"
	end

	local ok, err = pcall(function()
		build()
		box:SetText(lastText)
		fit()
		scroll:SetScrollChild(box)
		if type(scroll.UpdateScrollChildRect) == "function" then
			scroll:UpdateScrollChildRect()
		end
		frame:Show()
		frame:Raise()
		if type(box.SetFocus) == "function" then
			box:SetFocus()
		end
		if type(box.HighlightText) == "function" then
			box:HighlightText()
		end
	end)
	if not ok then
		lastError = tostring(err)
		return nil, lastError
	end
	lastError = nil
	return true
end

function Report.close()
	if frame then
		frame:Hide()
	end
	return true
end

function Report.isOpen()
	if not frame or type(frame.IsShown) ~= "function" then
		return false
	end
	return frame:IsShown() == true
end

function Report.text()
	return lastText
end

function Report.frame()
	return frame
end

function Report.editBox()
	return box
end

function Report.scrollFrame()
	return scroll
end

function Report.closeButton()
	return closeButton
end

function Report.failure()
	return lastError
end

local function runChecks(check)
	local opened, why = Report.open("PhotoFinger report line one\nPhotoFinger report line two")
	check("report/open shows a copyable report", opened == true, why)
	check("report/the report text is in the edit box",
		box ~= nil and type(box.GetText) == "function"
		and box:GetText() == "PhotoFinger report line one\nPhotoFinger report line two",
		box and tostring(box:GetText()) or "no box")
	check("report/the report box is in a scroll frame",
		scroll ~= nil and box ~= nil and type(scroll.SetScrollChild) == "function",
		"no scroll frame")
	check("report/the report box is at least the viewport height",
		box ~= nil and box:GetHeight() >= scroll:GetHeight(),
		string.format("box %s, scroll %s", tostring(box and box:GetHeight()),
			tostring(scroll and scroll:GetHeight())))
	check("report/the report has a close button", closeButton ~= nil, "no close button")
	check("report/the close button hides the report",
		Report.close() == true and Report.isOpen() == false,
		"still open")

	Report.open()
	check("report/reopen keeps the last text", Report.isOpen() == true and box:GetText() ~= "",
		"empty")
end

function Report.selfTest(check)
	local savedText = lastText
	local ok, err = pcall(runChecks, check)
	Report.close()
	lastText = savedText
	if not ok then
		check("report/the checks ran to the end", false, tostring(err))
	end
end

ns.RegisterTests("report", Report.selfTest)
