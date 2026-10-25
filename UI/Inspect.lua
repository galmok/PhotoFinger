local _, ns = ...

-- Not called Inspect: the file reads the client's Inspect* globals, and a local called
-- Inspect would sit on top of the module name without helping anything.
local PFInspect = {}
ns.Inspect = PFInspect

-- Read off 12.1.5 with probes, not assumed:
--
--   InspectFrame        nil at ADDON_LOADED; a frame once the window has been opened. The
--                       module therefore cannot place its button at load time.
--   InspectFrame.unit   a **unit token**: the probe answered "target" for an inspect that
--                       was opened on a target. This is where the inspected unit lives.
--   InspectUnit         a function, not a unit: the entry point an inspect goes through,
--                       which is what this module hooks.
--   INSPECT_READY       registers. INSPECT_UNIT_CHANGED is not an event and RegisterEvent
--                       raises for a name the client does not know.
--   InspectFrameUnit, InspectFrame_Show, GetInspect, InspectModelPane1 do not exist here.
--   InspectFrameTab1, InspectPaperDollFrame do exist.
--   /inspect with nothing targeted does nothing: **this client has no self inspect**, so a
--   button that only appeared for self would never have been seen at all - which is what the
--   first build did.
--
-- The surface is a button and not a tab. A 4th tab would mean INSPECTFRAME_SUBFRAMES,
-- InspectFrameTab4 and PanelTemplates_SetNumTabs, which is phase 5 and guarded.
--
-- What the button does: it follows the unit being inspected, because inspect is where a
-- player is looked at. Asking for a card that is not stored yet and opening one that is
-- stored are the two things a player wants here. The unit menu stays the primary send
-- surface and carries the same pair plus the advanced-only Forget item; this button is the
-- same actions at the place where the player is already on screen. Self is still handled for
-- the interfaces in the TOC that can inspect themselves.

-- the window is 338 wide and the button shares its band with the model, the name and the item
-- level, so it is a small square marked with the add-on name rather than a labelled button: a
-- full sentence would cover the window's own text. The hover line says what the click does,
-- and the two EDGE values hold the button off the window edge and below the close button
local BUTTON_W, BUTTON_H, MARK, EDGE_IN, EDGE_DOWN = 40, 22, "PF", 8, 8

-- the same colours the tooltip line uses
local TIP_R, TIP_G, TIP_B = 0.6, 0.8, 1

local registered, hooked, entryPoint

function PFInspect.registered()
	return registered == true
end

-- which way the button is attached: "InspectUnit" when the global could be hooked, false
-- when it could not; entryPoint() is what the client offered at register time, because a
-- Blizzard window that is not loaded yet has no entry point to hook either
function PFInspect.hooked()
	return hooked
end

function PFInspect.entryPoint()
	return entryPoint
end

-- api is replaceable so the checks can describe an inspect window instead of depending on
-- whether the user happens to have one open
function PFInspect.available(api)
	return type((api or _G).InspectFrame) == "table"
end

-- the unit being inspected, or nil when nothing is: the frame carries a unit token, and a
-- window that was opened and then reset may carry nothing at all
function PFInspect.unit(api)
	local frame = (api or _G).InspectFrame
	local unit = frame and frame.unit
	if type(unit) ~= "string" or unit == "" then
		return nil
	end
	return unit
end

function PFInspect.forSelf(api)
	local unit = PFInspect.unit(api)
	return unit ~= nil and ns.Menu.isSelf(unit) == true
end

-- who the button belongs to: nil for a pet, a creature, a hostile player or nobody, a name
-- and self for the rest. The resolver is the menu's, so the two surfaces cannot disagree
-- about who a PhotoFinger conversation is possible with
local function target(api)
	local unit = PFInspect.unit(api)
	if unit == nil then
		return nil
	end
	if ns.Menu.isSelf(unit) then
		return "player", true
	end
	local name = ns.Menu.playerName(unit)
	if not name then
		return nil
	end
	return name, false
end

-- the label doubles as the decision: nil means the button has no business being on screen
function PFInspect.label(api)
	local name, self = target(api)
	if not name then
		return nil
	end
	if self then
		-- our own card, when this interface can inspect itself at all
		if not ns.Store.profileImage() then
			return nil
		end
		return "My PhotoFinger"
	end
	local entry = ns.Store.lookup(name)
	if entry and entry.image then
		return "View PhotoFinger"
	end
	return "Request PhotoFinger"
end

