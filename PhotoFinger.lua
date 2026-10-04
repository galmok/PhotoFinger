local Photofinger = {}
Photofinger.frame = CreateFrame("Frame")

local ICON_SIZE = 32
local PIXEL_SIZE = 16  -- Size of each pixel in the 32x32 grid
local MAX_MESSAGE_SIZE = 230  -- Maximum size for the addon message
local MESSAGE_PREFIX = "Photofinger"

-- Load LibCompress and ChatThrottleLib
local LibCompress = LibStub:GetLibrary("LibCompress")
local LibCompressEncoder = LibCompress:GetAddonEncodeTable()
-- local ChatThrottleLib = LibStub:GetLibrary("ChatThrottleLib")

-- Initialize the container frame and the grid
function Photofinger:InitializeGrid()
    if self.containerFrame then return end

    self.containerFrame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    self.containerFrame:SetSize(PIXEL_SIZE * ICON_SIZE, PIXEL_SIZE * ICON_SIZE)
    self.containerFrame:SetPoint("CENTER")
    self.containerFrame:SetMovable(true)
    self.containerFrame:EnableMouse(true)
    self.containerFrame:RegisterForDrag("LeftButton")
    self.containerFrame:SetScript("OnDragStart", self.containerFrame.StartMoving)
    self.containerFrame:SetScript("OnDragStop", self.containerFrame.StopMovingOrSizing)
    self.containerFrame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background" })

    self.grid = {}
    for i = 1, ICON_SIZE do
        self.grid[i] = {}
        for j = 1, ICON_SIZE do
            local pixel = CreateFrame("Frame", nil, self.containerFrame)
            pixel:SetSize(PIXEL_SIZE, PIXEL_SIZE)
            pixel.texture = pixel:CreateTexture(nil, "BACKGROUND")
            pixel.texture:SetAllPoints()
            pixel:SetPoint("TOPLEFT", self.containerFrame, "TOPLEFT", (j-1) * PIXEL_SIZE, -(i-1) * PIXEL_SIZE)
            self.grid[i][j] = pixel
        end
    end

    -- Resize handler
    self.containerFrame:SetResizable(true)
    self.containerFrame:SetResizeBounds(PIXEL_SIZE, PIXEL_SIZE, PIXEL_SIZE * ICON_SIZE, PIXEL_SIZE * ICON_SIZE)
    local resizeButton = CreateFrame("Button", nil, self.containerFrame)
    resizeButton:SetSize(16, 16)
    resizeButton:SetPoint("BOTTOMRIGHT")
    resizeButton:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    resizeButton:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    resizeButton:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    resizeButton:SetScript("OnMouseDown", function() self.containerFrame:StartSizing("BOTTOMRIGHT") end)
    resizeButton:SetScript("OnMouseUp", function()
        self.containerFrame:StopMovingOrSizing()
        local newSize = self.containerFrame:GetWidth() / ICON_SIZE
        PIXEL_SIZE = newSize
        for i = 1, ICON_SIZE do
            for j = 1, ICON_SIZE do
                self.grid[i][j]:SetSize(PIXEL_SIZE, PIXEL_SIZE)
                self.grid[i][j]:SetPoint("TOPLEFT", self.containerFrame, "TOPLEFT", (j-1) * PIXEL_SIZE, -(i-1) * PIXEL_SIZE)
            end
        end
        self.containerFrame:SetSize(PIXEL_SIZE * ICON_SIZE, PIXEL_SIZE * ICON_SIZE)
    end)
end

-- Load the saved bitmap data or use a default red bitmap
function Photofinger:LoadBitmapData()
    if not PhotofingerSavedBitmapData then
        -- Default to a 32x32 red bitmap
        PhotofingerSavedBitmapData = string.rep("\255\0\0", ICON_SIZE*ICON_SIZE)
    end
    self:SetBitmapData(PhotofingerSavedBitmapData)
end

-- Save the current bitmap data to the saved variables
function Photofinger:SaveBitmapData()
    PhotofingerSavedBitmapData = self.uncompressedBitmapData
end

-- Initialize the bitmap data on addon load
Photofinger.frame:RegisterEvent("ADDON_LOADED")
Photofinger.frame:SetScript("OnEvent", function(self, event, addonName)
    if addonName == "Photofinger" then
        Photofinger:LoadBitmapData()
    end
end)

-- Show the bitmap based on the received byte data
function Photofinger:ShowBitmap(byteData)
    self:InitializeGrid()

    local index = 1
    for i = 1, ICON_SIZE do
        for j = 1, ICON_SIZE do
            local r = byteData:byte(index) / 255
            local g = byteData:byte(index + 1) / 255
            local b = byteData:byte(index + 2) / 255
            self.grid[i][j].texture:SetColorTexture(r, g, b, 1)
