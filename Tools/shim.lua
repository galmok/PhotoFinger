-- Minimal WoW API surface so Core, Util and Codec can be loaded under plain Lua.
-- The in game /pf selftest run is still the one that covers C_EncodingUtil,
-- ChatThrottleLib and the real widget behaviour.

unpack = table.unpack
loadstring = load

do
	local realFormat = string.format
	local flagPattern = "[%-%+%#0-9%.]"
	function string.format(format, ...)
		local args = { ... }
		local pos = 1
		local argIndex = 1
		local length = #format
		while pos <= length do
			if format:sub(pos, pos) == "%" then
				local nextPos = pos + 1
				if nextPos <= length and format:sub(nextPos, nextPos) == "%" then
					pos = nextPos + 1
				else
					while nextPos <= length and format:sub(nextPos, nextPos):find(flagPattern) do
						nextPos = nextPos + 1
					end
					local spec = format:sub(nextPos, nextPos)
					if spec == "s" then
						local value = args[argIndex]
						local valueKind = type(value)
						if value == nil or valueKind == "function" or valueKind == "table" or valueKind == "boolean" then
							error("bad argument #" .. (argIndex + 1) ..
								" to 'format' (string expected, got " .. valueKind .. ")", 0)
						end
					end
					if spec ~= "" then
						argIndex = argIndex + 1
					end
					pos = nextPos + 1
				end
			else
				pos = pos + 1
			end
		end
		return realFormat(format, ...)
	end
end

