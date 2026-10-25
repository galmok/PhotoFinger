local _, ns = ...

local Tooltip = {}
ns.Tooltip = Tooltip

-- The tooltip line is awareness only: it names what is stored for the unit under the
-- cursor. A tooltip cannot carry a button, so it must never be presented as a way to send
-- or request - that surface is the unit menu (UI/Menu.lua).
--
-- Which hook the client allows is not the same answer on every interface in the TOC:
--
--  1. Retail hands the finished unit tooltip back through the tooltip data collector:
--     TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, fn). This is the
--     route 12.1.5 needs: GameTooltip:SetUnit exists as a method but wrapping it with
--     hooksecurefunc never fires for a unit tooltip, because the collector drives the
--     tooltip rather than calling that method through the Lua table.
--  2. OnTooltipSetUnit is the script the older interfaces have - Classic Era and TBC in the
--     TOC. 12.1.5 does not know the name at all and rejects it in every script call, which
--     reads as a bad argument rather than as an unknown name:
--        GetScript    bad argument #2 (Usage: local script = self:GetScript(scriptTypeName
--                     [, bindingType]))
--        HookScript   bad argument #2 (Usage: local success = self:HookScript(scriptTypeName,
--                     script [, bindingType]))
--     AllTheThings still hooks that script in its installed source, so it is evidence for the
--     name's history and not for this client, and it contains the call, which is why that
--     addon never surfaced it.
--
-- Everything the callback does is contained: it runs inside Blizzard's tooltip code, so a
-- raise there would break the tooltip for the user at the worst possible moment.

local SCRIPT_NAME = "OnTooltipSetUnit"
local LINE_R, LINE_G, LINE_B = 0.6, 0.8, 1

local registered = false
local hooked = false
local failure = false

function Tooltip.registered()
	return registered
end

-- "processor" when the tooltip data collector posts the unit tooltip to us, "hooked" when
-- the frame had a handler for OnTooltipSetUnit and we hung ours off it, "script" when we
-- installed the only handler for that script, false when the client allowed none of them
function Tooltip.hooked()
	return hooked
end

-- why the client refused, or why the callback last failed, for /pf tooltip and the checks
function Tooltip.failure()
	return failure
end

-- the record belongs to the module, not to a check: the checks trigger a failure on purpose
-- and must put the record back, or /pf tooltip reports a test failure as a live one
function Tooltip.clearFailure()
	failure = false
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

-- the route retail needs: the tooltip data collector hands back the finished unit tooltip.
-- api is passed in so the checks can hand over a stand in processor instead of registering
-- on the client, where nothing could undo it again
local function processorRoute(tooltip, api, callback)
	local processor = api.TooltipDataProcessor
	local kinds = api.Enum and api.Enum.TooltipDataType
	if type(processor) ~= "table" or type(processor.AddTooltipPostCall) ~= "function" then
		return false, "no TooltipDataProcessor.AddTooltipPostCall"
	end
	if type(kinds) ~= "table" or kinds.Unit == nil then
		return false, "no Enum.TooltipDataType.Unit"
	end

	local ok, err = pcall(function()
		processor.AddTooltipPostCall(kinds.Unit, function(which, data)
			if which ~= tooltip then
				return
			end
			-- this runs inside Blizzard's tooltip code: a raise here would break the
			-- tooltip for the user, so the whole body is contained
			local innerOk, innerErr = pcall(function()
				local unit
				if type(which.GetUnit) == "function" then
					-- GetUnit answers name, unit: the name is there for a pet, a creature
					-- and an enemy as well, so only the unit token can decide who this is
					_, unit = which:GetUnit()
				end
				callback(which, unit)
			end)
			if not innerOk then
				failure = "the collector callback failed: " .. tostring(innerErr)
			end
		end)
	end)
	if not ok then
		return false, "AddTooltipPostCall refused: " .. tostring(err)
	end
	return true, "processor"
end

