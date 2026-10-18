local _, ns = ...

-- Not called Menu: this file calls the client framework by its global name, and a
-- local called Menu would hide it.
local PFMenu = {}
ns.Menu = PFMenu

-- Tags read off the client, never guessed. Menu.ModifyMenu does nothing at all for a
-- tag no menu sets, so an invented name is a silently missing item. MENU_UNIT_PARTY
-- and MENU_UNIT_RAID_PLAYER are named by SetRoleButtons rather than observed here,
-- which is harmless: registering a tag nobody uses costs nothing.
local TAGS = {
	"MENU_UNIT_SELF",
	"MENU_UNIT_PLAYER",
	"MENU_UNIT_TARGET",
	"MENU_UNIT_PARTY",
	"MENU_UNIT_RAID_PLAYER",
}

PFMenu.tags = TAGS

local registered = false

--------------------------------------------------------------------------------
-- who the menu belongs to

-- nil unless the menu is about a player we can name: a pet, a creature, a unit that
-- is not there, or a menu whose context carries no unit at all
function PFMenu.playerName(unit)
	if type(unit) ~= "string" or unit == "" then
		return nil
	end
	if not (UnitExists and UnitIsPlayer and UnitName) then
		return nil
	end
	if not UnitExists(unit) or not UnitIsPlayer(unit) then
		return nil
	end
	return UnitName(unit)
end

function PFMenu.isSelf(unit)
	return UnitIsUnit ~= nil and UnitIsUnit(unit or "", "player") == true
end

--------------------------------------------------------------------------------
-- actions

function PFMenu.request(name)
	local id, why = ns.Comm.request(name)
	if not id then
		if why == "queued" then
			ns.Util.Printf("%s will be asked as soon as the client accepts addon messages.", name)
		else
			ns.Util.Errorf("could not ask %s: %s", name, tostring(why))
		end
		return nil, why
	end
	ns.Util.Printf("asked %s for a PhotoFinger.", name)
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

-- the item list is built before anything is added, so a divider never dangles at the
-- end of a menu that got no items
local function itemsFor(unit, name)
	local items = {}

	if PFMenu.isSelf(unit) then
		if ns.Store.profileImage() then
			items[#items + 1] = { label = "View my PhotoFinger", onClick = PFMenu.viewSelf }
		end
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
	local name = PFMenu.playerName(unit)
	if not name then
		return 0
	end

	local items = itemsFor(unit, name)
	if #items == 0 then
		return 0
	end

	description:CreateDivider()
	for i = 1, #items do
		description:CreateButton(items[i].label, items[i].onClick)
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

	local function description()
		local d = { buttons = {}, dividers = 0 }
		function d:CreateButton(label, onClick)
			d.buttons[#d.buttons + 1] = { label = label, onClick = onClick }
			return {}
		end
		function d:CreateDivider()
			d.dividers = d.dividers + 1
		end
		function d:GetTag()
			return "MENU_UNIT_PLAYER"
		end
		return d
	end

	local function labels(d)
		local out = {}
		for i = 1, #d.buttons do
			out[i] = d.buttons[i].label
		end
		return table.concat(out, ",")
	end

	local card = ns.Image.testCard(8, 8)

	check("menu/the tags are registered once",
		PFMenu.registered() == true and PFMenu.register() == false, "not registered")
	check("menu/the client callback survives a nil description",
		pcall(PFMenu.onPopulate, nil, nil, nil) == true, "raised")

	-- the client callback, not PFMenu.populate directly, so the containment is tested
	local function open(unit)
		local d = description()
		PFMenu.onPopulate(nil, d, unit and { unit = unit } or nil)
		return d
	end

	local other = open("target")
	check("menu/an other player gets a request item",
		other.buttons[1] and other.buttons[1].label == "Request PhotoFinger", labels(other))
	check("menu/the items are separated from blizzard's by a divider",
		other.dividers == 1, other.dividers)
	check("menu/nothing else appears when there is nothing stored",
		#other.buttons == 1, labels(other))
	check("menu/an item carries a click handler",
		type(other.buttons[1] and other.buttons[1].onClick) == "function", "no handler")

	ns.Store.remember("Target Name", card, "plan")
	local again = open("target")
	check("menu/a stored image adds a view item",
		#again.buttons == 2 and again.buttons[2].label == "View PhotoFinger", labels(again))

	ns.Store.setSetting("advanced", true)
	local advanced = open("target")
	ns.Store.setSetting("advanced", false)
	check("menu/advanced mode adds a purge item",
		#advanced.buttons == 3 and advanced.buttons[3].label == "Forget PhotoFinger",
		labels(advanced))

	ns.Store.forget("Target Name")
	ns.Store.remember("Target Name", nil, "plan only")
	local planOnly = open("target")
	check("menu/a plan only entry has no view item",
		#planOnly.buttons == 1, labels(planOnly))
	ns.Store.forget("Target Name")

	local noUnit = open(nil)
	check("menu/a menu with no unit gets nothing",
		#noUnit.buttons == 0 and noUnit.dividers == 0, labels(noUnit))
	local missing = open("nosuchunit")
	check("menu/a unit that does not exist gets nothing",
		#missing.buttons == 0 and missing.dividers == 0, labels(missing))
	local creature = open("focus")
	check("menu/a creature gets nothing",
		#creature.buttons == 0 and creature.dividers == 0, labels(creature))

	local ownCard = open("player")
	check("menu/self is never offered a request from itself",
		labels(ownCard) ~= "Request PhotoFinger", labels(ownCard))

	savedDB.profile = nil
	local noProfile = open("player")
	check("menu/self without a card gets nothing",
		#noProfile.buttons == 0 and noProfile.dividers == 0, labels(noProfile))
	savedDB.profile = savedProfile
	local mine = open("player")
	check("menu/self with a card gets a view item",
		mine.buttons[1] and mine.buttons[1].label == "View my PhotoFinger", labels(mine))

	ns.Store.setSetting("menu", false)
	check("menu/the setting turns the items off",
		#open("target").buttons == 0, labels(open("target")))
	ns.Store.setSetting("menu", true)

	local bare = {}
	check("menu/a description without CreateButton is refused",
		pcall(PFMenu.populate, nil, { unit = "target" }, bare) and #bare == 0, "raised or filled")

	local asked
	local savedRequest = ns.Comm.request
	ns.Comm.request = function(name)
		asked = name
		return "id"
	end
	local ok = PFMenu.request("Target Name")
	ns.Comm.request = savedRequest
	check("menu/the request item asks the player the menu is about",
		ok ~= nil and asked == "Target Name", tostring(asked))

	ns.Store.remember("Target Name", card, "plan")
	local viewed = PFMenu.view("Target Name")
	check("menu/the view item opens the viewer", viewed == true, tostring(viewed))
	check("menu/the viewer shows that entry",
		ns.Viewer.current() == ns.Store.lookup("Target Name"), "wrong entry")
	ns.Viewer.close()

	local forgot = PFMenu.purge("Target Name")
	check("menu/the purge item forgets the entry",
		forgot == true and ns.Store.lookup("Target Name") == nil, tostring(forgot))
	check("menu/purging an unknown player is refused",
		PFMenu.purge("Target Name") == nil, "purged anyway")

	ns.Util.Print, ns.Util.Printf, ns.Util.Errorf = said[1], said[2], said[3]

	wipe(ns.Store.received)
	for key, value in pairs(savedReceived) do
		ns.Store.received[key] = value
	end
	savedDB.settings.menu, savedDB.settings.advanced = savedMenu, savedAdvanced
end

ns.RegisterTests("menu", PFMenu.selfTest)