strmatch = string.match
strsplit = function(sep, s, limit)
	local out, pos = {}, 1
	while true do
		local found = string.find(s, sep, pos, true)
		if not found then
			out[#out + 1] = string.sub(s, pos)
			break
		end
		out[#out + 1] = string.sub(s, pos, found - 1)
		pos = found + #sep
	end
	return unpack(out)
end
strtrim = function(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end
sort = table.sort
tinsert = table.insert
tremove = table.remove
wipe = function(t) for k in pairs(t) do t[k] = nil end end

UIParent = {}
SlashCmdList = {}
DEFAULT_CHAT_FRAME = { AddMessage = function(self, text) print(text) end }
C_ChatInfo = { RegisterAddonMessagePrefix = function(prefix) return true end }

-- the harness has no roster and no timer: policy is overridden by the inject
-- scenarios, and timeouts are exercised in game
C_Timer = { After = function(delay, callback) end, NewTicker = function(delay, callback) end }
C_FriendList = { GetFriendInfo = function(name) return nil end }
function IsInRaid() return false end
function IsInParty() return false end
function IsInGuild() return false end
function GetNumGroupMembers() return 0 end
function GetNumGuildMembers() return 0 end
function GetGuildRosterInfo(index) return nil end

-- a fixed fake world for the surfaces that need units: "player" is self, "target" is
-- another friendly player, "enemy" is a player who is not friendly, "focus" is a creature,
-- and any other name does not exist
local fakeUnits = {
	player = { name = "Self Name", player = true, self = true },
	target = { name = "Target Name", player = true },
	enemy = { name = "An Enemy", player = true, hostile = true },
	focus = { name = "A Creature", player = false },
}
function UnitExists(unitId) return fakeUnits[unitId] ~= nil end
function UnitIsPlayer(unitId)
	local unit = fakeUnits[unitId]
	return unit ~= nil and unit.player == true
end
function UnitIsFriend(a, b)
	local first, second = fakeUnits[a], fakeUnits[b]
	if not first or not second then return false end
	return first.hostile ~= true and second.hostile ~= true
end
function UnitIsUnit(a, b)
	local unit = fakeUnits[a]
	return unit ~= nil and (a == b or (unit.self == true and b == "player"))
end
function UnitName(unitId)
	local unit = fakeUnits[unitId]
	return unit and unit.name
end

-- the 12.1.5 menu framework. ModifyMenu keys off a tag that the menu's own code sets,
-- and the callback is handed (owner, description, contextData). It validates its
-- arguments and records nothing: the checks drive PFMenu.onPopulate directly, and a
-- harness-only field on a client namespace is a trap.
Menu = {
	ModifyMenu = function(tag, callback)
		assert(type(tag) == "string" and type(callback) == "function",
			"ModifyMenu without a tag and a callback")
		return true
	end,
}

-- what a menu item's onClick hands back to the client. AllTheThings returns Close and
-- LiteMount returns Refresh on this client, so the names are confirmed; the values are
-- opaque here and only ever compared by identity.
MenuResponse = {
	Close = "pfShimClose",
	CloseAll = "pfShimCloseAll",
	Refresh = "pfShimRefresh",
}

-- The tooltip data collector: AddTooltipPostCall is how retail hands a finished unit
-- tooltip back to addons, and it is the only route 12.1.5 allows. The callback list lives in
-- a local rather than on the namespace, because a harness-only field on a client namespace is
-- a trap, and the checks drive their own stand in processor instead of this one. The
-- TooltipDataType values are shim tokens; only the names the add-on asks for are modelled.
Enum = {
	TooltipDataType = { Item = 1, Spell = 2, Unit = 3 },
}

local tooltipPostCalls = {}
TooltipDataProcessor = {
	AddTooltipPostCall = function(callbackType, callback)
		assert(type(callbackType) == "number", "AddTooltipPostCall without a data type")
		assert(type(callback) == "function", "AddTooltipPostCall without a callback")
		tooltipPostCalls[callbackType] = tooltipPostCalls[callbackType] or {}
		table.insert(tooltipPostCalls[callbackType], callback)
		return true
	end,
}

-- the vertical settings layout. It deliberately records nothing on Settings itself: a
-- harness-only field on a client namespace is a trap, and the checks read the add-on's
-- own record of what it registered instead. VarType, CreateControlTextContainer and
-- CreateDropdown follow LiteMount's usage on this client.
local settingsVarType = { Boolean = "boolean", Number = "number", String = "string" }
Settings = {
	VarType = settingsVarType,
	RegisterVerticalLayoutCategory = function(name)
		return { name = name, settings = {}, controls = {} }
	end,
	RegisterProxySetting = function(category, name, settingType, label, default, getter, setter)
		local knownType = false
		for _, kind in pairs(settingsVarType) do
			if kind == settingType then
				knownType = true
			end
		end
		assert(type(category) == "table", "RegisterProxySetting without a category")
		assert(type(name) == "string" and name ~= "", "RegisterProxySetting without a name")
		assert(knownType, "RegisterProxySetting with a type outside Settings.VarType")
		assert(type(label) == "string" and label ~= "", "RegisterProxySetting without a label")
		assert(type(getter) == "function" and type(setter) == "function",
			"RegisterProxySetting without a getter and a setter")
		return {
			name = name, settingType = settingType, label = label,
			default = default, getter = getter, setter = setter,
		}
	end,
	CreateCheckbox = function(category, setting, tooltip)
		assert(type(category) == "table" and type(setting) == "table",
			"CreateCheckbox without a category and a setting")
		assert(type(tooltip) == "string" and tooltip ~= "", "CreateCheckbox without a tooltip")
		return {}
	end,
	CreateControlTextContainer = function()
		local data = {}
		return {
			Add = function(_, value, label)
				assert(value ~= nil, "Add without a value")
				assert(type(label) == "string" and label ~= "", "Add without a label")
				data[#data + 1] = { value = value, label = label }
			end,
			GetData = function()
				return data
			end,
		}
	end,
	CreateDropdown = function(category, setting, getSettings, tooltip)
		assert(type(category) == "table" and type(setting) == "table",
			"CreateDropdown without a category and a setting")
		assert(type(getSettings) == "function", "CreateDropdown without an options function")
		assert(type(tooltip) == "string" and tooltip ~= "", "CreateDropdown without a tooltip")
		return {}
	end,
	RegisterAddOnCategory = function(category)
		assert(type(category) == "table", "RegisterAddOnCategory without a category")
		return true
	end,
}

-- Lua 5.1 reads patterns as C strings and truncates them at an embedded NUL, while
-- modern Lua does not. Emulate the old behaviour so pattern bugs fail here too.
do
	local function truncate(pattern, plain)
		if type(pattern) == "string" and not plain then
			local cut = pattern:find("\000", 1, true)
			if cut then
				return pattern:sub(1, cut - 1)
			end
		end
		return pattern
	end

	local find, match, gmatch, gsub = string.find, string.match, string.gmatch, string.gsub
	string.find = function(s, pattern, init, plain) return find(s, truncate(pattern, plain), init, plain) end
	string.match = function(s, pattern) return match(s, truncate(pattern)) end
	string.gmatch = function(s, pattern) return gmatch(s, truncate(pattern)) end
	string.gsub = function(s, pattern, repl, count) return gsub(s, truncate(pattern), repl, count) end
end

-- WoW's 32 bit bit library
do
	local MASK = 0xFFFFFFFF
	bit = {
		band   = function(a, b) return a & b end,
		bor    = function(a, b) return a | b end,
		bxor   = function(a, b) return a ~ b end,
		bnot   = function(a) return (~a) & MASK end,
		lshift = function(a, n) return (a << n) & MASK end,
		rshift = function(a, n) return (a & MASK) >> n end,
	}
end

-- Deliberately an allowlist: a method the add-on calls that is not listed here
-- resolves to nil and raises, so a typo in a widget call fails here rather than
-- silently doing nothing. Add a method when the add-on genuinely starts using it.
local widgetMethods = {
	RegisterEvent = true, UnregisterEvent = true, RegisterAllEvents = true,
	SetScript = true, GetScript = true, HookScript = true, Show = true, Hide = true, IsShown = true,
	CreateTexture = true, CreateFontString = true, AddLine = true,
	SetPoint = true, ClearAllPoints = true, SetAllPoints = true,
	SetSize = true, SetWidth = true, SetHeight = true, GetWidth = true, GetHeight = true,
	SetColorTexture = true, SetTexture = true, SetDrawLayer = true,
	SetText = true, GetText = true, SetJustifyH = true, SetWordWrap = true,
	SetBackdrop = true, SetMovable = true, SetResizable = true, SetResizeBounds = true,
	SetClampedToScreen = true, SetEnabled = true, IsEnabled = true,
	SetFrameStrata = true, SetToplevel = true, Raise = true, Lower = true,
	EnableMouse = true, EnableMouseWheel = true, EnableKeyboard = true,
	RegisterForDrag = true, RegisterForClicks = true,
	SetScrollChild = true, GetScrollChildFrame = true,
	SetVerticalScroll = true, GetVerticalScroll = true,
	StartMoving = true, StopMovingOrSizing = true,
	SetFrameLevel = true, GetFrameLevel = true,
	SetMaxLetters = true, GetMaxLetters = true, SetAutoFocus = true, SetFocus = true,
	ClearFocus = true, HasFocus = true,
	SetMultiLine = true, SetAltArrowKeyMode = true, HighlightText = true, Insert = true,
	GetEffectiveScale = true, GetLeft = true, GetBottom = true, GetRight = true, GetTop = true,
}

-- geometry that the tests assert on, so the scroll maths is real rather than a
-- no-op swallowed by the shim
local accessors = {
	SetWidth = { field = "width", default = 0 },
	SetHeight = { field = "height", default = 0 },
	GetWidth = { field = "width", default = 0 },
	GetHeight = { field = "height", default = 0 },
	SetVerticalScroll = { field = "verticalScroll", default = 0 },
	GetVerticalScroll = { field = "verticalScroll", default = 0 },
	SetFrameLevel = { field = "frameLevel", default = 1 },
	GetFrameLevel = { field = "frameLevel", default = 1 },
	SetEnabled = { field = "enabled", default = true },
	IsEnabled = { field = "enabled", default = true },
	SetMaxLetters = { field = "maxLetters", default = 0 },
	GetMaxLetters = { field = "maxLetters", default = 0 },
	SetMultiLine = { field = "multiLine", default = false },
	HighlightText = { field = "highlighted", default = false },
	GetEffectiveScale = { field = "scale", default = 1 },
	GetLeft = { field = "left", default = 0 },
	GetBottom = { field = "bottom", default = 0 },
	GetRight = { field = "right", default = 0 },
	GetTop = { field = "top", default = 0 },
	SetText = { field = "text", default = "" },
	GetText = { field = "text", default = "" },
}

-- script names the client refuses per widget type, worded as the client words them. An EditBox is
-- not a Button: 12.1.5 answered the assignment with "EditBox:SetScript(): Cannot assign script
-- handler for 'onclick' (script type not supported by this object)", which raised inside the editor
-- build while every offline check passed. Only names the client has actually refused are listed.
local rejectedScripts = {
	EditBox = {
		OnClick = "Cannot assign script handler for 'onclick' "
			.. "(script type not supported by this object).",
	},
}

local function rejectScript(self, script)
	local refused = rejectedScripts[self.kind]
	if refused and refused[script] then
		error(string.format("%s:SetScript(): %s", tostring(self.kind), refused[script]), 0)
	end
end

local function newWidget(kind)
	local widget = { shown = true, kind = kind, children = {} }
	return setmetatable(widget, {
		__index = function(self, key)
			if not widgetMethods[key] then return nil end
			if key == "SetScript" then
				-- scripts live in their own table, not on the widget: the client does
				-- not expose a script as a field, so frame.OnMouseWheel must be nil
				-- here too and only GetScript can read a script back
				return function(_, script, handler)
					rejectScript(self, script)
					self.scripts = self.scripts or {}
					self.scripts[script] = handler
				end
			elseif key == "GetScript" then
				return function(_, script)
					return self.scripts and self.scripts[script]
				end
			elseif key == "HookScript" then
				-- 12.1.5 refuses to hook a script that has no handler of its own: the real
				-- GameTooltip raised exactly this for OnTooltipSetUnit at load time, so the
				-- refusal is emulated rather than swallowed
				return function(_, script, handler)
					rejectScript(self, script)
					if not (self.scripts and self.scripts[script]) then
						error("Usage: local success = self:HookScript(scriptTypeName, "
							.. "script [, bindingType])", 0)
					end
					-- hooks are kept apart from the script itself, because the client keeps
					-- them apart too: GetScript must still hand back the original handler
					self.hooks = self.hooks or {}
					self.hooks[script] = self.hooks[script] or {}
					self.hooks[script][#self.hooks[script] + 1] = handler
				end
			elseif key == "AddLine" then
				return function(_, text)
					self.lines = self.lines or {}
					self.lines[#self.lines + 1] = text
				end
			elseif key == "RegisterEvent" then
				-- the client raises for an event it does not know, and every client
				-- event name is upper case, so this catches internal events that were
				-- wrongly handed to the frame
				return function(_, event)
					if type(event) ~= "string" or not event:find("^%u[%u%d_]*$") then
						error(string.format(
							'Frame:RegisterEvent(): Attempt to register unknown event "%s"',
							tostring(event)), 0)
					end
					self.events = self.events or {}
					self.events[event] = true
				end
			elseif key == "UnregisterEvent" then
				return function(_, event)
					if self.events then
						self.events[event] = nil
					end
				end
			elseif key == "Show" then
				return function(_) self.shown = true end
			elseif key == "Hide" then
				return function(_) self.shown = false end
			elseif key == "IsShown" then
				return function(_) return self.shown end
			elseif key == "SetSize" then
				return function(_, w, h) self.width, self.height = w, h end
			elseif key == "SetScrollChild" then
				return function(_, child) self.scrollChild = child end
			elseif key == "Insert" then
				return function(_, text)
					self.text = tostring(self.text or "") .. tostring(text or "")
				end
			elseif key == "SetAutoFocus" then
				return function(_, value) self.autoFocus = value end
			elseif key == "SetFocus" then
				return function(_) self.focused = true end
			elseif key == "ClearFocus" then
				return function(_) self.focused = false end
			elseif key == "HasFocus" then
				return function(_) return self.focused == true end
			elseif key == "GetScrollChildFrame" then
				return function(_) return self.scrollChild end
			elseif key == "CreateTexture" or key == "CreateFontString" then
				return function(_, name, layer, template)
					local child = newWidget(key)
					child.parent = self
					self.children[#self.children + 1] = child
					return child
				end
			elseif accessors[key] then
				local spec = accessors[key]
				if key:sub(1, 3) == "Set" then
					return function(_, value) self[spec.field] = value end
				end
				return function(_)
					local value = self[spec.field]
					return value == nil and spec.default or value
				end
			end
			return function() end
		end,
	})
end

function CreateFrame(frameType, name, parent, template)
	return newWidget(frameType or "Frame")
end

-- the shared tooltip, modelled on what 12.1.5 reports: SetUnit and GetUnit are methods,
-- SetItem and GetUnitID are not, and the frame does not know the legacy OnTooltipSetUnit
-- script name at all - every script call reports that as a bad argument rather than as a
-- missing handler.
GameTooltip = newWidget("Frame")
GameTooltip.SetUnit = function() end
GameTooltip.GetUnit = function() return nil end
do
	local knownScripts = { OnShow = true, OnHide = true, OnUpdate = true }
	local function reject(script)
		if not knownScripts[script] then
			error("bad argument #2 to '?' (Usage: local script = self:GetScript(scriptTypeName"
				.. " [, bindingType]))", 0)
		end
	end
	GameTooltip.GetScript = function(self, script)
		reject(script)
		return self.scripts and self.scripts[script]
	end
	GameTooltip.SetScript = function(self, script, handler)
		reject(script)
		self.scripts = self.scripts or {}
		self.scripts[script] = handler
	end
	GameTooltip.HookScript = function(self, script, handler)
		reject(script)
		if not (self.scripts and self.scripts[script]) then
			error("Usage: local success = self:HookScript(scriptTypeName, "
				.. "script [, bindingType])", 0)
		end
		self.hooks = self.hooks or {}
		self.hooks[script] = self.hooks[script] or {}
		self.hooks[script][#self.hooks[script] + 1] = handler
	end
end

-- the inspect window, modelled on what 12.1.5 reports: the frame does not exist until the
-- window has been opened, InspectUnit is the entry point (a function, not a unit), and the
-- frame carries the inspected unit as a unit token. InspectFrameUnit, InspectFrame_Show,
-- GetInspect and InspectModelPane1 are absent here because the client does not have them.
InspectFrame = nil
InspectFrameTab1 = nil
function InspectUnit(unit)
	InspectFrame = InspectFrame or CreateFrame("Frame", "InspectFrame", UIParent)
	InspectFrame.unit = unit
	InspectFrameTab1 = InspectFrameTab1 or CreateFrame("Frame", "InspectFrameTab1", InspectFrame)
end

function hooksecurefunc(table, key, hook)
	local original = table[key]
	assert(type(original) == "function",
		"hooksecurefunc on a missing or non-function " .. tostring(key))
	table[key] = function(...)
		original(...)
		hook(...)
	end
end

function GetTime() return os.clock() end
function GetBuildInfo() return "12.1.0", 120100, "Release", "2026-10-04", 43000 end
function debugprofilestop() return os.clock() * 1000 end

-- the cursor, harness owned: the client answers the mouse position in UIParent scale units from
-- the bottom left of the screen, and the editor's click maths needs the name to exist at all.
-- SHIM_CURSOR is a harness field and not a client API; a check that needs a position either
-- passes its own api table to Editor.paintAt or moves this pair and the frame's geometry fields
-- together.
SHIM_CURSOR = { x = 0, y = 0 }
function GetCursorPosition()
	return SHIM_CURSOR.x, SHIM_CURSOR.y
end
time = os.time
date = os.date
