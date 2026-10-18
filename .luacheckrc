std = "lua51"
max_line_length = false
unused_args = false

globals = {
	"PhotoFingerDB",
	"SlashCmdList",
	"SLASH_PHOTOFINGER1",
	"ChatThrottleLib",
	"LibStub",
	"DEFAULT_CHAT_FRAME",
	"CreateFrame",
	"UIParent",
	"GetTime",
	"GetBuildInfo",
	"debugprofilestop",
	"time",
	"date",
	"UnitName",
	"AreOutgoingAddonChatMessagesRestricted",
	"C_ChatInfo",
	"C_AddOns",
	"C_Timer",
	"C_FriendList",
	"IsInRaid",
	"IsInParty",
	"IsInGuild",
	"GetNumGroupMembers",
	"GetNumGuildMembers",
	"GetGuildRosterInfo",
	"UnitName",
	"UnitExists",
	"UnitIsPlayer",
	"UnitIsUnit",
	"Menu",
	"Settings",
	"IsRealFriend",
	"Enum",
	"bit",
	"strtrim",
	"strsplit",
	"strmatch",
	"strfind",
	"strjoin",
	"tinsert",
	"tremove",
	"wipe",
	"unpack",
}

-- development helpers, they deliberately fake the WoW environment
exclude_files = {
	"Tools",
}