--            self.grid[i][j]:Show()
            index = index + 3
        end
    end
    self.containerFrame:Show()
end

function Photofinger:HideBitmap()
    if self.containerFrame then
        self.containerFrame:Hide()
    end
end

function Photofinger:HideBitmapOld()
    if self.grid then
        for i = 1, ICON_SIZE do
            for j = 1, ICON_SIZE do
                self.grid[i][j]:Hide()
            end
        end
    end
end

-- Function to create a text edit window
function Photofinger:CreateTextEditWindow()
    if self.textEditWindow then return end

    self.textEditWindow = CreateFrame("Frame", "PhotofingerTextEditWindow", UIParent, "BasicFrameTemplateWithInset")
    self.textEditWindow:SetSize(400, 300)
    self.textEditWindow:SetPoint("CENTER")
    
    self.textEditWindow.title = self.textEditWindow:CreateFontString(nil, "OVERLAY")
    self.textEditWindow.title:SetFontObject("GameFontHighlight")
    self.textEditWindow.title:SetPoint("LEFT", self.textEditWindow.TitleBg, "LEFT", 5, 0)
    self.textEditWindow.title:SetText("Enter Bitmap Hex Data")

    self.textEditWindow.editBox = CreateFrame("EditBox", nil, self.textEditWindow, "InputBoxTemplate")
    self.textEditWindow.editBox:SetSize(360, 200)
    self.textEditWindow.editBox:SetPoint("CENTER")
    self.textEditWindow.editBox:SetMultiLine(true)
    self.textEditWindow.editBox:SetMaxLetters(32*32*6)
    
    self.textEditWindow.saveButton = CreateFrame("Button", nil, self.textEditWindow, "GameMenuButtonTemplate")
    self.textEditWindow.saveButton:SetPoint("BOTTOMLEFT", 10, 10)
    self.textEditWindow.saveButton:SetSize(100, 30)
    self.textEditWindow.saveButton:SetText("Save")
    self.textEditWindow.saveButton:SetScript("OnClick", function()
        local hexData = self.textEditWindow.editBox:GetText()
        if #hexData == ICON_SIZE * ICON_SIZE * 6 then
            local byteArray = {}
            for i = 1, #hexData, 2 do
                local byte = tonumber(hexData:sub(i, i + 1), 16)
                table.insert(byteArray, string.char(byte))
            end
            self:SetBitmapData(table.concat(byteArray))
            self:SaveBitmapData()
            print("Bitmap data updated from text input.")
        else
            print("Invalid bitmap data length. Expected hex string of length " .. (ICON_SIZE * ICON_SIZE * 6))
        end
        self.textEditWindow:Hide()
    end)

    self.textEditWindow:Hide()
end

-- Show the text edit window
function Photofinger:ShowTextEditWindow()
    self:CreateTextEditWindow()
    self.textEditWindow:Show()
end

