local _, ns = ...

local Tooltip = {}
ns.Tooltip = Tooltip

-- The tooltip line is awareness only: it names what is stored for the unit under the
-- cursor. A tooltip cannot carry a button, so it must never be presented as a way to send
-- or request - that surface is the unit menu (UI/Menu.lua).
--
-- Which hook the client allows is not the same answer on every interface in the TOC:
--
--  1. OnTooltipSetUnit is the script older interfaces have. 12.1.5 does not know that name
--     on GameTooltip at all, and rejects it in every script call - the error blames the
--     argument rather than the name:
--        GetScript    bad argument #2 (Usage: local script = self:GetScript(scriptTypeName
--                     [, bindingType]))
--        HookScript   bad argument #2 (Usage: local success = self:HookScript(scriptTypeName,
--                     script [, bindingType]))
--     AllTheThings hooks that script in its installed source, so it is evidence for the
--     name's history and not for this client, and it contains the call, which is why that
--     addon never surfaced it.
--  2. GameTooltip:SetUnit and GameTooltip:GetUnit are methods on 12.1.5 (probed: both are
--     functions; SetItem and GetUnitID are nil), so the unit setter is wrapped with
--     hooksecurefunc and the unit arrives as its argument. No tooltip data collector
--     namespace is reachable from Lua (C_TooltipDataCollector, C_DataCollector and the
--     GameTooltipDataCollector* names all print nil), so this is the only surface left.
--
-- Every call is contained because a raise inside the ADDON_LOADED chain looks to the user
-- like a broken load, and the reason is printed only in development mode - /pf tooltip
-- prints the full diagnosis.

local SCRIPT_NAME = "OnTooltipSetUnit"
local METHOD_NAME = "SetUnit"
local LINE_R, LINE_G, LINE_B = 0.6, 0.8, 1

local registered = false
local hooked = false
local failure = false

function Tooltip.registered()
	return registered
end

-- "hooked" when the frame had a handler for the script and we hung ours off it, "script"
-- when we installed the only handler for the script, "method" when we wrapped the unit
-- setter, false when the client allowed none of them
function Tooltip.hooked()
	return hooked
end

-- why the client refused, for /pf tooltip and the checks
function Tooltip.failure()
	return failure
end

-- api is replaceable so the checks can test a client without a hook surface without
-- touching the real GameTooltip. Which routes exist is the client's choice and is decided
-- by install, not here: only the line itself is required.
function Tooltip.available(api)
	local tooltip = api or _G.GameTooltip
	return type(tooltip) == "table" and type(tooltip.AddLine) == "function"
end

-- GetScript itself is contained: 12.1.5 rejects the name OnTooltipSetUnit for this frame,
-- and that raise is a normal answer here rather than a crash
local function readScript(tooltip, script)
	local ok, handler = pcall(function()
		return tooltip:GetScript(script)
	end)
	if not ok then
		return nil, tostring(handler)
	end
	return handler ~= nil, nil
end

local function scriptRoute(tooltip, handler)
	if type(tooltip.GetScript) ~= "function" then
		return false, "no GetScript to ask about " .. SCRIPT_NAME
	end

	local preMade, readWhy = readScript(tooltip, SCRIPT_NAME)
	if preMade == nil then
		return false, "GetScript refused " .. SCRIPT_NAME .. ": " .. readWhy
	end

	if preMade then
		if type(tooltip.HookScript) ~= "function" then
			return false, "no HookScript for " .. SCRIPT_NAME
		end
		local ok, err = pcall(function()
			tooltip:HookScript(SCRIPT_NAME, handler)
		end)
		if ok then
			return true, "hooked"
		end
		-- a Blizzard handler owns the script, so SetScript would replace it and taint it;
		-- that is not a trade to make silently
		return false, "HookScript refused " .. SCRIPT_NAME .. ": " .. tostring(err)
	end

	if type(tooltip.SetScript) ~= "function" then
		return false, "no SetScript for " .. SCRIPT_NAME
	end
	local ok, err = pcall(function()
		-- nothing to hook, so install the only handler; the client runs whichever handler a
		-- script has, whoever set it
		tooltip:SetScript(SCRIPT_NAME, handler)
	end)
	if not ok then
		return false, "SetScript refused " .. SCRIPT_NAME .. ": " .. tostring(err)
	end
	return true, "script"
end

