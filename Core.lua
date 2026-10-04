local ADDON, ns = ...

local addon = {}
ns.addon = addon
ns.addonName = ADDON
ns.prefix = "PhotoFinger"

addon.version = "@project-version@"

local frame = CreateFrame("Frame")
addon.frame = frame

local subscribers = {}
local lockdownWatchers = {}
local inCombat = false

function addon.Subscribe(event, handler)
	local list = subscribers[event]
	if not list then
		list = {}
		subscribers[event] = list
		frame:RegisterEvent(event)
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
				frame:UnregisterEvent(event)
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
end)

local commands = {}
ns.Commands = commands

function ns.RegisterCommand(name, help, handler)
	commands[name] = { help = help, handler = handler }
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
	for _, name in ipairs(sortedCommands()) do
		DEFAULT_CHAT_FRAME:AddMessage(string.format("  |cffcccccc%-12s|r %s", name, commands[name].help))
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
