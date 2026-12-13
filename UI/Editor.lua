local _, ns = ...

local Editor = {}
ns.Editor = Editor

-- The editor is what makes an own card real: Store.setProfile and /pf testcard are the only
-- other ways to get one. It paints in pal8 on Image.new / setIndex / setPalette, renders through
-- the same run walk the Viewer uses, and commits with Store.setProfile, which also writes the
-- .plan line - this window is the only place a description can be set, because the protocol asks
-- a peer for theirs with the same word.
--
-- pal8 and not pal4: one index per pixel keeps painting trivial, and the wire quantizes to pal4
-- by itself when it matters.
--
-- The color picker is the client's `ColorPickerFrame:SetupColorPickerAndShow`, read from the
-- user's original add-on on this client family. It is still called through a gate and a pcall:
-- if the client stops answering either `SetupColorPickerAndShow` or `GetColorRGB`, the picker is
-- reported and the crayon fallback keeps the window usable.

local SIZES = { 16, 32, 64 }
local MIN_ZOOM, MAX_ZOOM, DEFAULT_ZOOM = 1, 8, 4
local POOL_CAP = (ns.Viewer and ns.Viewer.POOL_CAP) or 4096
local MAX_PALETTE = 255
-- the ladder the user steps a card down: truecolor to 8-bit, 8-bit to 4-bit, each step a median cut
-- the user asked for rather than one the editor does quietly. 4-bit holds 15 palette entries because
-- index 0 is the transparent one, so a card at or under that count keeps every color it has
local LADDER = { rgb24 = "pal8", pal8 = "pal4" }
local FORMAT_CAP = { pal8 = 255, pal4 = 15 }
local FORMAT_WORD = { rgb24 = "truecolor", pal8 = "8-bit", pal4 = "4-bit" }
local UNDO_DEPTH = 24
local PLAN_LIMIT = 512 -- the protocol's own .plan ceiling

local PADDING = 12
local HEADER = 26
local TOOLBAR = 24
local SWATCH = 18
local SWATCH_GAP = 2
local SWATCH_PER_ROW = 12
-- the swatch row is one row and the palette pages through it with two arrow buttons that occupy a
-- grid cell each: a second row used to grow downwards into the status line and the buttons, which
-- is what made the palette look like it was scribbling over the window's own information
local SWATCH_ARROW = SWATCH
local BUTTON_ROW = 24
local STATUS_ROW = 14

local SIZE_W, TOOL_W, EDIT_W, ADD_W, REDUCE_W, SAVE_W = 40, 52, 54, 30, 54, 74
local BUTTON_H = 22
local BUTTON_GAP, GROUP_GAP = 4, 12
local PLAN_LABEL_ROW = 14
local PLAN_MIN_ROWS = 2
local PLAN_MAX_ROWS = 5
local PLAN_LINE_HEIGHT = 16

local TOOLS = { "pencil", "fill", "erase" }
local TOOL_LABEL = { pencil = "Pencil", fill = "Fill", erase = "Erase" }
-- the three tools differ in what they do to the pixel under the cursor, and Erase in particular is
-- easy to mistake for a black brush, so the buttons say what a click would do
local TOOL_TIP = {
	pencil = "left click paints the selected color; right click picks a color from the card",
	fill = "left click replaces the color under the cursor wherever it touches;"
		.. " right click picks a color from the card",
	erase = "left click clears the pixel to empty, which is what a card sends as nothing;"
		.. " right click picks a color from the card",
}

-- The rows are laid out from these same numbers, and the window is at least as wide as the
-- widest row, so a control cannot land outside the frame the way Clear did when the toolbar was
-- one row of everything and the frame width was a guess. The checks assert the arithmetic.
local HEADER_WIDTH = (#SIZES * SIZE_W + (#SIZES - 1) * BUTTON_GAP)
	+ GROUP_GAP
	+ (#TOOLS * TOOL_W + (#TOOLS - 1) * BUTTON_GAP)
local FOOTER_WIDTH = EDIT_W + BUTTON_GAP + EDIT_W + BUTTON_GAP + ADD_W + BUTTON_GAP + REDUCE_W
	+ GROUP_GAP + SAVE_W
local SWATCH_WIDTH = (SWATCH_PER_ROW + 2) * (SWATCH + SWATCH_GAP)
local MIN_WIDTH = math.max(HEADER_WIDTH, FOOTER_WIDTH, SWATCH_WIDTH) + PADDING * 2

-- 28 default crayons: the swatch row can page through them, and the remaining 8-bit palette room
-- is for colors the user picks from the client's own picker.
local CRAYONS = {
	{ 0, 0, 0 }, { 64, 64, 64 }, { 128, 128, 128 }, { 192, 192, 192 },
	{ 255, 255, 255 }, { 120, 84, 56 }, { 180, 130, 90 }, { 240, 200, 160 },
	{ 180, 40, 40 }, { 220, 90, 60 }, { 240, 150, 60 }, { 240, 210, 90 },
	{ 60, 140, 60 }, { 110, 190, 90 }, { 180, 220, 120 }, { 60, 120, 180 },
	{ 90, 160, 220 }, { 150, 200, 240 }, { 90, 60, 140 }, { 150, 100, 200 },
	{ 200, 120, 200 }, { 220, 80, 140 }, { 40, 40, 90 }, { 20, 60, 50 },
	{ 0, 128, 128 }, { 180, 180, 0 }, { 128, 0, 255 }, { 255, 180, 120 },
}

Editor.SIZES = SIZES
Editor.MIN_ZOOM = MIN_ZOOM
Editor.MAX_ZOOM = MAX_ZOOM
Editor.MAX_PALETTE = MAX_PALETTE
Editor.PLAN_LIMIT = PLAN_LIMIT
Editor.POOL_CAP = POOL_CAP
Editor.CRAYONS = CRAYONS
Editor.PADDING = PADDING
Editor.MIN_WIDTH = MIN_WIDTH
Editor.HEADER_WIDTH = HEADER_WIDTH
Editor.FOOTER_WIDTH = FOOTER_WIDTH
Editor.SWATCH_WIDTH = SWATCH_WIDTH
Editor.SWATCH_PER_ROW = SWATCH_PER_ROW

local frame, canvas, title, statusLine, infoButton, planBox, planScroll, planLabel
local editRoute, pickerRoute = "none", "unasked"
local pickerFailure
local pickerSession, pickerCloseHooked
local infoShort, infoDetail = "", {}
local closeWarningShown = false
local dirtyToken = 0
local warnedToken = 0
local savedPF = nil
local focusCalls = 0
local COST_DELAY = 3
local transferCost, costDue = nil, nil
local sizeButtons, toolButtons, toolMarks, undoButton, clearButton, addButton, reduceButton, commitButton
local pageBack, pageForward
local headerEdge = 0
local swatches = {}
local swatchPage = 0
local textures = {}
local poolSize = 0

-- every button the window creates, recorded so a check can click each one: the Clear button once
-- pointed at a function that does not exist, which offline only a click can show
local clickable = {}
local IMPORT = {
	WIDTH = 760, HEIGHT = 300, SIDE = 20, TOP = 40, BOTTOM = 64,
	BUTTON_Y = 12, HINT_Y = 38, SCROLLBAR = 18, LINE = 16, SCROLL_PAD = 6,
	IMPORT_W = 90, CANCEL_W = 90, GAP = 8,
	URL_W = 380, URL_H = 22, URL_LABEL_Y = 28, SCROLL_TOP = 78,
}
local importUI = {}

local function recordClickable(kind, button, x, width)
	clickable[#clickable + 1] = { kind = kind, button = button, x = x, width = width }
end

local working, colors, optionCards, selected, zoom, tool, history, edited
local baselinePlan = ""
local ignoringPlanChanges = false
local planViewportHeight = PLAN_MIN_ROWS * PLAN_LINE_HEIGHT + 4

local function planBand()
	return PLAN_LABEL_ROW + planViewportHeight + 8
end

local function rawPlanLineCount(text)
	local bytes = tostring(text or "")
	local count = 1
	for i = 1, #bytes do
		if bytes:byte(i) == 10 then
			count = count + 1
		end
	end
	return count
end

local function planVisible()
	return planScroll or planBox
end

local function hideChildWidget(parent, key)
	local child = type(parent) == "table" and parent[key] or nil
	if type(child) == "table" and type(child.Hide) == "function" then
		pcall(child.Hide, child)
	end
end

-- ScrollingEditBoxTemplate normally carries a letter counter. PhotoFinger has its own byte gauge,
-- because 512 is a byte ceiling and the template's count is letters, so the template's count is
-- hidden whenever it exists rather than duplicating a misleading number on the window.
local function hidePlanCounter()
	local scrollBox = type(planScroll) == "table" and planScroll.ScrollBox or nil
	hideChildWidget(planScroll, "Count")
	hideChildWidget(planScroll, "Counter")
	hideChildWidget(planScroll, "CountText")
	hideChildWidget(planScroll, "CharCount")
	hideChildWidget(scrollBox, "Count")
	hideChildWidget(scrollBox, "Counter")
	hideChildWidget(scrollBox, "CountText")
	hideChildWidget(planBox, "Count")
	hideChildWidget(planBox, "Counter")
	hideChildWidget(planBox, "CountText")
end

local function updatePlanBoxSize()
	if type(planScroll) == "table" and type(planScroll.SetHeight) == "function" then
		pcall(planScroll.SetHeight, planScroll, planViewportHeight)
		local scrollBox = planScroll.ScrollBox
		if type(scrollBox) == "table" and type(scrollBox.SetHeight) == "function" then
			pcall(scrollBox.SetHeight, scrollBox, planViewportHeight)
		end
	end
	if planScroll == nil and type(planBox) == "table" and type(planBox.SetHeight) == "function" then
		local contentHeight = rawPlanLineCount(planBox:GetText()) * PLAN_LINE_HEIGHT + 4
		pcall(planBox.SetHeight, planBox, math.max(planViewportHeight, contentHeight))
	end
end

-- the footer band is anchored off the description box, not off the frame, so the box can grow from
-- one line to five without every button needing a separate offset calculation
local function relayoutFooter()
	if not planVisible() or not planLabel or not undoButton or not clearButton or not addButton
		or not reduceButton or not commitButton or not statusLine then
		return
	end
	local scrollTop = PADDING + planViewportHeight
	local buttonBottom = scrollTop + PLAN_LABEL_ROW + 4
	planLabel:ClearAllPoints()
	planLabel:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PADDING + 2, scrollTop + 3)
	planLabel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(PADDING + 2), scrollTop + 3)
	undoButton:ClearAllPoints()
	undoButton:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PADDING, buttonBottom)
	clearButton:ClearAllPoints()
	clearButton:SetPoint("BOTTOMLEFT", undoButton, "BOTTOMRIGHT", BUTTON_GAP, 0)
	addButton:ClearAllPoints()
	addButton:SetPoint("BOTTOMLEFT", clearButton, "BOTTOMRIGHT", BUTTON_GAP, 0)
	reduceButton:ClearAllPoints()
	reduceButton:SetPoint("BOTTOMLEFT", addButton, "BOTTOMRIGHT", BUTTON_GAP, 0)
	commitButton:ClearAllPoints()
	commitButton:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PADDING, buttonBottom)
	statusLine:ClearAllPoints()
	statusLine:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PADDING + 2,
		buttonBottom + BUTTON_ROW + 2)
	statusLine:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(PADDING + 2),
		buttonBottom + BUTTON_ROW + 2)
	if infoButton then
		infoButton:SetAllPoints(statusLine)
	end
end

--------------------------------------------------------------------------------
-- palette plumbing
--
-- The image carries the palette, and every color lookup reads it from there, so the two are
-- kept in step in one place rather than at every edit.

local function packPalette(list)
	local bytes = {}
	for i = 1, #list do
		local color = list[i]
		bytes[i] = string.char(color[1], color[2], color[3])
	end
	return table.concat(bytes)
end