-- the route 12.1.5 leaves: GameTooltip:SetUnit exists and GetUnit exists, but the frame
-- does not know the OnTooltipSetUnit script at all, so the unit setter is wrapped instead
local function methodRoute(tooltip, handler)
	if type(tooltip[METHOD_NAME]) ~= "function" then
		return false, "no GameTooltip:" .. METHOD_NAME .. " to wrap"
	end
	if type(_G.hooksecurefunc) ~= "function" then
		return false, "the client has no hooksecurefunc"
	end
	local ok, err = pcall(hooksecurefunc, tooltip, METHOD_NAME, function(self, unit)
		handler(self, unit)
	end)
	if not ok then
		return false, "hooksecurefunc refused " .. METHOD_NAME .. ": " .. tostring(err)
	end
	return true, "method"
end

-- returns (true, route) or (false, why). Contained because a raise here lands in the
-- ADDON_LOADED chain, which is the worst place to find out.
function Tooltip.install(tooltip)
	if not Tooltip.available(tooltip) then
		return false, "this client has no tooltip to write to"
	end

	local handler = function(self, unit)
		Tooltip.onUnit(self, unit)
	end

	local reasons = {}
	-- the script first: it is the surface Classic Era and TBC have, and it is the one the
	-- add-on was written against
	local ok, route = scriptRoute(tooltip, handler)
	if ok then
		return true, route
	end
	reasons[#reasons + 1] = route

	ok, route = methodRoute(tooltip, handler)
	if ok then
		return true, route
	end
	reasons[#reasons + 1] = route

	return false, table.concat(reasons, "; ")
end

local function describeEntry(entry)
	local what = entry.image and ns.Image.describe(entry.image) or "plan only"
	return string.format("PhotoFinger: %s  %s", what, ns.Util.formatStamp(entry.when))
end

-- what is stored for another player, or nil when there is nothing to show: a line on every
-- tooltip would be noise, so an unknown player simply gets nothing
function Tooltip.lineFor(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	local entry = ns.Store.lookup(name)
	if not entry then
		return nil
	end
	return describeEntry(entry)
end

-- our own card, because hovering our own portrait is how the card gets noticed at all
function Tooltip.selfLine()
	local profile = ns.Store.profile()
	local img = ns.Store.profileImage()
	if not img then
		return nil
	end
	return string.format("my PhotoFinger: %s  %s", ns.Image.describe(img),
		ns.Util.formatStamp(profile and profile.updated))
end

-- the unit resolver is the menu's: nil for a pet, a creature, or a unit that is not there
function Tooltip.onUnit(tooltip, unit)
	if not ns.Store.setting("tooltip", true) then
		return nil
	end
	if type(tooltip) ~= "table" or type(tooltip.AddLine) ~= "function" then
		return nil
	end

	local name = ns.Menu.playerName(unit)
	if not name then
		return nil
	end

	local text
	if ns.Menu.isSelf(unit) then
		text = Tooltip.selfLine()
	else
		text = Tooltip.lineFor(name)
	end
	if not text then
		return nil
	end

	tooltip:AddLine(text, LINE_R, LINE_G, LINE_B)
	tooltip:Show()
	return text
end

function Tooltip.register()
	if registered then
		return false, "already registered"
	end
	if not Tooltip.available() then
		return false, "this client has no tooltip hook"
	end
	local ok, route = Tooltip.install(GameTooltip)
	if not ok then
		failure = route
		-- the line simply stays off for everyone else: this is the client deciding, not
		-- something the user did, and /pf tooltip prints the whole diagnosis on demand
		if ns.advanced() then
			ns.Util.Errorf("the tooltip line is off: %s", route)
		end
		return false, route
	end
	hooked = route
	registered = true
	return true
end

ns.addon.Subscribe("ADDON_LOADED", function(_, name)
	if name == ns.addonName then
		Tooltip.register()
	end
end)

-- development surface: the client decides which hook route it allows, so the answer has to
-- be readable without a code change
ns.RegisterCommand("tooltip", "report the tooltip hook, or turn the line on and off",
	function(input)
		if input == "on" or input == "off" then
			ns.Store.setSetting("tooltip", input == "on")
			ns.Util.Printf("the tooltip line is %s.",
				ns.Store.setting("tooltip", true) and "on" or "off")
			return
		end

		ns.Util.Printf("available %s, registered %s, route %s, line %s.",
			tostring(Tooltip.available()), tostring(Tooltip.registered()),
			tostring(Tooltip.hooked()), tostring(ns.Store.setting("tooltip", true)))
		if Tooltip.failure() then
			ns.Util.Printf("refused: %s", Tooltip.failure())
		end

		local tooltip = _G.GameTooltip
		if type(tooltip) ~= "table" then
			ns.Util.Printf("the client has no GameTooltip at all.")
			return
		end

		ns.Util.Printf("SetUnit is %s, GetUnit is %s, hooksecurefunc is %s.",
			type(tooltip.SetUnit), type(tooltip.GetUnit), type(_G.hooksecurefunc))

		if type(tooltip.GetScript) ~= "function" then
			ns.Util.Printf("the client has no GameTooltip:GetScript to ask.")
			return
		end
		for _, script in ipairs({ SCRIPT_NAME, "OnTooltipSetItem", "OnShow" }) do
			local preMade, why = readScript(tooltip, script)
			ns.Util.Printf("GetScript(%s): %s", script,
				why and ("raised " .. why) or (preMade and "a handler exists" or "none"))
		end
	end, true)

--------------------------------------------------------------------------------
-- checks

function Tooltip.selfTest(check)
	local savedReceived = {}
	for key, value in pairs(ns.Store.received) do
		savedReceived[key] = value
	end
	local savedDB = ns.Store.init()
	local savedProfile, savedTooltip = savedDB.profile, savedDB.settings.tooltip
	wipe(ns.Store.received)
	ns.Store.setSetting("tooltip", true)

	local card = ns.Image.testCard(8, 8)
	local PEER = "Tooltip Peer"

	check("tooltip/the hook is installed once",
		Tooltip.registered() == true and Tooltip.register() == false, "not registered")
	check("tooltip/the install route the client allowed is recorded",
		Tooltip.hooked() == "hooked" or Tooltip.hooked() == "script"
		or Tooltip.hooked() == "method", tostring(Tooltip.hooked()))

	-- the routes are decided by stand in frames, because the client picks which ones exist
	-- and the add-on has to get that decision right without a crash either way
	local function hookFrame(withHandler, withSetter)
		local fake = {
			lines = {},
			scripts = {},
			hooks = {},
			AddLine = function(self, text)
				self.lines[#self.lines + 1] = text
			end,
			GetScript = function(self, script)
				return self.scripts[script]
			end,
			SetScript = function(self, script, handler)
				self.scripts[script] = handler
			end,
			HookScript = function(self, script, handler)
				if not self.scripts[script] then
					error("Usage: local success = self:HookScript(scriptTypeName, "
						.. "script [, bindingType])", 0)
				end
				self.hooks[script] = handler
			end,
		}
		if withHandler then
			fake.scripts.OnTooltipSetUnit = function() end
		end
		if withSetter then
			fake.SetUnit = function() end
		end
		return fake
	end

	local REJECTED = "Usage: local script = self:GetScript(scriptTypeName [, bindingType])"

	local owned = hookFrame(true, true)
	local hookOk, hookRoute = Tooltip.install(owned)
	check("tooltip/a frame that already has the script is hooked, not replaced",
		hookOk == true and hookRoute == "hooked"
		and owned.hooks.OnTooltipSetUnit ~= nil and owned.scripts.OnTooltipSetUnit ~= nil,
		tostring(hookRoute))

	local bare = hookFrame(false, true)
	local scriptOk, scriptRoute = Tooltip.install(bare)
	check("tooltip/a frame with the script and no handler gets ours",
		scriptOk == true and scriptRoute == "script" and bare.scripts.OnTooltipSetUnit ~= nil,
		tostring(scriptRoute))

	-- 12.1.5 rejects the script name outright, so the setter is what gets wrapped
	local scriptless = hookFrame(false, true)
	scriptless.GetScript = function()
		error(REJECTED, 0)
	end
	local setter = scriptless.SetUnit
	local methodOk, methodRoute = Tooltip.install(scriptless)
	check("tooltip/a client without the script falls back to the unit setter",
		methodOk == true and methodRoute == "method" and scriptless.SetUnit ~= setter,
		tostring(methodRoute))

	-- a Blizzard handler owns the script: not being allowed to hook it must not lead to
	-- replacing it, because that taints the client's own tooltip script
	local guarded = hookFrame(true, false)
	local original = guarded.scripts.OnTooltipSetUnit
	guarded.HookScript = function()
		error("Usage: local success = self:HookScript(scriptTypeName, "
			.. "script [, bindingType])", 0)
	end
	local kept, keptWhy = Tooltip.install(guarded)
	check("tooltip/a handler we are not allowed to hook is left alone",
		kept == false and guarded.scripts.OnTooltipSetUnit == original
		and guarded.hooks.OnTooltipSetUnit == nil, tostring(keptWhy))

	local neither = hookFrame(false, false)
	neither.GetScript = function()
		error(REJECTED, 0)
	end
	local refused, why = Tooltip.install(neither)
	check("tooltip/a client that allows neither route is contained",
		refused == false and type(why) == "string" and why:find("SetUnit", 1, true) ~= nil,
		tostring(why))

	local command = ns.Commands.tooltip
	check("tooltip/the hook has a development command",
		command ~= nil and command.advanced == true, "missing")

	-- the handler itself is driven directly below, so the check means the same thing
	-- whichever route the client allowed

	ns.Store.forget(PEER)
	check("tooltip/nothing stored means no line",
		Tooltip.lineFor(PEER) == nil, "a line")

	ns.Store.remember(PEER, card, "plan")
	local line = Tooltip.lineFor(PEER)
	check("tooltip/a stored card is described",
		type(line) == "string" and line:find(ns.Image.describe(card), 1, true) ~= nil,
		tostring(line))

	ns.Store.forget(PEER)
	ns.Store.remember(PEER, nil, "plan only")
	local planLine = Tooltip.lineFor(PEER)
	check("tooltip/a plan only entry says so",
		type(planLine) == "string" and planLine:find("plan only", 1, true) ~= nil,
		tostring(planLine))
	ns.Store.forget(PEER)

	-- the hook is driven through a stand in tooltip and stubbed units: the real GameTooltip
	-- must not be drawn on during a selftest, and a check that resolved a real unit token
	-- would depend on what the player happens to have targeted (see the menu suite)
	local savedPlayerName, savedIsSelf = ns.Menu.playerName, ns.Menu.isSelf
	ns.Menu.playerName = function(unit)
		if unit == "pfPeer" then
			return PEER
		end
		if unit == "pfSelf" then
			return "Self Peer"
		end
		return nil
	end
	ns.Menu.isSelf = function(unit)
		return unit == "pfSelf"
	end

	local function fakeTooltip()
		return {
			lines = {},
			AddLine = function(self, text)
				self.lines[#self.lines + 1] = text
			end,
			Show = function() end,
		}
	end

	local nobody = fakeTooltip()
	check("tooltip/a unit that is not there gets no line",
		Tooltip.onUnit(nobody, "pfNoSuchUnit") == nil and #nobody.lines == 0,
		tostring(nobody.lines[1]))

	local empty = fakeTooltip()
	check("tooltip/an unknown player gets no line",
		Tooltip.onUnit(empty, "pfPeer") == nil and #empty.lines == 0,
		tostring(empty.lines[1]))

	ns.Store.remember(PEER, card, "plan")
	local shown = fakeTooltip()
	local added = Tooltip.onUnit(shown, "pfPeer")
	check("tooltip/the hook adds one line for a stored card",
		added ~= nil and #shown.lines == 1 and shown.lines[1] == added,
		tostring(#shown.lines))
	check("tooltip/that line names the image",
		type(added) == "string" and added:find(ns.Image.describe(card), 1, true) ~= nil,
		tostring(added))

	ns.Store.setSetting("tooltip", false)
	local muted = fakeTooltip()
	check("tooltip the setting turns the line off",
		Tooltip.onUnit(muted, "pfPeer") == nil and #muted.lines == 0,
		tostring(muted.lines[1]))
	ns.Store.setSetting("tooltip", true)

	savedDB.profile = nil
	check("tooltip self without a card gets no line",
		Tooltip.onUnit(fakeTooltip(), "pfSelf") == nil, "a line")
	ns.Store.setProfile(card, "selftest")
	local mine = fakeTooltip()
	local selfLine = Tooltip.onUnit(mine, "pfSelf")
	check("tooltip/self shows the own card",
		selfLine ~= nil and #mine.lines == 1
		and mine.lines[1]:find("my PhotoFinger", 1, true) ~= nil,
		tostring(selfLine))

	ns.Menu.playerName, ns.Menu.isSelf = savedPlayerName, savedIsSelf

	check("tooltip/a client without the tooltip hook is detected",
		Tooltip.available({}) == false and Tooltip.available() == true, "wrong answer")

	ns.Store.forget(PEER)
	wipe(ns.Store.received)
	for key, value in pairs(savedReceived) do
		ns.Store.received[key] = value
	end
	savedDB.profile, savedDB.settings.tooltip = savedProfile, savedTooltip
	check("tooltip/the suite leaves the profile it found",
		ns.Store.profile() == savedProfile, "the profile was left changed")
end

ns.RegisterTests("tooltip", Tooltip.selfTest)
