local _, ns = ...

local Report = {}
ns.Report = Report

local REPORT_WIDTH = 760
local REPORT_MIN_HEIGHT = 280
local REPORT_MAX_HEIGHT = 560
local REPORT_LINE_HEIGHT = 16
local REPORT_SIDE = 20
local REPORT_TOP = 40
local REPORT_BOTTOM = 64
local REPORT_SCROLLBAR = 18
local REPORT_TITLE_LEFT = 16
local REPORT_TITLE_TOP = 14
local REPORT_HINT_Y = 38
local REPORT_CLOSE_Y = 12
local REPORT_URL_LABEL_Y = 56
local REPORT_URL_BOX_W = 360
local REPORT_URL_BOX_H = 20
local REPORT_URL_TOP = 96

local frame, box, scroll, closeButton, title, urlBox, urlLabel
local DEFAULT_TITLE = "PhotoFinger selftest report"
local lastText = ""
local lastTitle = DEFAULT_TITLE
local lastShowURL = false
local lastError = nil

Report.DEFAULT_TITLE = DEFAULT_TITLE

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

local function lineCount(text)
	local _, breaks = text:gsub("\n", "")
	return breaks + 1
end

local function setWidgetVisibility(widget, show)
	if type(widget) ~= "table" then
		return
	end
	if show and type(widget.Show) == "function" then
		pcall(widget.Show, widget)
	elseif not show and type(widget.Hide) == "function" then
		pcall(widget.Hide, widget)
	end
end

local function setURLShown(show)
	setWidgetVisibility(urlLabel, show)
	setWidgetVisibility(urlBox, show)
end

local function fit()
	local topInset = urlBox and lastShowURL and REPORT_URL_TOP or REPORT_TOP
	local height = math.min(REPORT_MAX_HEIGHT,
		math.max(REPORT_MIN_HEIGHT, lineCount(lastText) * REPORT_LINE_HEIGHT + topInset + REPORT_BOTTOM))
	frame:SetSize(REPORT_WIDTH, height)

	local viewportHeight = height - topInset - REPORT_BOTTOM
	local viewportWidth = REPORT_WIDTH - REPORT_SIDE - REPORT_SIDE - REPORT_SCROLLBAR
	scroll:ClearAllPoints()
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", REPORT_SIDE, -topInset)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(REPORT_SIDE + REPORT_SCROLLBAR),
		REPORT_BOTTOM)
	scroll:SetSize(viewportWidth, viewportHeight)
	box:SetSize(viewportWidth, math.max(viewportHeight,
		lineCount(lastText) * REPORT_LINE_HEIGHT + 12))
end

local function build()
	if frame then
		return
	end

	frame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
	frame:SetSize(REPORT_WIDTH, REPORT_MIN_HEIGHT)
	frame:SetPoint("CENTER")
	frame:SetBackdrop(ns.dialogBackdrop)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:SetScript("OnMouseDown", function(self)
		self:Raise()
	end)

	title = frame:CreateFontString(nil, "OVERLAY")
	applyFont(title, "GameFontNormalLarge", "GameFontNormal")
	title:SetPoint("TOPLEFT", frame, "TOPLEFT", REPORT_TITLE_LEFT, -REPORT_TITLE_TOP)
	title:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -REPORT_TITLE_LEFT, -REPORT_TITLE_TOP)
	title:SetJustifyH("CENTER")
	title:SetText(lastTitle)

	local hint = frame:CreateFontString(nil, "OVERLAY")
	applyFont(hint, "GameFontHighlightSmall", "GameFontHighlight")
	hint:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", REPORT_SIDE, REPORT_HINT_Y)
	hint:SetText("Ctrl+A, Ctrl+C to copy")

	urlLabel, urlBox = ns.Util.createURLBox(frame, ns.Util.CONVERTER_URL, {
		labelText = "Web converter, click then Ctrl+C:",
		labelX = REPORT_SIDE,
		labelY = -REPORT_URL_LABEL_Y,
		width = REPORT_URL_BOX_W,
		height = REPORT_URL_BOX_H,
		boxX = 0,
		boxY = -4
	})
	setURLShown(false)

	scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", REPORT_SIDE,
		-(urlBox and lastShowURL and REPORT_URL_TOP or REPORT_TOP))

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
	closeButton:SetPoint("BOTTOM", frame, "BOTTOM", 0, REPORT_CLOSE_Y)
	closeButton:SetText("Close")
	closeButton:SetScript("OnClick", function()
		Report.close()
	end)
end

function Report.open(text, heading, showURL)
	if type(text) == "string" and text ~= "" then
		lastText = text
	end
	if heading == nil then
		lastTitle = DEFAULT_TITLE
	elseif type(heading) == "string" and heading ~= "" then
		lastTitle = heading
	end
	lastShowURL = showURL == true
		or (type(heading) == "string" and string.find(heading, "Export", 1, true) ~= nil)
	if lastText == "" then
		return nil, "there is no report to show"
	end

	local ok, err = pcall(function()
		build()
		if title then
			title:SetText(lastTitle)
		end
		setURLShown(lastShowURL)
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
	if urlBox and type(urlBox.ClearFocus) == "function" then
		pcall(urlBox.ClearFocus, urlBox)
	end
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

function Report.title()
	return lastTitle
end

function Report.frame()
	return frame
end

function Report.editBox()
	return box
end

function Report.urlBox()
	return urlBox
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
		box ~= nil and box:GetHeight() >= scroll:GetHeight() - 0.5,
		string.format("box %s, scroll %s", tostring(box and box:GetHeight()),
			tostring(scroll and scroll:GetHeight())))
	check("report/the report has a close button", closeButton ~= nil, "no close button")
	check("report/selftest report hides the converter URL",
		urlBox == nil or type(urlBox.IsShown) ~= "function" or urlBox:IsShown() == false,
		tostring(urlBox and urlBox:IsShown()))
	check("report/the default report title names the selftest report",
		Report.title() == "PhotoFinger selftest report", tostring(Report.title()))
	check("report/the close button hides the report",
		Report.close() == true and Report.isOpen() == false,
		"still open")

	Report.open()
	check("report/reopen keeps the last text", Report.isOpen() == true and box:GetText() ~= "",
		"empty")
	Report.close()

	local custom, customWhy = Report.open("custom export body", "Export PhotoFinger")
	check("report/open can title a copyable report for another task",
		custom == true and Report.title() == "Export PhotoFinger",
		tostring(customWhy))
	check("report/a titled report still holds its own text",
		box:GetText() == "custom export body", box and tostring(box:GetText()) or "no box")
	check("report/an export report shows the converter URL",
		urlBox ~= nil and type(urlBox.GetText) == "function"
		and type(urlBox.IsShown) == "function"
		and urlBox:GetText() == ns.Util.CONVERTER_URL and urlBox:IsShown() == true,
		string.format("url %s shown %s", tostring(urlBox and urlBox:GetText()),
			tostring(urlBox and urlBox:IsShown())))
	Report.close()
end

function Report.selfTest(check)
	local savedText = lastText
	local savedTitle = lastTitle
	lastTitle = DEFAULT_TITLE
	local ok, err = pcall(runChecks, check)
	Report.close()
	lastText = savedText
	lastTitle = savedTitle
	if not ok then
		check("report/the checks ran to the end", false, tostring(err))
	end
end

ns.RegisterTests("report", Report.selfTest)
