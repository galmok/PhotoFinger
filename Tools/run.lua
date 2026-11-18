--[[
Loads the add-on modules under plain Lua and runs the selftest. There is no
C_EncodingUtil here, so the zlib family is not exercised; the in game run covers it.

	LIBSTUB=../../../Libs/LibStub/LibStub.lua \
	LIBCOMPRESS=../../../Libs/LibCompress/LibCompress.lua \
		lua run.lua
]]

dofile("shim.lua")

local libStubPath = assert(os.getenv("LIBSTUB"), "set LIBSTUB to LibStub.lua")
local libCompressPath = assert(os.getenv("LIBCOMPRESS"), "set LIBCOMPRESS to LibCompress.lua")

dofile(libStubPath)
dofile(libCompressPath)
assert(LibStub and LibStub:GetLibrary("LibCompress", true), "LibCompress did not register")

local root = os.getenv("PHOTOFINGER") or ".."

local ns = {}
for _, file in ipairs({ "Core.lua", "Util.lua", "UI/Report.lua", "Codec.lua", "Image.lua", "PF.lua", "Store.lua", "Comm.lua", "UI/Viewer.lua", "UI/Editor.lua", "UI/Browser.lua", "UI/Menu.lua", "UI/Tooltip.lua", "UI/Options.lua", "UI/Inspect.lua" }) do
	local chunk, loadError = loadfile(root .. "/" .. file)
	assert(chunk, loadError)("PhotoFinger", ns)
end

ns.addon.Dispatch("ADDON_LOADED", "PhotoFinger")

SlashCmdList["PHOTOFINGER"]("")
SlashCmdList["PHOTOFINGER"]("testcard 32")
SlashCmdList["PHOTOFINGER"]("profile")
SlashCmdList["PHOTOFINGER"]("inject round keep")
SlashCmdList["PHOTOFINGER"]("who")
SlashCmdList["PHOTOFINGER"]("stats")
SlashCmdList["PHOTOFINGER"]("selftest")
-- after the selftest, so the browser suite starts with its window never built and
-- the no-window path is the one under test
SlashCmdList["PHOTOFINGER"]("browse")