function PFInspect.act(api)
	local name, self = target(api)
	if not name then
		return nil, "nobody is being inspected"
	end

	if self then
		if not ns.Store.profileImage() then
			ns.Util.Print("you have no PhotoFinger stored yet.")
			return nil, "no profile stored"
		end
		local ok, why = ns.Viewer.showProfile()
		if not ok then
			ns.Util.Errorf("%s", tostring(why))
			return nil, why
		end
		return ok
	end

	local entry = ns.Store.lookup(name)
	if entry and entry.image then
		local ok, why = ns.Viewer.show(name)
		if not ok then
			ns.Util.Errorf("%s", tostring(why))
			return nil, why
		end
		return ok
	end

	-- Menu.request prints its own answer, which is the feedback for a click
	return ns.Menu.request(name)
end

-- a button belongs to a window, so the record is keyed by window. The selftest places its
-- button on a frame it owns, and that must never move or hide the button belonging to the
-- user's real inspect window. The client cannot destroy a frame, only hide one, so what is
-- dropped is the record plus a Hide.
local buttons, anchors = {}, {}

-- the close button is where the top right corner of the window is, and it is the one part of
-- this window the add-on may anchor to without guessing: frames built from the panel
-- templates keep it under CloseButton, and the older ones name it after the frame
local function closeOf(frame)
	if type(frame.CloseButton) == "table" then
		return frame.CloseButton
	end
	local name = type(frame.GetName) == "function" and frame:GetName() or nil
	local named = type(name) == "string" and _G[name .. "CloseButton"] or nil
	if type(named) == "table" then
		return named
	end
	return nil
end

local function anchorOnto(frame, b)
	local close = closeOf(frame)
	if close then
		b:SetPoint("TOPRIGHT", close, "BOTTOMRIGHT", -EDGE_IN, -EDGE_DOWN)
		return "close"
	end
	-- a window with no close button child at all: the frame edge is the only reference, so the
	-- offsets carry the allowance for the window's own border art as well
	b:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(EDGE_IN + 8), -(EDGE_DOWN + 24))
	return "corner"
end

-- a parent has to be a real widget: a stand in api in the checks describes a window with a
-- plain table, and CreateFrame would raise on that in game, so the refusal belongs here
local function isFrame(candidate)
	return type(candidate) == "table" and type(candidate.SetPoint) == "function"
end

function PFInspect.placed(parent)
	return buttons[parent] ~= nil
end

-- the button itself, for the checks: nothing outside them may touch a widget the client owns
function PFInspect.button(parent)
	return buttons[parent]
end

function PFInspect.shown(parent)
	local b = buttons[parent]
	return b ~= nil and b:IsShown() == true
end

function PFInspect.anchoredFor(parent)
	return anchors[parent]
end

-- the size of the mark, asked instead of reading the widget back: the client hands geometry
-- out as floats, so a check that compared GetWidth() would be comparing the shim to itself
function PFInspect.markSize()
	return BUTTON_W, BUTTON_H
end

-- "PF" is a mark and not a sentence, so hovering says what the click would do. The tooltip is
-- taken from api, never from a global the checks could have invented: an api without one is
-- refused rather than allowed to draw on the user's real tooltip
function PFInspect.hoverOn(b, api)
	local text = PFInspect.label(api)
	local tip = api and api.GameTooltip or nil
	if not text or type(b) ~= "table" or type(tip) ~= "table"
		or type(tip.SetOwner) ~= "function" or type(tip.AddLine) ~= "function"
		or type(tip.Show) ~= "function" then
		return false
	end
	-- contained: a hover nicety must never be the thing that raises while the user is
	-- pointing at their own inspect window
	local ok, err = pcall(function()
		tip:SetOwner(b, "ANCHOR_RIGHT")
		tip:AddLine(text, TIP_R, TIP_G, TIP_B)
		tip:Show()
	end)
	if not ok then
		return false, err
	end
	return true
end

function PFInspect.hoverOff(api)
	local tip = api and api.GameTooltip or nil
	if type(tip) ~= "table" or type(tip.Hide) ~= "function" then
		return false
	end
	local ok = pcall(tip.Hide, tip)
	return ok == true
end

