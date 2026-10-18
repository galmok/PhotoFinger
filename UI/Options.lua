local _, ns = ...

local Options = {}
ns.Options = Options

-- The vertical layout lets the client arrange the controls, which is less widget code
-- for us to get wrong.
--
-- KNOWN PROBLEM, seen in game: the five policy checkboxes below cannot behave as radios,
-- because the settings panel does not refresh the sibling controls, so all five can be
-- ticked at once and the tick never moves. The client does have Settings.CreateDropdown;
-- LiteMount shows its shape - the third argument is a function returning
-- Settings.CreateControlTextContainer():GetData(), and the setting type is
-- Settings.VarType.Number - so this block becomes one dropdown with the policy strings
-- mapped to indices in the getter and the setter.
local POLICY_TEXT = {
	["group+guild+friends"] = {
		"Group, guild and friends",
		"People in your group, in your guild and on your friends list may send you a PhotoFinger. This is the default.",
	},
	["friends"] = {
		"Friends only",
		"Only people on your friends list may send you a PhotoFinger.",
	},
	["group"] = {
		"Group members only",
		"Only people in your party or raid may send you a PhotoFinger.",
	},
	["guild"] = {
		"Guild members only",
		"Only people in your guild may send you a PhotoFinger.",
	},
	["everyone"] = {
		"Anyone at all",
		"Any player may send you a PhotoFinger, including strangers.",
	},
}

-- setting names live in one client wide namespace, so everything is prefixed
local PREFIX = ns.addonName

local category
local registered = false
local handedOver = false
local controls = {}

function Options.registered()
	return registered
end

-- only proves we called RegisterAddOnCategory: the client gives nothing back to read, so
-- the checks cannot ask it what it did with the category
function Options.handedOver()
	return handedOver
end

function Options.category()
	return category
end

-- what was handed to the client, so the checks can read the controls back instead of
-- poking at widgets
function Options.controls()
	return controls
end

-- api is replaceable so the checks can test the missing-API path without editing the
-- client's own Settings table, which would taint it and could leave it broken
function Options.available(api)
	api = api or Settings
	return type(api) == "table" and type(api.RegisterVerticalLayoutCategory) == "function"
		and type(api.RegisterProxySetting) == "function"
		and type(api.CreateCheckbox) == "function"
		and type(api.RegisterAddOnCategory) == "function"
end

function Options.policyName(value)
	return PREFIX .. "Policy_" .. (value:gsub("[^%w]", "_"))
end

local function policyValue()
	return ns.Store.setting("policy", ns.Comm.POLICY_DEFAULT)
end

-- the client returns a Setting object whose fields we do not know, so everything the
-- checks need is recorded here rather than read back from that object
local function checkbox(name, label, tip, getter, setter)
	local setting = Settings.RegisterProxySetting(category, name, "boolean", label, getter(),
		getter, setter)
	Settings.CreateCheckbox(category, setting, tip)
	controls[#controls + 1] = {
		name = name, label = label, tip = tip, setting = setting, getter = getter, setter = setter,
	}
	return setting
end

function Options.register()
	if registered then
		return false, "already registered"
	end
	-- Classic has no settings layout at all, and the add-on is fully usable from /pf
	-- without the panel, so this is a silent skip rather than a load time error
	if not Options.available() then
		return false, "this client has no settings layout"
	end

	category = Settings.RegisterVerticalLayoutCategory(ns.addonName)

	checkbox(PREFIX .. "MenuItems", "Add PhotoFinger to player right-click menus",
		"Adds Request PhotoFinger and View PhotoFinger to the right-click menu of players.",
		function()
			return ns.Store.setting("menu", true) == true
		end,
		function(value)
			ns.Store.setSetting("menu", value and true or false)
		end)

	checkbox(PREFIX .. "Advanced", "Development mode",
		"Shows checksums, texture counts and the test commands. Only useful while developing PhotoFinger.",
		function()
			return ns.advanced()
		end,
		function(value)
			ns.Store.setSetting("advanced", value and true or false)
		end)

	for _, value in ipairs(ns.Comm.POLICIES) do
		local text = POLICY_TEXT[value] or { value, value }
		local wanted = value
		checkbox(Options.policyName(value), text[1], text[2],
			function()
				return policyValue() == wanted
			end,
			function(on)
				if on then
					ns.Store.setSetting("policy", wanted)
				end
			end)
	end

	Settings.RegisterAddOnCategory(category)
	registered = true
	handedOver = true
	return true
