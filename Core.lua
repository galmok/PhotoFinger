local ADDON, ns = ...

local addon = {}
ns.addon = addon
ns.addonName = ADDON
ns.prefix = "PhotoFinger"

addon.version = "@project-version@"

-- The stock dialog chrome. edgeSize has to match the art's own corner size; a
-- smaller value tiles the border texture and shows up as a thin ring just inside
-- the frame edge.
ns.dialogBackdrop = {
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true,
	tileSize = 32,
	edgeSize = 32,
	insets = { left = 11, right = 12, top = 12, bottom = 11 },
}

local frame = CreateFrame("Frame")
addon.frame = frame

local subscribers = {}
local lockdownWatchers = {}
local inCombat = false

-- The bus carries real client events and our own. The client only knows about the
-- first kind, and RegisterEvent on a name it does not know is an error, so internal
-- events are namespaced and never reach the frame.
local function isInternal(event)
	return type(event) == "string" and event:sub(1, #ns.prefix) == ns.prefix
end

function addon.isInternal(event)
	return isInternal(event)
end

function addon.Subscribe(event, handler)
	local list = subscribers[event]
	if not list then
		list = {}
		subscribers[event] = list
		if not isInternal(event) then
			frame:RegisterEvent(event)
		end
	end
	for i = 1, #list do
		if list[i] == handler then
			return
		end
	end
	list[#list + 1] = handler
end

function addon.Unsubscribe(event, handler)
	local list = subscribers[event]
	if not list then
		return
	end
	for i = 1, #list do
		if list[i] == handler then
			table.remove(list, i)
			if #list == 0 then
				if not isInternal(event) then
					frame:UnregisterEvent(event)
				end
				subscribers[event] = nil
			end
			return
		end
	end
end

function addon.Dispatch(event, ...)
	local list = subscribers[event]
	if not list then
		return
	end
	for i = 1, #list do
		local ok, err = pcall(list[i], event, ...)
		if not ok then
			ns.Util.Errorf("the %s handler failed: %s", event, tostring(err))
		end
	end
end

frame:SetScript("OnEvent", function(self, event, ...)
	addon.Dispatch(event, ...)
end)

local function notify(reason)
	for i = 1, #lockdownWatchers do
		local ok, err = pcall(lockdownWatchers[i], reason)
		if not ok then
			ns.Util.Errorf("a lockdown watcher failed: %s", tostring(err))
		end
	end
end

function addon.OnLockdown(watcher)
	lockdownWatchers[#lockdownWatchers + 1] = watcher
end

local function outgoingRestricted()
	local check = _G.AreOutgoingAddonChatMessagesRestricted
	if not check then
		return false
	end
	return check() and true or false
end

function addon.OutgoingRestricted()
	return outgoingRestricted()
end

function addon.Locked()
	return inCombat or outgoingRestricted()
end

function addon.InCombat()
	return inCombat
end

addon.Subscribe("PLAYER_REGEN_DISABLED", function()
	if not inCombat then
		inCombat = true
		notify("combat-start")
	end
end)

addon.Subscribe("PLAYER_REGEN_ENABLED", function()
	if inCombat then
		inCombat = false
		notify("combat-end")
	end
end)

addon.Subscribe("ADDON_LOADED", function(event, name)
	if name ~= ADDON then
		return
	end

	addon.CTL = _G.ChatThrottleLib
	if not addon.CTL then
		ns.Util.Errorf("ChatThrottleLib is not loaded, sending is disabled.")
	end

	if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
		C_ChatInfo.RegisterAddonMessagePrefix(ns.prefix)
	end

	addon.ready = true

	if ns.Store and ns.Store.init then
		local ok, err = pcall(ns.Store.init)
		if not ok then
			ns.Util.Errorf("could not open the saved variables: %s", tostring(err))
		end
	end
end)

local commands = {}
ns.Commands = commands

function ns.RegisterCommand(name, help, handler, advanced)
	commands[name] = { help = help, handler = handler, advanced = advanced and true or false }
end

-- development and test surface, off by default and hidden from the command list
function ns.advanced()
	return ns.Store ~= nil and ns.Store.setting("advanced", false) == true
end

local function sortedCommands()
	local names = {}
	for name in pairs(commands) do
		names[#names + 1] = name
	end
	table.sort(names)
	return names
end

local function usage()
	ns.Util.Print("usage: /pf <command>")
	local showAdvanced = ns.advanced()
	local hidden = 0
	for _, name in ipairs(sortedCommands()) do
		local command = commands[name]
		if command.advanced and not showAdvanced then
			hidden = hidden + 1
		else
			DEFAULT_CHAT_FRAME:AddMessage(string.format("  |cffcccccc%-12s|r %s", name, command.help))
		end
	end
	if hidden > 0 then
		ns.Util.Printf("%d development commands are hidden; /pf advanced shows them.", hidden)
	end
end
ns.Usage = usage

SLASH_PHOTOFINGER1 = "/pf"
SlashCmdList["PHOTOFINGER"] = function(input)
	local text = strtrim(input or "")
	if text == "" then
		usage()
		return
	end

	local name, rest = text:match("^(%S+)%s*(.*)$")
	name = name:lower()
	local entry = commands[name]
	if not entry then
		ns.Util.Errorf("unknown command \"%s\".", name)
		usage()
		return
	end

	local ok, err = pcall(entry.handler, rest)
	if not ok then
		ns.Util.Errorf("%s failed: %s", name, tostring(err))
	end
end

ns.RegisterCommand("help", "show this list", function()
	usage()
end)

ns.RegisterCommand("version", "show the running version", function()
	local version = addon.version
	if version:sub(1, 1) == "@" then
		version = "development checkout"
	end
	ns.Util.Printf("PhotoFinger %s, client %s", version, GetBuildInfo())
end)

ns.RegisterCommand("advanced", "turn the development surface on or off", function(input)
	if input == "on" or input == "off" then
		ns.Store.setSetting("advanced", input == "on")
	else
		ns.Store.setSetting("advanced", not ns.advanced())
	end
	ns.Util.Printf("development mode is %s.", ns.advanced() and "on" or "off")
end)

local testSuites = {}

function ns.RegisterTests(name, fn)
	testSuites[#testSuites + 1] = { name = name, fn = fn }
end

local function runSelfTest(showReport)
	local started = ns.Util.Now()
	local passed, failed = 0, 0
	local problems = {}

	local function check(label, ok, detail)
		if ok then
			passed = passed + 1
		else
			failed = failed + 1
			problems[#problems + 1] = string.format("%s: %s", label, tostring(detail or "no detail"))
		end
	end

	local savedSelfTesting = ns.selfTesting
	ns.selfTesting = true
	for _, suite in ipairs(testSuites) do
		local ok, err = pcall(suite.fn, check)
		if not ok then
			check(suite.name, false, err)
		end
	end
	ns.selfTesting = savedSelfTesting

	local lines = {}
	lines[#lines + 1] = string.format("PhotoFinger selftest, client %s, %s",
		GetBuildInfo(), ns.Util.formatStamp(ns.Util.stamp()))
	for _, line in ipairs(problems) do
		lines[#lines + 1] = line
	end
	lines[#lines + 1] = string.format("%d passed, %d failed in %d ms",
		passed, failed, math.floor(ns.Util.Now() - started))

	ns.lastSelfTest = table.concat(lines, "\n")

	for _, line in ipairs(problems) do
		ns.Util.Errorf("%s", line)
	end
	ns.Util.Printf("%d passed, %d failed in %d ms", passed, failed, math.floor(ns.Util.Now() - started))
	if showReport then
		if ns.Report then
			local shown, why = ns.Report.open(ns.lastSelfTest)
			if not shown then
				ns.Util.Errorf("the report window failed: %s", tostring(why))
			end
		else
			ns.Util.Print(ns.lastSelfTest)
		end
	end
end

ns.RegisterCommand("selftest", "run the built in checks; add report or copy to open a copyable report",
	function(input)
		local wanted = input and (input:find("report") or input:find("copy")) or nil
		runSelfTest(wanted ~= nil)
	end)

ns.RegisterCommand("report", "show the last selftest report in a copyable frame", function()
	if not ns.lastSelfTest or ns.lastSelfTest == "" then
		ns.Util.Errorf("no selftest report yet; run /pf selftest report first.")
		return
	end
	if not ns.Report then
		ns.Util.Print(ns.lastSelfTest)
		return
	end
	local shown, why = ns.Report.open(ns.lastSelfTest)
	if not shown then
		ns.Util.Errorf("the report window failed: %s", tostring(why))
	end
end, true)

function addon.selfTest(check)
	check("core/internal events are namespaced",
		addon.isInternal(ns.prefix .. "Received") == true, "not internal")
	check("core/client events are not internal",
		addon.isInternal("CHAT_MSG_ADDON") == false, "internal")

	local heard = 0
	local handler = function()
		heard = heard + 1
	end

	-- the harness raises on RegisterEvent for a name that is not shaped like a client
	-- event, exactly as the client does, so merely getting here is the assertion
	addon.Subscribe("PhotoFingerProbe", handler)
	local registered = addon.frame.events and addon.frame.events["PhotoFingerProbe"]
	check("core/an internal event is not registered with the client",
		registered == nil, tostring(registered))

	addon.Dispatch("PhotoFingerProbe", "x")
	check("core/an internal event is delivered", heard == 1, heard)

	addon.Subscribe("PhotoFingerProbe", handler)
	addon.Dispatch("PhotoFingerProbe", "x")
	check("core/subscribing the same handler twice delivers once", heard == 2, heard)

	addon.Unsubscribe("PhotoFingerProbe", handler)
	addon.Unsubscribe("PhotoFingerProbe", handler)
	addon.Dispatch("PhotoFingerProbe", "x")
	check("core/unsubscribing stops delivery", heard == 2, heard)

	local marked = 0
	for _, command in pairs(ns.Commands) do
		if command.advanced then
			marked = marked + 1
		end
	end
	check("core/development commands are marked", marked >= 3, marked)

	local savedAdvanced = ns.Store.setting("advanced", false)
	ns.Store.setSetting("advanced", false)
	check("core/advanced is off by default", ns.advanced() == false, "on")
	ns.Store.setSetting("advanced", true)
	check("core/advanced can be turned on", ns.advanced() == true, "off")
	ns.Store.setSetting("advanced", savedAdvanced)
end

ns.RegisterTests("core", addon.selfTest)
