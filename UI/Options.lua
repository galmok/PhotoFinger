local _, ns = ...

local Options = {}
ns.Options = Options

-- The vertical layout lets the client arrange the controls, which is less widget code
-- for us to get wrong. The client does have Settings.CreateDropdown, but there is no
-- CreateDropdownOptions to build its argument, so the five way responder policy is
-- presented as mutually exclusive checkboxes instead: the getter says whether this value
-- is the live one, and unchecking the live one is a no-op rather than a way to end up
-- with no policy at all.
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
local controls = {}

function Options.registered()
	return registered
end

function Options.category()
	return category
end

-- what was handed to the client, so the checks can read the controls back instead of
-- poking at widgets
function Options.controls()
	return controls
end

function Options.available()
	return Settings ~= nil and Settings.RegisterVerticalLayoutCategory ~= nil
		and Settings.RegisterProxySetting ~= nil and Settings.CreateCheckbox ~= nil
		and Settings.RegisterAddOnCategory ~= nil
end

function Options.policyName(value)
	return PREFIX .. "Policy_" .. (value:gsub("[^%w]", "_"))
end

local function policyValue()
	return ns.Store.setting("policy", ns.Comm.POLICY_DEFAULT)
end

local function checkbox(name, label, tip, getter, setter)
	local setting = Settings.RegisterProxySetting(category, name, "boolean", label, getter(),
		getter, setter)
	Settings.CreateCheckbox(category, setting, tip)
	controls[#controls + 1] = { name = name, label = label, tip = tip, setting = setting }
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
		#Settings.registered == 1 and Settings.registered[1] == Options.category(),
		#Settings.registered)

	local list = Options.controls()
	local expected = 2 + #ns.Comm.POLICIES
	check("options/every setting has a control", #list == expected, #list)

	local function control(name)
		for i = 1, #list do
			if list[i].setting.name == name then
				return list[i]
			end
		end
		return nil
	end

	local function policyControl(value)
		return control(Options.policyName(value))
	end

	local unnamed, untitled, untipped = 0, 0, 0
	local seenName, seenLabel = {}, {}
	for i = 1, #list do
		local entry = list[i]
		local setting = entry.setting
		if seenName[setting.name] or type(setting.name) ~= "string"
			or setting.name:sub(1, #PREFIX) ~= PREFIX then
			unnamed = unnamed + 1
		end
		seenName[setting.name] = true
		if seenLabel[setting.label] or type(setting.label) ~= "string" or setting.label == "" then
			untitled = untitled + 1
		end
		seenLabel[setting.label] = true
		if type(entry.tip) ~= "string" or entry.tip == "" then
			untipped = untipped + 1
		end
	end
	check("options/setting names are unique and namespaced", unnamed == 0, unnamed)
	check("options/labels are unique and not empty", untitled == 0, untitled)
	check("options/every control carries a tooltip", untipped == 0, untipped)

	local missing = 0
	for _, value in ipairs(ns.Comm.POLICIES) do
		if not policyControl(value) then
			missing = missing + 1
		end
	end
	check("options/every policy value has a control", missing == 0, missing)

	local menu = control(PREFIX .. "MenuItems")
	ns.Store.setSetting("menu", false)
	check("options/the menu checkbox reads the setting", menu.setting.getter() == false, "checked")
	menu.setting.setter(true)
	check("options/the menu checkbox writes the setting",
		ns.Store.setting("menu", false) == true, "still off")

	local advanced = control(PREFIX .. "Advanced")
	ns.Store.setSetting("advanced", false)
	check("options/the advanced checkbox reads development mode",
		advanced.setting.getter() == false, "checked")
	advanced.setting.setter(true)
	check("options/the advanced checkbox turns development mode on",
		ns.advanced() == true, "still off")

	local function checked()
		local count = 0
		for _, value in ipairs(ns.Comm.POLICIES) do
			if policyControl(value).setting.getter() then
				count = count + 1
			end
		end
		return count
	end

	ns.Store.setSetting("policy", ns.Comm.POLICY_DEFAULT)
	check("options/exactly one policy is checked", checked() == 1, checked())
	policyControl("everyone").setting.setter(true)
	check("options/choosing a policy moves it",
		ns.Store.setting("policy", "unset") == "everyone",
		tostring(ns.Store.setting("policy", "unset")))
	check("options/only the new policy is checked", checked() == 1, checked())
	policyControl("everyone").setting.setter(false)
	check("options/unchecking a policy keeps one selected",
		ns.Store.setting("policy", "unset") == "everyone",
		tostring(ns.Store.setting("policy", "unset")))

	local saved = Settings.RegisterAddOnCategory
	Settings.RegisterAddOnCategory = nil
	check("options/a client without the settings layout is detected",
		Options.available() == false, "still available")
	Settings.RegisterAddOnCategory = saved

	ns.Store.setSetting("menu", savedMenu)
	ns.Store.setSetting("advanced", savedAdvanced)
	ns.Store.setSetting("policy", savedPolicy)
end

ns.RegisterTests("options", Options.selfTest)