-- Function to create the pixel editor window
function Photofinger:CreatePixelEditor()
    if self.pixelEditorWindow then return end

    self.pixelEditorWindow = CreateFrame("Frame", "PhotofingerPixelEditor", UIParent, "BasicFrameTemplateWithInset")
    self.pixelEditorWindow:SetSize(PIXEL_SIZE * ICON_SIZE + 50, PIXEL_SIZE * ICON_SIZE + 50)
    self.pixelEditorWindow:SetPoint("CENTER")

    self.pixelEditorWindow:SetMovable(true)
    self.pixelEditorWindow:EnableMouse(true)
    self.pixelEditorWindow:RegisterForDrag("LeftButton")
    self.pixelEditorWindow:SetScript("OnDragStart", self.pixelEditorWindow.StartMoving)
    self.pixelEditorWindow:SetScript("OnDragStop", self.pixelEditorWindow.StopMovingOrSizing)

    self.pixelEditorWindow.title = self.pixelEditorWindow:CreateFontString(nil, "OVERLAY")
    self.pixelEditorWindow.title:SetFontObject("GameFontHighlight")
    self.pixelEditorWindow.title:SetPoint("LEFT", self.pixelEditorWindow.TitleBg, "LEFT", 5, 0)
    self.pixelEditorWindow.title:SetText("Pixel Editor")

    self.pixelEditorWindow.closeButton = CreateFrame("Button", nil, self.pixelEditorWindow, "GameMenuButtonTemplate")
    self.pixelEditorWindow.closeButton:SetPoint("BOTTOMRIGHT", -10, 10)
    self.pixelEditorWindow.closeButton:SetSize(100, 30)
    self.pixelEditorWindow.closeButton:SetText("Save and Close")
    self.pixelEditorWindow.closeButton:SetScript("OnClick", function()
        self:SaveBitmapData()
        print("Bitmap data updated from pixel editor.")
        self.pixelEditorWindow:Hide()
    end)

    self.pixelEditorWindow.grid = {}
    for i = 1, ICON_SIZE do
        self.pixelEditorWindow.grid[i] = {}
        for j = 1, ICON_SIZE do
            local pixel = CreateFrame("Button", nil, self.pixelEditorWindow)
            pixel:SetSize(PIXEL_SIZE, PIXEL_SIZE)
            pixel.texture = pixel:CreateTexture(nil, "BACKGROUND")
            pixel.texture:SetAllPoints()
            local index = ((i-1) * ICON_SIZE + (j-1)) * 3 + 1
            local r = self.uncompressedBitmapData:byte(index) / 255
            local g = self.uncompressedBitmapData:byte(index + 1) / 255
            local b = self.uncompressedBitmapData:byte(index + 2) / 255
            pixel.texture:SetColorTexture(r, g, b, 1)
            pixel:SetPoint("TOPLEFT", self.pixelEditorWindow, "TOPLEFT", 25 + (j-1) * PIXEL_SIZE, -(25 + (i-1) * PIXEL_SIZE))
            pixel:SetScript("OnClick", function()
                -- Show a color picker
                ColorPickerFrame:SetupColorPickerAndShow({
                    r = 1,
                    g = 0,
                    b = 0,
                    opacity = 1,
                    hasOpacity = false,
                    swatchFunc = function()
                        local r, g, b = ColorPickerFrame:GetColorRGB()
                        pixel.texture:SetColorTexture(r, g, b, 1)
                        self.uncompressedBitmapData = self.uncompressedBitmapData:sub(1, index-1) .. string.char(math.floor(r*255), math.floor(g*255), math.floor(b*255)) .. self.uncompressedBitmapData:sub(index+3)
                        self:SaveBitmapData()
                    end,
                    cancelFunc = function(previousValues)
                        local r, g, b, a = ColorPickerFrame.previousValues.r, ColorPickerFrame.previousValues.g, ColorPickerFrame.previousValues.b, ColorPickerFrame.previousValues.a
-- unpack(previousValues)
                        pixel.texture:SetColorTexture(r, g, b, 1)
                    end
		})
--                ColorPickerFrame:SetColorRGB(1, 0, 0)
--                ColorPickerFrame.previousValues = {1, 0, 0}
--                ColorPickerFrame.func, ColorPickerFrame.cancelFunc = function()
--                    local r, g, b = ColorPickerFrame:GetColorRGB()
--                    pixel.texture:SetColorTexture(r, g, b, 1)
--                    local index = ((i-1) * ICON_SIZE + (j-1)) * 3 + 1
--                    self.uncompressedBitmapData = self.uncompressedBitmapData:sub(1, index-1) .. string.char(math.floor(r*255), math.floor(g*255), math.floor(b*255)) .. self.uncompressedBitmapData:sub(index+3)
--                    self:SaveBitmapData()
--                end, function(previousValues)
--                    local r, g, b = unpack(previousValues)
--                    pixel.texture:SetColorTexture(r, g, b, 1)
--                end
--                ColorPickerFrame:Hide() -- Need to run the OnShow handler.
--                ColorPickerFrame:Show()
            end)
            self.pixelEditorWindow.grid[i][j] = pixel
        end
    end

    self.pixelEditorWindow:Hide()
end

-- Show the pixel editor
function Photofinger:ShowPixelEditor()
    self:LoadBitmapData()
    self:CreatePixelEditor()
    self.pixelEditorWindow:Show()
end

-- Handle received addon messages
function Photofinger:OnEvent(event, ...)
    if event == "CHAT_MSG_ADDON" then
        local prefix, message, channel, sender = ...
        if prefix == MESSAGE_PREFIX then
            local command, arg = strsplit(":", message, 2)
            if command == "REQUEST_BITMAP" then
                -- Respond with the chosen bitmap (example bitmap data)
                self:LoadBitmapData()
                local bitmapData = self.uncompressedBitmapData  -- Replace this with actual uncompressed bitmap data
                self:SendBitmap(sender, bitmapData)
            elseif command == "SEND_BITMAP" and arg then
                local chunkNumber, chunkData = arg:byte(1), arg:sub(2)
                self:ReceiveBitmapChunk(sender, chunkNumber, chunkData)
            elseif command == "HEADER" and arg then
                self:ReceiveHeader(sender, arg)
            elseif command == "HIDE" then
                self:HideBitmap()
            end
        end
    end
