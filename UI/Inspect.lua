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
--
-- The surface is a button and not a tab. A 4th tab would mean INSPECTFRAME_SUBFRAMES,
-- InspectFrameTab4 and PanelTemplates_SetNumTabs, which is phase 5 and guarded.
--
-- What the button is for: your own card. Inspect is the one window where a player is
-- looked at in detail, and this is where a card of your own gets noticed. Asking for and
-- looking at somebody else's card belongs to the unit right-click menu, which is the
-- primary send surface; putting the same items here would double the states to keep
-- consistent for no extra reach.

local BUTTON_W, BUTTON_H = 152, 22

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

-- the label doubles as the decision: nil means the button has no business being on screen.
-- Nothing stored means no button either, for the reason the tooltip line has: a control that
-- can only say "there is nothing here" is noise. The editor gets its entry point here later.
function PFInspect.label(api)
	if not PFInspect.forSelf(api) then
		return nil
	end
	if not ns.Store.profileImage() then
		return nil
	end
	return "My PhotoFinger"
end

function PFInspect.act()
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

-- a button belongs to a window, so the record is keyed by window. The selftest places its
-- button on a frame it owns, and that must never move or hide the button belonging to the
-- user's real inspect window. The client cannot destroy a frame, only hide one, so what is
-- dropped is the record plus a Hide.
local buttons, anchors = {}, {}

local function anchorOnto(api, b, frame)
	-- the tab strip is the part of this window whose position is known: InspectFrameTab1 is
	-- there in 12.1.5 and it hangs off the bottom edge, so the button goes inside the window
	-- just above it rather than at a guessed offset into the frame
	local tabs = (api or _G).InspectFrameTab1
	if type(tabs) == "table" then
		b:SetPoint("BOTTOMLEFT", tabs, "TOPLEFT", 0, 6)
		return "tabs"
	end
	b:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 14)
	return "frame"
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

-- a parent has to be a real widget: a stand in api in the checks describes a window with a
-- plain table, and CreateFrame would raise on that in game, so the refusal belongs here
local function isFrame(candidate)
	return type(candidate) == "table" and type(candidate.SetPoint) == "function"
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
		b:RegisterForClicks("LeftButtonUp")
		b:SetScript("OnClick", function()
			PFInspect.act()
		end)
		buttons[frame], anchors[frame] = b, anchorOnto(api, b, frame)
	end

	b:SetText(label)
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
		ns.Util.Printf("entry point %s, hooked %s, window %s, button %s.",
			tostring(PFInspect.entryPoint()), tostring(PFInspect.hooked()),
			tostring(PFInspect.available()),
			tostring(type(frame) == "table" and PFInspect.placed(frame) or false))
		ns.Util.Printf("inspected unit %s, self %s, label %s, anchored %s, shown %s.",
			tostring(PFInspect.unit()), tostring(PFInspect.forSelf()),
			tostring(PFInspect.label()),
			tostring(type(frame) == "table" and PFInspect.anchoredFor(frame) or nil),
			tostring(type(frame) == "table" and PFInspect.shown(frame) or false))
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
	check("inspect/another player gets no button",
		PFInspect.label({ InspectFrame = { unit = "target" } }) == nil, "a label")
	check("inspect/the button is only there for a stored card of your own",
		PFInspect.label({ InspectFrame = { unit = "player" } }) == "My PhotoFinger",
		tostring(PFInspect.label({ InspectFrame = { unit = "player" } })))
	check("inspect/place refuses before there is a window",
		PFInspect.place({ InspectFrame = { unit = "player" } }) == false, "placed nowhere")

	-- the button itself is placed on a frame the suite owns: a real frame on every client, so
	-- the same assertions hold in game without depending on an open inspect window, and the
	-- record is keyed by window, so the user's own window is never touched
	local host = CreateFrame("Frame", nil, UIParent)
	host:SetSize(300, 300)
	local tabs = CreateFrame("Frame", nil, host)
	tabs:SetSize(120, 22)
	tabs:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 0, 0)
	local window = { InspectFrame = { unit = "player" }, InspectFrameTab1 = tabs }

	local placed = PFInspect.place(window, host)
	check("inspect/the button is placed on the inspect window", placed == true, tostring(placed))
	local b = PFInspect.button(host)
	check("inspect/the button is named for what it does",
		b ~= nil and b:GetText() == "My PhotoFinger", tostring(b and b:GetText()))
	check("inspect/the button is anchored to the tab strip",
		PFInspect.anchoredFor(host) == "tabs", tostring(PFInspect.anchoredFor(host)))
	check("inspect/the button is shown for a card of your own",
		PFInspect.shown(host) == true, "hidden")
	check("inspect/the button has a click handler",
		b ~= nil and type(b:GetScript("OnClick")) == "function", "no handler")

	-- the handler is driven, not clicked, and the viewer is stubbed: the selftest must not
	-- leave a window on screen (see the viewer and browser suites)
	local opened = 0
	local savedShowProfile = ns.Viewer.showProfile
	ns.Viewer.showProfile = function()
		opened = opened + 1
		return true
	end
	local clicked = b and b:GetScript("OnClick")
	local raised = clicked and pcall(clicked)
	check("inspect/clicking the button opens the own card",
		raised == true and opened == 1, opened .. " opened, raised " .. tostring(raised))
	ns.Viewer.showProfile = savedShowProfile

	-- inspecting somebody else hides it again, on the same window record
	local hidden = PFInspect.place({ InspectFrame = { unit = "target" } }, host)
	check("inspect/another player hides the button",
		hidden == false and PFInspect.shown(host) == false, "still shown")

	-- and coming back to self shows it without building a second button
	local reused = PFInspect.place(window, host)
	check("inspect/the same window reuses its button",
		reused == true and PFInspect.button(host) == b and PFInspect.shown(host) == true,
		"a second button or a hidden one")

	check("inspect/dropping releases the button",
		PFInspect.drop(host) == true and PFInspect.placed(host) == false, "the record stayed")
	host:Hide()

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