-- returns (true, route) or (false, why). The api is replaceable so the checks can try each
-- route without registering anything the client would keep.
function Tooltip.install(tooltip, api)
	api = api or _G
	if not Tooltip.available(tooltip) then
		return false, "this client has no tooltip to write to"
	end

	local reasons = {}

	-- the collector first: it is the surface this client drives unit tooltips through
	local ok, route = processorRoute(tooltip, api, function(which, unit)
		Tooltip.onUnit(which, unit)
	end)
	if ok then
		return true, route
	end
	reasons[#reasons + 1] = route

	-- then the script, which is what Classic Era and TBC in the TOC have; it hands over the
	-- frame only, so onUnit reads the unit back off the tooltip
	ok, route = scriptRoute(tooltip, function(which)
		Tooltip.onUnit(which)
	end)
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

-- the unit token is the only thing that may decide who this tooltip is about. The collector
-- hands back a name as well, and GetUnit answers one for a pet, a creature and a hostile
-- player too - so a name based gate put the line on every tooltip in the game, which is what
-- the first in game run showed. ns.Menu.playerName is the same resolver the menu uses and
-- returns nil for anything that is not a friendly player
local function unitToken(tooltip, unit)
	if type(unit) == "string" and unit ~= "" then
		return unit
	end
	if type(tooltip.GetUnit) == "function" then
		local _, token = tooltip:GetUnit()
		if type(token) == "string" and token ~= "" then
			return token
		end
	end
	return nil
end

function Tooltip.onUnit(tooltip, unit)
	if not ns.Store.setting("tooltip", true) then
		return nil
	end
	if type(tooltip) ~= "table" or type(tooltip.AddLine) ~= "function" then
		return nil
	end

	local token = unitToken(tooltip, unit)
	local name = ns.Menu.playerName(token)
	if not name then
		return nil
	end

	local isSelf = (token ~= nil and ns.Menu.isSelf(token) == true)
		or (type(UnitName) == "function" and name == UnitName("player"))

	local text
	if isSelf then
		text = Tooltip.selfLine()
	else
		text = Tooltip.lineFor(name)
	end

	-- development mode shows the line even when nothing is stored, so a working hook can be
	-- told apart from a dead one without needing a second account that runs the add-on
	if not text and ns.advanced() then
		text = string.format("PhotoFinger: nothing stored  [%s]", tostring(token))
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
	failure = false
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
			ns.Util.Printf("last failure: %s", Tooltip.failure())
		end

		local processor = _G.TooltipDataProcessor
		local kinds = _G.Enum and _G.Enum.TooltipDataType
		ns.Util.Printf("AddTooltipPostCall is %s, Enum.TooltipDataType.Unit is %s.",
			type(processor) == "table" and type(processor.AddTooltipPostCall) or "no processor",
			type(kinds) == "table" and tostring(kinds.Unit) or "no Enum")

		local tooltip = _G.GameTooltip
		if type(tooltip) ~= "table" then
			ns.Util.Printf("the client has no GameTooltip at all.")
			return
		end

		ns.Util.Printf("GameTooltip:GetUnit is %s, SetUnit is %s.",
			type(tooltip.GetUnit), type(tooltip.SetUnit))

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
	local savedAdvanced = savedDB.settings.advanced
	wipe(ns.Store.received)
	ns.Store.setSetting("tooltip", true)
	ns.Store.setSetting("advanced", false)

	local card = ns.Image.testCard(8, 8)
	local PEER = "Tooltip Peer"

	check("tooltip/the hook is installed once",
		Tooltip.registered() == true and Tooltip.register() == false, "not registered")
	check("tooltip/the install route the client allowed is recorded",
		Tooltip.hooked() == "processor" or Tooltip.hooked() == "hooked"
		or Tooltip.hooked() == "script", tostring(Tooltip.hooked()))

	-- the routes are decided by stand in frames and api tables: the client picks which ones
	-- exist, and a post call processor cannot be unregistered again, so the checks must not
	-- hand one to the real client
	local NO_ROUTE = {}
	local REJECTED = "Usage: local script = self:GetScript(scriptTypeName [, bindingType])"
	local UNIT_KIND = 7

	local function scriptFrame(withHandler)
		local fake = {
			lines = {},
			scripts = {},
			hooks = {},
			AddLine = function(self, text)
				self.lines[#self.lines + 1] = text
			end,
			Show = function() end,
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
		return fake
	end

	local function lineFrame(name, unit)
		return {
			lines = {},
			AddLine = function(self, text)
				self.lines[#self.lines + 1] = text
			end,
			Show = function() end,
			GetUnit = function()
				return name, unit
			end,
		}
	end

	local posted
	local function collectorApi()
		posted = {}
		return {
			Enum = { TooltipDataType = { Unit = UNIT_KIND } },
			TooltipDataProcessor = {
				AddTooltipPostCall = function(kind, callback)
					posted[kind] = callback
				end,
			},
		}
	end

	-- the gate first, driven by the resolver the add-on really uses: the harness world defines
	-- a creature ("focus") and a hostile player ("enemy"), and neither may produce a line even
	-- in development mode. The first build wrote one on every tooltip in the game, because it
	-- trusted the name GameTooltip:GetUnit() answers with, and that name is there for a
	-- creature and an enemy as well. In game both tokens simply do not exist, so the checks
	-- hold there for the plain reason that no unit resolves at all
	ns.Store.setSetting("advanced", true)
	local creature = lineFrame("A Creature", "focus")
	check("tooltip/a creature gets no line even in development mode",
		Tooltip.onUnit(creature) == nil and #creature.lines == 0, tostring(creature.lines[1]))
	local foe = lineFrame("An Enemy", "enemy")
	check("tooltip/a hostile player gets no line even in development mode",
		Tooltip.onUnit(foe) == nil and #foe.lines == 0, tostring(foe.lines[1]))
	ns.Store.setSetting("advanced", false)

	-- the rest of the handler runs against stubbed units: the real GameTooltip must not be
	-- drawn on during a selftest, and a check that resolved a real unit token would depend on
	-- what the player happens to have targeted (see the menu suite)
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

	local owned = scriptFrame(true)
	local hookOk, hookRoute = Tooltip.install(owned, NO_ROUTE)
	check("tooltip/a frame that already has the script is hooked, not replaced",
		hookOk == true and hookRoute == "hooked"
		and owned.hooks.OnTooltipSetUnit ~= nil and owned.scripts.OnTooltipSetUnit ~= nil,
		tostring(hookRoute))

	local bare = scriptFrame(false)
	local scriptOk, scriptRoute = Tooltip.install(bare, NO_ROUTE)
	check("tooltip/a frame with the script and no handler gets ours",
		scriptOk == true and scriptRoute == "script" and bare.scripts.OnTooltipSetUnit ~= nil,
		tostring(scriptRoute))

	-- a Blizzard handler owns the script: not being allowed to hook it must not lead to
	-- replacing it, because that taints the client's own tooltip script
	local guarded = scriptFrame(true)
	local original = guarded.scripts.OnTooltipSetUnit
	guarded.HookScript = function()
		error("Usage: local success = self:HookScript(scriptTypeName, "
			.. "script [, bindingType])", 0)
	end
	local kept, keptWhy = Tooltip.install(guarded, NO_ROUTE)
	check("tooltip/a handler we are not allowed to hook is left alone",
		kept == false and guarded.scripts.OnTooltipSetUnit == original
		and guarded.hooks.OnTooltipSetUnit == nil, tostring(keptWhy))

	-- 12.1.5 rejects the script name and posts the finished tooltip through the collector
	local scriptless = scriptFrame(false)
	scriptless.GetScript = function()
		error(REJECTED, 0)
	end
	local api = collectorApi()
	local postOk, postRoute = Tooltip.install(scriptless, api)
	check("tooltip/the collector route takes over where the script is refused",
		postOk == true and postRoute == "processor" and posted[UNIT_KIND] ~= nil,
		tostring(postRoute))

	ns.Store.remember(PEER, card, "plan")
	scriptless.GetUnit = function()
		return PEER, "pfPeer"
	end
	local before = #scriptless.lines
	posted[UNIT_KIND](scriptless, { unit = "pfPeer" })
	check("tooltip/the collector callback adds one line for our tooltip",
		#scriptless.lines == before + 1
		and scriptless.lines[#scriptless.lines]:find(ns.Image.describe(card), 1, true) ~= nil,
		tostring(#scriptless.lines))
	posted[UNIT_KIND](lineFrame(PEER, "pfPeer"), { unit = "pfPeer" })
	check("tooltip/a tooltip that is not ours is left alone",
		#scriptless.lines == before + 1, tostring(#scriptless.lines))
	ns.Store.forget(PEER)

	-- the callback runs inside Blizzard's tooltip code, so nothing may escape it
	local hostile = lineFrame(nil, nil)
	hostile.GetUnit = function()
		error("GetUnit exploded", 0)
	end
	local hostileApi = collectorApi()
	local hostileOk = Tooltip.install(hostile, hostileApi)
	local survived = pcall(posted[UNIT_KIND], hostile, { unit = "target" })
	check("tooltip/a raising GetUnit does not break the client tooltip",
		hostileOk == true and survived == true, "raised into the client")
	check("tooltip/a raising GetUnit leaves a record for /pf tooltip",
		type(Tooltip.failure()) == "string"
		and Tooltip.failure():find("GetUnit exploded", 1, true) ~= nil,
		tostring(Tooltip.failure()))
	Tooltip.clearFailure()
	check("tooltip/the suite leaves no failure record behind",
		Tooltip.failure() == false, tostring(Tooltip.failure()))

	local neither = scriptFrame(false)
	neither.GetScript = function()
		error(REJECTED, 0)
	end
	local refused, why = Tooltip.install(neither, NO_ROUTE)
	check("tooltip/a client that allows neither route is contained",
		refused == false and type(why) == "string"
		and why:find("AddTooltipPostCall", 1, true) ~= nil
		and why:find("GetScript", 1, true) ~= nil, tostring(why))

	local command = ns.Commands.tooltip
	check("tooltip/the hook has a development command",
		command ~= nil and command.advanced == true, "missing")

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

	local function fakeTooltip()
		return lineFrame(nil, nil)
	end

	local nobody = fakeTooltip()
	check("tooltip/a unit that is not there gets no line",
		Tooltip.onUnit(nobody, "pfNoSuchUnit") == nil and #nobody.lines == 0,
		tostring(nobody.lines[1]))

	local quiet = fakeTooltip()
	check("tooltip/nothing stored leaves the tooltip clean",
		Tooltip.onUnit(quiet, "pfPeer") == nil and #quiet.lines == 0,
		tostring(quiet.lines[1]))

	ns.Store.setSetting("advanced", true)
	local loud = fakeTooltip()
	local devLine = Tooltip.onUnit(loud, "pfPeer")
	check("tooltip/development mode shows the line with nothing stored",
		devLine ~= nil and devLine:find("nothing stored", 1, true) ~= nil, tostring(devLine))
	ns.Store.setSetting("advanced", false)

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
	check("tooltip/the setting turns the line off",
		Tooltip.onUnit(muted, "pfPeer") == nil and #muted.lines == 0,
		tostring(muted.lines[1]))
	ns.Store.setSetting("tooltip", true)

	savedDB.profile = nil
	check("tooltip/self without a card gets no line",
		Tooltip.onUnit(fakeTooltip(), "pfSelf") == nil, "a line")
	ns.Store.setProfile(card, "selftest")
	local mine = fakeTooltip()
	local selfLine = Tooltip.onUnit(mine, "pfSelf")
	check("tooltip/self shows the own card",
		selfLine ~= nil and #mine.lines == 1
		and mine.lines[1]:find("my PhotoFinger", 1, true) ~= nil,
		tostring(selfLine))

	ns.Menu.playerName, ns.Menu.isSelf = savedPlayerName, savedIsSelf

	check("tooltip/a client without a tooltip to write to is detected",
		Tooltip.available({}) == false and Tooltip.available() == true, "wrong answer")

	ns.Store.forget(PEER)
	wipe(ns.Store.received)
	for key, value in pairs(savedReceived) do
		ns.Store.received[key] = value
	end
	savedDB.profile, savedDB.settings.tooltip = savedProfile, savedTooltip
	savedDB.settings.advanced = savedAdvanced
	check("tooltip/the suite leaves the profile it found",
		ns.Store.profile() == savedProfile, "the profile was left changed")
end

ns.RegisterTests("tooltip", Tooltip.selfTest)
