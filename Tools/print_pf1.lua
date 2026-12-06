local function loadLib(path)
	dofile(path)
end

dofile("shim.lua")
loadLib(assert(os.getenv("LIBSTUB"), "set LIBSTUB to LibStub.lua"))
loadLib(assert(os.getenv("LIBCOMPRESS"), "set LIBCOMPRESS to LibCompress.lua"))
assert(LibStub and LibStub:GetLibrary("LibCompress", true), "LibCompress did not register")

local root = os.getenv("PHOTOFINGER") or ".."
local ns = {}
for _, file in ipairs({ "Core.lua", "Util.lua", "UI/Report.lua", "Codec.lua", "Image.lua", "PF.lua", "Store.lua", "Comm.lua", "UI/Viewer.lua", "UI/Editor.lua", "UI/Browser.lua", "UI/Menu.lua", "UI/Tooltip.lua", "UI/Options.lua", "UI/Inspect.lua" }) do
	local chunk, loadError = loadfile(root .. "/" .. file)
	assert(chunk, loadError)("PhotoFinger", ns)
end

local card = ns.Image.testCard(32, 32)
io.write(ns.Image.toImportText(card, "PhotoFinger test card 32x32"))
