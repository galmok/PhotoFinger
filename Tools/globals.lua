dofile("shim.lua")
dofile(assert(os.getenv("LIBSTUB"), "set LIBSTUB"))
dofile(assert(os.getenv("LIBCOMPRESS"), "set LIBCOMPRESS"))

local before = {}
for key in pairs(_G) do
	before[key] = true
end

local root = os.getenv("PHOTOFINGER") or ".."
local ns = {}
for _, file in ipairs({ "Core.lua", "Util.lua", "UI/Report.lua", "Codec.lua", "Image.lua", "PF.lua", "Store.lua", "Comm.lua",
	"UI/Viewer.lua", "UI/Editor.lua", "UI/Browser.lua", "UI/Menu.lua", "UI/Tooltip.lua",
	"UI/Options.lua", "UI/Inspect.lua" }) do
	local chunk, loadError = loadfile(root .. "/" .. file)
	assert(chunk, loadError)("PhotoFinger", ns)
end
ns.addon.Dispatch("ADDON_LOADED", "PhotoFinger")
SlashCmdList["PHOTOFINGER"]("advanced")
SlashCmdList["PHOTOFINGER"]("selftest")

local added = {}
for key in pairs(_G) do
	if not before[key] then
		added[#added + 1] = tostring(key)
	end
end
table.sort(added)
print("NEW GLOBALS: " .. table.concat(added, " "))
