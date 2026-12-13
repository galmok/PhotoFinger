local _, ns = ...

local Options = {}
ns.Options = Options

-- The vertical layout lets the client arrange the controls, which is less widget code
-- for us to get wrong.
--
-- The responder policy is one dropdown, not five checkboxes. A proxy checkbox does not
-- become a radio group: the settings panel never refreshes the sibling controls, so five
-- boxes meant to be mutually exclusive can all be ticked at once and the tick never
-- moves, which is what the first build did in game. LiteMount shows the shape of the
-- dropdown on this client - the third argument is a function returning
-- Settings.CreateControlTextContainer():GetData() and the setting is registered as
-- Settings.VarType.Number - so the policy strings are mapped to indices in the getter
-- and the setter.
-- the wording matters: PhotoFinger answers requests, so the policy is about who may ask and
-- be answered, never about who may push one at you - an unsolicited push is dropped whatever
-- this is set to
local COMBAT_TEXT = {
	silent = {
		"Do not answer while in combat",
		"While you are in combat, PhotoFinger drops PhotoFinger requests without answering. "
		.. "Transfers already in flight stop, and new requests queue until you leave combat.",
	},
	busy = {
		"Answer with busy while in combat",
		"While you are in combat, PhotoFinger answers requests with a busy refusal. It does not "
		.. "send a full PhotoFinger until you leave combat or choose the answer mode. This is the "
		.. "default.",
	},
	answer = {
		"Answer while in combat",
		"While you are in combat, PhotoFinger can answer normally and send transfers. Client "
		.. "restrictions and PhotoFinger's internal limiter still apply.",
	},
}