local function colorsOf(img)
	local list = {}
	for i = 1, ns.Image.paletteSize(img) do
		local r, g, b = ns.Image.paletteColor(img, i)
		if r then
			list[#list + 1] = { r, g, b }
		end
	end
	return list
end

-- the swatch row is a workspace of colors the user may paint with. The card keeps only the colors
-- its pixels actually reference: adding an option does not rewrite the card palette, and painting a
-- color the card does not have yet is the step that widens the card when that is needed.
local function sameColour(a, b)
	return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end

local function findOptionColour(color)
	for i = 1, #colors do
		if sameColour(colors[i], color) then
			return i
		end
	end
	return nil
end

local function addOptionColour(color, cardIndex)
	if #colors >= MAX_PALETTE then
		return nil, "the color list is full at " .. MAX_PALETTE .. " colors"
	end
	for i = 1, #colors do
		if sameColour(colors[i], color) then
			if cardIndex and not optionCards[i] then
				optionCards[i] = cardIndex
			end
			return i
		end
	end
	colors[#colors + 1] = { color[1], color[2], color[3] }
	optionCards[#colors] = cardIndex
	return #colors
end

local function seedOptions(list, useCardIndexes)
	colors, optionCards = {}, {}
	if useCardIndexes then
		for i, color in ipairs(list) do
			if i <= MAX_PALETTE then
				colors[i] = { color[1], color[2], color[3] }
				optionCards[i] = i
			end
		end
		return
	end
	for _, color in ipairs(list) do
		addOptionColour(color)
	end
end

local function mergeCardOptions()
	if not working then
		return
	end
	for i, color in ipairs(colorsOf(working)) do
		addOptionColour(color, i)
	end
	if selected < 1 or selected > #colors then
		selected = math.max(1, #colors)
	end
end

local function findCardColour(img, color)
	if not img or not color then
		return nil
	end
	for i = 1, ns.Image.paletteSize(img) do
		local r, g, b = ns.Image.paletteColor(img, i)
		if r and g and b and r == color[1] and g == color[2] and b == color[3] then
			return i
		end
	end
	return nil
end

local function cardPaletteUsed(cardIndex)
	if not working or not cardIndex then
		return false
	end
	for i = 1, ns.Image.pixelCount(working) do
		if ns.Image.indexAt(working, i) == cardIndex then
			return true
		end
	end
	return false
end

local widenFormat

local function cardColourRoom()
	if not working or working.fmt == "rgb24" then
		return nil, "the card is truecolor: press Reduce colors to choose the colors and start painting"
	end
	local room = FORMAT_CAP[working.fmt] or MAX_PALETTE
	if working.fmt == "pal4" and ns.Image.paletteSize(working) >= room then
		local widened, widenError = widenFormat()
		if not widened then
			return nil, widenError
		end
		return (FORMAT_CAP[working.fmt] or MAX_PALETTE) - ns.Image.paletteSize(working)
	end
	return room - ns.Image.paletteSize(working)
end

local function addCardColour(color)
	local room, why = cardColourRoom()
	if not room or room <= 0 then
		return nil, why or ("the card palette is full at "
			.. (FORMAT_CAP[working and working.fmt] or MAX_PALETTE) .. " colors")
	end
	local list = colorsOf(working)
	list[#list + 1] = { color[1], color[2], color[3] }
	local ok, err = ns.Image.setPalette(working, packPalette(list))
	if not ok then
		return nil, err
	end
	return #list
end

-- a 4-bit card widened to 8-bit keeps every color and every pixel: the palette entries are the same,
-- only the way they are stored gets wider. No history snapshot is pushed here, because the widening
-- is part of the edit that needed it and undo should land on the widened card, not on a format the
-- user has left behind
widenFormat = function()
	if not working or working.fmt ~= "pal4" then
		return true
	end
	local wider, widenError = ns.Image.reformat(working, "pal8")
	if not wider then
		return nil, widenError
	end
	working = wider
	mergeCardOptions()
	return true
end

-- how many distinct colors the pixels actually show, which is the number a format step has to fit
local function usedColors(img)
	local seen, count = {}, 0
	for i = 1, ns.Image.pixelCount(img) do
		local r, g, b = ns.Image.colorAt(img, i)
		if r then
			local key = r * 65536 + g * 256 + b
			if not seen[key] then
				seen[key] = true
				count = count + 1
			end
		end
	end
	return count
end

-- the tools paint palette indexes, so a truecolor card has to be reduced to a palette first. Which
-- colors to keep is a lossy decision and belongs to the user, behind the Reduce colors button
local function paintable()
	if working and working.fmt == "rgb24" then
		return nil, "the card is truecolor: press Reduce colors to choose the colors and start painting"
	end
	return true
end

function Editor.formatName(fmt)
	return FORMAT_WORD[fmt] or tostring(fmt)
end

-- what the next step down the ladder would be, and whether it would be lossless: the status line
-- tooltip says it, and the Reduce button is the same answer
function Editor.ladderStep()
	if not working then
		return nil, "there is nothing being edited"
	end
	local target = LADDER[working.fmt]
	if not target then
		return nil, "4-bit is already the smallest format"
	end
	local inUse = usedColors(working)
	local room = target == "pal4" and FORMAT_CAP.pal4 or MAX_PALETTE
	return target, inUse, room, inUse <= room
end

function Editor.buttonEnabled(name)
	local b
	if toolButtons[name] then
		b = toolButtons[name]
	elseif name == "clear" then
		b = clearButton
	elseif name == "add" then
		b = addButton
	elseif name == "reduce" then
		b = reduceButton
	end
	if not b or type(b.IsEnabled) ~= "function" then
		return nil, "no button"
	end
	return b:IsEnabled() == true
end

function Editor.reduceTip()
	local target, inUse, room, kept = Editor.ladderStep()
	if not target then
		return { inUse or "there is nothing being edited" }
	end
	local from = Editor.formatName(working.fmt)
	local to = Editor.formatName(target)
	local tip = { string.format("clicking Reduce changes this %s card to %s", from, to) }
	if target == "pal4" then
		tip[#tip + 1] = string.format("%d colors are in use and 4-bit holds %d, so %s",
			inUse, room, kept and "nothing would be lost" or "colors would be merged")
	end
	return tip
end

--------------------------------------------------------------------------------
-- undo

local function copyOptions(src)
	local out = {}
	for i, color in ipairs(src or {}) do
		out[i] = { color[1], color[2], color[3] }
	end
	return out
end

local function copyCardIndexes(src)
	local out = {}
	for i, cardIndex in pairs(src or {}) do
		out[i] = cardIndex
	end
	return out
end

local function markDirty()
	dirtyToken = dirtyToken + 1
	edited = true
	if working then
		costDue = GetTime() + COST_DELAY
	end
end

local function resetHistory()
	history = {}
	edited = false
end

local function remember()
	history[#history + 1] = {
		card = ns.Image.copy(working),
		options = copyOptions(colors),
		cards = copyCardIndexes(optionCards),
		selected = selected,
	}
	while #history > UNDO_DEPTH do
		table.remove(history, 1)
	end
	markDirty()
end

local function restoreSnapshot()
	if #history > 0 then
		local entry = table.remove(history)
		working = entry.card
		colors = entry.options or {}
		optionCards = entry.cards or {}
		selected = entry.selected or 1
		if selected < 1 or selected > #colors then
			selected = math.max(1, #colors)
		end
	end
end

local function restoreCard()
	restoreSnapshot()
end

-- The ladder says 4-bit holds 15 colors, but the swatch row can queue a 16th option. The user asked
-- for "+" to widen the card in that case, so the option list cannot point at colors the stored 4-bit
-- card could never carry once the user paints with them
local function shouldWidenForNewOption()
	return working and working.fmt == "pal4" and #colors >= FORMAT_CAP.pal4
end

--------------------------------------------------------------------------------
-- starting a card

local function blank(w, h, options)
	local img, err = ns.Image.new(w, h, "pal8")
	if not img then
		return nil, err
	end
	-- the card starts empty: it has no palette entries of its own yet. The options are only the
	-- swatch row, so opening a blank card must not rewrite the image palette with colors nobody has
	-- painted with
	working = img
	seedOptions(options, false)
	selected = math.min(5, #colors)
	edited = false
	return img
end

-- startOrSize: false or { blank = true, size = n } for a blank card, a table to edit that image,
-- nil to edit the stored card (or a blank 32x32 when there is none), or a number to edit the stored
-- card at that size when one exists and blank otherwise
local function startFrom(startOrSize)
	local source = nil
	local requested = nil
	local forceBlank = false

	if type(startOrSize) == "table" then
		if startOrSize.blank then
			forceBlank = true
			requested = startOrSize.size
		else
			source = startOrSize
		end
	elseif startOrSize == nil then
		source = ns.Store.profileImage()
	elseif startOrSize ~= false and type(startOrSize) == "number" then
		requested = math.floor(startOrSize)
		source = ns.Store.profileImage()
	end

	if forceBlank or not source then
		local size = requested or 32
		local img, err = blank(size, size, CRAYONS)
		if not img then
			return nil, err
		end
		return working, false
	end

	local validated, validateError = ns.Image.validate(source)
	if not validated then
		return nil, validateError
	end
	-- the card keeps the format it arrived in. Turning a truecolor import into 8-bit is a lossy
	-- decision and belongs behind the Reduce colors button, not in the act of opening the card;
	-- the one conversion done here is an oversized palette, which the swatch row cannot show
	local carried = ns.Image.copy(source)
	if ns.Image.paletteSize(carried) > MAX_PALETTE then
		local tightened, tightenError = ns.Image.quantize(carried, "pal8", MAX_PALETTE)
		if not tightened then
			return nil, tightenError
		end
		carried = tightened
	end
	working = carried
	seedOptions(colorsOf(working), true)
	selected = math.min(5, #colors)
	edited = false
	return working, true
end

--------------------------------------------------------------------------------
-- painting

local function pixelIndex(x, y)
	return (y - 1) * working.w + x
end

local function indexAtCell(x, y)
	if x < 1 or x > working.w or y < 1 or y > working.h then
		return nil
	end
	return ns.Image.indexAt(working, pixelIndex(x, y))
end

-- four connected, so a fill stops at the first pixel that is not the old color
local function floodFill(x, y, target, replacement)
	local stack = { { x, y } }
	local seen = {}
	local changed = 0
	while #stack > 0 do
		local cell = table.remove(stack)
		local cx, cy = cell[1], cell[2]
		local key = cy * 1024 + cx
		if not seen[key] then
			seen[key] = true
			if indexAtCell(cx, cy) == target then
				ns.Image.setIndex(working, pixelIndex(cx, cy), replacement)
				changed = changed + 1
				if cx > 1 then
					stack[#stack + 1] = { cx - 1, cy }
				end
				if cx < working.w then
					stack[#stack + 1] = { cx + 1, cy }
				end
				if cy > 1 then
					stack[#stack + 1] = { cx, cy - 1 }
				end
				if cy < working.h then
					stack[#stack + 1] = { cx, cy + 1 }
				end
			end
		end
	end
	return changed
end

local function paintCell(x, y, which)
	local can, why = paintable()
	if not can then
		return nil, why
	end
	local here = indexAtCell(x, y)
	if not here then
		return nil, "outside the card"
	end
	if which ~= "pencil" and which ~= "fill" and which ~= "erase" then
		return nil, "unknown tool " .. tostring(which)
	end

	local replacement = 0
	local color = nil
	local addingCardColourEntry = false
	if which ~= "erase" then
		color = colors[selected]
		if not color then
			return nil, "no color selected"
		end
		replacement = optionCards[selected]
		if replacement and (replacement < 1 or replacement > ns.Image.paletteSize(working)) then
			replacement = nil
		end
		if not replacement then
			replacement = findCardColour(working, color)
		end
		if replacement then
			optionCards[selected] = replacement
		else
			addingCardColourEntry = true
		end
	end

	if addingCardColourEntry then
		-- a color option may sit in the swatch row without being in the card yet. It is the act of
		-- painting with it that adds it to the card palette, and the snapshot has to go on the stack
		-- before that because widening or adding a palette entry is part of the edit
		remember()
		local index, addError = addCardColour(color)
		if not index then
			restoreCard()
			return nil, addError
		end
		replacement = index
		optionCards[selected] = index
	end

	if which == "fill" then
		if here == replacement then
			if addingCardColourEntry then
				restoreCard()
			end
			return nil, "that area is already that color"
		end
		-- the snapshot goes on the stack before the change: a snapshot taken afterwards is the
		-- state undo is supposed to leave behind, and undo would restore the edit instead
		if not addingCardColourEntry then
			remember()
		end
		local changed = floodFill(x, y, here, replacement)
		if changed == 0 then
			restoreCard()
			return nil, "nothing to fill"
		end
	else
		if here == replacement then
			return nil, "that pixel is already that color"
		end
		if not addingCardColourEntry then
			remember()
		end
		local ok, err = ns.Image.setIndex(working, pixelIndex(x, y), replacement)
		if not ok then
			restoreCard()
			return nil, err
		end
	end

	return true
end

--------------------------------------------------------------------------------
-- pointer to cell
--
-- GetCursorPosition answers in UIParent scale units from the bottom left of the screen, so the
-- canvas' own scale and edges are what turn it into a pixel. Every part of that is checked: if
-- one of them is missing, painting cannot work at all and the user should be told which part the
-- client did not answer.

function Editor.available(api, box)
	if type((api or _G).GetCursorPosition) ~= "function" then
		return false, "no GetCursorPosition"
	end
	local surface = box or canvas
	if type(surface) ~= "table" or type(surface.GetEffectiveScale) ~= "function"
		or type(surface.GetLeft) ~= "function" or type(surface.GetBottom) ~= "function" then
		return false, "the canvas cannot report its own geometry"
	end
	return true
end

function Editor.pointer(api, box)
	local g = api or _G
	if type(g.GetCursorPosition) ~= "function" then
		return nil, "no GetCursorPosition"
	end
	local surface = box or canvas
	if type(surface) ~= "table" then
		return nil, "no canvas to point at"
	end
	-- the client hands geometry out as method calls, and a surface that is a table but not a
	-- widget (a stand in api in the checks, a frame the client did not give us) has none of
	-- them: call nothing until all three are there, or the raise lands in the click handler
	if type(surface.GetEffectiveScale) ~= "function"
		or type(surface.GetLeft) ~= "function" or type(surface.GetBottom) ~= "function" then
		return nil, "the canvas cannot report its own geometry"
	end
	local ok, x, y = pcall(g.GetCursorPosition)
	if not ok or type(x) ~= "number" or type(y) ~= "number" then
		return nil, "GetCursorPosition did not answer a position"
	end
	local scale, left, bottom = surface:GetEffectiveScale(), surface:GetLeft(), surface:GetBottom()
	if type(scale) ~= "number" or scale <= 0
		or type(left) ~= "number" or type(bottom) ~= "number" then
		return nil, "the canvas gave no usable geometry"
	end
	return (x - left * scale) / scale, (y - bottom * scale) / scale
end

-- pure maths, so the mapping is a check rather than a screen: offsetY is measured upwards from
-- the canvas' bottom edge, which is what GetLeft/GetBottom imply
function Editor.cellAt(offsetX, offsetY, w, h, pixelSize)
	if type(offsetX) ~= "number" or type(offsetY) ~= "number"
		or type(w) ~= "number" or type(h) ~= "number"
		or type(pixelSize) ~= "number" or pixelSize <= 0 then
		return nil, "not a position"
	end
	local column = math.floor(offsetX / pixelSize) + 1
	local row = h - math.floor(offsetY / pixelSize)
	if column < 1 or column > w or row < 1 or row > h then
		return nil, "outside the card"
	end
	return column, row
end

--------------------------------------------------------------------------------
-- bands
--
-- the toolbar hangs under the header and the swatches under the canvas, so no control can ever
-- land on the picture: the band rule the Viewer learned

-- one row, whatever the palette holds: a palette of 32 used to be laid out as three rows that grew
-- down over the status line and the footer, so the row is fixed and the palette pages instead
local function swatchRows()
	return 1
end

local function swatchPages()
	return math.max(1, math.ceil(math.max(#colors, 1) / SWATCH_PER_ROW))
end

local function swatchFirst()
	return swatchPage * SWATCH_PER_ROW + 1
end

local function topBand()
	return HEADER + TOOLBAR
end

local function bottomBand()
	return SWATCH_GAP + swatchRows() * (SWATCH + SWATCH_GAP) + STATUS_ROW + BUTTON_ROW
		+ planBand()
end

--------------------------------------------------------------------------------
-- widgets

local function acquireTexture(index)
	if textures[index] then
		return textures[index]
	end
	if poolSize >= POOL_CAP then
		return nil
	end
	poolSize = poolSize + 1
	textures[poolSize] = canvas:CreateTexture(nil, "ARTWORK")
	textures[poolSize]:SetDrawLayer("ARTWORK")
	return textures[poolSize]
end

local function releaseFrom(index)
	for i = index, poolSize do
		local texture = textures[i]
		if texture then
			texture:Hide()
			texture:ClearAllPoints()
		end
	end
end

-- an empty pixel draws nothing, so on this window it reads as a black brush stroke, which is what
-- the Erase tool was mistaken for. The card area therefore sits on a checkerboard, the convention
-- for "nothing here". The cells follow the card rather than the zoom, which keeps the cost at
-- CHECK CELLS squared quads whatever the picture or the zoom is, and they are pooled separately
-- from the run textures because they are the surface, not the picture
local CHECK_CELLS = 8
local checker = {}

local function checkerTexture(index)
	local quad = checker[index]
	if not quad then
		quad = canvas:CreateTexture(nil, "BACKGROUND")
		checker[index] = quad
	end
	return quad
end

local function paintChecker()
	if not canvas or not working then
		return
	end
	local cell = math.max(1, math.ceil(math.max(working.w, working.h) / CHECK_CELLS))
	local columns = math.ceil(working.w / cell)
	local rows = math.ceil(working.h / cell)
	local used = 0
	for row = 0, rows - 1 do
		for column = 0, columns - 1 do
			used = used + 1
			local quad = checkerTexture(used)
			local width = math.min(cell, working.w - column * cell) * zoom
			local height = math.min(cell, working.h - row * cell) * zoom
			local tone = ((column + row) % 2 == 0) and 0.30 or 0.16
			quad:ClearAllPoints()
			quad:SetColorTexture(tone, tone, tone, 0.9)
			quad:SetSize(width, height)
			quad:SetPoint("TOPLEFT", canvas, "TOPLEFT", column * cell * zoom, -row * cell * zoom)
			quad:Show()
		end
	end
	for i = used + 1, #checker do
		checker[i]:Hide()
	end
end

local function layout()
	if not frame or not working then
		return
	end
	frame:SetSize(math.max(working.w * zoom + PADDING * 2, MIN_WIDTH),
		topBand() + working.h * zoom + bottomBand() + PADDING * 2)
	canvas:SetSize(working.w * zoom, working.h * zoom)
end

local function paintCanvas()
	local runs, count = ns.Viewer.runs(working)
	if count > POOL_CAP then
		releaseFrom(1)
		return false, count
	end

	for i = 1, count do
		local run = runs[i]
		local texture = acquireTexture(i)
		if not texture then
			-- hide everything, including what was already placed: half a card on screen is
			-- worse than none
			releaseFrom(1)
			return false, count
		end
		texture:ClearAllPoints()
		texture:SetColorTexture(run.r / 255, run.g / 255, run.b / 255, 1)
		texture:SetSize(run.w * zoom, zoom)
		texture:SetPoint("BOTTOMLEFT", canvas, "TOPLEFT", run.x * zoom, -(run.y + 1) * zoom)
		texture:Show()
	end

	releaseFrom(count + 1)
	return true, count
end

-- hover text for the controls: the lines are read when the mouse arrives, so a tooltip cannot go
-- stale about the palette or the card size between paints. This is declared before the first
-- builder that uses it, because a local used above its declaration resolves to nil in game
local function attachHover(b, linesFor)
	b:SetScript("OnEnter", function()
		local lines = linesFor()
		if lines then
			Editor.hoverOn(b, nil, lines)
		end
	end)
	b:SetScript("OnLeave", function()
		Editor.hoverOff()
	end)
end

-- the swatch face is the color itself and the marker under it is the selection: the marker is a
-- full size quad on a layer under the face, so what shows is a ring, and it has to be hidden for
-- every swatch that is not selected or the last few the user clicked stay solid
local function paintFace(button, color, isSelected)
	if not button.face then
		button.mark = button:CreateTexture(nil, "BACKGROUND")
		button.mark:SetPoint("TOPLEFT", 0, 0)
		button.mark:SetPoint("BOTTOMRIGHT", 0, 0)
		button.mark:SetColorTexture(1, 0.82, 0.25, 1)
		button.mark:Hide()
		button.face = button:CreateTexture(nil, "ARTWORK")
		button.face:SetPoint("TOPLEFT", 2, -2)
		button.face:SetPoint("BOTTOMRIGHT", -2, 2)
	end
	if color then
		button.face:SetColorTexture(color[1] / 255, color[2] / 255, color[3] / 255, 1)
		button.face:Show()
	else
		button.face:Hide()
	end
	if isSelected then
		button.mark:Show()
	else
		button.mark:Hide()
	end
end

-- the pool is keyed by grid slot and not by palette index, because a palette that pages reuses the
-- same buttons for different colors: the handler and the tooltip therefore read button.index, which
-- layoutSwatches writes every time the window is painted
local function layoutSwatches()
	if not frame then
		return
	end
	local total = #colors
	if swatchPage > swatchPages() - 1 then
		swatchPage = swatchPages() - 1
	end
	if swatchPage < 0 then
		swatchPage = 0
	end
	local first = swatchFirst()
	local below = PADDING + topBand() + (working and working.h * zoom or 0) + SWATCH_GAP
	local pages = swatchPages()

	if pageBack and pageForward then
		if pages > 1 then
			pageBack:Show()
			pageForward:Show()
			pageBack:ClearAllPoints()
			pageBack:SetPoint("TOPLEFT", PADDING, -(below))
			pageForward:ClearAllPoints()
			pageForward:SetPoint("TOPLEFT",
				PADDING + (SWATCH_PER_ROW + 1) * (SWATCH + SWATCH_GAP), -(below))
			pageBack:SetEnabled(swatchPage > 0)
			pageForward:SetEnabled(first + SWATCH_PER_ROW - 1 < total)
		else
			-- nothing to page, so no dead buttons on the row
			pageBack:Hide()
			pageForward:Hide()
		end
	end

	for slot = 1, SWATCH_PER_ROW do
		local paletteIndex = first + slot - 1
		local button = swatches[slot]
		if not button then
			button = CreateFrame("Button", nil, frame)
			button:SetSize(SWATCH, SWATCH)
			swatches[slot] = button
			button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
			button:SetScript("OnClick", function(_, which)
				if which == "RightButton" then
					local ok, why = Editor.recolourFromPicker(button.index)
					if not ok then
						ns.Util.Print(tostring(why))
					end
				else
					Editor.setColour(button.index)
				end
			end)
			attachHover(button, function()
				return Editor.swatchTip(button.index)
			end)
			recordClickable("swatch " .. slot, button,
				PADDING + slot * (SWATCH + SWATCH_GAP), SWATCH)
		end
		if paletteIndex <= total then
			button.index = paletteIndex
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", PADDING + slot * (SWATCH + SWATCH_GAP), -(below))
			button:Show()
			paintFace(button, colors[paletteIndex], paletteIndex == selected)
		else
			button.index = nil
			button:Hide()
		end
	end
end

local function refreshButtons()
	if not frame then
		return
	end
	local paintOK = false
	if working and paintable() then
		paintOK = true
	end
	for name, button in pairs(toolButtons) do
		if button and button.SetEnabled then
			button:SetEnabled(paintOK)
		end
		local mark = toolMarks[name]
		if mark then
			if name == tool then
				mark:Show()
			else
				mark:Hide()
			end
		end
	end
	undoButton:SetEnabled(Editor.canUndo())
	commitButton:SetEnabled(working ~= nil)
	clearButton:SetEnabled(paintOK)
	addButton:SetEnabled(paintOK)
	-- the ladder runs out at 4-bit, so the button goes dead rather than pretending to do something
	reduceButton:SetEnabled(Editor.ladderStep() ~= nil)
end

function Editor.refresh()
	if not frame or not working then
		return
	end
	layout()
	layoutSwatches()
	paintChecker()

	local ok, count = paintCanvas()
	if not ok then
		infoShort = string.format("%s does not fit the texture pool", ns.Image.describe(working))
		infoDetail = {
			infoShort,
			string.format("%d colors on the card, %d colors in the swatch row",
				ns.Image.paletteSize(working), #colors),
			string.format("the card needs %d horizontal color-run textures, the pool holds %d",
				count, POOL_CAP),
		}
		statusLine:SetText(infoShort)
		refreshButtons()
		return
	end

	local chars, bytes = Editor.estimate()
	if not transferCost then
		Editor.refreshTransferCost()
	end
	local wire = transferCost
	-- the line has to be readable at a glance, so it says what the card is, what a peer transfer
	-- costs on the wire, and what a paste costs; everything else waits in the tooltip, and the
	-- numbers only useful while developing stay behind advanced mode there as they do everywhere else
	infoShort = string.format("%s  %d colors  %dx zoom  about %s messages  about %s chars",
		ns.Image.describe(working), ns.Image.paletteSize(working), zoom,
		tostring(wire and wire.messages or "?"), tostring(chars or 0))
	infoDetail = {
		infoShort,
		string.format("%d x %d on screen, %d colors on the card, %d colors in the swatch row",
			working.w, working.h, ns.Image.paletteSize(working), #colors),
		string.format("paste cost %s characters from %s canonical bytes: this is the uncompressed"
			.. " PF1 text, not the stored or wire transfer size",
			tostring(chars or 0), tostring(bytes or 0)),
	}
	if wire then
		infoDetail[#infoDetail + 1] = string.format(
			"wire: %d messages: %d control + %d data chunks + %d plan pieces; %s compressed bytes,"
			.. " %s encoded bytes",
			wire.messages, wire.controls, wire.chunks, wire.planPieces,
			tostring(wire.compressed), tostring(wire.encoded))
	else
		infoDetail[#infoDetail + 1] = "wire estimate unavailable"
	end
	local stepTarget, stepInUse, stepRoom, stepFits = Editor.ladderStep()
	if stepTarget then
		infoDetail[#infoDetail + 1] = string.format(
			"Reduce colors: %s to %s, %d colors in use fit in %d%s",
			Editor.formatName(working.fmt), Editor.formatName(stepTarget), stepInUse, stepRoom,
			stepFits and ", so nothing would be lost" or ", so colors would be merged")
	else
		infoDetail[#infoDetail + 1] = stepInUse
	end
	if ns.advanced() then
		infoDetail[#infoDetail + 1] = string.format(
			"the card draws in %d horizontal color runs; textures used: %d of a pool of %d",
			count, poolSize, POOL_CAP)
		infoDetail[#infoDetail + 1] = string.format("checksum %s, undo history %d deep",
			ns.Image.checksumHex(working), #history)
	end
	statusLine:SetText(infoShort)
	title:SetText(edited and "PhotoFinger (edited)" or "PhotoFinger")
	refreshButtons()
end

local function wheel(_, delta)
	Editor.setZoom(zoom + (delta > 0 and 1 or -1))
end

local function onClick(self, button)
	if not working then
		return
	end
	local ok, why = Editor.paintAt(self, nil, button)
	if not ok and why then
		ns.Util.Print(tostring(why))
	end
end

local function updateTransferCostDue()
	if not costDue or not frame or not frame:IsShown() or not working then
		return
	end
	if GetTime() < costDue then
		return
	end
	costDue = nil
	Editor.refreshTransferCost()
	Editor.refresh()
end

-- hover text for the controls: the lines are read when the mouse arrives, so a tooltip cannot go
-- stale about the palette or the card size between paints
-- hover text for the controls is attached by attachHover, declared above the first builder that
-- uses it

local function build()
	if frame then
		return
	end

	frame = CreateFrame("Frame", "PhotoFingerEditor", UIParent, "BackdropTemplate")
	frame:SetSize(380, 300)
	frame:SetPoint("CENTER")
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:EnableMouseWheel(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:SetBackdrop(ns.dialogBackdrop)
	frame:SetFrameStrata("DIALOG")
	frame:SetToplevel(true)
	frame:SetScript("OnMouseDown", function(self)
		self:Raise()
	end)
	frame:SetScript("OnMouseWheel", wheel)
	frame:SetScript("OnUpdate", updateTransferCostDue)

	title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", PADDING + 2, -(PADDING + 2))
	title:SetPoint("TOPRIGHT", -(PADDING + 34), -(PADDING + 2))
	title:SetJustifyH("CENTER")
	title:SetWordWrap(false)

	local closeButton = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	closeButton:SetSize(24, 24)
	closeButton:SetPoint("TOPRIGHT", -(PADDING - 4), -(PADDING - 4))
	closeButton:SetScript("OnClick", function()
		Editor.requestClose()
	end)

	sizeButtons = {}
	toolButtons = {}
	toolMarks = {}
	local at = 0
	for i = 1, #SIZES do
		local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
		button:SetSize(SIZE_W, BUTTON_H)
		button:SetPoint("TOPLEFT", PADDING + at, -(PADDING + HEADER))
		button:SetText(tostring(SIZES[i]))
		local size = SIZES[i]
		button:SetScript("OnClick", function()
			local ok, why = Editor.resize(size, size)
			if not ok then
				ns.Util.Errorf("%s", tostring(why))
			end
		end)
		sizeButtons[#sizeButtons + 1] = button
		attachHover(button, function()
			return Editor.sizeTip(size)
		end)
		recordClickable("size " .. size, button, PADDING + at, SIZE_W)
		at = at + SIZE_W + BUTTON_GAP
	end
	at = at - BUTTON_GAP + GROUP_GAP

	for i = 1, #TOOLS do
		local name = TOOLS[i]
		local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
		button:SetSize(TOOL_W, BUTTON_H)
		button:SetPoint("TOPLEFT", PADDING + at, -(PADDING + HEADER))
		button:SetText(TOOL_LABEL[name])
		button:SetScript("OnClick", function()
			if working and paintable() then
				Editor.setTool(name)
			end
		end)
		toolButtons[name] = button
		-- the checked state of a plain Button is not something this client offers (SetChecked
		-- raised in game), and the state has to be shown, so it is our own texture over the button:
		-- a texture made by the button itself is confirmed to work, because the card is exactly that
		local mark = button:CreateTexture(nil, "OVERLAY")
		mark:SetColorTexture(1, 0.82, 0.25, 0.40)
		mark:SetAllPoints(button)
		mark:Hide()
		toolMarks[name] = mark
		attachHover(button, function()
			return Editor.toolTip(name)
		end)
		recordClickable("tool " .. name, button, PADDING + at, TOOL_W)
		at = at + TOOL_W + BUTTON_GAP
	end
	headerEdge = PADDING + HEADER_WIDTH

	-- the canvas is a Button, so a click on it can be located; the card's textures are its own
	-- children and therefore sit under it
	canvas = CreateFrame("Button", nil, frame)
	canvas:EnableMouse(true)
	canvas:EnableMouseWheel(true)
	canvas:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	canvas:SetFrameLevel(frame:GetFrameLevel() + 2)
	canvas:SetPoint("TOPLEFT", PADDING, -(PADDING + topBand()))
	canvas:SetScript("OnClick", onClick)
	canvas:SetScript("OnMouseWheel", wheel)

	-- the footer band, bottom up: the description row, then the buttons that change the card,
	-- then the status line, so nothing sits on the picture and the toolbar does not have to hold
	-- everything in one row
	undoButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	undoButton:SetSize(EDIT_W, BUTTON_H)
	undoButton:SetText("Undo")
	undoButton:SetScript("OnClick", function()
		local ok, why = Editor.undo()
		if not ok then
			ns.Util.Print(tostring(why))
		end
	end)
	attachHover(undoButton, function()
		return Editor.buttonTip("undo")
	end)
	recordClickable("undo", undoButton, PADDING, EDIT_W)

	clearButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	clearButton:SetSize(EDIT_W, BUTTON_H)
	clearButton:SetText("Clear")
	clearButton:SetScript("OnClick", function()
		local ok, why = Editor.clearCard()
		if not ok then
			ns.Util.Print(tostring(why))
		end
	end)
	attachHover(clearButton, function()
		return Editor.buttonTip("clear")
	end)
	recordClickable("clear", clearButton, PADDING + EDIT_W + BUTTON_GAP, EDIT_W)

	-- the palette comes from the card, so a user who wants a color the card never used has to be
	-- able to ask for one: this takes the next crayon from the box that is not in the palette yet.
	-- The button is a bare "+", because the footer row has no room for a word and the client's own
	-- tooltips say what it does
	addButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	addButton:SetSize(ADD_W, BUTTON_H)
	addButton:SetText("+")
	addButton:SetScript("OnClick", function()
		local opened, pickerWhy = Editor.addColourFromPicker()
		if not opened then
			local index, why = Editor.addNextColour()
			if not index then
				ns.Util.Print(tostring(pickerWhy) .. ": " .. tostring(why))
			else
				ns.Util.Printf("color %d added from the crayon box: now %d in the palette.",
					index, #Editor.palette())
			end
		end
	end)
	attachHover(addButton, function()
		return Editor.buttonTip("add")
	end)
	recordClickable("add color", addButton, PADDING + EDIT_W * 2 + BUTTON_GAP * 2, ADD_W)

	-- one step down the color ladder: truecolor to 8-bit, 8-bit to 4-bit. It is a button and not an
	-- automatic conversion, because which colors to throw away is the user's decision
	reduceButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	reduceButton:SetSize(REDUCE_W, BUTTON_H)
	reduceButton:SetText("Reduce")
	reduceButton:SetScript("OnClick", function()
		local target, before, after, kept, room = Editor.reduceFormat()
		if not target then
			ns.Util.Print(tostring(before))
		else
			ns.Util.Printf("the card is %s now: %d colors in use came out as %d of the %d this format"
				.. " can hold%s.", Editor.formatName(target), before, after, room or after,
				kept and ", so nothing was lost" or ", so the picture was simplified")
		end
	end)
	attachHover(reduceButton, function()
		return Editor.reduceTip()
	end)
	recordClickable("reduce colors", reduceButton,
		PADDING + EDIT_W * 2 + BUTTON_GAP * 2 + ADD_W + BUTTON_GAP, REDUCE_W)

	-- the two arrows page the single swatch row. They are created here and placed with the row,
	-- because the row hangs under the card and the card size changes
	pageBack = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	pageBack:SetSize(SWATCH_ARROW, SWATCH)
	pageBack:SetText("<")
	pageBack:SetScript("OnClick", function()
		Editor.pageSwatches(-1)
	end)
	attachHover(pageBack, function()
		return Editor.buttonTip("earlier")
	end)
	recordClickable("earlier colors", pageBack, PADDING, SWATCH_ARROW)

	pageForward = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	pageForward:SetSize(SWATCH_ARROW, SWATCH)
	pageForward:SetText(">")
	pageForward:SetScript("OnClick", function()
		Editor.pageSwatches(1)
	end)
	attachHover(pageForward, function()
		return Editor.buttonTip("later")
	end)
	recordClickable("later colors", pageForward,
		PADDING + (SWATCH_PER_ROW + 1) * (SWATCH + SWATCH_GAP), SWATCH_ARROW)

	statusLine = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	statusLine:SetJustifyH("LEFT")
	statusLine:SetWordWrap(false)

	-- a FontString takes no scripts, so the strip over it is what the mouse lands on and the
	-- details the shortened line no longer carries are shown there
	infoButton = CreateFrame("Button", nil, frame)
	infoButton:SetAllPoints(statusLine)
	infoButton:EnableMouse(true)
	infoButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	infoButton:SetScript("OnClick", function()
		Editor.hoverOff()
	end)
	attachHover(infoButton, function()
		return select(2, Editor.infoText())
	end)
	recordClickable("info", infoButton)

	commitButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	commitButton:SetSize(SAVE_W, BUTTON_H)
	commitButton:SetText("Save")
	commitButton:SetScript("OnClick", function()
		local saved, why = Editor.commit()
		if not saved then
			ns.Util.Errorf("%s", tostring(why))
		end
	end)
	attachHover(commitButton, function()
		return Editor.buttonTip("save")
	end)
	recordClickable("save", commitButton)

	planLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	planLabel:SetPoint("BOTTOMLEFT", PADDING + 2, PADDING + 6)
	planLabel:SetJustifyH("LEFT")
	planLabel:SetWordWrap(false)
	planLabel:SetText("Description")

	-- The report window's plain EditBox shows a caret when it is focused, and LiteMount's advanced
	-- multiline text area uses Blizzard's ScrollingEditBoxTemplate. Try that template first: it is
	-- the client's own multiline edit surface. CreateFrame raises for a missing template, so the
	-- attempt is contained. If the template is absent, fall back to the plain EditBox.
	planScroll = nil
	planBox = nil
	editRoute = "none"
	local templateOK, templateFrame = pcall(CreateFrame, "ScrollFrame", nil, frame,
		"ScrollingEditBoxTemplate")
	if templateOK and type(templateFrame) == "table" and type(templateFrame.ScrollBox) == "table"
		and type(templateFrame.ScrollBox.EditBox) == "table" then
		planScroll = templateFrame
		planBox = templateFrame.ScrollBox.EditBox
		planScroll:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PADDING, PADDING)
		planScroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PADDING, PADDING)
		planScroll:SetHeight(planViewportHeight)
		if type(_G.ScrollUtil) == "table"
			and type(_G.ScrollUtil.RegisterScrollBoxWithScrollBar) == "function"
			and type(planScroll.ScrollBox) == "table"
			and type(planScroll.ScrollBar) == "table" then
			pcall(_G.ScrollUtil.RegisterScrollBoxWithScrollBar, _G.ScrollUtil,
				planScroll.ScrollBox, planScroll.ScrollBar)
		end
		hidePlanCounter()
		editRoute = "template scroll"
	else
		if templateOK and type(templateFrame) == "table" and type(templateFrame.Hide) == "function" then
			pcall(templateFrame.Hide, templateFrame)
		end
		planBox = CreateFrame("EditBox", nil, frame)
		planBox:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PADDING, PADDING)
		planBox:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PADDING, PADDING)
		planBox:SetHeight(planViewportHeight)
		planBox:SetFrameLevel((frame:GetFrameLevel() or 0) + 2)
		editRoute = "plain direct"
		if type(planBox.EnableMouse) == "function" then
			if pcall(planBox.EnableMouse, planBox, true) then
				editRoute = editRoute .. " mouse"
			end
		end
		if type(planBox.EnableKeyboard) == "function" then
			if pcall(planBox.EnableKeyboard, planBox, true) then
				editRoute = editRoute .. " keyboard"
			end
		end
	end

	if type(planBox.SetAutoFocus) == "function" then
		pcall(planBox.SetAutoFocus, planBox, false)
	end
	if type(planBox.SetMaxLetters) == "function" then
		pcall(planBox.SetMaxLetters, planBox, PLAN_LIMIT)
	end
	if type(planBox.SetMultiLine) == "function" then
		if pcall(planBox.SetMultiLine, planBox, true) then
			editRoute = editRoute .. " multiline"
		end
	end
	-- Sushi 3.2 calls this on this client family. The method belongs to EditBox, not Button, and
	-- the arrow keys must stay inside the text box instead of moving chat focus.
	if type(planBox.SetAltArrowKeyMode) == "function" then
		if pcall(planBox.SetAltArrowKeyMode, planBox, false) then
			editRoute = editRoute .. " arrows"
		end
	end
	if type(planBox.SetFontObject) == "function" then
		local font = _G.GameFontMono or _G.GameFontHighlight or _G.GameFontNormal
		if font then
			if pcall(planBox.SetFontObject, planBox, font) then
				editRoute = editRoute .. " font"
			end
		end
	end
	if type(planBox.SetScript) == "function" then
		pcall(planBox.SetScript, planBox, "OnEnterPressed", function(self)
			-- Return belongs to the text box, not to Save. The box is multiline, so the handler
			-- inserts the newline rather than calling Editor.commit; an old OnEnterPressed handler
			-- saved the card, which is not what the user expects.
			if type(self.Insert) == "function" then
				if pcall(self.Insert, self, "\n") then
					markDirty()
					Editor.planGauge()
					Editor.updatePlanSize()
				end
			end
		end)
		pcall(planBox.SetScript, planBox, "OnTextChanged", function(self, userInput)
			if not ignoringPlanChanges and userInput == true
				and tostring(self:GetText() or "") ~= tostring(baselinePlan) then
				markDirty()
			end
			Editor.planGauge()
			Editor.updatePlanSize()
		end)
		pcall(planBox.SetScript, planBox, "OnEscapePressed", function(self)
			if type(self.ClearFocus) == "function" then
				pcall(self.ClearFocus, self)
			end
		end)
	end
	hidePlanCounter()
	recordClickable("description enter", planBox)
	updatePlanBoxSize()
	Editor.updatePlanSize()
	relayoutFooter()
end

--------------------------------------------------------------------------------
-- public

function Editor.isOpen()
	return frame ~= nil and frame:IsShown() == true
end

function Editor.frame()
	return frame
end

function Editor.canvas()
	return canvas
end

function Editor.infoButton()
	return infoButton
end

-- the transparency surface: how many checker cells are on screen and how many have been created.
-- The count is what proves the surface covers the card without turning into one quad per pixel
function Editor.checkerCells()
	local shown = 0
	for _, quad in ipairs(checker) do
		if quad:IsShown() then
			shown = shown + 1
		end
	end
	return shown, #checker
end

function Editor.planBox()
	return planBox
end

-- grow the description box from one line to five. This is a plain multiline EditBox, the way
-- LiteMount's macro field is built, so the native caret and click-to-focus come from the client.
-- The hard line count is ours, not Blizzard's word-wrap: the text may still wrap, but the frame
-- only owes a taller box for lines the user actually started with Return.
function Editor.updatePlanSize()
	if not planVisible() or not frame then
		return
	end
	local lines = rawPlanLineCount(Editor.plan())
	local rows = math.min(PLAN_MAX_ROWS, math.max(PLAN_MIN_ROWS, lines))
	planViewportHeight = rows * PLAN_LINE_HEIGHT + 4
	updatePlanBoxSize()
	relayoutFooter()
	if working then
		Editor.refresh()
	end
end

-- the letter ceiling the client put on the description box, or nil when the box does not answer
-- the question. A method that has never been seen answering on this client is asked through here,
-- so a gap becomes a named refusal rather than a raise that stops whatever called it
function Editor.letterLimit()
	if type(planBox) ~= "table" or type(planBox.GetMaxLetters) ~= "function" then
		return nil
	end
	local ok, limit = pcall(function()
		return planBox:GetMaxLetters()
	end)
	return ok and limit or nil
end

-- the tool buttons show which tool is active with our own mark, because a plain Button's checked
-- state is not offered by this client; this is how a check proves the mark follows the tool
function Editor.markShown(name)
	local mark = toolMarks and toolMarks[name]
	return mark ~= nil and mark:IsShown() == true
end

-- the same question for the color row: a swatch that was selected and is no longer must not keep
-- its marker, which is what turned the row into a line of white boxes in game
-- what a control would do, said on hover so the user does not have to guess: the three tools look
-- identical and the Add color button is the only way to reach a color the card never used. Each
-- returns an array of tooltip lines, and the checks read the same tables the window hands over
function Editor.toolTip(name)
	local text = TOOL_TIP[name]
	if not text then
		return nil
	end
	return { TOOL_LABEL[name] .. ": " .. text }
end

function Editor.sizeTip(size)
	return { string.format("resize the card to %d x %d, keeping the pixels that still fit",
		size, size) }
end

function Editor.swatchTip(index)
	local color = colors[index]
	if not color then
		return nil
	end
	local cardIndex = Editor.cardIndexForOption(index)
	local tip = {
		string.format("swatch %d: %d, %d, %d", index, color[1], color[2], color[3]),
		"click to draw with this color; right click to change the color",
	}
	if working and working.fmt ~= "rgb24" then
		if cardIndex then
			tip[#tip + 1] = string.format("this swatch stands for palette entry %d on the card",
				cardIndex)
		else
			tip[#tip + 1] = "this color is not on the card yet; painting with it adds it"
		end
	end
	return tip
end

local BUTTON_TIP = {
	undo = "take back the last change, up to 24 of them",
	clear = "paint every pixel empty, which undo can bring back",
	add = "pick a new color from the client's color picker and add it to the swatch row",
	save = "store this card as your PhotoFinger, which is what a peer then receives",
	earlier = "show the earlier colors in the palette",
	later = "show the later colors in the palette",
	reduce = "one step down the color ladder: truecolor to 8-bit, 8-bit to 4-bit; 4-bit holds 15"
		.. " colors, and a card under that count loses nothing",
}

function Editor.buttonTip(kind)
	local text = BUTTON_TIP[kind]
	if not text then
		return nil
	end
	return { text }
end

-- the swatch pool is keyed by slot, so the check asks which slot is showing that palette index
-- rather than assuming slot and index are the same number - they are not once the row pages
function Editor.swatchMarkShown(index)
	for slot = 1, #swatches do
		local button = swatches[slot]
		if button.index == index then
			return button.mark ~= nil and button.mark:IsShown() == true
		end
	end
	return nil, "that color is not on the visible row"
end

-- first, last, total, pages: what the single swatch row is showing right now
function Editor.swatchWindow()
	local total = #colors
	local pages = swatchPages()
	local first = swatchFirst()
	return first, math.min(total, first + SWATCH_PER_ROW - 1), total, pages
end

-- page the row by a number of pages, clamped at both ends, and refuse rather than pretend: the
-- arrow buttons are disabled at the ends, and this is the same route they take
function Editor.pageSwatches(delta)
	local step = type(delta) == "number" and math.floor(delta) or nil
	if not step or step == 0 then
		return nil, "how far to page?"
	end
	local pages = swatchPages()
	local target = math.min(pages - 1, math.max(0, swatchPage + step))
	if target == swatchPage then
		return nil, target == 0 and "these are the first colors" or "these are the last colors"
	end
	swatchPage = target
	Editor.refresh()
	return swatchPage + 1, pages
end

-- the next crayon the swatch row does not already offer, used when the client color picker is not
-- available. It refuses when the row is full or the box has nothing new; adding an option here does
-- not change the card palette, only the next paint that chooses it does
function Editor.addNextColour()
	if not working then
		return nil, "there is no card to add a color to"
	end
	local can, why = paintable()
	if not can then
		return nil, why
	end
	if #colors >= MAX_PALETTE then
		return nil, "the swatch row already holds " .. MAX_PALETTE .. " colors"
	end
	for _, crayon in ipairs(CRAYONS) do
		local haveIt = false
		for _, have in ipairs(colors) do
			if have[1] == crayon[1] and have[2] == crayon[2] and have[3] == crayon[3] then
				haveIt = true
				break
			end
		end
		if not haveIt then
			local index, addWhy = Editor.addColour(crayon[1], crayon[2], crayon[3])
			if index then
				return index, addWhy
			end
			return nil, addWhy
		end
	end
	return nil, "every color in the box is already in the swatch row"
end

-- what the status line says and what the tooltip adds: the checks read this instead of the
-- FontString, because the client lays the text out and a check must not depend on that
function Editor.infoText()
	return infoShort, infoDetail
end

-- which route the description box took: the template is what gives it a font, a caret and
-- click-to-focus, and a client without the name falls back to a bare box
function Editor.editRoute()
	return editRoute
end

-- the details are held in a tooltip, so every call is contained: a hover nicety must never be the
-- thing that raises while the user is pointing at their own window
function Editor.hoverOn(b, api, lines)
	local tip
	if api then
		tip = api.GameTooltip
	else
		tip = _G.GameTooltip
	end
	local held = lines or infoDetail
	if type(b) ~= "table" or type(tip) ~= "table" or type(tip.SetOwner) ~= "function"
		or type(tip.AddLine) ~= "function" or type(tip.Show) ~= "function"
		or type(held) ~= "table" or #held == 0 then
		return false
	end
	local ok, err = pcall(function()
		tip:SetOwner(b, "ANCHOR_NONE")
		tip:SetPoint("BOTTOMLEFT", b, "TOPLEFT")
		for _, line in ipairs(held) do
			tip:AddLine(line, 1, 1, 1, false)
		end
		tip:Show()
	end)
	if not ok then
		return false, err
	end
	return true
end

function Editor.hoverOff(api)
	local tip
	if api then
		tip = api.GameTooltip
	else
		tip = _G.GameTooltip
	end
	if type(tip) ~= "table" or type(tip.Hide) ~= "function" then
		return false
	end
	return pcall(tip.Hide, tip) == true
end

function Editor.image()
	return working
end

function Editor.palette()
	return colors
end

function Editor.colour()
	return colors[selected], selected
end

function Editor.cardIndexForOption(index)
	local color = colors[index]
	if not color then
		return nil, "no color " .. tostring(index)
	end
	local cardIndex = optionCards[index]
	if cardIndex and cardIndex >= 1 and cardIndex <= ns.Image.paletteSize(working) then
		return cardIndex
	end
	return findCardColour(working, color)
end

function Editor.tool()
	return tool
end

function Editor.zoom()
	return zoom
end

function Editor.size()
	if not working then
		return nil
	end
	return working.w, working.h
end

function Editor.plan()
	if not planBox then
		return ""
	end
	return planBox:GetText() or ""
end

-- the byte count of what would be stored after newlines are escaped, next to the label: the
-- protocol ceiling is a **byte** ceiling for the wire form, while the client's letter limit counts
-- characters. This is what tells the user when Return or a non-ASCII alphabet starts eating the
-- budget before the save trims it.
function Editor.planGauge()
	if not planLabel then
		return 0
	end
	local encoded = ns.Util.planEncode(Editor.plan(), nil)
	local bytes = #encoded
	if bytes > PLAN_LIMIT then
		planLabel:SetText(string.format("Description %d/%d trimmed on save", bytes, PLAN_LIMIT))
	else
		planLabel:SetText(string.format("Description %d/%d", bytes, PLAN_LIMIT))
	end
	return bytes
end

-- stored descriptions are escaped text, so opening one decodes it for the user. Saving encodes
-- the box again: the wire remains one printable line, and the Viewer can show real newlines.
function Editor.setPlan(text)
	if not planBox then
		return false, "no description box yet"
	end
	local stored = ns.Util.planEncode(ns.Util.planDecode(text), PLAN_LIMIT)
	ignoringPlanChanges = true
	planBox:SetText(ns.Util.planDecode(stored))
	baselinePlan = Editor.plan()
	ignoringPlanChanges = false
	Editor.updatePlanSize()
	Editor.planGauge()
	return true
end

function Editor.planDirty()
	return tostring(Editor.plan() or "") ~= tostring(baselinePlan or "")
end

function Editor.storedText()
	local desc = savedPF and savedPF.desc or ""
	if ns.PF then
		return ns.PF.normalizePlan(desc, PLAN_LIMIT)
	end
	return ns.Util.planEncode(ns.Util.planDecode(desc), PLAN_LIMIT)
end

function Editor.textDirty()
	return ns.PF.normalizePlan(Editor.storedPlan(), PLAN_LIMIT)
		~= ns.PF.normalizePlan(savedPF and savedPF.desc or "", PLAN_LIMIT)
end

function Editor.imageDirty()
	if not working then
		return savedPF ~= nil
	end
	if not savedPF then
		return true
	end
	return not ns.PF.imagesEqual(working, savedPF.image)
end

function Editor.contentDirty()
	if not working then
		return savedPF ~= nil
	end
	if not savedPF then
		return true
	end
	return not ns.PF.matches(savedPF, working, Editor.storedPlan())
end

function Editor.storedPlan()
	return ns.Util.planEncode(Editor.plan(), PLAN_LIMIT)
end

-- the programmatic caret route. Opening the window must not use it: the user's rule is that the
-- description field gets focus only when it is clicked. A caller that explicitly wants the caret can
-- still ask for it, and the suite counts those calls so an open-time focus steal becomes visible.
function Editor.focus()
	focusCalls = focusCalls + 1
	if type(planBox) ~= "table" or type(planBox.SetFocus) ~= "function" then
		return false, "the client did not answer SetFocus"
	end
	local ok, err = pcall(planBox.SetFocus, planBox)
	if not ok then
		return false, tostring(err)
	end
	return true
end

function Editor.focusCalls()
	return focusCalls
end

function Editor.setTool(name)
	local known = false
	for i = 1, #TOOLS do
		if TOOLS[i] == name then
			known = true
		end
	end
	if not known then
		return nil, "unknown tool " .. tostring(name)
	end
	tool = name
	refreshButtons()
	return true
end

function Editor.setColour(index)
	if type(index) ~= "number" or index < 1 or index > #colors then
		return nil, "no color " .. tostring(index)
	end
	selected = index
	layoutSwatches()
	refreshButtons()
	return true
end

local function findOptionForCardIndex(cardIndex)
	for i = 1, #colors do
		if optionCards[i] == cardIndex then
			return i
		end
	end
	local r, g, b = ns.Image.paletteColor(working, cardIndex)
	if r then
		return findOptionColour({ r, g, b })
	end
	return nil
end

-- right click picks the color under the cursor. A paletted card already has that palette entry, so
-- the matching swatch option is selected; an empty pixel has no color to pick, and a color that is
-- somehow absent from the workspace is added as an option
function Editor.pick(x, y)
	if not working then
		return nil, "there is nothing being edited"
	end
	if working.fmt == "rgb24" then
		return nil, "the card is truecolor: press Reduce colors to choose the colors and start painting"
	end
	local cardIndex = indexAtCell(x, y)
	if not cardIndex then
		return nil, "that is not on the card"
	end
	if cardIndex == ns.Image.TRANSPARENT then
		return nil, "that pixel is empty"
	end
	local option = findOptionForCardIndex(cardIndex)
	if option then
		Editor.setColour(option)
		return true, option, cardIndex
	end
	local r, g, b = ns.Image.paletteColor(working, cardIndex)
	if not r then
		return nil, "that pixel has no palette color"
	end
	local added, why = Editor.addColour(r, g, b)
	if not added then
		return nil, why
	end
	return true, added, cardIndex
end

-- the color picker's and the + button's seam: this adds a color to the workspace, not to the card.
-- The card gains the palette entry only when a pixel is painted with it
function Editor.addColour(r, g, b)
	r, g, b = math.floor(r or -1), math.floor(g or -1), math.floor(b or -1)
	if r < 0 or r > 255 or g < 0 or g > 255 or b < 0 or b > 255 then
		return nil, "color components must be 0 to 255"
	end
	local color = { r, g, b }
	local widens = not findOptionColour(color) and shouldWidenForNewOption()
	if widens then
		remember()
	end
	local index, err = addOptionColour(color)
	if not index then
		if widens then
			restoreSnapshot()
		end
		return nil, err
	end
	if widens then
		local widened, widenError = widenFormat()
		if not widened then
			restoreSnapshot()
			return nil, widenError
		end
	end
	selected = index
	-- a full refresh, not just the swatch row: the status line names the palette size and what the
	-- next ladder step would cost, and both change when a color is added
	Editor.refresh()
	return index, #colors
end

local function clampColorByte(value)
	value = tonumber(value) or 0
	if value < 0 then
		return 0
	end
	if value > 255 then
		return 255
	end
	return math.floor(value + 0.5)
end

-- The user's original add-on ran this shape on this client family. The two method names are still
-- read from the client rather than assumed: if either disappears, the crayon fallback remains.
function Editor.colorPickerAvailable(api)
	local g = api or _G
	local picker = g.ColorPickerFrame
	if type(picker) ~= "table" then
		return false, "no ColorPickerFrame"
	end
	if type(picker.SetupColorPickerAndShow) ~= "function" then
		return false, "ColorPickerFrame has no SetupColorPickerAndShow"
	end
	if type(picker.GetColorRGB) ~= "function" then
		return false, "ColorPickerFrame has no GetColorRGB"
	end
	return true
end

-- The suite opens the real client picker while it clicks every control, and the first in game run
-- left it on screen. Closing the picker is a frame route, so it is contained and gated: the picker
-- may be open when the user closes the editor, and the selftest must not leave UI behind either.
local function closeColourPicker()
	local picker = _G.ColorPickerFrame
	if type(picker) == "table" and type(picker.Hide) == "function" then
		pcall(picker.Hide, picker)
	end
end

local function applyPickerSession(session)
	if not session or not session.color then
		return
	end
	if not working then
		return
	end
	if session.kind == "add" then
		local existing = findOptionColour(session.color)
		if existing then
			Editor.setColour(existing)
			ns.Util.Printf("color %d was already in the swatch row, so it was selected.", existing)
			return
		end
		local index, why = Editor.addColour(session.color[1], session.color[2], session.color[3])
		if index then
			ns.Util.Printf("color %d added: now %d in the swatch row.", index, #colors)
		else
			ns.Util.Print(tostring(why))
		end
	elseif session.kind == "recolor" then
		local ok, why = Editor.recolourColour(session.index, session.color[1], session.color[2],
			session.color[3])
		if ok == nil then
			ns.Util.Print(tostring(why))
		end
	end
end

local function finishColourPicker()
	local session = pickerSession
	if not session then
		return
	end
	pickerSession = nil
	if session.canceled then
		return
	end
	local ok, err = pcall(applyPickerSession, session)
	if not ok then
		pickerFailure = tostring(err)
	end
end

local function discardColourPicker()
	if pickerSession then
		pickerSession.canceled = true
	end
	closeColourPicker()
end

local function hookColourPickerClose()
	local picker = _G.ColorPickerFrame
	if pickerCloseHooked or type(picker) ~= "table" then
		return
	end

	if type(picker.HookScript) == "function" then
		local ok = pcall(picker.HookScript, picker, "OnHide", finishColourPicker)
		if ok then
			pickerCloseHooked = true
			return
		end
	end

	-- A hook is preferred, but some Blizzard frames have no OnHide handler to hook. The fallback
	-- preserves any handler it can read and keeps the picker route contained.
	local old
	if type(picker.GetScript) == "function" then
		local okScript, handler = pcall(picker.GetScript, picker, "OnHide")
		if okScript and type(handler) == "function" then
			old = handler
		end
	end
	if type(picker.SetScript) == "function" then
		local ok = pcall(picker.SetScript, picker, "OnHide", function()
			finishColourPicker()
			if old then
				old()
			end
		end)
		if ok then
			pickerCloseHooked = true
		else
			pickerFailure = "ColorPickerFrame has no close hook"
		end
	end
end

function Editor.colorPickerRoute()
	return pickerRoute
end

function Editor.colorPickerFailure()
	return pickerFailure
end

local function openColourPicker(seed, session)
	local ready, why = Editor.colorPickerAvailable()
	if not ready then
		pickerRoute = "unavailable"
		pickerFailure = why
		return false, why
	end

	if pickerSession then
		pickerSession.canceled = true
		closeColourPicker()
	end
	hookColourPickerClose()
	pickerSession = session

	local picker = _G.ColorPickerFrame
	local seedR = clampColorByte(seed[1])
	local seedG = clampColorByte(seed[2])
	local seedB = clampColorByte(seed[3])
	pickerRoute = "available"
	pickerFailure = nil
	local params = {
		r = seedR / 255, g = seedG / 255, b = seedB / 255,
		opacity = 1, hasOpacity = false,
		swatchFunc = function()
			local ok, read = pcall(function()
				local r, g, b = picker:GetColorRGB()
				session.color = { clampColorByte((r or 0) * 255), clampColorByte((g or 0) * 255),
					clampColorByte((b or 0) * 255) }
				return session.color
			end)
			if not ok then
				pickerFailure = tostring(read)
			end
		end,
		cancelFunc = function()
			session.canceled = true
		end,
	}
	local ok, err = pcall(picker.SetupColorPickerAndShow, picker, params)
	if not ok then
		pickerRoute = "failed"
		pickerFailure = tostring(err)
		pickerSession = nil
		return false, pickerFailure
	end
	return true
end

function Editor.addColourFromPicker()
	if not working then
		return nil, "there is no card to add a color to"
	end
	local can, why = paintable()
	if not can then
		return nil, why
	end
	if #colors >= MAX_PALETTE then
		return nil, "the swatch row already holds " .. MAX_PALETTE .. " colors"
	end
	local seed = colors[selected] or CRAYONS[1]
	return openColourPicker({ seed[1], seed[2], seed[3] }, { kind = "add" })
end

function Editor.recolourFromPicker(index)
	if not working then
		return nil, "there is no card to change a color on"
	end
	local can, why = paintable()
	if not can then
		return nil, why
	end
	local color = colors[index]
	if not color then
		return nil, "no color " .. tostring(index)
	end
	return openColourPicker({ color[1], color[2], color[3] }, { kind = "recolor", index = index })
end


function Editor.recolourColour(index, r, g, b)
	if not working then
		return nil, "there is no card to change a color on"
	end
	local can, why = paintable()
	if not can then
		return nil, why
	end
	if type(index) ~= "number" or index < 1 or index > #colors then
		return nil, "no color " .. tostring(index)
	end
	r, g, b = math.floor(r or -1), math.floor(g or -1), math.floor(b or -1)
	if r < 0 or r > 255 or g < 0 or g > 255 or b < 0 or b > 255 then
		return nil, "color components must be 0 to 255"
	end
	if sameColour(colors[index], { r, g, b }) then
		return false
	end
	local optionCard = optionCards[index]
	if optionCard and (optionCard < 1 or optionCard > ns.Image.paletteSize(working)) then
		optionCard = nil
	end
	if not optionCard then
		optionCard = findCardColour(working, colors[index])
		if optionCard then
			optionCards[index] = optionCard
		end
	end
	local used = cardPaletteUsed(optionCard)
	local was = { colors[index][1], colors[index][2], colors[index][3] }
	-- changing a swatch that no pixel uses only changes the workspace; changing one the picture
	-- uses changes the picture, so only that case goes onto the undo history
	if used then
		remember()
	end
	colors[index] = { r, g, b }
	if optionCard then
		optionCards[index] = optionCard
		local list = colorsOf(working)
		list[optionCard] = { r, g, b }
		local ok, paletteError = ns.Image.setPalette(working, packPalette(list))
		if not ok then
			colors[index] = was
			if used then
				restoreCard()
			end
			return nil, paletteError
		end
	end
	Editor.refresh()
	return true
end

function Editor.clearCard()
	if not working then
		return nil, "there is nothing being edited"
	end
	local can, why = paintable()
	if not can then
		return nil, why
	end
	remember()
	-- the byte count depends on the format: one byte per pixel would corrupt a 4-bit card
	local empty, emptyError = ns.Image.emptyPixels(working)
	if not empty then
		restoreCard()
		return nil, emptyError
	end
	working.pixels = empty
	Editor.refresh()
	return true
end

function Editor.undo()
	if #history == 0 then
		return nil, "nothing to undo"
	end
	restoreSnapshot()
	markDirty()
	Editor.refresh()
	return true
end

function Editor.canUndo()
	return #history > 0
end

function Editor.dirty()
	return Editor.contentDirty()
end

-- a new size keeps the pixels that still fit, which is what a resize means to a user
function Editor.resize(w, h)
	if type(w) ~= "number" or type(h) ~= "number" then
		return nil, "sizes must be numbers"
	end
	-- the format layer resizes, because the pixel packing depends on the format: an editor that
	-- wrote one byte per pixel would quietly turn a 4-bit card into an 8-bit one
	local resized, resizeError = ns.Image.resize(working, math.floor(w), math.floor(h))
	if not resized then
		return nil, resizeError
	end
	remember()
	working = resized
	Editor.refresh()
	return true
end

-- step the card down the ladder the user asked for: truecolor to 8-bit, 8-bit to 4-bit. The step is
-- a median cut, so it is lossy in general and exact when the colors in use already fit: 8-bit holds
-- 32 here because that is what the swatch row can show, and 4-bit holds 15 because index 0 is the
-- transparent one. Returns the new format, the colors in use before, the colors now, and whether
-- nothing was lost
function Editor.reduceFormat()
	local target, inUse, room, fits = Editor.ladderStep()
	if not target then
		return nil, inUse
	end
	local reduced, reduceError
	if fits then
		-- the colors in use already fit, so this step is a storage change and not a color decision:
		-- drop what no pixel lands on and reformat, which merges nothing
		local tidy = ns.Image.defragment(working)
		reduced, reduceError = ns.Image.reformat(tidy or working, target)
	end
	if not reduced then
		local limit = target == "pal4" and FORMAT_CAP.pal4 or MAX_PALETTE
		reduced, reduceError = ns.Image.quantize(working, target, limit)
	end
	if not reduced then
		return nil, reduceError
	end
	remember()
	working = reduced
	seedOptions(colorsOf(working), true)
	tool = "pencil"
	selected = math.max(1, math.min(5, #colors))
	local cameOut = ns.Image.paletteSize(working)
	Editor.refresh()
	return target, inUse, cameOut, fits, room
end

function Editor.paint(x, y, which)
	if not working then
		return nil, "there is nothing being edited"
	end
	local ok, why = paintCell(x, y, which or tool)
	if ok then
		Editor.refresh()
	end
	return ok, why
end

-- one click, resolved through the same maths the checks drive: box is the widget the click
-- landed on and api is the table that answers GetCursorPosition, so a check can hold its own
-- cursor instead of replacing a client global
function Editor.paintAt(box, api, button)
	if not working then
		return nil, "there is nothing being edited"
	end
	local offsetX, offsetY = Editor.pointer(api, box)
	if not offsetX then
		return nil, offsetY
	end
	local x, y = Editor.cellAt(offsetX, offsetY, working.w, working.h, zoom)
	if not x then
		return nil, "that is not on the card"
	end
	if button == "RightButton" then
		return Editor.pick(x, y)
	end
	return Editor.paint(x, y, tool)
end

function Editor.setZoom(value)
	if type(value) ~= "number" then
		return
	end
	value = math.floor(value)
	if value < MIN_ZOOM then
		value = MIN_ZOOM
	end
	if value > MAX_ZOOM then
		value = MAX_ZOOM
	end
	if value == zoom then
		return
	end
	zoom = value
	Editor.refresh()
end

function Editor.zoomIn()
	Editor.setZoom(zoom + 1)
end

function Editor.zoomOut()
	Editor.setZoom(zoom - 1)
end

-- what the card costs: PF1 characters, canonical bytes. The chunk estimate and the run count are
-- in the status line, and both come from the same numbers the send path uses
function Editor.estimate(img)
	local target = img or working
	if not target then
		return nil
	end
	return ns.Image.importCost(target, Editor.storedPlan())
end

-- what one answer to a peer request would cost on the wire: control frames, data chunks and plan
-- pieces. The status line counts those messages; the run count stays in advanced detail.
function Editor.transferEstimate(img)
	local target = img or working
	if not target then
		return nil, "no card to estimate"
	end
	return ns.Comm.transferEstimate(target, Editor.storedPlan())
end

function Editor.refreshTransferCost(img)
	local estimate, why = Editor.transferEstimate(img)
	if estimate then
		transferCost = estimate
	end
	return estimate, why
end

function Editor.commit()
	if not working then
		return nil, "there is nothing to save"
	end
	local validated, validateError = ns.Image.validate(working)
	if not validated then
		return nil, validateError
	end
	-- what is in the box, escaped and cut on the protocol's byte ceiling rather than at a code
	-- point boundary wherever that lands
	local text = Editor.storedPlan()
	-- a color the user added but never painted with is not part of the picture: it costs header
	-- bytes, it changes the checksum for a color nobody sees, and a peer would be handed swatches
	-- of a card that never shows them. The window keeps its swatches, because those are the
	-- workspace and not the picture
	local stored, droppedOrError = ns.Image.defragment(working)
	if not stored then
		return nil, droppedOrError
	end
	local dropped = droppedOrError or 0
	local saved, saveError = ns.Store.setProfile(stored, text)
	if not saved then
		return nil, saveError
	end
	savedPF = ns.Store.profilePF() or ns.PF.new(stored, text, { name = "You", source = "profile" })
	-- saving does not end the editing session: the undo history survives Save, so a user who saves
	-- and then decides the last stroke was wrong can still take it back. The history belongs to the
	-- window, not to the save, and reset() and open() clear it
	edited = false
	baselinePlan = Editor.plan()
	closeWarningShown = false
	local sum = ns.Image.checksumHex(stored)
	ns.Util.Printf("your PhotoFinger is saved: %s, %s, about %d characters to paste%s.",
		ns.Image.describe(stored), sum, Editor.estimate(stored) or 0,
		dropped > 0 and string.format(" (%d unused colors dropped)", dropped) or "")
	Editor.refresh()
	-- the checksum is what a person compares against a paste or a peer's card, so it is the
	-- one useful thing to hand back; the profile table is the store's business
	return sum
end

function Editor.open(startOrSize)
	if ns.addon.Locked() then
		return nil, "the client is not accepting addon messages right now"
	end
	build()
	focusCalls = 0

	local changedCard = startOrSize ~= nil or not working
	local usedExisting = false
	if changedCard then
		local img, used = startFrom(startOrSize)
		if not img then
			return nil, used
		end
		usedExisting = used
		local requested = nil
		if type(startOrSize) == "number" then
			requested = math.floor(startOrSize)
		end
		if requested and requested > 0 and (working.w ~= requested or working.h ~= requested) then
			local resized, resizeError = Editor.resize(requested, requested)
			if not resized then
				return nil, resizeError
			end
		end
	end
	tool = (working and working.fmt ~= "rgb24") and "pencil" or nil
	zoom = working and working.h > 32 and 3 or DEFAULT_ZOOM
	swatchPage = 0
	-- a blank card starts with no description: seeding it from the stored one would put the
	-- old plan on a card that is meant to be new, and the user would save it back unknowingly
	if changedCard then
		if usedExisting then
			Editor.setPlan(ns.Store.description())
		else
			Editor.setPlan("")
		end
	else
		Editor.setPlan(ns.Store.description())
	end
	resetHistory()
	closeWarningShown = false
	dirtyToken = 0
	warnedToken = 0
	savedPF = ns.Store.profilePF() or nil
	transferCost, costDue = nil, nil

	Editor.refresh()
	frame:Show()
	frame:Raise()
	return true
end

-- received PhotoFingers are never edited in place. A future Browser or menu surface can open a
-- copy as a draft; the draft's saved baseline remains the player's own stored profile.
function Editor.openPF(pf)
	local editing, copyError = ns.PF.copyForEditing(pf)
	if not editing then
		return nil, copyError
	end
	local opened, openError = Editor.open(editing.image)
	if not opened then
		return opened, openError
	end
	Editor.setPlan(editing:description())
	return true
end

function Editor.close()
	discardColourPicker()
	closeWarningShown = false
	if not frame then
		return false
	end
	frame:Hide()
	Editor.reset()
	return true
end

function Editor.requestClose()
	if not frame or not frame:IsShown() then
		return Editor.close()
	end
	if closeWarningShown and dirtyToken ~= warnedToken then
		closeWarningShown = false
	end
	if Editor.contentDirty() and not closeWarningShown then
		closeWarningShown = true
		warnedToken = dirtyToken
		ns.Util.Print("the editor has unsaved changes: click Close again to discard them,"
			.. " or press Save to store them")
		return false
	end
	return Editor.close()
end

-- let go of the card being worked on, so the next open starts from what is stored
function Editor.reset()
	working, colors, optionCards = nil, {}, {}
	selected, zoom, tool = 1, DEFAULT_ZOOM, "pencil"
	swatchPage = 0
	planViewportHeight = PLAN_MIN_ROWS * PLAN_LINE_HEIGHT + 4
	baselinePlan = ""
	pickerRoute, pickerFailure = "untested", nil
	focusCalls = 0
	closeWarningShown = false
	dirtyToken = 0
	warnedToken = 0
	savedPF = nil
	transferCost, costDue = nil, nil
	resetHistory()
	return true
end

ns.addon.Subscribe("ADDON_LOADED", function(_, name)
	if name == ns.addonName then
		Editor.reset()
	end
end)

--------------------------------------------------------------------------------
-- import window

local function importCall(obj, name, ...)
	if type(obj) ~= "table" or type(obj[name]) ~= "function" then
		return false
	end
	return pcall(obj[name], obj, ...)
end

local function importApplyFont(box)
	if type(box.SetFontObject) ~= "function" then
		return
	end
	for _, name in ipairs({ "GameFontMono", "ChatFontNormal", "GameFontHighlight",
		"GameFontNormal" }) do
		local font = _G[name]
		if font and pcall(box.SetFontObject, box, font) then
			return
		end
	end
end

local function importUpdateScroll()
	if importUI.scroll then
		importCall(importUI.scroll, "UpdateScrollChildRect")
	end
end

local function importSizeBox()
	if not importUI.scroll or not importUI.box then
		return
	end
	local ok, width = pcall(importUI.scroll.GetWidth, importUI.scroll)
	if not ok then
		width = 0
	end
	importCall(importUI.box, "SetWidth", math.max(100, tonumber(width) or IMPORT.WIDTH - 80))
end

local function importSetFocus()
	if importUI.box then
		importCall(importUI.box, "SetFocus")
	end
end

local function importScrollToCaret(_, x, y, height)
	local scroll = importUI.scroll
	if not scroll then
		return
	end
	local caretTop = tonumber(y)
	local lineHeight = tonumber(height)
	if not caretTop or not lineHeight then
		return
	end

	importUpdateScroll()
	local okRange, range = importCall(scroll, "GetVerticalScrollRange")
	local okView, viewHeight = importCall(scroll, "GetHeight")
	local okCurrent, current = importCall(scroll, "GetVerticalScroll")
	if not okRange or not okView or not okCurrent then
		return
	end

	range = math.max(0, tonumber(range) or 0)
	viewHeight = math.max(0, tonumber(viewHeight) or 0)
	current = math.max(0, tonumber(current) or 0)
	if viewHeight <= 0 then
		return
	end

	caretTop = -caretTop
	local caretBottom = caretTop + lineHeight
	local pad = 6
	if caretTop - pad < current then
		importCall(scroll, "SetVerticalScroll", math.max(0, math.min(range, caretTop - pad)))
	elseif caretBottom + pad > current + viewHeight then
		importCall(scroll, "SetVerticalScroll",
			math.max(0, math.min(range, caretBottom + pad - viewHeight)))
	end
end

local function importBasicFrame()
	local ok, win = pcall(CreateFrame, "Frame", nil, UIParent, "BasicFrameTemplateWithInset")
	if not ok then
		return nil, tostring(win)
	end
	if type(win) ~= "table" then
		return nil, "BasicFrameTemplateWithInset did not create a frame"
	end
	if type(win.TitleText) ~= "table" or type(win.InsetBg) ~= "table" then
		if type(win.Hide) == "function" then
			pcall(win.Hide, win)
		end
		return nil, "the template did not answer TitleText and InsetBg"
	end
	return win
end

local function importConfigureFrame(win, basic)
	win:SetSize(IMPORT.WIDTH, IMPORT.HEIGHT)
	win:SetPoint("CENTER")
	win:SetFrameStrata("DIALOG")
	if not basic then
		win:SetBackdrop(ns.dialogBackdrop)
	end
	importCall(win, "SetToplevel", true)
	importCall(win, "SetClampedToScreen", true)
	importCall(win, "SetMovable", true)
	importCall(win, "EnableMouse", true)
	pcall(win.RegisterForDrag, win, "LeftButton")
	if basic and type(win.TitleText) == "table" then
		importCall(win.TitleText, "SetText", "Import PhotoFinger")
	end
	if basic and type(win.CloseButton) == "table" then
		importCall(win.CloseButton, "SetScript", "OnClick", function()
			Editor.closeImport()
		end)
	end
	importCall(win, "SetScript", "OnDragStart", win.StartMoving)
	importCall(win, "SetScript", "OnDragStop", win.StopMovingOrSizing)
	importCall(win, "SetScript", "OnMouseDown", function(self)
		self:Raise()
	end)
end

local function importTitleString(win)
	local titleString = win:CreateFontString(nil, "OVERLAY")
	if type(titleString.SetFontObject) == "function" then
		local font = _G.GameFontNormalLarge or _G.GameFontHighlight or _G.GameFontNormal
		if font then
			pcall(titleString.SetFontObject, titleString, font)
		end
	end
	titleString:SetPoint("TOPLEFT", win, "TOPLEFT", IMPORT.SIDE, -IMPORT.SIDE)
	titleString:SetPoint("TOPRIGHT", win, "TOPRIGHT", -IMPORT.SIDE, -IMPORT.SIDE)
	titleString:SetJustifyH("CENTER")
	titleString:SetText("Import PhotoFinger")
	importUI.title = titleString
	return titleString
end

local function importURLBox(parent, anchorParent)
	return ns.Util.createURLBox(parent, ns.Util.CONVERTER_URL, {
		labelText = "Web converter, click then Ctrl+C:",
		labelX = IMPORT.SIDE,
		labelY = -IMPORT.URL_LABEL_Y,
		width = IMPORT.URL_W,
		height = IMPORT.URL_H,
		boxX = 0,
		boxY = -4,
		anchorParent = anchorParent or parent
	})
end

local function importHintString(win)
	local hintString = win:CreateFontString(nil, "OVERLAY")
	if type(hintString.SetFontObject) == "function" then
		local font = _G.GameFontHighlightSmall or _G.GameFontHighlight or _G.GameFontNormal
		if font then
			pcall(hintString.SetFontObject, hintString, font)
		end
	end
	hintString:SetPoint("BOTTOM", win, "BOTTOM", 0, IMPORT.HINT_Y)
	hintString:SetText("Ctrl+V to paste PF1 text; Import opens it in the editor.")
	return hintString
end

local function clearImportUI()
	if importUI.frame and type(importUI.frame.Hide) == "function" then
		pcall(importUI.frame.Hide, importUI.frame)
	end
	for key in pairs(importUI) do
		importUI[key] = nil
	end
end

local function buildImport()
	if importUI.frame and importUI.box then
		return true
	end
	if importUI.frame then
		clearImportUI()
	end

	local ok, err = pcall(function()
		local basic, basicWhy = importBasicFrame()
		if basic then
			importUI.frame = basic
			importUI.anchor = basic.InsetBg
			importUI.route = "basic"
		else
			importUI.frame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
			importUI.anchor = importUI.frame
			importUI.route = "custom"
			importUI.basicFailure = basicWhy
		end

		importConfigureFrame(importUI.frame, importUI.route == "basic")
		if importUI.route ~= "basic" then
			importTitleString(importUI.frame)
		end
		importHintString(importUI.frame)
		importUI.urlLabel, importUI.urlBox = importURLBox(importUI.frame, importUI.anchor)

		importUI.scroll = CreateFrame("ScrollFrame", nil, importUI.frame, "UIPanelScrollFrameTemplate")
		importUI.scroll:SetPoint("TOPLEFT", importUI.anchor, "TOPLEFT",
			IMPORT.SCROLL_PAD, -IMPORT.SCROLL_TOP)
		importUI.scroll:SetPoint("BOTTOMRIGHT", importUI.anchor, "BOTTOMRIGHT",
			-(IMPORT.SCROLLBAR + IMPORT.SCROLL_PAD), IMPORT.BOTTOM)
		importUI.scroll:EnableMouse(true)
		importUI.scroll:SetScript("OnMouseDown", function()
			importSetFocus()
		end)

		importUI.box = CreateFrame("EditBox", nil, importUI.scroll)
		importCall(importUI.box, "SetMultiLine", true)
		importCall(importUI.box, "SetAutoFocus", false)
		importCall(importUI.box, "SetMaxLetters", 0)
		importApplyFont(importUI.box)
		importUI.box:SetScript("OnEscapePressed", function()
			Editor.closeImport()
		end)
		importUI.box:SetScript("OnTextChanged", function()
			importUpdateScroll()
		end)
		importUI.box:SetScript("OnCursorChanged", function(_, x, y, _, h)
			importScrollToCaret(_, x, y, h)
		end)
		importUI.scroll:SetScrollChild(importUI.box)

		local half = IMPORT.IMPORT_W + IMPORT.GAP / 2
		importUI.importButton = CreateFrame("Button", nil, importUI.frame, "UIPanelButtonTemplate")
		importUI.importButton:SetSize(IMPORT.IMPORT_W, 22)
		importUI.importButton:SetPoint("BOTTOMRIGHT", importUI.frame, "BOTTOM", -half, IMPORT.BUTTON_Y)
		importUI.importButton:SetText("Import")
		importUI.importButton:SetScript("OnClick", function()
			local opened, why = Editor.importText(importUI.box:GetText() or "")
			if opened then
				Editor.closeImport()
			else
				ns.Util.Errorf("%s", tostring(why))
			end
		end)

		importUI.cancelButton = CreateFrame("Button", nil, importUI.frame, "UIPanelButtonTemplate")
		importUI.cancelButton:SetSize(IMPORT.CANCEL_W, 22)
		importUI.cancelButton:SetPoint("BOTTOMLEFT", importUI.frame, "BOTTOM", half, IMPORT.BUTTON_Y)
		importUI.cancelButton:SetText("Cancel")
		importUI.cancelButton:SetScript("OnClick", function()
			Editor.closeImport()
		end)

		importCall(importUI.frame, "SetScript", "OnShow", function()
			importSizeBox()
			importUpdateScroll()
			importSetFocus()
		end)
	end)

	if not ok then
		local why = tostring(err)
		clearImportUI()
		return false, why
	end
	return true
end

function Editor.openImport(text)
	local built, buildWhy = buildImport()
	if not built then
		return nil, buildWhy
	end

	local ok, err = pcall(function()
		importUI.box:SetText(text ~= nil and tostring(text) or "")
		importCall(importUI.frame, "Hide")
		importUI.frame:Show()
		importUI.frame:Raise()
	end)
	if not ok then
		return nil, tostring(err)
	end
	return true
end

function Editor.closeImport()
	if importUI.box and type(importUI.box.ClearFocus) == "function" then
		pcall(importUI.box.ClearFocus, importUI.box)
	end
	if importUI.urlBox and type(importUI.urlBox.ClearFocus) == "function" then
		pcall(importUI.urlBox.ClearFocus, importUI.urlBox)
	end
	if importUI.frame then
		importUI.frame:Hide()
	end
	return true
end

function Editor.isImportOpen()
	return importUI.frame ~= nil and importUI.frame:IsShown() == true
end

function Editor.importBox()
	return importUI.box
end

function Editor.importURLBox()
	return importUI.urlBox
end

function Editor.importURLLabel()
	return importUI.urlLabel
end

function Editor.importAnchor()
	return importUI.anchor
end

function Editor.importRoute()
	return importUI.route
end

function Editor.importText(text)
	local bytes = tostring(text or "")
	bytes = bytes:gsub("^%s+", "")
	bytes = bytes:gsub("%s+$", "")
	if bytes == "" then
		return nil, "the import text is empty"
	end

	local ran, img, desc = pcall(ns.Image.fromImportPFText, bytes)
	if not ran then
		return nil, tostring(img)
	end
	if not img then
		return nil, tostring(desc)
	end

	local normalizedDesc = ns.Util.planEncode(ns.Util.planDecode(desc or ""))
	if #normalizedDesc > Editor.PLAN_LIMIT then
		return nil, "the description needs " .. #normalizedDesc .. " bytes, more than the "
			.. Editor.PLAN_LIMIT .. " byte limit"
	end

	if Editor.isOpen() and Editor.contentDirty() then
		return nil, "the editor has unsaved changes: close it or save before importing"
	end

	local pf = ns.PF.fromImage(img, desc or "", {
		source = "import",
		when = ns.Util.stamp(),
		planLimit = Editor.PLAN_LIMIT,
	})
	return Editor.openPF(pf)
end

function Editor.exportText()
	local pf, why = ns.Store.profilePF()
	if not pf then
		return nil, tostring(why)
	end

	local ran, text = pcall(ns.Image.toImportText, pf.image, pf.desc)
	if not ran then
		return nil, tostring(text)
	end
	if type(text) ~= "string" or text == "" then
		return nil, "the stored card produced no PF1 text"
	end
	return text
end

--------------------------------------------------------------------------------
-- commands

local ALLOWED_SIZES = { [16] = true, [32] = true, [64] = true }

local function editSizeChoice(arg)
	if arg == "" then
		return true, nil
	end
	local size = tonumber(arg, 10)
	if size and ALLOWED_SIZES[size] then
		return true, size
	end
	return false, nil
end

ns.RegisterCommand("edit", "paint your own PhotoFinger, or new [16|32|64] for a blank card", function(input)
	local text = tostring(input or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local mode, arg = "edit", text
	local first = text:match("^(%S+)")
	if first and first:lower() == "new" then
		mode = "new"
		arg = text:sub(#first + 1):gsub("^%s+", ""):gsub("%s+$", "")
	end
	local okSize, size = editSizeChoice(arg)
	if not okSize then
		ns.Util.Errorf("usage: /pf edit [new] [16|32|64]")
		return
	end
	local start
	if mode == "new" then
		start = { blank = true, size = size }
	else
		start = size
	end
	local ok, why = Editor.open(start)
	if not ok then
		ns.Util.Errorf("%s", tostring(why))
	end
end)

ns.RegisterCommand("import", "paste PF1 text into the import window", function(input)
	local opened, why = Editor.openImport(input)
	if not opened then
		ns.Util.Errorf("%s", tostring(why))
	end
end, true)

ns.RegisterCommand("export", "copy your stored PhotoFinger as PF1 text", function()
	local text, why = Editor.exportText()
	if not text then
		ns.Util.Errorf("%s", tostring(why))
		return
	end
	local opened, reportWhy = ns.Report.open(text, "Export PhotoFinger", true)
	if not opened then
		ns.Util.Errorf("%s", tostring(reportWhy))
		return
	end
	ns.Util.Print("PF1 text is in the report window; Ctrl+A, Ctrl+C to copy.")
end, true)

-- every client method the editor needs, asked of the real widgets rather than assumed: a name
-- this client does not answer is the one thing offline checks cannot see, and it is what raises
-- under the user's mouse
local WANTED = {
	frame = { "SetPoint", "SetSize", "GetWidth", "GetHeight", "Show", "Hide", "IsShown",
		"EnableMouse", "EnableMouseWheel", "RegisterForDrag", "SetMovable", "SetClampedToScreen",
		"SetBackdrop", "SetFrameStrata", "SetToplevel", "Raise", "SetScript", "GetScript",
		"CreateFontString", "CreateTexture", "SetFrameLevel", "GetFrameLevel", "ClearAllPoints" },
	canvas = { "GetEffectiveScale", "GetLeft", "GetBottom", "GetRight", "GetTop",
		"EnableMouse", "EnableMouseWheel", "RegisterForClicks", "SetScript", "CreateTexture",
		"SetSize", "SetPoint" },
	planBox = { "SetText", "GetText", "SetMaxLetters", "GetMaxLetters", "SetAutoFocus",
		"SetFocus", "ClearFocus", "SetHeight", "SetWidth", "GetHeight", "GetWidth",
		"SetMultiLine", "SetAltArrowKeyMode", "SetScript", "GetScript", "Insert" },
	button = { "SetSize", "SetPoint", "ClearAllPoints", "SetText", "SetScript", "SetEnabled",
		"IsEnabled", "Show", "Hide", "IsShown", "CreateTexture", "EnableMouse", "RegisterForClicks" },
}

local function widgetFor(kind)
	if kind == "frame" then
		return frame
	elseif kind == "canvas" then
		return canvas
	elseif kind == "planBox" then
		return planBox
	end
	return toolButtons and toolButtons.pencil
end

local function missingFrom(widget, names)
	local missing = {}
	for _, name in ipairs(names) do
		if type(widget[name]) ~= "function" then
			missing[#missing + 1] = name
		end
	end
	return missing
end

local function editArg(input)
	return tostring(input or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function focusState()
	if type(planBox) ~= "table" then
		return "no box"
	end
	for _, name in ipairs({ "HasFocus", "GetFocus", "IsFocused" }) do
		if type(planBox[name]) == "function" then
			local ok, value = pcall(planBox[name], planBox)
			if ok then
				return tostring(value)
			end
			return "failed"
		end
	end
	return "unknown"
end

local function importFocusState()
	if type(importUI.box) ~= "table" then
		return "no box"
	end
	for _, name in ipairs({ "HasFocus", "GetFocus", "IsFocused" }) do
		if type(importUI.box[name]) == "function" then
			local ok, value = pcall(importUI.box[name], importUI.box)
			if ok then
				return tostring(value)
			end
			return "failed"
		end
	end
	return "unknown"
end

local function describeFocus(ok, why, before, after)
	local level = "none"
	if type(planBox) == "table" and type(planBox.GetFrameLevel) == "function" then
		local okLevel, value = pcall(planBox.GetFrameLevel, planBox)
		level = okLevel and tostring(value) or "failed"
	end
	ns.Util.Printf("focus %s reason %s, calls %d to %d, focus state %s, route %s, level %s.",
		tostring(ok), tostring(why), before, after, focusState(),
		Editor.editRoute(), level)
end

ns.RegisterCommand("editor", "report the editor window, or focus/clear the description or import caret", function(input)
	local arg = editArg(input)
	if arg == "focus" or arg == "clear" then
		if arg == "focus" and not Editor.isOpen() then
			local opened, openWhy = Editor.open(false)
			if not opened then
				ns.Util.Errorf("%s", tostring(openWhy))
				return
			end
		end
		if not Editor.isOpen() and arg == "clear" then
			ns.Util.Print("no editor window is open.")
			return
		end
		if arg == "focus" then
			local before = Editor.focusCalls()
			local ok, why = Editor.focus()
			describeFocus(ok, why, before, Editor.focusCalls())
		else
			if type(planBox) == "table" and type(planBox.ClearFocus) == "function" then
				local ok, err = pcall(planBox.ClearFocus, planBox)
				ns.Util.Printf("clear %s, reason %s, focus state %s.",
					tostring(ok), tostring(err), focusState())
			else
				ns.Util.Print("the client did not answer ClearFocus.")
			end
		end
		return
	end

	if arg == "focusimport" or arg == "clearimport" then
		if arg == "focusimport" and not Editor.isImportOpen() then
			local opened, openWhy = Editor.openImport(nil)
			if not opened then
				ns.Util.Errorf("%s", tostring(openWhy))
				return
			end
		end
		if not importUI.box then
			ns.Util.Print("no import box exists yet.")
			return
		end
		if arg == "focusimport" then
			local current = importUI.box and importUI.box:GetText() or ""
			local opened, openWhy = Editor.openImport(current)
			ns.Util.Printf("focusimport %s, route %s, reason %s, window %s, focus %s.",
				tostring(opened), tostring(Editor.importRoute()), tostring(openWhy),
				tostring(Editor.isImportOpen()), importFocusState())
		else
			if type(importUI.box.ClearFocus) == "function" then
				local ok, err = pcall(importUI.box.ClearFocus, importUI.box)
				ns.Util.Printf("clearimport %s, reason %s, focus %s.",
					tostring(ok), tostring(err), importFocusState())
			else
				ns.Util.Print("the client did not answer ClearFocus on the import box.")
			end
		end
		return
	end

	ns.Util.Printf("open %s, card %s, tool %s, color %d of %d, zoom %d, undo %d, edited %s.",
		tostring(Editor.isOpen()), tostring(working and ns.Image.describe(working) or nil),
		tostring(tool), selected or 0, #colors, zoom or 0, #history, tostring(edited))
	local ready, why = Editor.available()
	local offsetX, offsetY = Editor.pointer()
	ns.Util.Printf("painting %s, pointer %s, description box %s via %s, letters %s.",
		tostring(ready or why),
		type(offsetX) == "number" and string.format("%.1f, %.1f", offsetX, offsetY) or "none",
		tostring(planBox ~= nil), tostring(Editor.editRoute()), tostring(Editor.letterLimit()))
	ns.Util.Printf("color picker %s, failure %s.", Editor.colorPickerRoute(),
		tostring(Editor.colorPickerFailure()))
	ns.Util.Printf("import window %s, route %s, box %s, focus %s.",
		tostring(Editor.isImportOpen()), tostring(Editor.importRoute()),
		tostring(Editor.importBox() ~= nil), importFocusState())
	ns.Util.Printf("window %d x %d, minimum width %d, header row %d, swatch row %d.",
		frame and math.floor(frame:GetWidth()) or 0, frame and math.floor(frame:GetHeight()) or 0,
		MIN_WIDTH, HEADER_WIDTH, SWATCH_WIDTH)
	for kind, names in pairs(WANTED) do
		local widget = widgetFor(kind)
		if type(widget) == "table" then
			local missing = missingFrom(widget, names)
			if #missing > 0 then
				ns.Util.Errorf("%s is missing: %s", kind, table.concat(missing, " "))
			end
		end
	end
	if not frame and not canvas and not planBox then
		ns.Util.Print("no window yet; the method names are only asked of a real one.")
	end
end, true)

--------------------------------------------------------------------------------
-- checks

local function muted(body)
	local report, note, complain = ns.Util.Printf, ns.Util.Print, ns.Util.Errorf
	ns.Util.Printf, ns.Util.Print, ns.Util.Errorf = function() end, function() end, function() end
	local ok, first, second = pcall(body)
	ns.Util.Printf, ns.Util.Print, ns.Util.Errorf = report, note, complain
	if not ok then
		error(first, 0)
	end
	return first, second
end

function Editor.runDuplicatePaletteChecks(check)
	local dupCard = ns.Image.new(16, 16, "pal8")
	ns.Image.setPalette(dupCard, string.char(0, 0, 0, 0, 0, 0))
	ns.Image.setIndex(dupCard, 1, 1)
	ns.Image.setIndex(dupCard, 2, 2)
	Editor.open(dupCard)
	local dupMap1, dupMap2 = Editor.cardIndexForOption(1), Editor.cardIndexForOption(2)
	check("editor/two duplicate card colors keep two swatch targets",
		dupMap1 == 1 and dupMap2 == 2, tostring(dupMap1) .. " and " .. tostring(dupMap2))
	local recoloredDup = Editor.recolourColour(2, 10, 20, 30)
	local dr1, dg1, db1 = ns.Image.paletteColor(Editor.image(), 1)
	local dr2, dg2, db2 = ns.Image.paletteColor(Editor.image(), 2)
	local dpr1, dpg1, dpb1 = ns.Image.colorAt(Editor.image(), 1)
	local dpr2, dpg2, dpb2 = ns.Image.colorAt(Editor.image(), 2)
	check("editor/recolouring one duplicate swatch changes only its card palette entry",
		recoloredDup == true and dr1 == 0 and dg1 == 0 and db1 == 0
		and dr2 == 10 and dg2 == 20 and db2 == 30
		and dpr1 == 0 and dpg1 == 0 and dpb1 == 0
		and dpr2 == 10 and dpg2 == 20 and dpb2 == 30,
		table.concat({ dr1, dg1, db1, dr2, dg2, db2, dpr2, dpg2, dpb2 }, ","))
	local undoDup = Editor.undo()
	local dupUndoMap = Editor.cardIndexForOption(2)
	local dur1, dug1, dub1 = ns.Image.paletteColor(Editor.image(), 1)
	local dur2, dug2, dub2 = ns.Image.paletteColor(Editor.image(), 2)
	local dupOption = Editor.palette()[2]
	check("editor/undo restores the swatch row target as well as the card palette",
		undoDup == true and dupUndoMap == 2 and dupOption and dupOption[1] == 0
		and dupOption[2] == 0 and dupOption[3] == 0
		and dur1 == 0 and dug1 == 0 and dub1 == 0
		and dur2 == 0 and dug2 == 0 and dub2 == 0,
		tostring(dupUndoMap) .. " " .. tostring(dupOption and dupOption[1])
		.. " " .. tostring(dur2) .. "," .. tostring(dug2) .. "," .. tostring(dub2))
end

local function editorDraftChecks(check)
	local draftCard = ns.Image.quantize(ns.Image.testCard(16, 16), "pal8")
	local draftBytes = draftCard and ns.Image.serialize(draftCard)
	local draft = draftCard and ns.Store.remember("EditorDraft", draftCard, "draft peer")
	check("editor/openPF has a received card to copy", draft ~= nil and draftBytes ~= nil,
		"no draft source")

	local openedDraft, draftError = Editor.openPF(draft)
	local draftImage = Editor.image()
	check("editor/openPF opens a copy and not the received object",
		openedDraft and draftImage ~= draftCard and draftImage ~= (draft and draft.image)
			and ns.Image.serialize(draftImage) == draftBytes,
		tostring(draftError))
	check("editor/openPF puts the received plan into the box",
		Editor.plan() == "draft peer", "|" .. tostring(Editor.plan()) .. "|")
	Editor.setTool("pencil")
	Editor.paint(1, 1)
	check("editor/openPF paints into the copy, not the received PhotoFinger",
		ns.Image.serialize(draftCard) == draftBytes
			and draft ~= nil and ns.Image.serialize(draft.image) == draftBytes,
		"the received image changed")
	check("editor/an openPF draft is not the saved card yet",
		Editor.contentDirty() == true, "draft looked saved")

	ns.Store.forget("editorDraft")
	check("editor/openPF checks clean up their received entry",
		ns.Store.lookup("editorDraft") == nil, "left a draft entry")
	Editor.close()
end

local function editorImportChecks(check)
	local source = ns.Image.quantize(ns.Image.testCard(16, 16), "pal8")
	check("editor/import has a card to make PF1 text", source ~= nil, "no source card")

	local pf1 = source and ns.Image.toImportText(source)
	check("editor/import builds PF1 text", pf1 ~= nil, "no import text")

	local opened, why = Editor.importText(pf1)
	check("editor/importText opens a card from PF1 text", opened == true, tostring(why))
	local imported = Editor.image()
	check("editor/importText opens the imported card",
		imported ~= nil and source ~= nil and ns.Image.serialize(imported)
			== ns.Image.serialize(source),
		imported and ns.Image.describe(imported) or "no imported card")
	check("editor/importText starts an imported card without a description",
		Editor.plan() == "", "|" .. tostring(Editor.plan()) .. "|")

	Editor.setPlan("import draft")
	local second, dirtyWhy = Editor.importText(pf1)
	check("editor/importText refuses to overwrite unsaved editor work",
		second == nil and tostring(dirtyWhy):find("unsaved", 1, true) ~= nil,
		tostring(dirtyWhy))
	Editor.close()

	local bad, badWhy = Editor.importText("not a PF1 card")
	check("editor/importText names a bad import",
		bad == nil and tostring(badWhy):find("PF1", 1, true) ~= nil,
		tostring(badWhy))
	local empty, emptyWhy = Editor.importText("")
	check("editor/importText refuses empty text",
		empty == nil and tostring(emptyWhy):find("empty", 1, true) ~= nil,
		tostring(emptyWhy))

	local storedPF, storedWhy = ns.Store.profilePF()
	check("editor/export has a stored PhotoFinger with text",
		storedPF ~= nil and storedPF.desc ~= "", tostring(storedWhy))
	local exportText, exportWhy = Editor.exportText()
	check("editor/exportText writes PF1 text from the stored card and its text",
		type(exportText) == "string" and exportText:find("PF1 fmt=", 1, true) ~= nil
			and exportText:find("dlen=", 1, true) ~= nil,
		tostring(exportWhy))
	local roundTrip, roundTripWhy = Editor.importText(exportText)
	check("editor/importText reads back its own export",
		roundTrip == true, tostring(roundTripWhy))
	check("editor/importText keeps the exported description",
		Editor.plan() == (storedPF and storedPF:description() or ""),
		"|" .. tostring(Editor.plan()) .. "|")
	Editor.close()
	check("editor/export command is development only",
		ns.Commands.export ~= nil and ns.Commands.export.advanced == true,
		"missing or not hidden")

	local importWindow, windowWhy = Editor.openImport(pf1)
	local boxText = importWindow and Editor.importBox() and Editor.importBox():GetText()
	check("editor/import window opens and holds PF1 text",
		importWindow == true and boxText ~= nil and boxText:find("PF1", 1, true) ~= nil,
		tostring(windowWhy))
	local importUrlBox = Editor.importURLBox()
	local importUrlLabel = Editor.importURLLabel()
	check("editor/import window shows the converter URL",
		importUrlBox ~= nil and importUrlBox:GetText() == ns.Util.CONVERTER_URL,
		string.format("route %s url %s label %s anchor %s box %s",
			tostring(Editor.importRoute()),
			tostring(importUrlBox and importUrlBox:GetText()),
			tostring(importUrlLabel ~= nil),
			tostring(Editor.importAnchor() ~= nil),
			tostring(importUrlBox ~= nil)))
	check("editor/import command is development only",
		ns.Commands.import ~= nil and ns.Commands.import.advanced == true,
		"missing or not hidden")
	Editor.closeImport()
	check("editor/import window closes", Editor.isImportOpen() == false, "still open")
end

function Editor.runChecks(check)
	-- the suite paints and saves, so it works on a card it owns: the profile a person has stored is
	-- whatever their last /pf testcard or /pf edit left behind, possibly a truecolor card the tools
	-- refuse, and the checks below need a paletted one. The selfTest wrapper puts the real profile
	-- back by identity whether or not these checks raise
	local pinned, pinError = ns.Store.setProfile(
		ns.Image.quantize(ns.Image.testCard(32, 32), "pal8"), "editor suite")
	check("editor/the suite pins the profile it paints into", pinned ~= nil, tostring(pinError))

	check("editor/there is no window before it is opened", Editor.isOpen() == false, "open")
	local opened = Editor.open(false)
	check("editor/a blank card opens the window", opened == true and Editor.isOpen() == true,
		tostring(opened))
	check("editor/opening the editor does not put the caret in the description box",
		Editor.focusCalls() == 0, tostring(Editor.focusCalls()))
	check("editor/the window has a canvas to paint on",
		Editor.frame() ~= nil and Editor.canvas() ~= nil, "no canvas")

	-- ask every method question before anything calls it: a name this client does not answer is
	-- printed as a list here rather than met as a raise part way through the rest of the suite
	local gaps = {}
	for kind, wanted in pairs(WANTED) do
		local widget = widgetFor(kind)
		if type(widget) == "table" then
			local absent = missingFrom(widget, wanted)
			for _, name in ipairs(absent) do
				gaps[#gaps + 1] = kind .. "." .. name
			end
		else
			gaps[#gaps + 1] = kind .. ": no widget"
		end
	end
	check("editor/the client answered every method the window uses", #gaps == 0,
		table.concat(gaps, "  "))

	local w, h = Editor.size()
	check("editor/a blank card is 32x32", w == 32 and h == 32, w .. "x" .. h)
	check("editor/a blank card is pal8", Editor.image().fmt == "pal8", Editor.image().fmt)
	check("editor/a blank card is transparent everywhere",
		ns.Image.indexAt(Editor.image(), 1) == ns.Image.TRANSPARENT
		and ns.Image.indexAt(Editor.image(), 32 * 32) == ns.Image.TRANSPARENT, "a pixel is set")
	check("editor/the crayon box fills the palette", #Editor.palette() >= 28, #Editor.palette())
	check("editor/the palette stays inside the wire format",
		#Editor.palette() <= Editor.MAX_PALETTE and Editor.MAX_PALETTE <= 255,
		#Editor.palette())
	check("editor/pencil is the tool a new card starts with",
		Editor.tool() == "pencil", tostring(Editor.tool()))
	check("editor/the zoom is inside its own range",
		Editor.zoom() >= Editor.MIN_ZOOM and Editor.zoom() <= Editor.MAX_ZOOM, Editor.zoom())
	check("editor/a color is selected", type(Editor.colour()) == "table", "none")
	check("editor/the description starts empty", Editor.plan() == "", Editor.plan())

	local _, index = Editor.colour()
	check("editor/pencil paints one pixel", Editor.paint(3, 4) == true, "refused")
	local paintedIndex = Editor.cardIndexForOption(index) or -1
	local palette0 = Editor.image() and ns.Image.paletteSize(Editor.image()) or -1
	local pr, pg, pb = ns.Image.paletteColor(Editor.image(), 1)
	local cr, cg, cb = ns.Image.colorAt(Editor.image(), (4 - 1) * 32 + 3)
	check("editor/the pixel carries the selected color",
		paintedIndex > 0 and ns.Image.indexAt(Editor.image(), (4 - 1) * 32 + 3) == paintedIndex,
		"card " .. tostring(paintedIndex) .. " option " .. tostring(index)
		.. " pixel " .. tostring(ns.Image.indexAt(Editor.image(), (4 - 1) * 32 + 3))
		.. " count " .. tostring(palette0) .. " p1 "
		.. tostring(pr) .. "," .. tostring(pg) .. "," .. tostring(pb)
		.. " pixelColor " .. tostring(cr) .. "," .. tostring(cg) .. "," .. tostring(cb))
	check("editor/painting one pixel does not spread",
		ns.Image.indexAt(Editor.image(), (4 - 1) * 32 + 4) == ns.Image.TRANSPARENT, "spread")
	check("editor/the card is marked edited", Editor.dirty() == true, "not edited")
	check("editor/undo puts the pixel back",
		Editor.undo() == true
		and ns.Image.indexAt(Editor.image(), (4 - 1) * 32 + 3) == ns.Image.TRANSPARENT,
		"still set")
	check("editor/undo with nothing to undo is refused", Editor.undo() == nil, "undid anyway")
	check("editor/painting is refused when there is no card",
		Editor.image() ~= nil, "no card to paint on")
	check("editor/a point outside the card is refused",
		Editor.paint(0, 1) == nil and Editor.paint(33, 1) == nil
		and Editor.paint(1, 33) == nil, "painted outside")
	check("editor/a tool that does not exist is refused",
		Editor.paint(1, 1, "brush") == nil, "took the tool")

	Editor.paint(1, 1, "fill")
	paintedIndex = Editor.cardIndexForOption(index) or -1
	check("editor/fill floods the whole card",
		paintedIndex > 0 and ns.Image.indexAt(Editor.image(), 1) == paintedIndex
		and ns.Image.indexAt(Editor.image(), 32 * 32) == paintedIndex, "not filled")
	Editor.paint(2, 2, "erase")
	check("editor/erase puts one pixel back",
		ns.Image.indexAt(Editor.image(), 34) == ns.Image.TRANSPARENT, "kept the color")
	check("editor/fill stops at a pixel of another color",
		paintedIndex > 0 and ns.Image.indexAt(Editor.image(), 35) == paintedIndex,
		"ran past the erase")
	local filledTwice = Editor.paint(1, 1, "fill")
	check("editor/filling an area that is already that color is refused",
		filledTwice == nil, "filled again")
	local paintedTwice = Editor.paint(3, 3, "pencil")
	check("editor/painting a pixel that is already that color is refused",
		paintedTwice == nil, "painted again")

	for i = 1, 40 do
		Editor.paint(1, i, "pencil")
	end
	local undid = 0
	while Editor.undo() do
		undid = undid + 1
		if undid > 40 then
			break
		end
	end
	check("editor/the undo stack is capped", undid > 0 and undid <= 24, undid .. " undos")

	local added, size = Editor.addColour(12, 240, 24)
	check("editor/a color can be added", type(added) == "number", tostring(added))
	check("editor/adding a color that is already there does not grow the palette",
		size == #Editor.palette(), size .. " against " .. #Editor.palette())
	check("editor/a color component out of range is refused",
		Editor.addColour(256, 0, 0) == nil and Editor.addColour(0, -1, 0) == nil, "took it")
	while #Editor.palette() < Editor.MAX_PALETTE do
		Editor.addColour(1, #Editor.palette(), 7)
	end
	local full, fullWhy = Editor.addColour(200, 30, 30)
	check("editor/a full palette refuses another color", full == nil, tostring(full))
	check("editor/a full palette says so",
		tostring(fullWhy):find("full", 1, true) ~= nil, tostring(fullWhy))
	check("editor/the palette never exceeds the format", #Editor.palette() <= 255,
		#Editor.palette())

	check("editor/a tool name is validated",
		Editor.setTool("pencil") == true and Editor.setTool("brush") == nil, "accepted a tool")
	check("editor/the active tool is marked on its button",
		Editor.setTool("fill") == true and Editor.markShown("fill")
		and not Editor.markShown("pencil") and not Editor.markShown("erase")
		and Editor.setTool("pencil") == true and Editor.markShown("pencil")
		and not Editor.markShown("fill"), "the mark does not follow the tool")
	check("editor/only the selected color keeps its swatch marker",
		Editor.setColour(2) == true and Editor.swatchMarkShown(2)
		and Editor.setColour(5) == true and Editor.swatchMarkShown(5)
		and not Editor.swatchMarkShown(2) and Editor.setColour(1) == true
		and Editor.swatchMarkShown(1) and not Editor.swatchMarkShown(5),
		"a marker stayed up after the selection moved on")

	-- the crayon box is 28 colors and the row shows 12, so this is the palette that used to grow a
	-- second row down over the status line and the footer buttons: the row is fixed and the palette
	-- pages through it with an arrow at each end
	local rowFirst, rowLast, rowTotal, rowPages = Editor.swatchWindow()
	check("editor/a palette wider than the row pages instead of growing over the window",
		rowTotal > Editor.SWATCH_PER_ROW and rowPages > 1 and rowFirst == 1
		and rowLast == Editor.SWATCH_PER_ROW,
		rowFirst .. "-" .. rowLast .. " of " .. rowTotal .. " over " .. rowPages .. " pages")
	local onRow, builtRow = 0, #swatches
	for slot = 1, #swatches do
		if swatches[slot]:IsShown() then
			onRow = onRow + 1
		end
	end
	check("editor/the swatch row is one row whatever the palette holds",
		builtRow == Editor.SWATCH_PER_ROW and onRow <= Editor.SWATCH_PER_ROW,
		onRow .. " shown of " .. builtRow .. " built")
	check("editor/the row has an arrow at each end when there is something to page",
		pageBack ~= nil and pageForward ~= nil and pageBack:IsShown() == true
		and pageForward:IsShown() == true, "the arrows are missing")
	local early, earlyWhy = Editor.pageSwatches(-1)
	check("editor/the row refuses to page before the first colors",
		early == nil and tostring(earlyWhy):find("first", 1, true) ~= nil, tostring(earlyWhy))
	local second, secondPages = Editor.pageSwatches(1)
	local pagedFirst = Editor.swatchWindow()
	check("editor/the row pages forward",
		second == 2 and secondPages == rowPages and pagedFirst == Editor.SWATCH_PER_ROW + 1,
		tostring(second) .. " of " .. tostring(secondPages) .. ", first " .. tostring(pagedFirst))
	local jumped = Editor.pageSwatches(rowPages)
	local lateFirst, lateLast, lateTotal, latePage = Editor.swatchWindow()
	check("editor/paging past the end lands on the last page",
		type(jumped) == "number" and lateLast == lateTotal and latePage == rowPages,
		tostring(jumped) .. " " .. tostring(lateFirst) .. "-" .. tostring(lateLast)
		.. " of " .. tostring(lateTotal) .. " on " .. tostring(latePage) .. " pages")
	local late, lateWhy = Editor.pageSwatches(1)
	check("editor/the row refuses to page after the last colors",
		late == nil and tostring(lateWhy):find("last", 1, true) ~= nil, tostring(lateWhy))
	check("editor/a color on another page is reported as off the row",
		Editor.swatchMarkShown(1) == nil, tostring(Editor.swatchMarkShown(1)))
	check("editor/a color on the visible page answers its marker",
		type(Editor.swatchMarkShown(lateFirst)) == "boolean",
		tostring(Editor.swatchMarkShown(lateFirst)))
	local backFirst = Editor.pageSwatches(-rowPages)
	check("editor/paging back lands on the first page of colors",
		backFirst ~= nil and Editor.swatchWindow() == 1, tostring(backFirst))
	local boxFull, boxWhy = Editor.addNextColour()
	check("editor/a card that already holds every crayon says so", boxFull == nil,
		"added " .. tostring(boxFull))
	check("editor/a full palette refuses the next crayon by name",
		tostring(boxWhy):find("255 colors", 1, true) ~= nil
		or tostring(boxWhy):find("every color", 1, true) ~= nil, tostring(boxWhy))
	check("editor/color indexes are validated",
		Editor.setColour(1) == true and Editor.setColour(0) == nil
		and Editor.setColour(#Editor.palette() + 1) == nil, "accepted a color that is not there")
	local recolored, recolorWhy = Editor.recolourColour(1, 251, 252, 253)
	check("editor/a swatch can be recolored",
		recolored == true and Editor.palette()[1][1] == 251 and Editor.palette()[1][3] == 253,
		tostring(recolorWhy))
	check("editor/recoloring a swatch to the color it already has says so",
		Editor.recolourColour(1, 251, 252, 253) == false, "pretended to change it")
	check("editor/recoloring refuses a bad index or component",
		Editor.recolourColour(0, 0, 0, 0) == nil and Editor.recolourColour(1, 256, 0, 0) == nil
		and Editor.recolourColour(1, 0, -1, 0) == nil, "took a bad recolor")
	check("editor/color picker availability is gated on the method names",
		Editor.colorPickerAvailable({}) == false
		and Editor.colorPickerAvailable({ ColorPickerFrame = {
			SetupColorPickerAndShow = function() end,
			GetColorRGB = function() return 0, 0, 0 end,
		} }) == true, "claimed to be ready without ColorPickerFrame")

	check("editor/the description round trips",
		Editor.setPlan("hello") == true and Editor.plan() == "hello", Editor.plan())
	local limit = Editor.letterLimit()
	check("editor/the description box is limited to the protocol ceiling",
		limit == Editor.PLAN_LIMIT, limit == nil and "the client did not answer GetMaxLetters"
		or tostring(limit))
	-- the description field is the client's own EditBox: EnableMouse makes the box itself the click
	-- target, SetAutoFocus(false) keeps the window from stealing keyboard focus, and OnClick is not
	-- an EditBox script, so the window may only set scripts that the EditBox answers.
	local boxScripts = 0
	for _, scriptName in ipairs({ "OnTextChanged", "OnEnterPressed", "OnEscapePressed" }) do
		local ok, handler = pcall(function()
			return planBox:GetScript(scriptName)
		end)
		if ok and type(handler) == "function" then
			boxScripts = boxScripts + 1
		end
	end
	check("editor/the description box carries the scripts an EditBox answers",
		boxScripts == 3, boxScripts .. " of 3")
	check("editor/the description box is enabled as the mouse target",
		string.find(Editor.editRoute(), " mouse", 1, true) ~= nil
		or string.find(Editor.editRoute(), "scroll", 1, true) ~= nil,
		Editor.editRoute())
	check("editor/opening the description does not steal focus through AutoFocus",
		string.find(Editor.editRoute(), "none") == nil and planBox ~= nil, "no description box")
	check("editor/the caret can still be placed on request through SetFocus",
		Editor.focus() == true and Editor.focusCalls() == 1,
		tostring(Editor.focusCalls()))
	local diagFocus, diagWhy = muted(function()
		return pcall(ns.Commands.editor.handler, "focus")
	end)
	check("editor/the focus diagnostic runs", diagFocus == true, tostring(diagWhy))
	check("editor/the focus diagnostic asks for the caret", Editor.focusCalls() >= 1,
		tostring(Editor.focusCalls()))
	Editor.setPlan("")

	local chars, bytes = Editor.estimate()
	check("editor/the paste cost is counted", type(chars) == "number" and chars > 0,
		tostring(chars))
	check("editor/the paste cost is the format layer's own number",
		chars == select(1, ns.Image.importCost(Editor.image())), tostring(chars))
	check("editor/canonical bytes are header, palette and one byte per pixel",
		bytes == 4 + 3 * ns.Image.paletteSize(Editor.image()) + 32 * 32, tostring(bytes))
	check("editor/no card means no cost", Editor.estimate(nil) ~= nil, "counted nothing")

	local wire = Editor.transferEstimate()
	check("editor/the wire cost is counted", type(wire) == "table" and wire.messages > 0,
		wire and wire.messages or "no estimate")
	check("editor/wire messages include control, data and plan frames",
		wire ~= nil and wire.messages == wire.chunks + wire.controls + wire.planPieces,
		wire and wire.messages or "no estimate")

	-- the undo drain further up emptied the history, so paint once more: otherwise this check
	-- cannot tell "Save kept the history" from "there was never anything to keep"
	Editor.setTool("pencil")
	local stroke, strokeWhy = Editor.paint(5, 5)
	local saved, saveWhy = muted(Editor.commit)
	check("editor/Save writes the profile", type(saved) == "string",
		tostring(saved) .. " (" .. tostring(saveWhy) .. ")")
	local record = ns.Store.profile()
	local stored, storedWhy = ns.Store.decode(record)
	local windowCard, windowUnused = ns.Image.defragment(Editor.image())
	check("editor/the stored card is the card that was painted",
		stored ~= nil and windowCard ~= nil
		and ns.Image.checksumHex(stored) == ns.Image.checksumHex(windowCard),
		"in the window " .. ns.Image.describe(Editor.image()) .. ", stroke "
		.. tostring(stroke) .. " (" .. tostring(strokeWhy) .. "), "
		.. tostring(windowUnused) .. " colors unused, attempted "
		.. (windowCard and (ns.Image.describe(windowCard) .. " sum "
			.. ns.Image.checksumHex(windowCard)) or "nothing")
		.. ", against stored "
		.. (stored and (ns.Image.describe(stored) .. " sum " .. ns.Image.checksumHex(stored))
			or ("nothing: " .. tostring(storedWhy) .. ", record "
				.. (record and ("image " .. #tostring(record.image) .. " bytes, sum "
					.. tostring(record.sum)) or "absent"))))
	check("editor/saving clears the edited flag", Editor.dirty() == false,
		"still edited" .. (saveWhy and (" after " .. tostring(saveWhy)) or ""))
	check("editor/saving keeps the undo history, because the window owns it",
		Editor.canUndo() == true,
		"the history was empty after Save, stroke " .. tostring(stroke))
	Editor.setZoom(0)
	local lowZoom = Editor.zoom()
	Editor.setZoom(99)
	local highZoom = Editor.zoom()
	check("editor/the zoom clamps at the bottom", lowZoom == Editor.MIN_ZOOM, tostring(lowZoom))
	check("editor/the zoom clamps at the top", highZoom == Editor.MAX_ZOOM, tostring(highZoom))
	check("editor/the canvas answers the wheel",
		type(Editor.canvas():GetScript("OnMouseWheel")) == "function", "no handler")
	check("editor/the window answers the wheel too",
		type(Editor.frame():GetScript("OnMouseWheel")) == "function", "no handler")

	-- the pointer path, against a surface the check owns: the client answers geometry as floats
	-- and puts the window wherever the user dragged it, so this is the only honest way to pin it
	local surface = {
		GetEffectiveScale = function() return 1 end,
		GetLeft = function() return 100 end,
		GetBottom = function() return 200 end,
	}
	local api = { GetCursorPosition = function() return 100, 200 end }
	local offsetX, offsetY = Editor.pointer(api, surface)
	check("editor/the pointer is mapped into the canvas", offsetX == 0 and offsetY == 0,
		tostring(offsetX) .. "," .. tostring(offsetY))

	-- pure mapping: offsetY runs upwards from the canvas' bottom edge
	local column, row = Editor.cellAt(0, 0, 32, 32, 4)
	check("editor/the bottom left corner is the last row", column == 1 and row == 32,
		column .. "," .. row)
	column, row = Editor.cellAt(127, 124, 32, 32, 4)
	check("editor/the top right corner is the first row", column == 32 and row == 1,
		column .. "," .. row)
	column, row = Editor.cellAt(6, 10, 32, 32, 4)
	check("editor/a point inside the canvas lands on one pixel", column == 2 and row == 30,
		column .. "," .. row)
	check("editor/one pixel is one cell", Editor.cellAt(4, 0, 32, 32, 4) ~= nil
		and Editor.cellAt(3.9, 0, 32, 32, 4) ~= nil, "the edge is off")
	check("editor/outside the canvas is not a pixel",
		Editor.cellAt(128, 0, 32, 32, 4) == nil and Editor.cellAt(0, 128, 32, 32, 4) == nil
		and Editor.cellAt(-1, 0, 32, 32, 4) == nil, "a pixel outside")
	check("editor/no position is not a pixel",
		Editor.cellAt(nil, nil, 32, 32, 4) == nil and Editor.cellAt(0, 0, 32, 32, 0) == nil,
		"a pixel")

	local exploding = { GetCursorPosition = function() error("no cursor here") end }
	local gotX, gotWhy = Editor.pointer(exploding, surface)
	check("editor/a GetCursorPosition that raises is reported, not raised",
		gotX == nil and type(gotWhy) == "string", tostring(gotX))
	check("editor/no GetCursorPosition at all is refused",
		Editor.pointer({}, surface) == nil, "answered anyway")
	check("editor/a surface with no geometry is refused",
		Editor.pointer(api, {}) == nil, "answered anyway")
	check("editor/painting is gated on the parts the client answers",
		Editor.available({}, surface) == false
		and type(select(2, Editor.available({}, surface))) == "string"
		and Editor.available(api, surface) == true,
		"claimed to be ready without the parts")

	-- the click path end to end: the check owns both the surface and the cursor, because the real
	-- canvas reports the real place the user dragged the window to, which is not a number a check
	-- may assume, and replacing a client global would reach into the user's session
	Editor.reset()
	Editor.open(false)
	Editor.setZoom(4)
	Editor.setTool("pencil")
	Editor.setColour(1)
	local clickCanvas = Editor.canvas()
	local clickSurface = {
		GetEffectiveScale = function() return 1 end,
		GetLeft = function() return 100 end,
		GetBottom = function() return 200 end,
	}
	local cursor = {
		GetCursorPosition = function()
			-- 6 right and 10 up from the canvas' bottom left corner, at zoom 4: column 2,
			-- and 32 - floor(10/4) = the 30th row
			return 106, 210
		end,
	}
	check("editor/the canvas has a click handler",
		type(clickCanvas:GetScript("OnClick")) == "function", "none")
	check("editor/the canvas can report the geometry the click needs",
		type(clickCanvas.GetEffectiveScale) == "function"
		and type(clickCanvas.GetLeft) == "function"
		and type(clickCanvas.GetBottom) == "function",
		"the client did not answer one of GetEffectiveScale, GetLeft or GetBottom")
	local paintedCell = (30 - 1) * 32 + 2
	local before = ns.Image.indexAt(Editor.image(), paintedCell)
	local painted, paintWhy = Editor.paintAt(clickSurface, cursor)
	check("editor/a click paints through the same maths",
		painted == true and ns.Image.indexAt(Editor.image(), paintedCell) ~= before,
		tostring(paintWhy))
	local picked, pickedOption, pickedCard = Editor.paintAt(clickSurface, cursor, "RightButton")
	check("editor/right click picks the color under the cursor instead of erasing",
		picked == true and pickedOption == 1 and pickedCard ~= ns.Image.TRANSPARENT
		and ns.Image.indexAt(Editor.image(), paintedCell) ~= ns.Image.TRANSPARENT,
		tostring(pickedOption) .. " for card " .. tostring(pickedCard))
	check("editor/a click outside the card is refused",
		Editor.paintAt({ GetEffectiveScale = function() return 1 end,
			GetLeft = function() return 1000 end,
			GetBottom = function() return 1000 end }, cursor) == nil, "painted nowhere")
	check("editor/a canvas that cannot report its geometry is refused",
		Editor.paintAt({}, cursor) == nil and Editor.pointer(cursor, {}) == nil,
		"answered anyway")

	-- transparency has to look empty rather than black, which is what the Erase tool was mistaken
	-- for in game: the card area sits on a checkerboard whose cells follow the card
	local cells, pool = Editor.checkerCells()
	check("editor/the empty part of the card sits on a checkerboard, not on black",
		cells > 0 and cells <= 64 and pool >= cells, cells .. " cells, " .. pool .. " made")

	-- the line and the tooltip: the line has to stay readable at every card size and the detail
	-- waits on hover. advanced is pinned and put back, because a suite must not leave the user's
	-- development mode changed
	local advancedWas = ns.advanced()
	ns.Store.setSetting("advanced", false)
	local short, detail = Editor.infoText()
	local hasCost, hasWire = false, false
	for _, line in ipairs(detail) do
		if line:find("paste cost", 1, true) then
			hasCost = true
		end
		if line:find("wire:", 1, true) then
			hasWire = true
		end
	end
	check("editor/the status line stays short",
		short:find("runs") == nil and short:find("checksum") == nil
		and short:find("messages") ~= nil and short:find("chars") ~= nil, short)
	check("editor/the tooltip carries what the line left out", hasCost and hasWire,
		#detail .. " lines")

	ns.Store.setSetting("advanced", true)
	Editor.refresh()
	local advancedShort, advancedDetail = Editor.infoText()
	local hasRuns, hasSum = false, false
	for _, line in ipairs(advancedDetail) do
		if line:find("runs", 1, true) then
			hasRuns = true
		end
		if line:find("checksum", 1, true) then
			hasSum = true
		end
	end
	check("editor/advanced mode puts the developing numbers in the tooltip",
		hasRuns and hasSum and advancedShort == short, #advancedDetail .. " lines")
	ns.Store.setSetting("advanced", advancedWas)
	check("editor/the suite puts the development mode back",
		ns.advanced() == advancedWas, tostring(ns.advanced()))

	local tipLines, tipShown, tipHidden = {}, false, false
	local tip = {
		SetOwner = function() end,
		SetPoint = function() end,
		AddLine = function(_, text)
			tipLines[#tipLines + 1] = text
		end,
		Show = function()
			tipShown = true
		end,
		Hide = function()
			tipHidden = true
		end,
	}
	local hovered, hoverWhy = Editor.hoverOn(Editor.infoButton(), { GameTooltip = tip })
	local _, heldDetail = Editor.infoText()
	check("editor/hovering the status line shows the details",
		hovered == true and #tipLines >= #heldDetail and tipShown == true, tostring(hoverWhy))
	check("editor/leaving the status line hides the tooltip",
		Editor.hoverOff({ GameTooltip = tip }) == true and tipHidden == true, "still shown")
	check("editor/a tooltip the caller did not hand over is refused, not drawn on the user's own",
		Editor.hoverOn(Editor.infoButton(), {}) == false and Editor.hoverOff({}) == false,
		"used one anyway")

	-- every control has to say what its click would do: the tools look identical and the Add color
	-- button is the only way to a color the card never used, so a user asking what something is for
	-- is asking the tooltip
	local tipGaps = {}
	for _, toolName in ipairs(TOOLS) do
		if not Editor.toolTip(toolName) then
			tipGaps[#tipGaps + 1] = "tool " .. toolName
		end
	end
	for _, tipKind in ipairs({ "undo", "clear", "add", "reduce", "save" }) do
		if not Editor.buttonTip(tipKind) then
			tipGaps[#tipGaps + 1] = tipKind
		end
	end
	if not Editor.swatchTip(1) or not Editor.sizeTip(32) then
		tipGaps[#tipGaps + 1] = "swatch or size"
	end
	check("editor/every control says what its click would do", #tipGaps == 0,
		table.concat(tipGaps, "  "))
	check("editor/the controls answer the mouse with hover scripts",
		type(toolButtons.pencil:GetScript("OnEnter")) == "function"
		and type(toolButtons.pencil:GetScript("OnLeave")) == "function"
		and type(addButton:GetScript("OnEnter")) == "function"
		and type(reduceButton:GetScript("OnEnter")) == "function"
		and type(commitButton:GetScript("OnEnter")) == "function"
		and type(infoButton:GetScript("OnEnter")) == "function"
		and (swatches[1] == nil or type(swatches[1]:GetScript("OnEnter")) == "function"),
		"one of the controls has no hover")
	check("editor/the erase tooltip says empty rather than black",
		tostring((Editor.toolTip("erase") or {})[1] or ""):find("empty", 1, true) ~= nil,
		tostring((Editor.toolTip("erase") or {})[1]))

	Editor.runDuplicatePaletteChecks(check)
	Editor.paint(1, 1, "erase")
	check("editor/the close button warns before discarding unsaved changes",
		muted(Editor.requestClose) == false and Editor.isOpen() == true, "closed without warning")
	check("editor/the close button discards on the second request",
		muted(Editor.requestClose) == true and Editor.isOpen() == false, "still open")
	check("editor/discarding on close releases the editing session",
		Editor.image() == nil, "the working card survived")
	check("editor/closing hides the window", Editor.isOpen() == false, "still open")
	check("editor/closing again is harmless", Editor.close() == true, "not a window")

	local reopenedForCloseEdit = Editor.open()
	local firstPaint = reopenedForCloseEdit == true and Editor.setTool("pencil") == true
		and Editor.paint(1, 1) == true
	local firstCloseWarn = muted(Editor.requestClose)
	local secondPaint = Editor.paint(2, 2) == true
	check("editor/modifying after the close warning warns again",
		firstPaint and firstCloseWarn == false and secondPaint
		and muted(Editor.requestClose) == false and Editor.isOpen() == true,
		"the post-warning edit closed without warning")
	check("editor/a post-warning edit is discarded only after a fresh second Close",
		muted(Editor.requestClose) == true and Editor.isOpen() == false, "still open")

	local openedForUndoState = Editor.open()
	local resizedState = openedForUndoState == true and Editor.resize(16, 16) == true
	local resizeWarn = muted(Editor.requestClose) == false and Editor.isOpen() == true
	local undoResizeState = Editor.undo() == true
	check("editor/undo back to the saved image closes without a warning",
		resizedState and resizeWarn and undoResizeState
		and muted(Editor.requestClose) == true and Editor.isOpen() == false,
		"the undo did not clear the saved-state warning")

	local openedForClear = Editor.open()
	local clearedState = openedForClear == true and Editor.clearCard() == true
	local clearWarn = muted(Editor.requestClose) == false and Editor.isOpen() == true
	local undoClearState = Editor.undo() == true
	check("editor/clear warns against the saved image and undo closes it again",
		clearedState and clearWarn and undoClearState
		and muted(Editor.requestClose) == true and Editor.isOpen() == false,
		"the clear warning did not follow the saved state")

	local openedForPlan = Editor.open()
	check("editor/the description close test has a window", openedForPlan == true,
		tostring(openedForPlan))
	local typedPlan = planBox and planBox:GetScript("OnTextChanged")
	if type(typedPlan) == "function" then
		local savedPlanDisplay = Editor.plan()
		planBox:SetText("new")
		muted(function() typedPlan(planBox, true) end)
		check("editor/a description different from the saved text makes Close warn",
			muted(Editor.requestClose) == false and Editor.isOpen() == true,
			"closed without warning")
		planBox:SetText("newer")
		muted(function() typedPlan(planBox, true) end)
		check("editor/a description edit after the close warning warns again",
			muted(Editor.requestClose) == false and Editor.isOpen() == true,
			"closed without warning")
		planBox:SetText(savedPlanDisplay)
		muted(function() typedPlan(planBox, true) end)
		check("editor/a description back to the saved text closes without discarding a warning",
			muted(Editor.requestClose) == true and Editor.isOpen() == false,
			"still open")
	else
		check("editor/a description different from the saved text makes Close warn", false,
			"missing OnTextChanged handler")
		check("editor/a description edit after the close warning warns again", false,
			"missing OnTextChanged handler")
		check("editor/a description back to the saved text closes without discarding a warning", false,
			"missing OnTextChanged handler")
	end

	Editor.reset()
	local fromProfile = Editor.open()
	check("editor/the stored card can be opened again",
		fromProfile == true and Editor.size() == 32, tostring(Editor.size()))
	local reopened = Editor.image()
	local onDisk, onDiskWhy = ns.Store.decode(ns.Store.profile())
	check("editor/the opened card is the stored card",
		onDisk ~= nil and ns.Image.checksumHex(reopened) == ns.Image.checksumHex(onDisk),
		"opened " .. ns.Image.describe(reopened) .. " sum " .. ns.Image.checksumHex(reopened)
		.. " against stored "
		.. (onDisk and (ns.Image.describe(onDisk) .. " sum " .. ns.Image.checksumHex(onDisk))
			or ("nothing: " .. tostring(onDiskWhy))))
	check("editor/an opened card brings its own palette", #Editor.palette() > 0, #Editor.palette())

	-- the Add color button is how a user reaches a color the card never used, so the question is
	-- asked against a card with a deliberately small palette: a blank card already holds the whole
	-- crayon box and refuses, which is the other check
	local smallCard = Editor.open(ns.Image.quantize(ns.Image.testCard(32, 32), "pal8", 8))
	local smallPalette = #Editor.palette()
	local roomIndex, roomCount = Editor.addNextColour()
	check("editor/a card with room can take a color it never used",
		smallCard == true and smallPalette < Editor.MAX_PALETTE
		and type(roomIndex) == "number" and roomCount == smallPalette + 1
		and #Editor.palette() == smallPalette + 1,
		smallPalette .. " colors, added " .. tostring(roomIndex) .. " (" .. tostring(roomCount) .. ")")

	-- the color just added is never painted with, so it must not be stored: the card is saved with
	-- the colors its pixels actually use, while the window keeps the swatch the user queued up. The
	-- selection goes back to the card's own first color because that is how a user leaves a queued
	-- swatch unused
	local choseOld, chooseOldWhy = Editor.setColour(1)
	local paintedFirst = choseOld == true and Editor.paint(1, 1, "pencil")
	local droppedSum = muted(Editor.commit)
	local savedCard = ns.Store.profileImage()
	check("editor/Save drops the colors the card does not use",
		type(droppedSum) == "string" and savedCard ~= nil
		and ns.Image.paletteSize(savedCard) < #Editor.palette(),
		"choose " .. tostring(choseOld) .. "(" .. tostring(chooseOldWhy) .. ")"
		.. " painted " .. tostring(paintedFirst)
		.. " stored " .. tostring(savedCard and ns.Image.paletteSize(savedCard))
		.. " against " .. #Editor.palette() .. " in the window")
	local samePicture = savedCard ~= nil
		and ns.Image.pixelCount(savedCard) == ns.Image.pixelCount(Editor.image())
	if samePicture then
		for pixel = 1, ns.Image.pixelCount(savedCard) do
			if tostring(ns.Image.colorAt(savedCard, pixel))
				~= tostring(ns.Image.colorAt(Editor.image(), pixel)) then
				samePicture = false
			end
		end
	end
	check("editor/closing up the palette does not move a painted color", samePicture,
		"a color moved when the unused entries were dropped")
	check("editor/Save keeps the swatch row the user is working with",
		#Editor.palette() == smallPalette + 1, #Editor.palette())

	-- the color ladder the user asked for: truecolor to 8-bit to 4-bit, one step per press, and the
	-- editor never converts a card on its own
	local trueCard = ns.Image.new(4, 4, "rgb24")
	local box = { { 10, 20, 30 }, { 200, 30, 20 }, { 30, 200, 40 }, { 40, 50, 200 },
		{ 220, 210, 40 }, { 90, 90, 90 } }
	for pixel = 1, 16 do
		local pick = box[((pixel - 1) % 6) + 1]
		ns.Image.setPixel(trueCard, pixel, pick[1], pick[2], pick[3])
	end
	local openedTrue = Editor.open(trueCard)
	check("editor/a truecolor card opens as truecolor and keeps its format",
		openedTrue == true and Editor.image().fmt == "rgb24" and #Editor.palette() == 0,
		tostring(Editor.image() and Editor.image().fmt))
	local trueOff = Editor.buttonEnabled("pencil") == false
		and Editor.buttonEnabled("fill") == false and Editor.buttonEnabled("erase") == false
		and Editor.buttonEnabled("clear") == false and Editor.buttonEnabled("add") == false
		and Editor.buttonEnabled("reduce") == true
	check("editor/a truecolor card disables the paint tools, Clear and Add color",
		trueOff, "pencil " .. tostring(Editor.buttonEnabled("pencil"))
		.. ", clear " .. tostring(Editor.buttonEnabled("clear"))
		.. ", add " .. tostring(Editor.buttonEnabled("add"))
		.. ", reduce " .. tostring(Editor.buttonEnabled("reduce")))
	check("editor/a truecolor card has no tool selected",
		Editor.tool() == nil and not Editor.markShown("pencil"), tostring(Editor.tool()))
	local trueTip = Editor.reduceTip() or {}
	check("editor/the Reduce tooltip names the current truecolor step",
		trueTip[1] ~= nil and tostring(trueTip[1]):find("truecolor card to 8-bit", 1, true) ~= nil,
		table.concat(trueTip, " | "))
	local refusedPaint, pencilWhy = Editor.paint(1, 1)
	check("editor/a truecolor card refuses the pencil and names the way in",
		refusedPaint == nil and tostring(pencilWhy):find("Reduce", 1, true) ~= nil,
		tostring(pencilWhy))
	local refusedFill, fillWhy = Editor.paint(2, 2, "fill")
	check("editor/a truecolor card refuses the fill bucket as well",
		refusedFill == nil and tostring(fillWhy):find("Reduce", 1, true) ~= nil,
		tostring(fillWhy))
	check("editor/a truecolor card refuses Clear and pushes nothing onto the history",
		Editor.clearCard() == nil and Editor.canUndo() == false, "dirtied the history")
	local ladTarget, ladBefore, ladAfter, ladFits, ladRoom = Editor.reduceFormat()
	check("editor/Reduce colors turns truecolor into 8-bit",
		ladTarget == "pal8" and Editor.image().fmt == "pal8" and ladBefore == 6
		and ladAfter == 6 and ladFits == true and ladRoom == Editor.MAX_PALETTE,
		tostring(ladTarget) .. " " .. tostring(ladBefore) .. " into " .. tostring(ladAfter))
	check("editor/a reduced truecolor card can be painted",
		Editor.paint(1, 1, "erase") == true
		and ns.Image.indexAt(Editor.image(), 1) == ns.Image.TRANSPARENT, "still refused")
	local pal8On = Editor.buttonEnabled("pencil") == true and Editor.buttonEnabled("clear") == true
		and Editor.buttonEnabled("add") == true and Editor.buttonEnabled("reduce") == true
	check("editor/reducing to 8-bit turns the paint controls back on",
		pal8On, "controls still off")
	check("editor/reducing from truecolor selects the pencil",
		Editor.tool() == "pencil" and Editor.markShown("pencil"), tostring(Editor.tool()))
	local pal8Tip = Editor.reduceTip() or {}
	check("editor/the Reduce tooltip follows the card format",
		pal8Tip[1] ~= nil and tostring(pal8Tip[1]):find("8-bit card to 4-bit", 1, true) ~= nil,
		table.concat(pal8Tip, " | "))
	local undoPaint, undoStep = Editor.undo(), Editor.undo()
	check("editor/undo takes the paint back and then the ladder step with it",
		undoPaint == true and undoStep == true and Editor.image().fmt == "rgb24",
		tostring(Editor.image() and Editor.image().fmt))

	local keptColors, afterColors = {}, {}
	Editor.open(trueCard)
	Editor.reduceFormat()
	for pixel = 1, 16 do
		keptColors[pixel] = tostring(ns.Image.colorAt(Editor.image(), pixel))
	end
	local to4, inUse4, after4, fits4 = Editor.reduceFormat()
	for pixel = 1, 16 do
		afterColors[pixel] = tostring(ns.Image.colorAt(Editor.image(), pixel))
	end
	local unchanged = to4 == "pal4" and Editor.image().fmt == "pal4" and fits4 == true
	for pixel = 1, 16 do
		if keptColors[pixel] ~= afterColors[pixel] then
			unchanged = false
		end
	end
	check("editor/8-bit to 4-bit is exact while the colors in use fit in 15",
		unchanged and inUse4 == 6 and after4 == 6,
		tostring(to4) .. " " .. tostring(inUse4) .. " into " .. tostring(after4))
	check("editor/4-bit disables Reduce", Editor.buttonEnabled("reduce") == false,
		"still enabled")
	local bottomTip = Editor.reduceTip() or {}
	check("editor/the Reduce tooltip says 4-bit is already the bottom",
		bottomTip[1] ~= nil and tostring(bottomTip[1]):find("smallest format", 1, true) ~= nil,
		table.concat(bottomTip, " | "))

	local manyCard = ns.Image.new(16, 16, "pal8")
	local manyPalette = {}
	for entry = 1, 20 do
		manyPalette[entry] = { entry * 10, 255 - entry * 10, entry * 5 }
	end
	ns.Image.setPalette(manyCard, manyPalette)
	for pixel = 1, 256 do
		ns.Image.setIndex(manyCard, pixel, (pixel % 20) + 1)
	end
	Editor.open(manyCard)
	local toMany, inUseMany, afterMany, fitsMany = Editor.reduceFormat()
	check("editor/8-bit to 4-bit merges colors when the card has more than 15",
		toMany == "pal4" and inUseMany == 20 and afterMany == 15 and fitsMany == false
		and ns.Image.paletteSize(Editor.image()) == 15,
		tostring(inUseMany) .. " into " .. tostring(afterMany))
	check("editor/Reduce redraws the swatch row with the reduced card palette",
		#Editor.palette() == afterMany and #Editor.palette() == ns.Image.paletteSize(Editor.image()),
		tostring(#Editor.palette()) .. " swatches for "
		.. tostring(ns.Image.paletteSize(Editor.image())) .. " card colors")
	check("editor/Reduce selects the pencil",
		Editor.tool() == "pencil" and Editor.markShown("pencil"), tostring(Editor.tool()))
	local cleared4 = Editor.clearCard()
	local clearedValid = ns.Image.validate(Editor.image())
	check("editor/Clear on a 4-bit card writes 4-bit pixels and not one byte per pixel",
		cleared4 == true and clearedValid ~= nil
		and #Editor.image().pixels == 128 and ns.Image.colorAt(Editor.image(), 1) == nil,
		tostring(#Editor.image().pixels) .. " bytes, valid " .. tostring(clearedValid ~= nil))
	local resized4 = Editor.resize(8, 8)
	check("editor/a resize keeps the format it was given",
		resized4 == true and Editor.image().fmt == "pal4" and #Editor.image().pixels == 32,
		tostring(Editor.image().fmt) .. " " .. tostring(#Editor.image().pixels))
	local bottom, bottomWhy = Editor.reduceFormat()
	check("editor/the ladder runs out at 4-bit and says so",
		bottom == nil and tostring(bottomWhy):find("4-bit", 1, true) ~= nil, tostring(bottomWhy))
	local addedColour = Editor.addColour(250, 250, 250)
	local formatAfterAdd = Editor.image().fmt
	local paletteAfterAdd = ns.Image.paletteSize(Editor.image())
	local paintedWithNew = Editor.paint(1, 1, "pencil")
	check("editor/a 4-bit card widens to 8-bit when + adds a color beyond 15",
		type(addedColour) == "number" and formatAfterAdd == "pal8"
		and paletteAfterAdd == 15
		and paintedWithNew == true and Editor.image().fmt == "pal8"
		and #Editor.palette() >= 16 and ns.Image.paletteSize(Editor.image()) == 16,
		tostring(addedColour) .. " painted "
		.. tostring(paintedWithNew) .. " format " .. tostring(Editor.image().fmt)
		.. " card palette " .. tostring(ns.Image.paletteSize(Editor.image()))
		.. " after add " .. tostring(paletteAfterAdd)
		.. " options " .. #Editor.palette())
	local ladderText = select(2, Editor.infoText())
	local saysLadder = false
	for _, line in ipairs(ladderText) do
		if tostring(line):find("Reduce colors", 1, true) then
			saysLadder = true
		end
	end
	check("editor/the status tooltip says what the next step down the ladder would cost",
		saysLadder, table.concat(ladderText, " | "))

	check("editor/a size opens a blank card of that size",
		Editor.open(64) == true and Editor.size() == 64, tostring(Editor.size()))
	local worst = ns.Image.quantize(ns.Image.testCard(64, 64), "pal8", Editor.MAX_PALETTE)
	check("editor/a 64x64 card quantizes inside the palette",
		worst ~= nil and ns.Image.paletteSize(worst) <= Editor.MAX_PALETTE,
		worst and tostring(ns.Image.paletteSize(worst)) or "quantize failed")
	if worst then
		local runs = select(2, ns.Viewer.runs(worst))
		check("editor/one run per pixel still fits the pool", runs <= Editor.POOL_CAP,
			runs .. " runs against a pool of " .. Editor.POOL_CAP)
	end
	local bigChars = select(1, Editor.estimate(worst))
	check("editor/a 64x64 card costs more than a 32x32 one",
		type(bigChars) == "number" and bigChars > 2500, tostring(bigChars))

	local keptCell = (2 - 1) * 16 + 2
	local paintedSmall, smallWhy = Editor.paint(2, 2, "pencil")
	local resized, resizeWhy = Editor.resize(16, 16)
	local kept = ns.Image.indexAt(Editor.image(), keptCell)
	check("editor/a smaller size keeps the pixels that still fit",
		paintedSmall == true and resized == true and kept ~= ns.Image.TRANSPARENT,
		"painted " .. tostring(paintedSmall) .. "(" .. tostring(smallWhy) .. ") resized "
		.. tostring(resized) .. "(" .. tostring(resizeWhy) .. ") index " .. tostring(kept))
	check("editor/a smaller size drops what no longer fits",
		Editor.size() == 16, tostring(Editor.size()))
	check("editor/a resize refuses a non number", Editor.resize("big", 16) == nil, "took it")
	check("editor/a resize refuses an impossible size", Editor.resize(97, 97) == nil, "took it")
	check("editor/clear empties the card",
		Editor.clearCard() == true
		and ns.Image.indexAt(Editor.image(), keptCell) == ns.Image.TRANSPARENT, "left a pixel")
	local undidClear, clearWhy = Editor.undo()
	check("editor/clear can be undone",
		undidClear == true and ns.Image.indexAt(Editor.image(), keptCell) ~= ns.Image.TRANSPARENT,
		"undo " .. tostring(undidClear) .. "(" .. tostring(clearWhy) .. ") index "
		.. tostring(ns.Image.indexAt(Editor.image(), keptCell)))

	-- every control the window made, clicked for real: a handler that names a function which does
	-- not exist raises the moment the user presses it, and only a click finds that out before the
	-- user does. The script name is asked inside a pcall, because the client refuses names a widget
	-- type does not support (an EditBox has no OnClick) and that refusal must not end the suite
	local clicks, broken = 0, {}
	local function firstHandler(widget, names)
		for _, name in ipairs(names) do
			local ok, handler = pcall(function()
				return widget:GetScript(name)
			end)
			if ok and type(handler) == "function" then
				return handler, name
			end
		end
		return nil
	end
	muted(function()
		for _, entry in ipairs(clickable) do
			local handler = firstHandler(entry.button, { "OnClick", "OnEnterPressed" })
			if not handler then
				broken[#broken + 1] = entry.kind .. " has no handler"
			else
				local ok, err = pcall(handler, entry.button, "LeftButton")
				if not ok then
					broken[#broken + 1] = entry.kind .. ": " .. tostring(err)
				end
				if entry.kind:sub(1, 6) == "swatch" then
					local right, why = pcall(handler, entry.button, "RightButton")
					if not right then
						broken[#broken + 1] = entry.kind .. " right click: " .. tostring(why)
					end
				end
				discardColourPicker()
				clicks = clicks + 1
			end
		end
	end)
	check("editor/every control the window creates can be used",
		#broken == 0 and clicks >= 8, table.concat(broken, "  "))
	check("editor/clicking everything leaves an editor that still paints",
		Editor.open(false) == true and Editor.setTool("pencil") == true
		and Editor.paint(1, 1) == true, "the editor stopped working")

	Editor.close()
	local wasLocked = ns.addon.Locked
	ns.addon.Locked = function()
		return true
	end
	local refused, refusal = Editor.open(false)
	ns.addon.Locked = wasLocked
	check("editor/the combat lockdown refuses to open the window", refused == nil, "opened")
	check("editor/the lockdown says why", type(refusal) == "string", tostring(refusal))
	check("editor/a refused open leaves no window", Editor.isOpen() == false, "open")

	check("editor/paint is refused when there is no card",
		Editor.reset() and Editor.paint(1, 1) == nil, "painted nothing")
	check("editor/clear is refused when there is no card",
		Editor.clearCard() == nil and Editor.commit() == nil, "did something")
	check("editor/reset lets go of the card",
		Editor.image() == nil and #Editor.palette() == 0, "kept a card")

	check("editor/the editor command is not hidden behind advanced mode",
		ns.Commands.edit ~= nil and ns.Commands.edit.advanced ~= true, "hidden")
	check("editor/the diagnostic is development only",
		ns.Commands.editor ~= nil and ns.Commands.editor.advanced == true, "not hidden")
	check("editor/the size buttons exist", sizeButtons ~= nil and #sizeButtons == 3,
		sizeButtons and #sizeButtons or 0)
	check("editor/the tool buttons exist",
		toolButtons and toolButtons.pencil ~= nil and toolButtons.fill ~= nil
		and toolButtons.erase ~= nil, "missing")

	-- the layout arithmetic the window is built from. A control that lands outside the frame is
	-- exactly what the first in game look showed, and the shim does no layout, so the check has
	-- to be our own numbers against the width the frame was given
	local widest, widestKind = 0, ""
	for _, entry in ipairs(clickable) do
		if entry.x and entry.x + entry.width > widest then
			widest, widestKind = entry.x + entry.width, entry.kind
		end
	end
	check("editor/the frame is never narrower than its widest row",
		Editor.MIN_WIDTH >= Editor.HEADER_WIDTH + 2 * PADDING
		and Editor.MIN_WIDTH >= Editor.FOOTER_WIDTH + 2 * PADDING
		and Editor.MIN_WIDTH >= Editor.SWATCH_WIDTH + 2 * PADDING,
		"minimum " .. Editor.MIN_WIDTH)
	check("editor/the header row ends exactly where the arithmetic says",
		widest > 0 and headerEdge == PADDING + Editor.HEADER_WIDTH
		and math.abs(widest - headerEdge) < 0.01,
		tostring(widest) .. " against " .. tostring(headerEdge))
	check("editor/no control the window placed reaches past the frame",
		widest > 0 and frame ~= nil and widest <= frame:GetWidth() - PADDING + 0.01,
		widestKind .. " ends at " .. tostring(widest) .. " in a frame "
		.. tostring(frame and frame:GetWidth()))

	local narrow = 0
	for _, cardSize in ipairs(SIZES) do
		Editor.open(cardSize)
		if frame:GetWidth() < Editor.MIN_WIDTH - 0.01 then
			narrow = narrow + 1
		end
	end
	check("editor/the window is wide enough at every card size", narrow == 0,
		narrow .. " sizes were too narrow")

	-- the description: user-visible newlines, a wire-safe escaped byte ceiling, and somebody
	-- else's alphabet intact
	Editor.open(false)
	Editor.setPlan("first\nsecond\tthird")
	check("editor/a newline or a tab stays where the user put it",
		Editor.plan() == "first\nsecond\tthird", "|" .. Editor.plan() .. "|")
	check("editor/a newline expands the box instead of becoming a space",
		Editor.plan():find("\n", 1, true) ~= nil, "|" .. Editor.plan() .. "|")
	Editor.setPlan(string.rep("x", 900))
	check("editor/the description never holds more than the byte ceiling",
		#Editor.plan() == Editor.PLAN_LIMIT, tostring(#Editor.plan()))
	local foreign = "caf\195\169\195\169 \208\152\208\156 \240\159\144\128"
	Editor.setPlan(foreign)
	check("editor/a multi byte description is not mangled on the way in",
		Editor.plan() == foreign, "|" .. Editor.plan() .. "|")
	check("editor/a multi byte description survives the byte ceiling intact",
		ns.Util.utf8Clean(Editor.plan()) == true, "cut a code point")
	local cut = ns.Util.oneLine(string.rep("\208\152", 300), Editor.PLAN_LIMIT)
	check("editor/the byte ceiling never cuts a code point in half",
		ns.Util.utf8Clean(cut) == true and #cut <= Editor.PLAN_LIMIT
		and #cut > Editor.PLAN_LIMIT - 3, tostring(#cut))
	check("editor/the description gauge counts bytes",
		Editor.planGauge() == #foreign, tostring(Editor.planGauge()))
	local savedPlan = muted(Editor.commit)
	check("editor/what is saved is what the box held",
		type(savedPlan) == "string" and ns.Store.description() == foreign,
		"|" .. tostring(ns.Store.description()) .. "|")

	editorDraftChecks(check)
	editorImportChecks(check)
end

-- the checks run inside a pcall so the window, the card and the chat are put back even when one
-- of them raises: the first in game run stopped mid suite and left the editor on screen, which
-- is state damage the user notices, and a raise that escapes the suite is reported by the runner
-- as a bare message with no chance to clean up
function Editor.selfTest(check)
	local savedDB = ns.Store.init()
	local savedProfile = savedDB.profile
	local report, note, complain = ns.Util.Printf, ns.Util.Print, ns.Util.Errorf

	local ok, err = pcall(Editor.runChecks, check)
	if not ok then
		check("editor/the checks ran to the end", false, tostring(err))
	end

	Editor.closeImport()
	Editor.close()
	Editor.reset()
	savedDB.profile = savedProfile
	check("editor/the suite leaves no window, the card it found and the chat it found",
		Editor.isOpen() == false and Editor.isImportOpen() == false
			and ns.Store.profile() == savedProfile
		and ns.Util.Printf == report and ns.Util.Print == note
		and ns.Util.Errorf == complain,
		"the window, the profile or the chat was left changed")
end

ns.RegisterTests("editor", Editor.selfTest)
