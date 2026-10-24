local _, ns = ...

local Tooltip = {}
ns.Tooltip = Tooltip

-- The tooltip line is awareness only: it names what is stored for the unit under the
-- cursor. A tooltip cannot carry a button, so it must never be presented as a way to send
-- or request - that surface is the unit menu (UI/Menu.lua).
--
-- OnTooltipSetUnit is the script AllTheThings hooks on this frame, so the frame and the
-- script are read off the client rather than invented here. Hooking it is not one call:
-- the first build raised at ADDON_LOADED with
--     bad argument #2 to '?' (Usage: local success = self:HookScript(scriptTypeName,
--     script [, bindingType]))
-- which is what the client says when it will not hook that script, so the handler is
-- installed only after GetScript says whether a handler is already there, the call is
-- contained, and a failure is reported once instead of breaking the load.

local SCRIPT_NAME = "OnTooltipSetUnit"
local LINE_R, LINE_G, LINE_B = 0.6, 0.8, 1

local registered = false
local hooked = false

function Tooltip.registered()
	return registered
end

-- "hooked" when the frame already had a handler and we hung ours off it, "script" when we
-- installed the only handler, false when the client refused both
function Tooltip.hooked()
	return hooked
end

-- api is replaceable so the checks can test a client without the hook without touching the
-- real GameTooltip
function Tooltip.available(api)
	local tooltip = api or _G.GameTooltip
	if type(tooltip) ~= "table" then
		return false
	end
	return type(tooltip.AddLine) == "function" and type(tooltip.HookScript) == "function"
		and type(tooltip.GetScript) == "function" and type(tooltip.SetScript) == "function"
end

-- returns (true, route) or (false, why). Contained because a raise here lands in the
-- ADDON_LOADED chain, which is the worst place to find out.
function Tooltip.install(tooltip)
	if not Tooltip.available(tooltip) then
		return false, "no tooltip hook on this client"
	end

	local preMade = tooltip:GetScript(SCRIPT_NAME) ~= nil
	local ok, err = pcall(function()
		if preMade then
			tooltip:HookScript(SCRIPT_NAME, function(self, unit)
				Tooltip.onUnit(self, unit)
			end)
		else
			-- nothing to hook, so install the only handler; the client runs whichever
			-- handler a script has, whoever set it
			tooltip:SetScript(SCRIPT_NAME, function(self, unit)
				Tooltip.onUnit(self, unit)
			end)
		end
	end)
	if not ok then
		return false, tostring(err)
	end
	return true, preMade and "hooked" or "script"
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
		ns.Util.Errorf("the tooltip line is unavailable: %s", route)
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
		Tooltip.hooked() == "hooked" or Tooltip.hooked() == "script",
		tostring(Tooltip.hooked()))

	-- both routes against stand in frames, because the client decides which one is
	-- available and the add-on has to get the decision right without a crash either way
	local function hookFrame(withHandler)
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
		return fake
	end

	local owned = hookFrame(true)
	local hookOk, hookRoute = Tooltip.install(owned)
	check("tooltip/a frame that already has a handler is hooked, not replaced",
		hookOk == true and hookRoute == "hooked"
		and owned.hooks.OnTooltipSetUnit ~= nil and owned.scripts.OnTooltipSetUnit ~= nil,
		tostring(hookRoute))

	local bare = hookFrame(false)
	local scriptOk, scriptRoute = Tooltip.install(bare)
	check("tooltip/a frame without one gets the only handler",
		scriptOk == true and scriptRoute == "script" and bare.scripts.OnTooltipSetUnit ~= nil,
		tostring(scriptRoute))

	local refusing = hookFrame(false)
	refusing.SetScript = function()
		error("Usage: local success = self:HookScript(scriptTypeName, "
			.. "script [, bindingType])", 0)
	end
	local refused, why = Tooltip.install(refusing)
	check("tooltip/a client that refuses the hook is contained",
		refused == false and type(why) == "string", "installed anyway")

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
