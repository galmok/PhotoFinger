local _, ns = ...

-- Not called Menu: this file calls the client framework by its global name, and a
-- local called Menu would hide it.
local PFMenu = {}
ns.Menu = PFMenu

-- Tags read off the client, never guessed. Menu.ModifyMenu does nothing at all for a
-- tag no menu sets, so an invented name is a silently missing item. MENU_UNIT_PARTY
-- and MENU_UNIT_RAID_PLAYER are named by SetRoleButtons rather than observed here,
-- which is harmless: registering a tag nobody uses costs nothing. The FRIEND tags come
-- from UnitPopupManager:OpenMenu, which tags UnitPopup_OpenMenu("FRIEND") menus as
-- "MENU_UNIT_"..which; chat player links open that FRIEND menu with a name context and
-- usually no unit token.
local TAGS = {
	"MENU_UNIT_SELF",
	"MENU_UNIT_PLAYER",
	"MENU_UNIT_TARGET",
	"MENU_UNIT_PARTY",
	"MENU_UNIT_RAID_PLAYER",
	"MENU_UNIT_FRIEND",
	"MENU_UNIT_FRIEND_OFFLINE",
}

PFMenu.tags = TAGS

local registered = false

--------------------------------------------------------------------------------
-- who the menu belongs to

-- true only for a player this add-on has a conversation with: the unit exists, is a
-- player, and is friendly to us. A hostile player answers nothing, and the client can even
-- refuse the whisper, so no menu item and no tooltip line belongs on one. api is
-- replaceable so the checks can hand over a world that contains an enemy: a fake unit
-- token does not exist in game, so a check written against the harness world alone would
-- pass there for the wrong reason
function PFMenu.isFriendlyPlayer(unit, api)
	api = api or _G
	if type(unit) ~= "string" or unit == "" then
		return false
	end
	if type(api.UnitExists) ~= "function" or type(api.UnitIsPlayer) ~= "function" then
		return false
	end
	if not api.UnitExists(unit) or not api.UnitIsPlayer(unit) then
		return false
	end
	-- ourselves are always available to ourselves
	if type(api.UnitIsUnit) == "function" and api.UnitIsUnit(unit, "player") then
		return true
	end
	if type(api.UnitIsFriend) ~= "function" then
		return false
	end
	-- the argument order LiteMount uses on this client; the answer is symmetric
	return api.UnitIsFriend("player", unit) == true
end

-- nil unless the menu is about a friendly player we can name from a unit token: a pet, a
-- creature, an enemy, a unit that is not there, or no unit at all. Name-only contexts are
-- handled by `PFMenu.contextName` below.
function PFMenu.playerName(unit, api)
	if not PFMenu.isFriendlyPlayer(unit, api) then
		return nil
	end
	return ns.Util.unitLookup(unit, api)
end

-- chat links and friend lists use a name context rather than a live unit token. A context
-- with a bad or hostile unit still gets no item; a name-only context is allowed because
-- Blizzard only opens these menus for player links
function PFMenu.contextName(contextData, api)
	if type(contextData) ~= "table" then
		return nil
	end
	local unit = contextData.unit
	if type(unit) == "string" and unit ~= "" then
		return PFMenu.playerName(unit, api)
	end

	local first = contextData.name
	if type(first) ~= "string" or first == "" then
		return nil
	end
	if ns.Util.regionalUniqueNames(api) then
		local second = contextData.surname
		if type(second) == "string" and second ~= "" then
			first = first .. " " .. second
		end
	end
	return ns.Util.playerLookup(first, api)
end

function PFMenu.isSelf(unit)
	return UnitIsUnit ~= nil and UnitIsUnit(unit or "", "player") == true
end

function PFMenu.isSelfName(name, api)
	local wanted = ns.Util.playerLookup(name, api)
	local mine = ns.Util.unitLookup("player", api)
	return wanted ~= nil and mine ~= nil and string.lower(wanted) == string.lower(mine)
end

--------------------------------------------------------------------------------
-- actions

function PFMenu.request(name, api)
	local target = ns.Util.playerTarget(name, api) or name
	local id, why = ns.Comm.request(target)
	if not id then
		if why == "queued" then
			ns.Util.Printf("%s will be asked as soon as the client accepts addon messages.", target)
		else
			ns.Util.Errorf("could not ask %s: %s", target, tostring(why))
		end
		return nil, why
	end
	ns.Util.Printf("asked %s for a PhotoFinger.", target)
	return id