-- parent defaults to the inspect window itself, because that is where the button belongs;
-- the checks pass a frame they own, which is a real frame on every client and keeps the
-- selftest from depending on a window the user may or may not have opened
function PFInspect.place(api, parent)
	api = api or _G
	local frame = parent or api.InspectFrame
	if not isFrame(frame) then
		return false, "no inspect window"
	end

	local label = PFInspect.label(api)
	if not label then
		local existing = buttons[frame]
		if existing then
			existing:Hide()
		end
		return false, "nothing to show"
	end

	local b = buttons[frame]
	if b == nil then
		b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
		b:SetSize(BUTTON_W, BUTTON_H)
		b:SetText(MARK)
		b:RegisterForClicks("LeftButtonUp")
		-- the api is captured so a click acts on the window the button was made for; for the
		-- real window that api is _G, which is what the inspected unit lives in
		b:SetScript("OnClick", function()
			PFInspect.act(api)
		end)
		b:SetScript("OnEnter", function()
			PFInspect.hoverOn(b, api)
		end)
		b:SetScript("OnLeave", function()
			PFInspect.hoverOff(api)
		end)
		buttons[frame], anchors[frame] = b, anchorOnto(frame, b)
	end

	b:Show()
	return true
end

-- let go of the button belonging to one window: the frame is hidden, because that is all the
-- client allows, and the record goes so nothing keeps the pair alive
function PFInspect.drop(parent)
	local b = buttons[parent]
	if b then
		b:Hide()
		buttons[parent], anchors[parent] = nil, nil
	end
	return b ~= nil
end

-- the client sets the inspected unit through this global, so it is the point where the unit
-- is known to have changed; the frame may not exist yet when this runs, which place handles
function PFInspect.onInspectUnit()
	return PFInspect.place()
end

function PFInspect.register()
	if registered then
		return false, "already registered"
	end
	registered = true
	entryPoint = type(_G.InspectUnit)

	if entryPoint == "function" then
		local ok, err = pcall(hooksecurefunc, _G, "InspectUnit", PFInspect.onInspectUnit)
		if ok then
			hooked = "InspectUnit"
		else
			hooked = false
			ns.Util.Errorf("could not hook InspectUnit: %s", tostring(err))
		end
	end

	-- INSPECT_READY is a real event; the data arriving is also when the window is certain to
	-- exist, which is what puts the button there when the hook route is unavailable
	ns.addon.Subscribe("INSPECT_READY", function()
		PFInspect.place()
	end)

	PFInspect.place()
	return true
end

ns.addon.Subscribe("ADDON_LOADED", function(_, name)
	if name == ns.addonName then
		PFInspect.register()
	end
end)

-- development surface: which way the client let us reach the window, and what the button
-- would say about the unit being inspected right now
ns.RegisterCommand("inspect", "report the inspect window hook and the button",
	function()
		local frame = _G.InspectFrame
		local real = type(frame) == "table"
		ns.Util.Printf("entry point %s, hooked %s, window %s, button %s.",
			tostring(PFInspect.entryPoint()), tostring(PFInspect.hooked()),
			tostring(PFInspect.available()),
			tostring(real and PFInspect.placed(frame) or false))
		ns.Util.Printf("inspected unit %s, self %s, label %s, anchored %s, shown %s.",
			tostring(PFInspect.unit()), tostring(PFInspect.forSelf()),
			tostring(PFInspect.label()),
			tostring(real and PFInspect.anchoredFor(frame) or nil),
			tostring(real and PFInspect.shown(frame) or false))
	end, true)

--------------------------------------------------------------------------------
-- checks