local POLICY_TEXT = {
	["group+guild+friends"] = {
		"Group, guild and friends",
		"People in your group, in your guild and on your friends list may ask for your "
		.. "PhotoFinger and get an answer. This is the default.",
	},
	["friends"] = {
		"Friends only",
		"Only people on your friends list may ask for your PhotoFinger and get an answer.",
	},
	["group"] = {
		"Group members only",
		"Only people in your party or raid may ask for your PhotoFinger and get an answer.",
	},
	["guild"] = {
		"Guild members only",
		"Only people in your guild may ask for your PhotoFinger and get an answer.",
	},
	["everyone"] = {
		"Anyone at all",
		"Any player may ask for your PhotoFinger and get an answer, including strangers.",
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
-- client's own Settings table, which would taint it and could leave it broken. The
-- dropdown family is part of the gate on purpose: a client that has the layout but not
-- the dropdown would get a panel whose one mutually exclusive choice we cannot build.
function Options.available(api)
	api = api or Settings
	if type(api) ~= "table" then
		return false
	end
	if type(api.RegisterVerticalLayoutCategory) ~= "function"
		or type(api.RegisterProxySetting) ~= "function"
		or type(api.CreateCheckbox) ~= "function"
		or type(api.CreateDropdown) ~= "function"
		or type(api.CreateControlTextContainer) ~= "function"
		or type(api.RegisterAddOnCategory) ~= "function" then
		return false
	end
	local varType = api.VarType
	return type(varType) == "table" and varType.Number ~= nil and varType.Boolean ~= nil
end

local function policyValue()
	return ns.Store.setting("policy", ns.Comm.POLICY_DEFAULT)
end

-- the dropdown stores an index into Comm.POLICIES, because a proxy setting that has to
-- behave as a radio group has to be a number
local function policyIndexOf(value)
	for index, known in ipairs(ns.Comm.POLICIES) do
		if known == value then
			return index
		end
	end
	return nil
end

local function policyChoice()
	return policyIndexOf(policyValue()) or policyIndexOf(ns.Comm.POLICY_DEFAULT)
end

local function policyChoices()
	local container = Settings.CreateControlTextContainer()
	for index, value in ipairs(ns.Comm.POLICIES) do
		local text = POLICY_TEXT[value] or { value, value }
		container:Add(index, text[1])
	end
	return container:GetData()
end

local function combatIndexOf(value)
	for index, known in ipairs(ns.Comm.COMBAT_MODES) do
		if known == value then
			return index
		end
	end
	return nil
end

local function combatChoice()
	return combatIndexOf(ns.Comm.combatAnswerMode())
		or combatIndexOf(ns.Comm.COMBAT_MODE_DEFAULT)
end

local function combatChoices()
	local container = Settings.CreateControlTextContainer()
	for index, value in ipairs(ns.Comm.COMBAT_MODES) do
		local text = COMBAT_TEXT[value] or { value, value }
		container:Add(index, text[1])
	end
	return container:GetData()
end

-- the client returns a Setting object whose fields we do not know, so everything the
-- checks need is recorded here rather than read back from that object
local function checkbox(name, label, tip, getter, setter)
	local setting = Settings.RegisterProxySetting(category, name, Settings.VarType.Boolean,
		label, getter(), getter, setter)
	Settings.CreateCheckbox(category, setting, tip)
	controls[#controls + 1] = {
		name = name, label = label, tip = tip, setting = setting, getter = getter, setter = setter,
	}
	return setting
end

-- choices is a function, not a table: the client calls it when it builds the control, and
-- CreateControlTextContainer is only available at that point
local function dropdown(name, label, tip, choices, getter, setter)
	local setting = Settings.RegisterProxySetting(category, name, Settings.VarType.Number,
		label, getter(), getter, setter)
	Settings.CreateDropdown(category, setting, choices, tip)
	controls[#controls + 1] = {
		name = name, label = label, tip = tip, setting = setting,
		choices = choices, getter = getter, setter = setter,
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

	checkbox(PREFIX .. "Tooltip", "Show a PhotoFinger line in player tooltips",
		"Names the PhotoFinger stored for a player in their tooltip. The line is read only: it "
		.. "never sends anything. Development mode shows the line even when nothing is stored, "
		.. "which is how a working tooltip hook is told apart from a dead one.",
		function()
			return ns.Store.setting("tooltip", true) == true
		end,
		function(value)
			ns.Store.setSetting("tooltip", value and true or false)
		end)

	checkbox(PREFIX .. "Notify", "Show received and failed transfers",
		"Prints a brief chat line and shows a small status toast when a request completes, is "
		.. "refused, times out, or is already unchanged.",
		function()
			return ns.Store.setting("notify", true) == true
		end,
		function(value)
			ns.Store.setSetting("notify", value and true or false)
		end)

	checkbox(PREFIX .. "AutoOpenViewer", "Open the viewer when a PhotoFinger arrives",
		"Opens the Viewer automatically when a received PhotoFinger has an image. This is skipped "
		.. "while you are in combat.",
		function()
			return ns.Store.setting("autoOpenViewer", true) == true
		end,
		function(value)
			ns.Store.setSetting("autoOpenViewer", value and true or false)
		end)

	checkbox(PREFIX .. "PersistReceived", "Keep received PhotoFingers",
		"Saves received PhotoFingers in SavedVariables so they survive a reload. This can make the "
		.. "saved variables file larger, so it is off by default.",
		function()
			return ns.Store.setting("persistReceived", false) == true
		end,
		function(value)
			ns.Store.setSetting("persistReceived", value and true or false)
		end)

	dropdown(PREFIX .. "Combat", "Answering while you are in combat",
		"Choose whether combat silently drops requests, answers only with a busy refusal, or "
		.. "answers normally. Client restrictions and PhotoFinger's internal limiter still apply.",
		combatChoices,
		combatChoice,
		function(value)
			local index = tonumber(value)
			local wanted = index and ns.Comm.COMBAT_MODES[math.floor(index)]
			if wanted then
				ns.Comm.setCombatAnswerMode(wanted)
			end
		end)

	dropdown(PREFIX .. "Policy", "Who may ask for your PhotoFinger",
		"PhotoFinger only ever answers a request, so this chooses whose requests are "
		.. "answered; nobody can send you one unprompted.",
		policyChoices,
		policyChoice,
		function(value)
			local index = tonumber(value)
			local wanted = index and ns.Comm.POLICIES[math.floor(index)]
			if wanted then
				ns.Store.setSetting("policy", wanted)
			end
		end)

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
	local savedTooltip = settings.tooltip
	local savedNotify = settings.notify
	local savedAutoOpen = settings.autoOpenViewer
	local savedPersist = settings.persistReceived
	local savedCombat = settings.combatAnswerMode

	check("options/the panel registered once",
		Options.registered() == true and Options.register() == false, "not registered")
	check("options/the category was handed to the client",
		Options.handedOver() == true, "RegisterAddOnCategory never ran")

	local list = Options.controls()
	-- six checkboxes and two dropdowns: combat and responder policy are each one control
	check("options/every setting has a control", #list == 8, #list)

	local function control(name)
		for i = 1, #list do
			if list[i].name == name then
				return list[i]
			end
		end
		return nil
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

	local tooltip = control(PREFIX .. "Tooltip")
	ns.Store.setSetting("tooltip", false)
	check("options/the tooltip checkbox reads the setting",
		tooltip.getter() == false, "checked")
	tooltip.setter(true)
	check("options/the tooltip checkbox writes the setting",
		ns.Store.setting("tooltip", false) == true, "still off")

	local notify = control(PREFIX .. "Notify")
	ns.Store.setSetting("notify", false)
	check("options/the notification checkbox reads the setting",
		notify.getter() == false, "checked")
	notify.setter(true)
	check("options/the notification checkbox writes the setting",
		ns.Store.setting("notify", false) == true, "still off")

	local autoOpen = control(PREFIX .. "AutoOpenViewer")
	ns.Store.setSetting("autoOpenViewer", false)
	check("options/the auto-open checkbox reads the setting",
		autoOpen.getter() == false, "checked")
	autoOpen.setter(true)
	check("options/the auto-open checkbox writes the setting",
		ns.Store.setting("autoOpenViewer", false) == true, "still off")

	local persist = control(PREFIX .. "PersistReceived")
	ns.Store.setSetting("persistReceived", true)
	check("options/the persistence checkbox reads the setting",
		persist.getter() == true, "not checked")
	persist.setter(false)
	check("options/the persistence checkbox writes the setting",
		ns.Store.setting("persistReceived", true) == false, "still on")

	local combat = control(PREFIX .. "Combat")
	check("options/the combat mode is one dropdown",
		combat ~= nil and type(combat.choices) == "function", "no dropdown")

	local combatChoicesList = combat.choices()
	check("options/the combat dropdown offers every mode",
		#combatChoicesList == #ns.Comm.COMBAT_MODES, #combatChoicesList)

	ns.Comm.setCombatAnswerMode("silent")
	check("options/the combat dropdown reads silent", combat.getter() == 1, combat.getter())
	combat.setter(3)
	check("options/choosing a combat mode writes it",
		ns.Store.setting("combatAnswerMode", "unset") == "answer",
		tostring(ns.Store.setting("combatAnswerMode", "unset")))

	-- one control for the policy, not one per value: five proxy checkboxes cannot be a
	-- radio group, because the settings panel never refreshes the siblings
	local policy = control(PREFIX .. "Policy")
	check("options/the policy is one dropdown",
		policy ~= nil and type(policy.choices) == "function", "no dropdown")

	local choices = policy.choices()
	check("options/the dropdown offers every policy",
		#choices == #ns.Comm.POLICIES, #choices)

	local nameless, misvalued = 0, 0
	for index, choice in ipairs(choices) do
		if type(choice.label) ~= "string" or choice.label == "" then
			nameless = nameless + 1
		end
		if choice.value ~= index then
			misvalued = misvalued + 1
		end
	end
	check("options/every policy choice is labelled", nameless == 0, nameless)
	check("options/every policy choice carries its index as its value", misvalued == 0, misvalued)

	ns.Store.setSetting("policy", ns.Comm.POLICY_DEFAULT)
	check("options/the dropdown reads the stored policy", policy.getter() == 1, policy.getter())
	policy.setter(#ns.Comm.POLICIES)
	check("options/choosing a policy writes it",
		ns.Store.setting("policy", "unset") == "everyone",
		tostring(ns.Store.setting("policy", "unset")))
	check("options/the dropdown reads the new policy back",
		policy.getter() == #ns.Comm.POLICIES, policy.getter())
	policy.setter(nil)
	policy.setter(0)
	policy.setter(#ns.Comm.POLICIES + 1)
	policy.setter("everyone")
	check("options/an unusable choice keeps the policy",
		ns.Store.setting("policy", "unset") == "everyone",
		tostring(ns.Store.setting("policy", "unset")))

	ns.Store.setSetting("policy", "not a policy")
	check("options/an unknown stored policy reads as the default",
		policy.getter() == 1, policy.getter())

	-- the missing-API path is tested against a stand in table: nilling a function in the
	-- client's own Settings table would taint it and could leave the real panel broken
	check("options/a client without the settings layout is detected",
		Options.available({}) == false and Options.available() == true, "wrong answer")

	-- a client with the layout but without the dropdown family is detected too, because a
	-- panel whose one exclusive choice cannot be built is worse than no panel
	local partial = {}
	for key, value in pairs(Settings) do
		partial[key] = value
	end
	partial.CreateDropdown = nil
	check("options/a client without the dropdown is detected",
		Options.available(partial) == false, "accepted the panel anyway")

	ns.Store.setSetting("menu", savedMenu)
	ns.Store.setSetting("advanced", savedAdvanced)
	ns.Store.setSetting("policy", savedPolicy)
	ns.Store.setSetting("tooltip", savedTooltip)
	ns.Store.setSetting("notify", savedNotify)
	ns.Store.setSetting("autoOpenViewer", savedAutoOpen)
	ns.Store.setSetting("persistReceived", savedPersist)
	ns.Store.setSetting("combatAnswerMode", savedCombat)
end

ns.RegisterTests("options", Options.selfTest)