end

function PFMenu.view(name)
	local ok, why = ns.Viewer.show(name)
	if not ok then
		ns.Util.Errorf("%s", tostring(why))
		return nil, why
	end
	return ok
end

function PFMenu.viewSelf()
	local ok, why = ns.Viewer.showProfile()
	if not ok then
		ns.Util.Errorf("%s", tostring(why))
		return nil, why
	end
	return ok
end

function PFMenu.purge(name)
	if not ns.Store.forget(name) then
		return nil, "nothing stored for that player"
	end
	ns.Util.Printf("forgot %s.", name)
	return true
end

function PFMenu.editSelf()
	local ok, why = ns.Editor.open(nil)
	if not ok then
		ns.Util.Errorf("could not open the PhotoFinger editor: %s", tostring(why))
		return nil, why
	end
	return ok
end

function PFMenu.browse()
	local ok, why = ns.Browser.open()
	if not ok then
		ns.Util.Errorf("could not open the PhotoFinger browser: %s", tostring(why))
		return nil, why
	end
	return ok
end

-- the client's own answer to "what should happen to the menu now", when it has one
local function closeResponse()
	local response = rawget(_G, "MenuResponse")
	return response and response.Close
end

-- the item list is built before anything is added, so a divider never dangles at the
-- end of a menu that got no items
local function itemsFor(unit, name)
	local items = {}

	if PFMenu.isSelf(unit) or PFMenu.isSelfName(name) then
		if ns.Store.profileImage() then
			items[#items + 1] = { label = "View my PhotoFinger", onClick = PFMenu.viewSelf }
		end
		if not ns.addon.Locked() then
			items[#items + 1] = { label = "Edit my PhotoFinger", onClick = PFMenu.editSelf }
		end
		items[#items + 1] = { label = "Browse PhotoFingers", onClick = PFMenu.browse }
		return items
	end

	items[#items + 1] = {
		label = "Request PhotoFinger",
		onClick = function() PFMenu.request(name) end,
	}

	local entry = ns.Store.lookup(name)
	if entry and entry.image then
		items[#items + 1] = {
			label = "View PhotoFinger",
			onClick = function() PFMenu.view(name) end,
		}
	end
	if entry and ns.advanced() then
		items[#items + 1] = {
			label = "Forget PhotoFinger",
			onClick = function() PFMenu.purge(name) end,
		}
	end

	return items
end

--------------------------------------------------------------------------------
-- populate

-- tag is passed for symmetry with the checks; the description knows its own tag and
-- the client hands us the context, so neither is needed to build the items
function PFMenu.populate(tag, contextData, description)
	if not ns.Store.setting("menu", true) then
		return 0
	end
	if type(description) ~= "table" or type(description.CreateButton) ~= "function" then
		return 0
	end

	local unit = contextData and contextData.unit
	local name = PFMenu.contextName(contextData)
	if not name then
		return 0
	end

	local items = itemsFor(unit, name)
	if #items == 0 then
		return 0
	end

	description:CreateDivider()

	local target = description
	local isSelf = PFMenu.isSelf(unit) or PFMenu.isSelfName(name)
	if isSelf then
		local submenu = description:CreateButton("PhotoFinger")
		if type(submenu) == "table" and type(submenu.CreateButton) == "function" then
			target = submenu
		end
	end

	for i = 1, #items do
		local run = items[i].onClick
		-- the client decides what happens to the menu from the return value of an onClick:
		-- AllTheThings returns MenuResponse.Close from its own buttons and LiteMount returns
		-- MenuResponse.Refresh to keep one open. Handing back a value of our own is what left
		-- the menu open in game, because the first build returned true from View my
		-- PhotoFinger, so every handler is wrapped: its own values are discarded and the
		-- client's Close is handed back when the client has one.
		target:CreateButton(items[i].label, function()
			run()
			return closeResponse()
		end)
	end
	return #items
end

-- the callback runs every time the menu opens, which is what makes the conditional
-- items possible, and it runs inside Blizzard's code: a raise here would break the
-- unit menu for the user, so it is contained
local function onPopulate(_, description, contextData)
	local ok, err = pcall(PFMenu.populate, nil, contextData, description)
	if not ok then
		ns.Util.Errorf("the PhotoFinger menu items failed: %s", tostring(err))
	end
end
PFMenu.onPopulate = onPopulate

function PFMenu.register()
	if registered then
		return false, "already registered"
	end
	if not (Menu and Menu.ModifyMenu) then
		return false, "this client has no Menu.ModifyMenu"
	end
	for i = 1, #TAGS do
		Menu.ModifyMenu(TAGS[i], onPopulate)
	end
	registered = true
	return true
end

function PFMenu.registered()
	return registered
end

ns.addon.Subscribe("ADDON_LOADED", function(_, name)
	if name == ns.addonName then
		PFMenu.register()
	end
end)

-- the options panel owns this switch, but the items are the primary surface and silencing
-- them has to be possible from chat as well; the checks drive the handler for the same reason
ns.RegisterCommand("menu", "turn the right-click items on or off", function(input)
	if input == "on" or input == "off" then
		ns.Store.setSetting("menu", input == "on")
	else
		ns.Store.setSetting("menu", not ns.Store.setting("menu", true))
	end
	ns.Util.Printf("the right-click items are %s.",
		ns.Store.setting("menu", true) and "on" or "off")
end)

--------------------------------------------------------------------------------
-- checks

function PFMenu.selfTest(check)
	local savedReceived = {}
	for key, value in pairs(ns.Store.received) do
		savedReceived[key] = value
	end
	local savedDB = ns.Store.init()
	local savedProfile, savedMenu, savedAdvanced = savedDB.profile, savedDB.settings.menu,
		savedDB.settings.advanced
	wipe(ns.Store.received)
	ns.Store.setSetting("menu", true)
	ns.Store.setSetting("advanced", false)

	-- the actions talk, and a chatty selftest hides the lines that matter
	local said = { ns.Util.Print, ns.Util.Printf, ns.Util.Errorf }
	ns.Util.Print, ns.Util.Printf, ns.Util.Errorf = function() end, function() end, function() end

	local function description(label)
		local d = { label = label, buttons = {}, dividers = 0 }
		function d:CreateButton(buttonLabel, onClick)
			local child = description(buttonLabel)
			child.onClick = onClick
			d.buttons[#d.buttons + 1] = child
			return child
		end
		function d:CreateDivider()
			d.dividers = d.dividers + 1
		end
		function d:GetTag()
			return "MENU_UNIT_PLAYER"
		end
		return d
	end

	local function leafButtons(d)
		local out = {}
		local function walk(desc)
			for i = 1, #desc.buttons do
				local button = desc.buttons[i]
				if #button.buttons > 0 then
					walk(button)
				else
					out[#out + 1] = button
				end
			end
		end
		walk(d)
		return out
	end

	local function labels(d)
		local buttons = leafButtons(d)
		local out = {}
		for i = 1, #buttons do
			out[i] = buttons[i].label
		end
		return table.concat(out, ",")
	end

	local card = ns.Image.testCard(8, 8)
	local PEER = "Test Peer"

	check("menu/the tags are registered once",
		PFMenu.registered() == true and PFMenu.register() == false, "not registered")
	local registeredTags = table.concat(PFMenu.tags, ",")
	check("menu/chat friend menus are registered",
		registeredTags:find("MENU_UNIT_FRIEND", 1, true) ~= nil
			and registeredTags:find("MENU_UNIT_FRIEND_OFFLINE", 1, true) ~= nil,
		registeredTags)
	check("menu/the client callback survives a nil description",
		pcall(PFMenu.onPopulate, nil, nil, nil) == true, "raised")

	-- the client callback, not PFMenu.populate directly, so the containment is tested
	local function open(unit)
		local d = description()
		PFMenu.onPopulate(nil, d, unit and { unit = unit } or nil)
		return d
	end

	local function openContext(contextData)
		local d = description()
		PFMenu.onPopulate(nil, d, contextData)
		return d
	end

	-- the resolution against the units this environment really has: "player" always
	-- exists and is a player, and a token nobody defines never resolves anywhere
	local harnessSelfName = PFMenu.playerName("player")
	check("menu/the player unit resolves to a name",
		type(harnessSelfName) == "string", tostring(harnessSelfName))
	check("menu/the player unit is self", PFMenu.isSelf("player") == true, "not self")
	check("menu/an undefined unit token has no name",
		PFMenu.playerName("pfNoSuchUnitToken") == nil,
		tostring(PFMenu.playerName("pfNoSuchUnitToken")))
	local missing = open("pfNoSuchUnitToken")
	check("menu/a unit that is not there gets nothing",
		#leafButtons(missing) == 0 and missing.dividers == 0, labels(missing))

	-- the friendly gate runs against a unit world the checks own. A harness unit token does
	-- not exist in game, so a check written only against the fake global world would pass
	-- there because UnitExists says no rather than because the gate works
	local world = {
		UnitExists = function(u)
			return u == "player" or u == "pfAlly" or u == "pfFoe" or u == "pfPet"
		end,
		UnitIsPlayer = function(u) return u ~= "pfPet" end,
		UnitIsUnit = function(a, b) return a == b end,
		UnitIsFriend = function(_, other) return other ~= "pfFoe" end,
		UnitName = function(u)
			if u == "player" then
				return "Self Name"
			elseif u == "pfAlly" then
				return "An Ally"
			end
			return "An Enemy"
		end,
	}
	check("menu/a friendly player resolves to a name",
		PFMenu.playerName("pfAlly", world) == "An Ally",
		tostring(PFMenu.playerName("pfAlly", world)))
	check("menu/a hostile player resolves to nothing",
		PFMenu.playerName("pfFoe", world) == nil, tostring(PFMenu.playerName("pfFoe", world)))
	check("menu/a creature resolves to nothing",
		PFMenu.playerName("pfPet", world) == nil, tostring(PFMenu.playerName("pfPet", world)))
	check("menu/self resolves without a friend check",
		PFMenu.playerName("player", world) == "Self Name",
		tostring(PFMenu.playerName("player", world)))

	-- Forever keeps the surname as part of the character name, not as a realm suffix. This
	-- world is intentionally separate: the retail world above has no regional unique names,
	-- and the checks below still exercise the old realm-reducing behaviour.
	local foreverWorld
	foreverWorld = {
		RegionalUniqueNamesEnabled = function() return true end,
		UnitExists = function(u)
			return u == "player" or u == "pfAlly" or u == "pfFoe"
		end,
		UnitIsPlayer = function(u) return true end,
		UnitIsUnit = function(a, b) return a == b end,
		UnitIsFriend = function(_, other) return other ~= "pfFoe" end,
		UnitNameUnmodified = function(u)
			if u == "player" then
				return "Self", "Name"
			elseif u == "pfAlly" then
				return "An", "Ally"
			end
			return "An", "Enemy"
		end,
	}
	check("menu/a forever unit keeps the surname",
		PFMenu.playerName("pfAlly", foreverWorld) == "An Ally",
		tostring(PFMenu.playerName("pfAlly", foreverWorld)))
	check("menu/a forever chat context keeps a typed hyphen as a space",
		PFMenu.contextName({ name = "Chat Peer-MoonGuard" }, foreverWorld) == "Chat Peer MoonGuard",
		tostring(PFMenu.contextName({ name = "Chat Peer-MoonGuard" }, foreverWorld)))
	check("menu/a forever self name keeps the surname",
		PFMenu.isSelfName("Self Name", foreverWorld) == true, "not self")

	-- the item logic runs against a fixed peer, not against whatever the player has
	-- targeted: in game "target" can be nothing at all, and a check that depends on the
	-- roster fails for reasons that have nothing to do with the menu
	local savedPlayerName, savedIsSelf = PFMenu.playerName, PFMenu.isSelf
	PFMenu.playerName = function(unit)
		if unit == "pfPeer" then
			return PEER
		end
		if unit == "pfSelf" then
			return "Self Peer"
		end
		return nil
	end
	PFMenu.isSelf = function(unit)
		return unit == "pfSelf"
	end

	local other = open("pfPeer")
	check("menu/the items are placed directly in the menu",
		other.buttons[1] and other.buttons[1].label == "Request PhotoFinger"
			and #other.buttons[1].buttons == 0, labels(other))
	check("menu/an other player gets a request item",
		leafButtons(other)[1] and leafButtons(other)[1].label == "Request PhotoFinger", labels(other))
	check("menu/the items are separated from blizzard's by a divider",
		other.dividers == 1, other.dividers)
	check("menu/nothing else appears when there is nothing stored",
		#leafButtons(other) == 1, labels(other))
	check("menu/an item carries a click handler",
		type(leafButtons(other)[1] and leafButtons(other)[1].onClick) == "function", "no handler")

	ns.Store.remember(PEER, card, "plan")
	local again = open("pfPeer")
	check("menu/a stored image adds a view item",
		#leafButtons(again) == 2 and leafButtons(again)[2].label == "View PhotoFinger",
		labels(again))
	local chatStored = openContext({ name = PEER })
	check("menu/a stored chat peer gets a view item too",
		#leafButtons(chatStored) == 2 and leafButtons(chatStored)[2].label == "View PhotoFinger",
		labels(chatStored))

	ns.Store.setSetting("advanced", true)
	local advanced = open("pfPeer")
	ns.Store.setSetting("advanced", false)
	check("menu/advanced mode adds a purge item",
		#leafButtons(advanced) == 3 and leafButtons(advanced)[3].label == "Forget PhotoFinger",
		labels(advanced))

	ns.Store.forget(PEER)
	ns.Store.remember(PEER, nil, "plan only")
	local planOnly = open("pfPeer")
	check("menu/a plan only entry has no view item",
		#leafButtons(planOnly) == 1, labels(planOnly))
	ns.Store.forget(PEER)

	local noUnit = open(nil)
	check("menu/a menu with no unit gets nothing",
		#leafButtons(noUnit) == 0 and noUnit.dividers == 0, labels(noUnit))

	local emptyChat = openContext({})
	check("menu/a chat context with no name gets nothing",
		#leafButtons(emptyChat) == 0 and emptyChat.dividers == 0, labels(emptyChat))

	local chat = openContext({ name = "Chat Peer" })
	check("menu/a chat name with no unit gets a request item",
		leafButtons(chat)[1] and leafButtons(chat)[1].label == "Request PhotoFinger", labels(chat))

	check("menu/a retail chat context name drops the realm",
		PFMenu.contextName({ name = "Chat Peer-MoonGuard" }, world) == "Chat Peer",
		tostring(PFMenu.contextName({ name = "Chat Peer-MoonGuard" }, world)))
	check("menu/a forever chat context name turns a typed hyphen into a space",
		PFMenu.contextName({ name = "Chat Peer-MoonGuard" }, foreverWorld) == "Chat Peer MoonGuard",
		tostring(PFMenu.contextName({ name = "Chat Peer-MoonGuard" }, foreverWorld)))

	local ownCard = open("pfSelf")
	check("menu/self is never offered a request from itself",
		labels(ownCard) ~= "Request PhotoFinger", labels(ownCard))

	savedDB.profile = nil
	local noProfile = open("pfSelf")
	check("menu/self without a card still gets edit and browse",
		labels(noProfile) == "Edit my PhotoFinger,Browse PhotoFingers", labels(noProfile))
	check("menu/self uses a PhotoFinger submenu",
		noProfile.buttons[1] and noProfile.buttons[1].label == "PhotoFinger"
			and #noProfile.buttons[1].buttons == 2, labels(noProfile))
	-- the profile is made here rather than trusted from the user's SavedVariables, so
	-- the check means the same thing on a fresh character as on a developed one
	ns.Store.setProfile(card, "selftest")
	local mine = open("pfSelf")
	check("menu/self with a card gets view, edit and browse",
		labels(mine) == "View my PhotoFinger,Edit my PhotoFinger,Browse PhotoFingers",
		labels(mine))
	check("menu/the self submenu holds the self actions",
		mine.buttons[1] and mine.buttons[1].label == "PhotoFinger"
			and #mine.buttons[1].buttons == 3, labels(mine))
	local chatSelf = openContext({ name = harnessSelfName })
	check("menu/a chat name for self gets the self items instead of a request",
		labels(chatSelf) == "View my PhotoFinger,Edit my PhotoFinger,Browse PhotoFingers",
		labels(chatSelf))

	ns.Store.setSetting("menu", false)
	local muted = open("pfPeer")
	check("menu/the setting turns the items off",
		#leafButtons(muted) == 0, labels(muted))

	local command = ns.Commands.menu
	check("menu/the client has a /pf menu command",
		type(command) == "table" and type(command.handler) == "function",
		"/pf menu is " .. type(command))
	if type(command) == "table" and type(command.handler) == "function" then
		local raised = pcall(command.handler, "")
		local back = open("pfPeer")
		check("menu/the command turns the items back on",
			raised and #leafButtons(back) == 1 and ns.Store.setting("menu", true) == true,
			labels(back) .. ", raised " .. tostring(raised))
		check("menu/the command is not hidden behind development mode",
			command.advanced == false, "it is development only")
	end

	local bare = {}
	check("menu/a description without CreateButton is refused",
		pcall(PFMenu.populate, nil, { unit = "pfPeer" }, bare) and #bare == 0, "raised or filled")

	local asked
	local savedRequest = ns.Comm.request
	ns.Comm.request = function(name)
		asked = name
		return "id"
	end
	local ok = PFMenu.request(PEER)
	ns.Comm.request = savedRequest
	check("menu/the request item asks the player the menu is about",
		ok ~= nil and asked == PEER, tostring(asked))

	ns.Store.remember(PEER, card, "plan")
	local viewed = PFMenu.view(PEER)
	check("menu/the view item opens the viewer", viewed == true, tostring(viewed))
	check("menu/the viewer shows that entry",
		ns.Viewer.current() == ns.Store.lookup(PEER), "wrong entry")
	ns.Viewer.close()

	local forgot = PFMenu.purge(PEER)
	check("menu/the purge item forgets the entry",
		forgot == true and ns.Store.lookup(PEER) == nil, tostring(forgot))
	check("menu/purging an unknown player is refused",
		PFMenu.purge(PEER) == nil, "purged anyway")

	-- the client reads the return value of an onClick as its instruction for the menu, so a
	-- handler that hands back a value of its own leaves the menu open: the first build
	-- returned true from View my PhotoFinger and the menu stayed up behind the Viewer
	local savedView, savedViewSelf, savedPurge = PFMenu.view, PFMenu.viewSelf, PFMenu.purge
	local savedEditSelf, savedBrowse = PFMenu.editSelf, PFMenu.browse
	local savedCommRequest = ns.Comm.request
	PFMenu.view = function()
		return true
	end
	PFMenu.viewSelf = function()
		return true
	end
	PFMenu.purge = function()
		return true
	end
	PFMenu.editSelf = function()
		return true
	end
	PFMenu.browse = function()
		return true
	end
	ns.Comm.request = function()
		return "id"
	end

	ns.Store.remember(PEER, card, "plan")
	ns.Store.setSetting("advanced", true)
	local peerMenu = open("pfPeer")
	ns.Store.setSetting("advanced", false)
	local selfMenu = open("pfSelf")

	-- nothing or the client's own Close: both are answers the client understands, a value of
	-- ours is not
	local function handsBackNothing(...)
		local count = select("#", ...)
		if count == 0 then
			return true
		end
		local response = rawget(_G, "MenuResponse")
		return count == 1 and response ~= nil and select(1, ...) == response.Close
	end

	local function clickedWithoutAnswering(d)
		local clicked, answered = 0, 0
		local buttons = leafButtons(d)
		for i = 1, #buttons do
			local onClick = buttons[i].onClick
			if type(onClick) == "function" then
				clicked = clicked + 1
				if not handsBackNothing(onClick()) then
					answered = answered + 1
				end
			end
		end
		return clicked, answered
	end

	local peerClicked, peerAnswered = clickedWithoutAnswering(peerMenu)
	local selfClicked, selfAnswered = clickedWithoutAnswering(selfMenu)
	check("menu/no item hands its own value back to the client",
		peerClicked + selfClicked == 6 and peerAnswered + selfAnswered == 0,
		(peerClicked + selfClicked) .. " clicked, "
		.. (peerAnswered + selfAnswered) .. " answered back")

	ns.Comm.request = savedCommRequest
	PFMenu.view, PFMenu.viewSelf, PFMenu.purge = savedView, savedViewSelf, savedPurge
	PFMenu.editSelf, PFMenu.browse = savedEditSelf, savedBrowse
	ns.Store.forget(PEER)

	PFMenu.playerName, PFMenu.isSelf = savedPlayerName, savedIsSelf
	ns.Util.Print, ns.Util.Printf, ns.Util.Errorf = said[1], said[2], said[3]

	wipe(ns.Store.received)
	for key, value in pairs(savedReceived) do
		ns.Store.received[key] = value
	end
	savedDB.profile, savedDB.settings.menu, savedDB.settings.advanced = savedProfile,
		savedMenu, savedAdvanced
	-- the suite writes a profile of its own, so the restore is part of what is tested:
	-- a saved variable left pointing at the selftest card is user visible damage
	check("menu/the suite leaves the profile it found",
		ns.Store.profile() == savedProfile, "the profile was left changed")
end

ns.RegisterTests("menu", PFMenu.selfTest)