function PFInspect.selfTest(check)
	local savedDB = ns.Store.init()
	local savedProfile = savedDB.profile

	local card = ns.Image.testCard(8, 8)
	ns.Store.setProfile(card, "selftest")

	-- the resolvers run against inspect windows the checks describe: whether the user has a
	-- window open during a selftest is not the add-on's business and not reproducible either
	local describe = { InspectFrame = { unit = "target" } }
	check("inspect/the inspected unit comes off the frame",
		PFInspect.unit(describe) == "target", tostring(PFInspect.unit(describe)))
	check("inspect/a frame with no unit has nobody inspected",
		PFInspect.unit({ InspectFrame = {} }) == nil, "a unit")
	check("inspect/no window means no inspected unit",
		PFInspect.unit({}) == nil and PFInspect.unit() == nil, "a unit")
	check("inspect/self is only self",
		PFInspect.forSelf({ InspectFrame = { unit = "player" } }) == true
		and PFInspect.forSelf({ InspectFrame = { unit = "pfNoSuchUnitToken" } }) == false,
		"the self test is wrong")

	-- the item logic runs against a fixed peer rather than against whatever the player has
	-- inspected, because "target" may be nothing at all in game (see the menu suite)
	local PEER = "Inspect Peer"
	local savedPlayerName, savedIsSelf = ns.Menu.playerName, ns.Menu.isSelf
	ns.Menu.playerName = function(unit)
		if unit == "pfPeer" then
			return PEER
		end
		return nil
	end
	ns.Menu.isSelf = function(unit)
		return unit == "pfSelf"
	end

	local function window(unit)
		return { InspectFrame = { unit = unit } }
	end

	check("inspect/a player with nothing stored is asked",
		PFInspect.label(window("pfPeer")) == "Request PhotoFinger",
		tostring(PFInspect.label(window("pfPeer"))))
	ns.Store.remember(PEER, card, "plan")
	check("inspect/a player with a card stored is shown",
		PFInspect.label(window("pfPeer")) == "View PhotoFinger",
		tostring(PFInspect.label(window("pfPeer"))))
	ns.Store.forget(PEER)
	ns.Store.remember(PEER, nil, "plan only")
	check("inspect/a plan only entry is asked again",
		PFInspect.label(window("pfPeer")) == "Request PhotoFinger",
		tostring(PFInspect.label(window("pfPeer"))))
	ns.Store.forget(PEER)
	check("inspect/nobody inspected gets no button",
		PFInspect.label(window("pfNoSuchUnitToken")) == nil, "a label")
	check("inspect/self with a card stored is shown",
		PFInspect.label(window("pfSelf")) == "My PhotoFinger",
		tostring(PFInspect.label(window("pfSelf"))))
	savedDB.profile = nil
	check("inspect/self without a card stored gets nothing",
		PFInspect.label(window("pfSelf")) == nil, "a label")
	savedDB.profile = savedProfile

	-- the three click paths, stubbed so a selftest never opens a window, sends a whisper or
	-- draws on the user's screen
	local asked, viewed, shownProfile = 0, 0, 0
	local savedRequest, savedShow, savedShowProfile =
		ns.Menu.request, ns.Viewer.show, ns.Viewer.showProfile
	ns.Menu.request = function()
		asked = asked + 1
		return "id"
	end
	ns.Viewer.show = function()
		viewed = viewed + 1
		return true
	end
	ns.Viewer.showProfile = function()
		shownProfile = shownProfile + 1
		return true
	end
	check("inspect/the click asks a player who has nothing",
		PFInspect.act(window("pfPeer")) ~= nil and asked == 1 and viewed == 0,
		asked .. " asked, " .. viewed .. " viewed")
	ns.Store.remember(PEER, card, "plan")
	check("inspect/the click opens a player who has a card",
		PFInspect.act(window("pfPeer")) == true and viewed == 1,
		viewed .. " viewed")
	check("inspect/the click opens the own card for self",
		PFInspect.act(window("pfSelf")) == true and shownProfile == 1,
		shownProfile .. " shown")
	check("inspect/a click with nobody inspected is refused",
		PFInspect.act(window("pfNoSuchUnitToken")) == nil, "acted anyway")
	ns.Menu.request, ns.Viewer.show, ns.Viewer.showProfile =
		savedRequest, savedShow, savedShowProfile
	ns.Store.forget(PEER)
	ns.Menu.playerName, ns.Menu.isSelf = savedPlayerName, savedIsSelf

	-- the button itself is placed on a frame the suite owns: a real frame on every client, so
	-- the same assertions hold in game without depending on an open inspect window, and the
	-- record is keyed by window, so the user's own window is never touched
	local host = CreateFrame("Frame", nil, UIParent)
	host:SetSize(300, 300)
	local close = CreateFrame("Button", nil, host)
	host.CloseButton = close
	local api = { InspectFrame = { unit = "pfSelf" } }
	local savedIsSelf2 = ns.Menu.isSelf
	ns.Menu.isSelf = function(unit)
		return unit == "pfSelf"
	end

	local placed = PFInspect.place(api, host)
	check("inspect/the button is placed on the inspect window", placed == true, tostring(placed))
	local b = PFInspect.button(host)
	check("inspect/the button is the small PF mark",
		b ~= nil and b:GetText() == "PF" and PFInspect.markSize() == 40,
		tostring(b and b:GetText()) .. " at " .. tostring(PFInspect.markSize()))
	check("inspect/the button is anchored to the close button",
		PFInspect.anchoredFor(host) == "close", tostring(PFInspect.anchoredFor(host)))
	check("inspect/the button is shown for a card of your own",
		PFInspect.shown(host) == true, "hidden")
	check("inspect/the button has a click handler",
		b ~= nil and type(b:GetScript("OnClick")) == "function", "no handler")
	check("inspect/the button explains itself on hover",
		b ~= nil and type(b:GetScript("OnEnter")) == "function"
		and type(b:GetScript("OnLeave")) == "function", "no hover handler")

	-- the hover line is driven through a tooltip the suite owns: reading lines off the client's
	-- own GameTooltip would be a harness field on a client namespace, which is exactly the trap
	-- the options suite fell into
	local tip = { lines = {}, shown = false }
	function tip:SetOwner(owner, anchor)
		self.owner, self.anchor = owner, anchor
	end
	function tip:AddLine(text)
		self.lines[#self.lines + 1] = text
	end
	function tip:Show()
		self.shown = true
	end
	function tip:Hide()
		self.shown = false
	end
	local hovered = PFInspect.hoverOn(b, { InspectFrame = api.InspectFrame, GameTooltip = tip })
	check("inspect/hover names the action the click would take",
		hovered == true and tip.owner == b and tip.shown == true
		and tip.lines[1] == "My PhotoFinger",
		tostring(hovered) .. " [" .. tostring(tip.lines[1]) .. "]")
	check("inspect/leaving hides the hover line",
		PFInspect.hoverOff({ GameTooltip = tip }) == true and tip.shown == false,
		"still shown")
	check("inspect/hover refuses an api with no tooltip",
		PFInspect.hoverOn(b, { InspectFrame = api.InspectFrame }) == false, "drew anyway")

	-- the click is driven through the handler, not through the mouse, and it acts on the
	-- window the button was made for even though the stubs above are back in place
	ns.Viewer.showProfile = function()
		shownProfile = shownProfile + 1
		return true
	end
	local clicked = b and b:GetScript("OnClick")
	local raised = clicked and pcall(clicked)
	check("inspect/the handler opens the window it belongs to",
		raised == true and shownProfile == 2, shownProfile .. " shown, raised "
		.. tostring(raised))
	ns.Viewer.showProfile = savedShowProfile
	ns.Menu.isSelf = savedIsSelf2

	-- a window without a close button still gets the button, at the corner
	local bare = CreateFrame("Frame", nil, UIParent)
	bare:SetSize(300, 300)
	check("inspect/a window with no close button falls back to the corner",
		PFInspect.place({ InspectFrame = { unit = "player" } }, bare) == true
		and PFInspect.anchoredFor(bare) == "corner",
		tostring(PFInspect.anchoredFor(bare)))

	-- inspecting somebody the resolver refuses hides the button again, on the same record
	ns.Menu.playerName = function()
		return nil
	end
	local hidden = PFInspect.place({ InspectFrame = { unit = "pfFoe" } }, host)
	check("inspect/an uninspectable unit hides the button",
		hidden == false and PFInspect.shown(host) == false, "still shown")
	ns.Menu.playerName = savedPlayerName

	local reused = PFInspect.place({ InspectFrame = { unit = "player" } }, host)
	check("inspect/the same window reuses its button",
		reused == true and PFInspect.button(host) == b and PFInspect.shown(host) == true,
		"a second button or a hidden one")

	check("inspect/dropping releases the button",
		PFInspect.drop(host) == true and PFInspect.placed(host) == false, "the record stayed")
	check("inspect/place refuses a parent that is not a widget",
		PFInspect.place({ InspectFrame = { unit = "player" } }) == false, "placed nowhere")
	host:Hide()
	bare:Hide()
	PFInspect.drop(bare)

	check("inspect/the window is reached one way or the other",
		registered == true and (hooked == "InspectUnit" or entryPoint ~= "function"),
		"entry point " .. tostring(entryPoint) .. ", hooked " .. tostring(hooked))
	local command = ns.Commands.inspect
	check("inspect/the hook has a development command",
		command ~= nil and command.advanced == true, "missing")
	check("inspect/registering twice is refused",
		PFInspect.register() == false, "registered again")
	-- the real InspectUnit hook path is not driven here: calling it would open the inspect
	-- window on the user's screen, which a selftest must not do

	savedDB.profile = savedProfile
	check("inspect/the suite leaves the profile it found",
		ns.Store.profile() == savedProfile, "the profile was left changed")
end

ns.RegisterTests("inspect", PFInspect.selfTest)
