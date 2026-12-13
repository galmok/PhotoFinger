local _, ns = ...

local Notify = {}
ns.Notify = Notify

local TOAST_TIME = 4.5
local TOAST_WIDTH = 430
local TOAST_HEIGHT = 36
local TOAST_BACKDROP = {
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	tile = true,
	tileSize = 16,
	edgeSize = 12,
	insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

local frame
local text
local expire

local function entryName(entry)
	if type(entry) ~= "table" then
		return ""
	end
	if ns.PF and ns.PF.is(entry) then
		return entry:displayName()
	end
	return entry.name or ""
end

local function entryHasImage(entry)
	return type(entry) == "table" and entry.image ~= nil
end

local function build()
	if frame then
		return frame
	end

	frame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
	frame:SetSize(TOAST_WIDTH, TOAST_HEIGHT)
	frame:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 180)
	frame:SetBackdrop(TOAST_BACKDROP)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:Hide()

	text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	text:SetWordWrap(false)
	text:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10, 12)
	text:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -10, 12)
	text:SetJustifyH("CENTER")

	frame:SetScript("OnUpdate", function(self)
		if expire and GetTime() > expire then
			self:Hide()
			expire = nil
		end
	end)
	return frame
end

function Notify.notifyEnabled()
	return not ns.selfTesting and ns.Store.setting("notify", true) == true
end

function Notify.autoOpenViewer()
	return not ns.selfTesting and ns.Store.setting("autoOpenViewer", true) == true
end

function Notify.toast(message)
	if not message or message == "" or not Notify.notifyEnabled() then
		return
	end

	build()
	text:SetText(message)
	frame:Show()
	frame:Raise()
	expire = GetTime() + TOAST_TIME
end

function Notify.setStatus(message)
	if ns.Browser and ns.Browser.isOpen and ns.Browser.isOpen() and ns.Browser.showStatus then
		ns.Browser.showStatus(message)
	end
	if ns.Viewer and ns.Viewer.showStatus then
		ns.Viewer.showStatus(message)
	end
end

local REFUSAL_TEXT = {
	busy = "busy",
	combat = "busy: in combat",
	dropped = "the peer dropped it",
	locked = "outgoing messages are restricted",
	policy = "the peer's policy refused it",
	rate = "the peer asked for no repeat yet",
	size = "the PhotoFinger is too large",
	timeout = "the transfer timed out",
	unknown = "unknown",
	version = "version mismatch",
}

local function refusalReason(reason)
	local key = tostring(reason or "unknown")
	return REFUSAL_TEXT[key] or key
end

local function announce(message)
	if Notify.notifyEnabled() then
		ns.Util.Print(message)
	end
end

ns.addon.Subscribe("PhotoFingerRequest", function(_, name)
	Notify.setStatus(string.format("asked %s; waiting...", tostring(name)))
end)

ns.addon.Subscribe("PhotoFingerProgress", function(_, sender, line)
	Notify.setStatus(line)
end)

ns.addon.Subscribe("PhotoFingerUnchanged", function(_, sender)
	local line = string.format("PhotoFinger from %s is unchanged.", tostring(sender))
	announce(line)
	Notify.toast(line)
	Notify.setStatus(line)
end)

ns.addon.Subscribe("PhotoFingerRefused", function(_, sender, reason)
	local line = string.format("PhotoFinger from %s failed: %s.", tostring(sender), refusalReason(reason))
	announce(line)
	Notify.toast(line)
	Notify.setStatus(line)
end)

ns.addon.Subscribe("PhotoFingerTimedOut", function(_, sender)
	local line = string.format("PhotoFinger from %s timed out.", tostring(sender))
	announce(line)
	Notify.toast(line)
	Notify.setStatus(line)
end)

ns.addon.Subscribe("PhotoFingerReceived", function(_, entry)
	local name = entryName(entry)
	local line = string.format("PhotoFinger received from %s.", name)
	announce(line)
	Notify.toast(line)
	Notify.setStatus(line)

	if ns.Viewer and Notify.autoOpenViewer() and entryHasImage(entry) and not ns.addon.InCombat() then
		ns.Viewer.showEntry(entry)
	end
end)