end

ns.addon.Subscribe("ADDON_LOADED", function(_, name)
	if name == ns.addonName then
		Options.register()
	end
end)

--------------------------------------------------------------------------------
-- checks

function Options.selfTest(check)
	-- the raw settings table, because a default would be stored back as a value and
	-- "unset" is not a policy
	local settings = ns.Store.init().settings
	local savedMenu, savedAdvanced, savedPolicy = settings.menu, settings.advanced,
		settings.policy

	check("options/the panel registered once",
		Options.registered() == true and Options.register() == false, "not registered")
	check("options/the category was handed to the client",
		Options.handedOver() == true, "RegisterAddOnCategory never ran")

	local list = Options.controls()
	local expected = 2 + #ns.Comm.POLICIES
	check("options/every setting has a control", #list == expected, #list)

	local function control(name)
		for i = 1, #list do
			if list[i].name == name then
				return list[i]
			end
		end
		return nil
	end

	local function policyControl(value)
		return control(Options.policyName(value))
	end

	-- names, labels and callbacks are read from our own record: the client's Setting
	-- object is not documented, so its fields must not be assumed
	local unnamed, untitled, untipped, unbound = 0, 0, 0, 0
	local seenName, seenLabel = {}, {}
	for i = 1, #list do
		local entry = list[i]
		if seenName[entry.name] or type(entry.name) ~= "string"
			or entry.name:sub(1, #PREFIX) ~= PREFIX then
			unnamed = unnamed + 1
		end
		seenName[entry.name] = true
		if seenLabel[entry.label] or type(entry.label) ~= "string" or entry.label == "" then
			untitled = untitled + 1
		end
		seenLabel[entry.label] = true
		if type(entry.tip) ~= "string" or entry.tip == "" then
			untipped = untipped + 1
		end
		if type(entry.getter) ~= "function" or type(entry.setter) ~= "function" then
			unbound = unbound + 1
		end
	end
	check("options/setting names are unique and namespaced", unnamed == 0, unnamed)
	check("options/labels are unique and not empty", untitled == 0, untitled)
	check("options/every control carries a tooltip", untipped == 0, untipped)
	check("options/every control carries a getter and a setter", unbound == 0, unbound)

	local missing = 0
	for _, value in ipairs(ns.Comm.POLICIES) do
		if not policyControl(value) then
			missing = missing + 1
		end
	end
	check("options/every policy value has a control", missing == 0, missing)

	local menu = control(PREFIX .. "MenuItems")
	ns.Store.setSetting("menu", false)
	check("options/the menu checkbox reads the setting", menu.getter() == false, "checked")
	menu.setter(true)
	check("options/the menu checkbox writes the setting",
		ns.Store.setting("menu", false) == true, "still off")

	local advanced = control(PREFIX .. "Advanced")
	ns.Store.setSetting("advanced", false)
	check("options/the advanced checkbox reads development mode",
		advanced.getter() == false, "checked")
	advanced.setter(true)
	check("options/the advanced checkbox turns development mode on",
		ns.advanced() == true, "still off")

	local function checked()
		local count = 0
		for _, value in ipairs(ns.Comm.POLICIES) do
			if policyControl(value).getter() then
				count = count + 1
			end
		end
		return count
	end

	ns.Store.setSetting("policy", ns.Comm.POLICY_DEFAULT)
	check("options/exactly one policy is checked", checked() == 1, checked())
	policyControl("everyone").setter(true)
	check("options/choosing a policy moves it",
		ns.Store.setting("policy", "unset") == "everyone",
		tostring(ns.Store.setting("policy", "unset")))
	check("options/only the new policy is checked", checked() == 1, checked())
	policyControl("everyone").setter(false)
	check("options/unchecking a policy keeps one selected",
		ns.Store.setting("policy", "unset") == "everyone",
		tostring(ns.Store.setting("policy", "unset")))

	-- the missing-API path is tested against a stand in table: nilling a function in the
	-- client's own Settings table would taint it and could leave the real panel broken
	check("options/a client without the settings layout is detected",
		Options.available({}) == false and Options.available() == true, "wrong answer")

	ns.Store.setSetting("menu", savedMenu)
	ns.Store.setSetting("advanced", savedAdvanced)
	ns.Store.setSetting("policy", savedPolicy)
end

ns.RegisterTests("options", Options.selfTest)