end

function Photofinger:SetBitmapData(newBitmapData)
    self.uncompressedBitmapData = newBitmapData
    local compressedData = LibCompress:Compress(newBitmapData)
    self.compressedEncodedBitmapData = LibCompressEncoder:Encode(compressedData)
    print("Bitmap data updated.")
end

-- Send bitmap data in chunks
function Photofinger:SendBitmap(targetPlayer, bitmapData)
    if not self.compressedEncodedBitmapData then
        -- Compress and encode the data
        local compressedData = LibCompress:Compress(bitmapData)
        self.compressedEncodedBitmapData = LibCompressEncoder:Encode(compressedData)
    end
    
    local encodedData = self.compressedEncodedBitmapData
    local numChunks = math.ceil(#encodedData / (MAX_MESSAGE_SIZE - 1))

    -- Send the header first
    local header = string.format("%d:%d:%d:%d", 1, ICON_SIZE, ICON_SIZE, numChunks)
    ChatThrottleLib:SendAddonMessage("NORMAL", MESSAGE_PREFIX, "HEADER:" .. header, "WHISPER", targetPlayer)

    -- Send the chunks
    for i = 1, numChunks do
        local chunk = string.char(i) .. encodedData:sub((i-1) * (MAX_MESSAGE_SIZE - 1) + 1, i * (MAX_MESSAGE_SIZE - 1))
        ChatThrottleLib:SendAddonMessage("NORMAL", MESSAGE_PREFIX, "SEND_BITMAP:" .. chunk, "WHISPER", targetPlayer)
    end
end

-- Handle received header
function Photofinger:ReceiveHeader(sender, header)
print("header received: " .. header)
    local version, width, height, numChunks = strsplit(":", header)
    version = tonumber(version)
    width = tonumber(width)
    height = tonumber(height)
    numChunks = tonumber(numChunks)
print("expect to receive " .. numChunks .. " chunks")
    if version == 1 and width == ICON_SIZE and height == ICON_SIZE then
        self.receivingFrom = sender
        self.expectedChunks = numChunks
        self.receivedChunks = 0
        self.receivedBitmapData = {}
    else
        self.receivingFrom = nil
    end
end

-- Receive and reassemble bitmap chunks
function Photofinger:ReceiveBitmapChunk(sender, chunkNumber, chunkData)
    if self.receivingFrom == sender then
print("receiving chunk " .. chunkNumber)
        if not self.receivedBitmapData[chunkNumber] then
            self.receivedBitmapData[chunkNumber] = chunkData
            self.receivedChunks = self.receivedChunks + 1
        end

        if self.receivedChunks == self.expectedChunks then
            local encodedData = table.concat(self.receivedBitmapData)
            local success, decompressedData = pcall(function()
                local decodedData = LibCompressEncoder:Decode(encodedData)
                return LibCompress:Decompress(decodedData)
            end)

            if success and decompressedData then
print("length of received uncompressed data: " .. #decompressedData)
                self:ShowBitmap(decompressedData)
            end

            -- Reset after successful reception
            self.receivingFrom = nil
            self.receivedBitmapData = {}
            self.receivedChunks = 0
        end
    end
end

function Photofinger:RequestBitmap()
    local targetPlayer = UnitName("target")
    if targetPlayer then
        ChatThrottleLib:SendAddonMessage("NORMAL", MESSAGE_PREFIX, "REQUEST_BITMAP", "WHISPER", targetPlayer)
    else
        print("No target selected.")
    end
end

Photofinger.frame:RegisterEvent("CHAT_MSG_ADDON")
Photofinger.frame:SetScript("OnEvent", function(self, event, ...)
    Photofinger:OnEvent(event, ...)
end)

C_ChatInfo.RegisterAddonMessagePrefix(MESSAGE_PREFIX)

-- Slash commands for testing
SLASH_PHOTOFINGER1 = "/pf"
SlashCmdList["PHOTOFINGER"] = function(msg)
    local command, arg = strsplit(" ", msg)
    if command == "request" then
        Photofinger:RequestBitmap()
    elseif command == "hide" then
        Photofinger:HideBitmap()
    elseif command == "textedit" then
        Photofinger:ShowTextEditWindow()
    elseif command == "editor" then
        Photofinger:ShowPixelEditor()    
    else
        print("Usage: /pf request | /pf hide")
    end
end
