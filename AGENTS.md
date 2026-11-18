# PhotoFinger

Sends a small bitmap plus a line of text (`.plan`) to another player over the addon chat
channel and displays it. Named after Unix `finger`: a player's "profile card". Never
released, so storage, protocol and UI are all free to change.

This file is the authoritative plan. It was reconstructed from the original design
session (`full-pf-lc.json`, messages 0, 47, 49, 54, 55) after chat compactions lost it.
Read it before continuing.

## Status

- **Phase 0 is done.** `Core.lua` `Util.lua` `Codec.lua`, TOC rewritten,
  `PhotoFinger.xml` and the old `PhotoFinger.lua` deleted (they are in history as
  `f6da11a`). Offline selftest: 63 passed, 0 failed. In game: 63 passed, 0 failed in
  100 ms, which also covers the zlib family the offline harness cannot reach.
- **Phase 1 is done.** `Image.lua` (packing, validation, median cut) and `Store.lua`
  (profile, migration, memory-only received cache). Offline selftest: 143 passed,
  0 failed. In game: 143 passed, 0 failed in 143 ms. The stored profile checksum is
  `79e2dc0f` both offline and in game, so the canonical form does not depend on the
  environment; the offline profile record is now 472 B through base64, and the in game
  record depends on the codec chosen for the payload.
- **Phase 2 is done and verified in game.** `Comm.lua` implements protocol v2, the
  responder and requester state machines, the policy gate, the combat gate and
  `/pf inject`. Offline: 188 passed, 0 failed. In game: 188 passed, 0 failed in 184 ms,
  and `/pf inject round keep` then `/pf who` and `/pf stats` shows a complete transfer
  (6 frames, 554 B offline; 5 frames, 381 B in game, because the zlib family fits the
  payload in one chunk). `/pf inject corrupt` and `/pf inject truncated` pass in game.
  A real two-account request has still not been run, so the ChatThrottleLib and
  `CHAT_MSG_ADDON_LOGGED` paths are unverified.
- **Phase 3 is done offline.** `UI/Viewer.lua` (horizontal run-length rendering into a
  reusable texture pool, integer zoom, `/pf view`, `/pf zoom`, `/pf next`, `/pf prev`)
  and `UI/Browser.lua` (scrolling list of received PhotoFingers with select, View,
   Re-request and Purge, `/pf browse`). Offline: 268 passed, 0 failed. The Viewer is
   **confirmed in game**; the Browser has been opened there but not yet checked visually.
- **First Viewer round-trip fixes applied.** The `Zoom` button only stepped **up** and
  saturated at `MAX_ZOOM`, and the mouse wheel was wired to `Viewer.step` (next/prev
  paging) instead of zoom - with one entry in the cache `step` returns early, so the
  wheel looked dead. The window now has a `-`/`+` pair, a title-bar close button, header
  and footer bands that keep the controls off the image, and the wheel zooms.
  Offline: 228 passed, 0 failed.
- **Internal event bus fix.** After a client update, `frame:RegisterEvent()` **raises**
  for a name it does not know, so `Browser` subscribing `PhotoFingerReceived` crashed the
  add-on at load. Internal events are namespaced with `ns.prefix` and `addon.Subscribe`
  no longer registers them with the client. `Tools/shim.lua` now emulates that rejection,
  so the bug cannot come back unnoticed. A new `core` suite pins the bus behaviour.
- **First in game Browser run failed on two invented APIs.** `window.OnMouseWheel(...)`
  in the viewer suite and `scrollFrame:SetVerticalScrollStep(...)` in the browser build
  both raised in game while passing offline. Scripts are only readable through
  `GetScript`, and the scroll range is the template's job. `Tools/shim.lua` now refuses
  both patterns, so neither can regress: 261 passed, 0 failed offline.
- **Second in game layout round.** The titles hung below the window (the `SetPoint`
  corner bug), the scrollbar hung off the right edge, the backdrop `edgeSize` tiled the
  border art into a thin ring inside the frame, and the two windows fought over layering.
  Both now share `ns.dialogBackdrop`, sit in the `DIALOG` stratum with `SetToplevel(true)`
  and raise on click. The Browser API stopped printing, so the selftest no longer prints
  `forgot Alpha.`.
- **Third round: list content and advanced mode.** A Browser row is now **name** plus
  `size format  timestamp`; the `.plan` text is gone from the list because it belongs to
  the Viewer. `advanced` is a persisted setting toggled by `/pf advanced`, and it gates
  the checksum in the list, the run count in the Viewer status line, and the
  `inject`/`stats`/`testcard` commands in `/pf` help.
- **Fourth in game round: the options panel, the menu switch and the policy wording.** The
  panel was seen: three checkboxes (**menu items**, **development mode**, **tooltip line**)
  and one policy dropdown, and the tooltip checkbox was seen turning the tooltip line off and
  back on - which is what reading `ns.Store.setting("tooltip")` **at tooltip time** buys: no
  re-hook, no `/reload`. The Browser list was seen holding the inject peer (`Injectpeer`),
  which is the first visual check of that window's content. Two gaps surfaced:
  - **`/pf menu` did not exist.** The `menu` setting was only reachable from the settings
    panel, and the user reached for the command by analogy with `/pf policy`, `/pf tooltip`
    and `/pf advanced`. `UI/Menu.lua` now registers `/pf menu [on|off]`, which toggles on a
    bare `/pf menu` like `/pf advanced` does, and it is **not** development only, because the
    setting it writes is a normal user setting and not a diagnostic. The menu suite drives the
    registered handler (`ns.Commands.menu`) rather than re-implementing the switch, so the
    check proves the command the user will type: it must exist, a bare call must bring the
    items back after the setting was turned off, and it must not be hidden behind
    development mode. Offline: 347 passed, 0 failed.
  - **The policy wording described the wrong thing.** The dropdown was labelled *"Who may send
    a PhotoFinger"* and every entry read *"may send you a PhotoFinger"*, which reads as if the
    policy gated **unsolicited sends**. It does not: the protocol is request/response, the gate
    sits in `onQuery` and answers `N r=policy` to a `Q` from a sender the policy does not
    accept (Comm.lua:367), and unsolicited `H`/`D`/`T` frames are dropped whatever the policy
    says - that is exactly what the `inject unsolicited` scenario proves. The label is now
    *"Who may ask for your PhotoFinger"*, the tooltip adds *"nobody can send you one
    unprompted"*, and the five descriptions read *"may ask for your PhotoFinger and get an
    answer"*. A setting label the user reads as a different feature is a bug, and the user
    finds it before the code does.
- **Fifth in game round: two failures only the user could find.** `/pf menu` was confirmed
  toggling *Request PhotoFinger* off and back on, and the options panel plus its tooltip
  checkbox were confirmed again. Then:
  - **`browser/advanced mode adds the checksum` failed in game with two identical strings.**
    The suite read the persisted `advanced` setting without pinning it: with development mode
    on, the *baseline* row already carried the checksum, so a length compare
    (`#advancedMeta > #meta`) failed - and worse, the suite left `advanced` **off**, quietly
    turning the user's development mode off as a side effect of `/pf selftest`. The suite now
    saves the setting, pins it to off, restores it, and asserts the restore. The assertion also
    stopped being a length compare: it asks for the checksum string in the advanced line and
    its absence in the plain line, so a broken baseline cannot look like a pass or a mystery.
  - **The 1970 timestamps in that failure detail were the suite's own fake entries**, pinned to
    absolute stamps (`1000`, `2000` seconds past the epoch). Pinning is still required -
    `Store.remember` stamps with whole seconds - but the values are now relative to
    `ns.Util.stamp()`, so a detail line reads like data rather than like corruption.
  - **The tooltip line was written on every tooltip in the game.** It trusted
    `GameTooltip:GetUnit()`'s **first** return value, and that is a display name which the
    client answers for a pet, a creature and a hostile player as well, so the gate that was
    supposed to mean "a player" accepted everything. Only the **unit token** (the second return)
    can decide who a tooltip is about: `onUnit` now reads the token, derives the name from
    `ns.Menu.playerName` - the same resolver the menu uses, which also keeps short names that
    match `Store` and `Comm` keys - and returns nothing at all when the token does not resolve.
    The script route hands over the frame only, so `onUnit` reads the token back off
    `tooltip:GetUnit()` for Classic Era and TBC. The dev line names the token it resolved
    (`PhotoFinger: nothing stored  [mouseover]`).
  - **A unit must also be friendly.** `playerName` used to accept any player token, which put
    *Request PhotoFinger* on a hostile target's menu and the tooltip line on an enemy.
    `PFMenu.isFriendlyPlayer(unit, api)` is now the single test: the unit exists, is a player,
    is friendly (`UnitIsFriend("player", unit)`, the argument order LiteMount uses on this
    client) - and self is always available to self. `playerName` refuses anything else, so both
    surfaces move together. The gate is checked against a unit world the suite owns
    (`PFMenu.playerName(unit, api)`), because a harness-only unit token does not exist in game
    and such a check would pass there for the wrong reason; the shim world gained a hostile
    player (`enemy`) and `UnitIsFriend`. Offline: 354 passed, 0 failed.
  - **All of it is confirmed in game**: 354 passed there as well, development mode was still on
    after `/pf selftest`, the dev-mode tooltip line is gone from a pet, a creature and a hostile
    player, a friendly player still gets it, and a hostile player's menu carries no PhotoFinger
    item.
- **Window chrome decision: no Blizzard window templates.** `PortraitFrameTemplate` and
  `ButtonFrameTemplate` both exist in 12.1.5 and emit the same chrome FileDataIDs as
  CharacterFrame and FriendsFrame (`374155`, `1723833`), but the icon socket is baked
  into the frame art - `SetPortraitShown(false)` hides the icon, not the socket.
  `UIPanelFrameTemplate` does **not** exist, so template names do get renamed away, and
  `CreateFrame` with a missing template raises at load and kills the add-on. Escape
  belongs to retail's window-anchoring system, which this add-on deliberately does not
  join, and a plain template frame does not close on Escape either. Both windows
  therefore keep their own `BackdropTemplate` + `ns.dialogBackdrop` chrome with the title
  centred in the header band, and the close button is the only way to dismiss them.
- **Phase 4 has started: `UI/Menu.lua` is done offline.** The unit right-click menu is
  the primary send surface. `Menu.ModifyMenu(tag, cb)` works in 12.1.5 and the callback is
  `(owner, rootDescription, contextData)` with **`contextData.unit` a unit token** -
  `"player"` for `MENU_UNIT_SELF`, `"target"` for `MENU_UNIT_PLAYER`. The description is
  the item builder: `CreateButton(label, onClick)` is a plain clickable item (TomTom and
  LiteMount both use that two argument form), `CreateDivider` separates the add-on's items
  from Blizzard's, `GetTag` reads the tag back. Items are conditional because the callback
  runs at populate time: *Request PhotoFinger* always, *View PhotoFinger* only when an
  image is stored, *Forget PhotoFinger* only in advanced mode, and for self only *View my
  PhotoFinger*. A persisted `menu` setting (default on) turns the items off, and the
  options panel owns it. **Confirmed in game**: *View my
  PhotoFinger* opens the own card, *Request PhotoFinger* goes out to another player, and the
  items appear **only** for self and for other friendly players - nothing on pets, creatures
  or other targets, which is the intended behaviour. Still unchecked there: the conditional
  *View PhotoFinger* / *Forget PhotoFinger* items.
- **Menu items now close the menu.** *View my PhotoFinger* passed `PFMenu.viewSelf` straight
  to `CreateButton`, that function returns `true`, and the menu stayed open behind the
  Viewer - the client reads the onClick return value as its instruction for the menu. Every
  item is now wrapped at the single place items are created: the handler's values are
  discarded and `MenuResponse.Close` is returned when the client has it. **Confirmed in
  game**: the card opens and the menu goes away. Offline: 316 passed, 0 failed.
- **Tooltip line is written, hooked through the tooltip data collector, and confirmed in game:
  `UI/Tooltip.lua`.**
  It adds one line naming what is stored for the unit under the cursor - `PhotoFinger: 64x64
  pal8  2026-10-17 14:22` for another player, `my PhotoFinger: 32x32 pal8  <updated>` for self
  - and **nothing stored means no line at all**, because a line on every tooltip would be
  noise. The unit resolver is the menu's, so pets and creatures get nothing, and the persisted
  `tooltip` setting (default on) is read at tooltip time. **12.1.5 has no `OnTooltipSetUnit`
  script on `GameTooltip`**: `GetScript("OnTooltipSetUnit")` raises `bad argument #2 to '?'
  (Usage: local script = self:GetScript(scriptTypeName [, bindingType]))` and `HookScript`
  rejects the same name in its own form - the script type is gone, and AllTheThings' hook of
  it is stale here. Wrapping the method is not a route either: `SetUnit` exists and
  `hooksecurefunc(GameTooltip, "SetUnit", fn)` installs without error but **never fires for a
  unit tooltip**, because the collector drives the tooltip. The route is therefore
  `TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, fn)`, whose callback is
  `(tooltip, data)` and which asks `tooltip:GetUnit()` for `name, unit`; the callback is
  contained because a raise there breaks Blizzard's tooltip. `install(tooltip, api)` tries the
  collector first and the script second (Classic Era and TBC in the TOC have it), `hooked()`
  reports the route - `processor`, `hooked` or `script` - and `failure()` the reason.
  **Development mode also emits the line when nothing is stored**
  (`PhotoFinger: nothing stored  [target]`), which is how a live hook is told apart from a
  dead one without a second account: remember that the peer has to run PhotoFinger before any
  real content can exist. `/pf tooltip` (advanced) prints the route, the last failure and the
  state of the collector API. **Confirmed in game**: hovering a player gives
  `PhotoFinger: nothing stored  [mouseover]` in development mode, and `/pf tooltip` reports
  `route processor`, `AddTooltipPostCall is function`, `Enum.TooltipDataType.Unit` is **2**
   (read at runtime, never hardcoded), `GetScript(OnShow): a handler exists` while
   `GetScript(OnTooltipSetUnit)` raises. What has **not** been seen is the stored-card line
   itself: the peer has to run PhotoFinger for a card to exist, and the inject peer's name
   cannot be hovered, so that check belongs with the two-account run.
- **Interchange format is done: `PF1`.** `Codec.ToBase64`/`FromBase64` (arithmetic only, no bit
  library, contained decode) and `Image.toImportText`/`fromImportText`/`importCost`: a header line
  plus base64 of the exact canonical bytes `Image.serialize` produces. It is deliberately **not**
  one of the three library alphabets - the addon encode table escapes with the control character
  `\001` and the logged table escapes every non printable byte (up to +100% on binary data); both
  are channel encodings, not a format a person or a browser holds. See **Interchange format:
  PF1**. This is the layer the editor and the `pfedit.html` page sit on, and the page never
  compresses.
- **Inspect button is written and confirmed in game: `UI/Inspect.lua`.** One small square button
  marked **`PF`** on the inspect window that follows the inspected unit: it **requests** from a
  friendly player with no card, **views** one whose card is stored, and opens the own card for
  self; the action is named on hover rather than on the button, because a labelled button covered
  the window's own text. The inspected unit is read from **`InspectFrame.unit`, a unit token**
  (the probe answered `target`), and the button is placed from a `hooksecurefunc(_G,
  "InspectUnit", ...)` hook plus `INSPECT_READY`, because `InspectFrame` is nil at
  `ADDON_LOADED`. **12.1.5 has no self inspect**: `/inspect` with nothing targeted does nothing,
  which is what killed the first build's self-only button.
- **Options panel is done and seen in game: `UI/Options.lua`.** It uses
  `Settings.RegisterVerticalLayoutCategory` + `RegisterProxySetting` + `CreateCheckbox` +
  `CreateDropdown` + `CreateControlTextContainer` + `RegisterAddOnCategory`, and registers
  the category once at `ADDON_LOADED`. The two boolean settings (the right-click menu items
  and `advanced`) are confirmed working in game. The responder policy is **one dropdown**:
  a `Settings.VarType.Number` proxy setting holding an index into `Comm.POLICIES`, with the
  labels from `Settings.CreateControlTextContainer()`, because the first build's five
  checkboxes could all be ticked at once in game - see the trap below and **Phase 4
  surfaces** item 4. The dropdown is **confirmed in game**. The third checkbox, the tooltip
  line, is **confirmed in game** too: ticking it off removes the line from the next tooltip
  and ticking it back restores it, with no `/reload`, because the tooltip reads the setting
  per call rather than at hook time.
  Setting names are prefixed with the add-on name because they share one client wide
  namespace. `Comm.POLICY_DEFAULT` and `Comm.POLICIES` are the single source for the five
  values, replacing three copies of the default string. Offline: 347 passed, 0 failed.
- **Editor first increment is done; its first in game look has been answered: `UI/Editor.lua`.**
  An in-game painter on `Image.new`/`setIndex`/`setPalette`/`quantize` rendered through the
  Viewer's run pool: sizes 16/32/64, pencil/fill/erase, a fixed **crayon box** plus the client
  color-picker route, transparent index 0, undo (24 deep), Clear, a multiline description box capped at
  the protocol's 512 **bytes**, a live cost line from `Image.importCost`, and **Save** through
  `Store.setProfile`. `/pf edit` opens the stored card, `/pf edit [16|32|64]` opens the stored card
  resized to that size, and `/pf edit new [16|32|64]` starts a blank card. `/pf editor`
  (development) reports the card,
  the painting surface, the window width and **which client method a real widget did not answer**.
  Offline: **710 passed, 0 failed.** Two in game looks have been answered and a
  third round of the same window is done offline; each look found things only the user could see:
  - **The toolbar was one row of everything and the frame width was a guess.** `Clear` sat
    completely **outside** the window on the right. The rows are now built from exported
    arithmetic - `Editor.HEADER_WIDTH` (three size buttons + three tool buttons),
    `Editor.FOOTER_WIDTH` (Undo + Clear + Save), `Editor.SWATCH_WIDTH`
    (`SWATCH_PER_ROW` = 12 swatches) and `Editor.MIN_WIDTH` = widest row + `2 * PADDING` - and
    `layout()` takes `max(cardWidth + 2 * PADDING, MIN_WIDTH)`, so no control can be placed off
    the frame. Undo and Clear moved out of the header into the footer row next to Save. The suite
    asserts the arithmetic: the frame is never narrower than any row, the widest placed control
    (recorded as `x` + `width` in `clickable`) ends exactly at `PADDING + Editor.HEADER_WIDTH`,
    stays inside `frame:GetWidth() - PADDING`, and every card size gets a wide enough window.
    `headerEdge` is recorded by `build()` for that comparison, because the harness does no layout.
  - **A raise inside the editor suite left the window on screen.** The user's `/pf selftest`
    printed one failure naming `UI/Editor.lua` and an editor window that stayed open: the checks
    were one function with its cleanup at the **end**, so a raise skipped the cleanup and the
    runner only printed the message. `Editor.selfTest` is now a wrapper that `pcall`s
    `Editor.runChecks`, reports a raise as `editor/the checks ran to the end`, and then always
    closes the window, resets the card, restores the profile and restores `Util.Printf`,
    `Util.Print` and `Util.Errorf`, asserting that it did. Verified with a harness probe that
    makes `Image.importCost` raise: the suite reports one labelled failure, the window is hidden
    and the profile is what it was found.
  - **The 512 limit is bytes, and the plan text travels in 200 byte frames.** A description typed
    in another alphabet used to be cut mid code point by both the cap and the piece split, so the
    client showed broken glyphs. `Util.oneLine(text, limit)` folds control bytes (CR, LF, tab,
    NUL, and the 128-159 range) into spaces - the plan is one line on purpose - and cuts on a code
    point boundary through `Util.utf8Cut`; `Util.utf8Split` walks the string by code point
    (continuation bytes are `\128-\191`, leading bytes announce the length) and returns pieces that
    are each valid UTF-8; `Util.utf8Clean` says whether a string is whole. `Comm.planPieces` now
    runs the description through `oneLine` and splits with `utf8Split`, and `Editor.setPlan`
    normalises the box the same way, so what is typed, what is shown, what is sent and what is
    stored are one normalised line. `Editor.planGauge()` returns the byte count and paints the
    counter red past `Editor.PLAN_LIMIT`. The comm suite pins a Cyrillic + 4 byte emoji
    description: the cap lands on a code point boundary, no piece cuts one, no piece exceeds
    `MAX_PLAN_PIECE`, and a newline in a stored description arrives as a space.
  - **A widget method the harness allowlisted without evidence raised in game.** The next run
    printed one failure - `editor/the checks ran to the end: Interface/AddOns/PhotoFinger/UI/Editor.lua:528:
    attempt to call a nil value` - and nothing on screen, which is the `pcall` wrapper doing its job:
    the raise is now a named check rather than a window the user has to close. Line 528 was
    `button:SetChecked(name == tool)`. The client's Lua 5.1 says only `a nil value`, with no method
    name, so the line number is the whole clue. `SetChecked` had been added to the `Tools/shim.lua`
    allowlist because "addons use it", but the addons installed here use it on **`CheckButton`**
    frames (TomTom's `AutoCloseCheck`, LiteMount's `ShowAllButton` from `Groups.xml`, Sushi's
    `Check` class), not on the plain `Button` + `UIPanelButtonTemplate` the editor builds. Tool
    selection is now the add-on's own texture: `build()` puts a `button:CreateTexture(nil,
    "OVERLAY")` tinted amber over each tool button, `refreshButtons` shows one and hides the rest,
    and `Editor.markShown(name)` lets the suite pin it. `GetMaxLetters` - never seen answering
    here - is now asked through `Editor.letterLimit()`, which gates on the method and returns nil
    instead of raising, and the check says `the client did not answer GetMaxLetters` rather than
    stopping the suite. `/pf editor` gained a **button** widget in its `WANTED` report, so a missing
    method on a control is printed by name instead of being met by the user as a raise.
    `SetChecked` and `GetChecked` were taken out of the allowlist; `SetMultiLine` was allowed back in
    only for `UI/Report.lua`'s copy box, where the user's LibCompressTest report uses it on this client.
  The suite also asks the whole `WANTED` question list against the real widgets **before** it
  calls any of them, so a client that lacks a method reports one labelled failure naming every
  missing name instead of dying part way through the rest of the checks.
  - **The second in game look (599 passed) found what only a user holding the mouse finds.**
    - **Every swatch the user had clicked stayed solid white.** The selection marker was a full
      size quad on a layer **above** the colour face, set up once and `Show`n on selection but never
      `Hide`n when the selection moved on, so clicking six colours turned six swatches into white
      boxes and the palette looked empty. The marker is now a quad **under** the face with the face
      inset, which makes it a ring, and `paintFace` hides it whenever the swatch is not the selected
      one; `Editor.swatchMarkShown(index)` is the check that pins both halves.
    - **The description box could not be typed into.** A templateless `EditBox` has no font, no
      caret and no click-to-focus, so the text and the `27/512` counter were visible but the box was
      inert. `InputBoxTemplate` is the name Sushi 3.2 (`classes/edits/Box.lua`) and AllTheThings
      build edit fields with on this client, `CreateFrame` **raises** for a name the client does not
      know, so the attempt is contained, and `Editor.editRoute()` reports which route the window
      took (`/pf editor` prints it).
    - **The click-to-focus wiring then raised in game.** The next run printed
      `editor/the checks ran to the end: EditBox:SetScript(): Cannot assign script handler for
      'onclick' (script type not supported by this object). Lua Taint: PhotoFinger.`: a **script
      name belongs to a widget type**, and an `EditBox` is not a `Button`. LiteMount, AllTheThings
      and AceGUI all call `editBox:SetFocus()` from code and none of them wires a click script,
      because clicking into an `EditBox` is the widget's own behaviour. `Editor.focus()` is now the
      add-on's programmatic route (`SetFocus` gated and contained) and no script is set on the box
      beyond `OnTextChanged` and `OnEnterPressed`. `Tools/shim.lua` passes the frame type into the
      widget and refuses `OnClick` on an `EditBox` with the client's own wording, and the probe
      proved the refusal: re-adding the wiring prints the same failure offline (`479 passed, 1
      failed`) where the clean tree prints `601 passed, 0 failed`.
    - **`Erase` looked like a black brush**, because an empty pixel draws nothing over the dark
      window. The card area now sits on a checkerboard (`paintChecker`), the convention for "nothing
      here", pooled separately from the run textures with the cells following the card, which keeps
      the cost at `CHECK_CELLS` squared quads whatever the picture or the zoom is.
    - **Nothing said what a control does.** The three tools look identical, and the palette comes
      from the card, so a colour the card never used was unreachable. `attachHover` puts an
      `OnEnter`/`OnLeave` tooltip on the tools, the sizes, the swatches, Undo, Clear, Save and the
      new **Add colour** button, which takes the next colour from the crayon box that the card does
      not have (`Editor.addNextColour`) and refuses by name when the box or the palette is full. The
      tooltip text is read from the same tables the checks assert (`Editor.toolTip`, `sizeTip`,
      `swatchTip`, `buttonTip`).
    - **Save emptied the undo buffer.** The history belongs to the window, not to the save, so
      `commit` now only clears the edited flag; `open` and `reset` clear the history. A check paints
      once before committing, because the suite drains the history earlier and could otherwise pass
      on an empty history.
    - **The status line was too long to read.** It now says the card, the colour count, the zoom and
      the paste cost; the run/texture counts, the checksum and the undo depth moved into the tooltip
      over it, and the development-only numbers stay behind `advanced` there as they do everywhere
      else. The suite pins `advanced`, checks both variants and puts it back.
  - **Third round: the palette stopped scribbling over the window, and the card is saved with the
    colors it uses.** The swatch row used to be laid out as `ceil(#colors / SWATCH_PER_ROW)` rows
    growing **down** from under the card, so a 32 color palette drew over the status line and the
    footer controls - the user read it as z-order trouble. The row is now **one row** of
    `SWATCH_PER_ROW` cells with a `<` and a `>` button occupying a grid cell each (`SWATCH_ARROW`),
    and `SWATCH_WIDTH = (SWATCH_PER_ROW + 2) * (SWATCH + SWATCH_GAP)`. The pool is keyed by **slot**
    and `layoutSwatches` writes `button.index` on every paint, which is what lets the same twelve
    buttons show different colors page by page (`Editor.pageSwatches(delta)`, `Editor.swatchWindow()`;
    `swatchMarkShown` searches the slots, because slot and palette index are no longer the same
    number). `swatchRows()` returns 1 whatever the palette holds, so no control can be pushed into
    another control's band. **Add color** is a bare `+` button (`ADD_W` 30): the footer has no room
    for a word and WoW itself spells it *color*, which is now the spelling of every user visible
    string in `UI/Editor.lua` and `Image.lua`. `Image.defragment(img)` drops the palette entries no
    pixel lands on and closes the indexes up in palette order, repacking pal4 nibbles and handing
    rgb24 back unchanged; `commit` saves that card and names the drop count in chat, while the
    window keeps the swatches the user queued up, because the swatch row is the workspace and not
    the picture.
  - **Fourth round: the color ladder the user asked for, and no Photoshop in Lua.** The user's rule
    is that the built-in window is for touch-ups and that advanced editing belongs to a local page
    later, so the editor does not paint truecolor and does not convert a card behind the user's back.
    `open(source)` now **keeps the format the card arrived in** - the only automatic conversion left
    is a palette larger than `MAX_PALETTE`, which the swatch row cannot show. A truecolor card is
    therefore opened read-only for the tools: `paintCell` and `clearCard` refuse through
    `paintable()` with the reason *"the card is truecolor: press Reduce colors to choose the colors
    and start painting"*, and a refusal pushes **nothing** onto the undo history. The footer gained a
    **Reduce** button (`REDUCE_W` 54, inside the same row arithmetic as everything else, so
    `MIN_WIDTH` covers it) stepping `truecolor -> 8-bit -> 4-bit` via `Editor.reduceFormat()`; it goes
    dead at 4-bit because that is the bottom of the ladder, and the status tooltip names the next
    step and what it would cost (`Editor.ladderStep()` returns the target, the colors in use, the
    room the target format has and whether it fits; `Editor.formatName` turns `rgb24`/`pal8`/`pal4`
    into *truecolor*/*8-bit*/*4-bit* for the user's eye). 4-bit holds **15** palette entries, not 16,
    because index 0 is the transparent one - `FORMAT_CAP.pal4` is the single place that says so, and
    the user's "under 16 colors is lossless" is right once that off-by-one is folded in. A card that
    needs a 16th color is **widened to 8-bit on its own** (`widenFormat`, called from
    `indexForColour`) rather than refused, because widening cannot lose anything. Steps that only
    change storage go through the new **`Image.reformat(img, fmt)`**, which carries the palette and
    the indexes across untouched and refuses when the palette does not fit the smaller format or when
    either side is rgb24; `reduceFormat` defragments first and reformats when the colors in use fit,
    and only reaches for `Image.quantize` - the lossy step - when they do not. `Editor.resize` and
    `Editor.clearCard` went through the same correction from the user's report that Clear and resize
    were pal8-shaped: the format layer owns the byte count, via `Image.emptyPixels(img)` and
    `Image.resize(img, w, h)` (crop or expand, keep what overlaps, transparent in the new space,
    black for rgb24 because rgb24 has no empty). The ladder has to be reachable from chat to be
    looked at at all, so `/pf testcard` now takes a format word as well as a size:
    `/pf testcard 32 truecolor`, `16 pal4` and `16 4-bit` all store what they say, an unknown word is
    refused by name, and the store suite drives the registered handler (`ns.Commands.testcard.handler`)
    with `Util.Printf`/`Print`/`Errorf` muted and put back **by identity**, because the user reads what
    a suite prints.
  - **Fifth round: the ladder was seen in game, and it works, but the swatch row is the wrong
    abstraction.** Confirmed by the user: the truecolor card shows in the window, the refusal arrives
    in chat, **Reduce** steps truecolor to 8-bit with a chat line that says nothing was lost and then
    to 4-bit, the added swatch is drawn with a ring the user liked, `<` and `>` page the row, and the
    16th queued color converts a 4-bit card to 8-bit in front of them. What they objected to is the
    model: the row is the **palette** today, so a swatch the user never paints with widens the card
    and changes its format, and after an undo back to truecolor the row still offers colors that
    cannot be painted with. Their rule is that the row should hold **color options seeded by the card**,
    and that a card should only change format when a color is **actually painted** and does not fit.
    That is the right model and it is now the offline model: `colors` is the option list, the card's
    palette is what the pixels reference, `addColour` adds an option only, and the paint path is
    what adds a palette entry (widening pal4 to pal8 only then). Two facts the user asked about: the
    ceiling they hit at 28 colors is `CRAYONS`, which holds 24 colors, four of which the card already
    used - current `CRAYONS` holds 28 colors and `MAX_PALETTE` is 255 for 8-bit - and their
    "pal4 should hold 16" is answered by index 0 being transparent, which they accepted and which
    also opens the idea of drawing transparency later. They also asked for the **color picker** on `+`
    and for the ability to **change the color a swatch stands for**, and agreed to leave truecolor
    painting out for now.
  - **The picker entry point is known.** `ColorPickerFrame` is a table and
    `ColorPickerFrame:SetupColorPickerAndShow(params)` is a **function** on 12.1.5; `HideColorPicker`,
    `SetColor`, `GetColor` and `colorPickerButton` are nil. The read-back is **`GetColorRGB`**, which is
    why a probe asking for `GetColor` answered nil. The working shape comes from the user's original
    add-on, `C:\Users\bme\OneDrive\WoW\Photofinger\Photofinger.lua` (reference only, **do not modify**),
    which ran on this client family:

        ColorPickerFrame:SetupColorPickerAndShow({
            r = 1, g = 0, b = 0, opacity = 1, hasOpacity = false,
            swatchFunc = function()
                local r, g, b = ColorPickerFrame:GetColorRGB()
            end,
            cancelFunc = function(previousValues)
                -- previousValues.r / .g / .b / .a
            end,
        })

    So the add-on's `+` opens the picker seeded with the current selection, a right click on a swatch
    changes the color that swatch stands for, both are contained and gated on the two method names,
    and `/pf editor` reports which of `SetupColorPickerAndShow` and `GetColorRGB` the client answers.
  - **Option-list model is now implemented.** `colors` is only the swatch-row option list. Opening a
    stored card seeds options from the card palette; a blank card starts with the crayon box; adding a
    color option changes only the swatch row. Painting an option is the step that adds the color to the
    card palette, and only that paint widens a full 4-bit card to 8-bit. The status line now counts
    colors on the card, while the tooltip distinguishes card colors from swatch-row options.
  - **`/pf edit 32` was opening a blank card.** The user expected it to mean "edit my stored card at
    size 32", and the old blank-card behavior made it look like the stored PhotoFinger was deleted.
    `/pf edit [16|32|64]` now opens the stored card and resizes it without saving; `/pf edit new`
    or `/pf edit new [16|32|64]` is the explicit blank-card route.
  - **The color picker and editor layout round.** Selftest closes any picker it opens after each
    control click, `Editor.close()` closes the picker, the description box is a plain multiline
    `EditBox` under the scroll frame (the `InputBoxTemplate` route looked like the wrong text box in
    game), and the footer anchors are written so the info line, buttons and description box sit under
    the card rather than drifting right. Offline: 699 passed, 0 failed.
  - **Picker apply has to be idempotent, and an unchanged recolor must be silent.** The client color
    picker can call `swatchFunc` more than once for one session. `Editor.addColourFromPicker()` now
    tracks a pending swatch option for that picker session, only prints when the base seed first changes
    and a new swatch option is added, and updates that same option on later picker calls. If the picked
    color already exists as an option, it is selected instead of creating a duplicate. Right-click
    recolor also ignores the seed/no-change case, because `Editor.recolourColour()` returns `false`
    unchanged and printing `tostring(false or nil)` produced the user-visible `nil` line.
  - **The description box was still not editable.** A plain multiline `EditBox` under the scroll frame
    needs `EnableKeyboard(true)` as well as `EnableMouse(true)` in this pattern. The scroll frame no
    longer enables mouse itself, because it can eat the click meant for the child, and the EditBox is
    sized explicitly by the window rather than stretched with `SetAllPoints`. The route reported by
    `/pf editor` now includes keyboard/mouse.
  - **A plain `EnableKeyboard` was not enough: the description click target is now a Button.** The user
    still could not click into the box, while the client refuses an `OnClick` script on the `EditBox`
    itself. The window now creates a transparent Button over the viewport (`planFocusButton`), sets
    contained `OnMouseDown`/`OnMouseUp` scripts on the EditBox as a direct focus route, sets
    `OnEditFocusLost` to bring the Button back, and that Button calls `Editor.focus()` and hides itself
    on click so the EditBox can receive later clicks and the caret. `editRoute` names whether the mouse
    script route answered. The selftest checks that the click target exists, calls SetFocus, and steps
    out of the way. This still needs an in game look because it is exactly the widget-foundation class
    of bug that offline can only prove structurally.
  - **Truecolor now disables the paint controls, and the Reduce tooltip tells the truth about the current
    card.** `refreshButtons` asks the same `paintable()` gate the paint path uses: a truecolor card
    disables Pencil, Fill, Erase, Clear and Add, while Reduce stays enabled; the tool click handlers also
    guard themselves so a disabled button cannot still change state through a stray call. `Editor.reduceTip`
    reports the actual next step: truecolor says "truecolor card to 8-bit", 8-bit says "8-bit card to 4-bit"
    with the colors in use and the 15-color room, and 4-bit disables the button and says "already the
    smallest format". `Editor.buttonEnabled` is the selftest seam, and `Tools/shim.lua` now models
    `SetEnabled` and `IsEnabled` instead of no-opping them.
  - **Color picker application is now staged, and an open session cannot retarget.** `swatchFunc` no
    longer mutates the card, palette, swatch row or undo history. It stores only
    `pickerSession.color`; `cancelFunc` marks the session canceled; the session is committed when
    `ColorPickerFrame` hides via a contained `HookScript("OnHide")` fallback to `SetScript("OnHide")`.
    Opening another picker first marks the old session canceled. This fixes the user's report that
    dragging sliders added intermediate swatches, pushed undo levels, and could retarget when the
    picker value hit another existing swatch.
  - **Swatch options now carry explicit card palette targets.** Opening a paletted card seeds one
    swatch per card palette entry, even if two palette entries have the same RGB bytes, and stores the
    target in `optionCards[index]`. Painting with an option maps it to the card palette entry it found
    or added. Recoloring option N changes that option's mapped card palette entry, not the first palette
    entry with the same RGB bytes. Undo snapshots the card, option colors, option card targets, and
    selected option, so the swatch row reverts with the picture. Close discards the editing session
    by calling `Editor.reset()`, so the next `/pf edit` starts from the stored card again.
  - **The ladder and the swatch row are now tied together.** A truecolor card opens with **no tool
    selected**, so Pencil is not falsely marked as the active disabled control. `Reduce` selects the
    pencil as soon as the card becomes paletted. `Reduce` also replaces the swatch row with the
    reduced card palette (`seedOptions(colorsOf(working), true)`) instead of merging stale workspace
    options back in, so 19 pal8 swatches cannot remain as unreachable pal4 swatches. In 4-bit mode,
    `+` widens the card to 8-bit when adding an option pushes the option list past the 15-color pal4
    ceiling. Right click on the image is now an eyedropper: it selects the swatch mapped to the card
    palette entry under the cursor instead of erasing; empty pixels refuse, and truecolor names
    Reduce. The tool tooltips now say left click paints/erases and right click picks.
  - **The description caret route is the client's own multiline edit surface, not an open-time
    `SetFocus`.** The user's rule is that a text field gets focus only when it is clicked, and that the
    caret must be the normal WoW blinking caret rather than an add-on drawing. `Editor.open()` does not
    call `Editor.focus()`, schedule `C_Timer.After`, or hide an overlay button. The editor now tries
    Blizzard's `ScrollingEditBoxTemplate` first, the pattern used by LiteMount's advanced multiline
    text area, and reads the inner edit box from `planScroll.ScrollBox.EditBox`. The template's letter
    counter is hidden when present because PhotoFinger's own counter counts bytes, not letters. If the
    template cannot be created, the fallback is the plain direct multiline `EditBox` with `EnableMouse`.
    Both routes call `SetAutoFocus(false)`, `SetMaxLetters(PLAN_LIMIT)`, `SetMultiLine(true)`,
    `SetAltArrowKeyMode(false)`, set a font, and set only `OnTextChanged`, `OnEnterPressed`, and
    `OnEscapePressed`. `Editor.focus()` remains only as a programmatic route a caller can ask for, and
    `Editor.focusCalls()` counts it so the suite can prove an open-time steal did not come back.
    `editRoute()` reports `template scroll multiline arrows font` when the template answers, or
    `plain direct mouse keyboard multiline arrows font` in the fallback. Offline: 710 passed, 0 failed.
    `/pf editor focus` and `/pf editor clear` are the development debug route for the caret: `focus`
    opens the editor if needed, calls `Editor.focus()`, counts the programmatic focus attempts, and
    prints the client focus state and plan box frame level. The in game look must now confirm whether
    the native caret appears after the user clicks the template-backed description area.
  - **The close button warns before discarding unsaved editor changes.** `Editor.requestClose()` keeps
    the window open and prints the discard warning once when `Editor.contentDirty()` is true. That check
    compares the **current card and description to the saved profile**: the current card is defragmented
    and checksummed against the stored profile `sum`, and the current encoded description is compared to
    the stored profile `desc`. A second request closes and loses the unsaved card or description.
    Each edit, including Undo and Clear, increments `dirtyToken`, and the warning remembers the
    `dirtyToken` it warned at, so a change made **after** the first Close click warns again unless that
    change brings the state back to the saved state. `setPlan()` sets the display baseline and suppresses
    programmatic `OnTextChanged` changes, while a real user text change passes `userInput == true` and
    marks the change token. Save refreshes the saved profile, Return marks the description dirty, and
    reset/open reset the session state. Programmatic cleanup still calls `Editor.close()` directly, so the
    selftest does not leave warnings on screen.
  - **The info line wording stopped pretending the paste cost is compressed.** The short line says
    "about N uncompressed chars"; the tooltip says it is the uncompressed PF1 text and not the stored or
    wire transfer size. The advanced texture line was labelled as drawing runs: "the card draws in N
    horizontal color runs; textures used: N of a pool of 4096". Offline: 699 passed, 0 failed.
  - **The description box is multiline, and Return is text, not Save.** The box is a direct multiline
    `EditBox` child of the editor frame, with `SetMultiLine(true)` and `SetAltArrowKeyMode(false)` asked
    through a method check. Its `OnEnterPressed` handler calls `self:Insert("\n")` when `Insert` is
    available, updates the byte gauge and grows the viewport to `PLAN_MAX_ROWS` lines. The stored
    description is the escaped wire form: `Util.planEncode`
    turns a real newline into literal `\n`, a tab into literal `\t`, and a backslash into a double
    backslash. The Viewer decodes that same form with `Util.planDecode`, so a peer card and the
    user's own card can show multiple lines without putting a raw control byte on the addon channel.
  - **Sixth round: the card the editor saved did not read back in game.** The same two editor checks
    still failed, and the detail that was written to name the cause did its job: it printed
    `stored nothing`, which moved the search from the editor to the store. `Store.setProfile` now
    **decodes the record it just encoded before installing it** and refuses with the reason, so a
    profile that cannot be read back is never written - a card that cannot be decoded is a lost
    PhotoFinger at the next login, and the failure becomes a chat line and a named check instead. A new
    store check saves the shape the editor saves (32x32 8-bit with a 32-entry palette and one painted
    pixel, most colors unused) and reads it back; offline that round-trips, and it is the payload that
    exercises the codec family only the client has (`Store.encode` compresses with capability `"max"`
    and prefilter `"auto"`, so the chosen codec depends on the data, and the zlib family needs
    `C_EncodingUtil`). If that check fails in game, the reason is LibCompress' round trip on that
    payload and not the editor's.
  - **Seventh diagnostic: the reason for the in game refusal was still hidden.** The suite now keeps
    both returns from `Editor.commit`, so `editor/Save writes the profile` prints the `Store.setProfile`
    refusal text instead of just `nil`, and the compare detail prints the attempted defragmented card as
    well as the stored profile. The store suite also probes the **defragmented** one-color card, which is
    the payload the editor actually writes, not only the wide 32-swatch workspace card. Offline: 660
    passed, 0 failed. The next in game run must name the refusing stage: encode, logged encode, decode,
    decompress, deserialize, checksum, or a refusal before the store is reached.
  - **Eighth round named the failure: `Deflate decompression failed` on the defragmented card.** The
    wide 32-swatch payload round-tripped, but the one-color defragmented payload did not: the record
    logged-encoded, logged-decoded, and then `C_EncodingUtil` rejected the Deflate stream. The exact
    codec-vs-encoder split is not proven in game beyond that, but the add-on no longer needs the logged
    channel encoder for SavedVariables. `Store.encode` now base64s the compressed bytes and records
    `enc = "b64"`; `Store.decode` uses base64 for those records and keeps `DecodeLogged` only for older
    records without `enc`. Offline: 661 passed, 0 failed. The in game run must confirm the same Deflate
    payload now reads back.
  - **Ninth round: base64 alone did not remove the in game Deflate failure.** The report said the same
    `Deflate decompression failed` after `Store.encode` had stopped using `EncodeLogged`, so the bad
    bytes were already present after compression/decompression, not introduced by the logged escape
    table. `Codec.Compress` now decompresses its own candidate; if the candidate does not return the
    original bytes, it retries with capability 1 and no prefilter, and only then refuses. This keeps a
    client-only codec family from writing a payload the same client cannot read back. The user also asked
    for a copyable selftest log: `UI/Report.lua` provides `/pf selftest report` and `/pf report`,
    opening an unnamed multiline `EditBox` frame with Ctrl+A/Ctrl+C copy. Offline: 666 passed, 0 failed.
    The in game run must confirm the codec fallback removes the Deflate failure.
  - **Tenth round: isolate the Deflate failure instead of treating the fallback as the fix.** The user
    confirmed the report window is functional but the text field still looked like one line, so the
    report is now a `UIPanelScrollFrameTemplate` viewport whose scroll child is the multiline `EditBox`
    pattern used by installed addons. A new development `/pf codecprobe` prints a copyable report for
    the exact editor payload: direct `Codec.CompressRaw` candidates by capability/filter, the selected
    LibCompress header byte and codec family, raw direct decompression, base64 round trip, logged
    round trip, and the safe wrapper result. The probe is a diagnostic, not a product route: it asks the
    same payload that failed (`32x32 pal8`, one painted pixel, defragmented) and tells the user which
    stage introduced the bad bytes. Offline: 669 passed, 0 failed. The in game run must paste the
    `codecprobe` report if any stage fails.
  - **First codecprobe result narrows the failure.** On 12.1.5 the exact one-color defragmented
    editor card serializes to 1031 bytes. `cap1 none` round trips (LZW, 146 bytes). `max sub` and
    `max rle` round trip (Deflate with prefilter bits 128/64). `max none` and `max auto` select
    raw Deflate (header 4, payload 21 bytes) and **fail before any storage encoder**: raw LibCompress
    decompression fails, base64 and logged stages both return the same bytes back, so base64 and
    `EncodeLogged` are not the cause. The safe wrapper therefore falls back to LZW. The next probe
    step is direct `C_EncodingUtil` output and first-NUL position for the raw Deflate stream, plus
    LibCompress's real decompress reason, because the previous probe discarded the library's second
    return value and could only say `no decompressed data`.
  - **Root narrowed by the direct probe.** The updated codecprobe raised `C_EncodingUtil` itself:
    `C_EncodingUtil:CompressString` returned 21 bytes for the exact 1031 byte card, and the matching
    `C_EncodingUtil:DecompressString` raised `DecompressString(): internal decompression error`.
    The first byte is 99 and the first NUL is at 11. `cap1 none`, `max sub` and `max rle` all
    round trip; only raw Deflate (`header 4`) fails. Therefore base64, `EncodeLogged`,
    `Store.setProfile` and LibCompress framing/filter logic are not the cause. LibCompress is not
    the root, but it did select a candidate the same client cannot read back, so `Codec.Compress`
    now accepts only candidates it can decompress and prefers the smallest verified same-capability
    prefiltered Deflate candidate before falling back to capability 1. Offline: 669 passed, 0 failed.
    The in game run should show `max auto` safe wrapper choosing a verified Deflate sub/rle candidate,
    not raw Deflate and not LZW.
  - **LibCompress r88 is released (`r88-release`) and published to CurseForge.** The library now
    guards zlib candidates with a local round trip and works around `C_EncodingUtil` Deflate
    `0/0` by using Deflate level `1` (`OptimizeForSpeed`). The local `Libs\LibCompress` junction
    points at that commit. Next in game: `/pf codecprobe`, `/pf selftest report`, then save an
    editor card and `/pf view me`; the expected safe wrapper should still select a verified
    Deflate candidate, while raw Deflate candidates are rejected by the library guard or replaced
    by the workaround where appropriate.
  - **Do not call `C_EncodingUtil` from the add-on probe.** The direct probe raised the client error,
    but it also printed `Lua Taint: PhotoFinger`. `/pf codecprobe` now stops before that call and
    stores the exact candidates instead: `/pf codecvars` or `/pf codecprobe` sets
    `_G.PhotoFingerProbe` with `bytes`, `max_none`, `max_sub`, `max_rle`, and `_payload` and
    `_base64` variants. The compressed payload after the LibCompress header is
    `PhotoFingerProbe.max_none_payload`, so the user can call `C_EncodingUtil.CompressString` and
    `C_EncodingUtil.DecompressString` manually and compare the `_base64` text against the same
    payload.
  - **The probe payload is not SavedVariables.** The 1031 byte string is generated by
    `/pf codecvars`; the SavedVariables file stores an encoded profile, currently an older rgb24
    logged record without `enc`. Comparing that file to `PhotoFingerProbe.max_none_payload` is the
    wrong comparison. The manual decompress of `max_none_payload` raised
    `internal decompression error. Lua Taint: *** ForceTaint_String ***`, so the next manual step is
    a fresh compress/decompress chain and the known-good `max_rle_payload` test to separate bytes
    from taint.
  - **The manual chain separated bytes from the prefiltered payload.** The short command
    `print(#PhotoFingerProbe.bytes, #C_EncodingUtil.CompressString(PhotoFingerProbe.bytes,0,0),
    (PhotoFingerProbe.max_none_payload == C_EncodingUtil.CompressString(PhotoFingerProbe.bytes,0,0)),
    pcall(C_EncodingUtil.DecompressString, PhotoFingerProbe.max_none_payload, 0))` proves
    `max_none_payload` is exactly the raw Deflate output and direct decompress fails. The
    second `max_rle_payload` direct-decompress result returning a different string is expected:
    that payload is RLE-prefiltered before Deflate, so direct decompress stops at filtered bytes;
    LibCompress applies the RLE unfilter afterwards.
  - **The exact payload is now in LibCompressTest and the library guards zlib candidates.**
    `C:\Users\bme\source\repos\LibCompress\LibCompressTest\LibCompressTest.lua` has
    `testZlibEdgeCases()` behind `HasZlibCodecs()`, and `photoFingerCardBytes()` builds the same
    1031 byte one-color payload from `string.char(2,32,32,1,56,227,84)` plus 1024 pixel bytes,
    with byte 133 set to 1. `LibCompress.lua` now checks low-six zlib candidates with a local
     round trip before accepting them; a bad raw Deflate candidate is rejected and `:Compress()`
     falls back to auto-filtered/other codecs. This fixes the library symptom without calling
     `C_EncodingUtil` from PhotoFinger. The junction points at the released `r88-release` commit.
     In game `/lctest` shows `943 passed, 0 failed`, `/pf codecprobe` round trips every probe mode
     on 12.1.5, and `max auto` chooses a verified Deflate candidate instead of raw Deflate.
  Still to settle by an in game look: the click-to-pixel mapping, which uses `GetCursorPosition`
  plus `GetEffectiveScale`/`GetLeft`/`GetBottom` - they work in game (the pencil painted where the
  user clicked) but have **not been printed by a probe on 12.1.5**, so `/pf editor` still names them
  - and the multiline `EditBox` paste behaviour, which the template should now make possible. The
  ladder buttons and their tooltips are **not seen in game yet** either. The PF1
  **paste import** is the next increment in the same window.
- **PF object layer and copy received as own is done offline.** `PF.lua` adds `ns.PF` as the
  thin domain object over the existing `Image` + plan text fields: it keeps the old
  `image`, `desc`, `name`, `key`, `when`, `sum` and `source` fields readable for Browser,
  Viewer, Menu, Tooltip and chat, while `description()`, `planText()`, `checksum()`,
  `describe()`, `equals()`, `matches()`, `copyForEditing()` and `copyAsOwn()` are methods.
  `PF.new`, `PF.fromImage` and `PF.fromEntry` wrap saved records and received cache entries;
  SavedVariables still stores plain tables, never metatables.
  - `Store.remember` now stores `ns.PF` objects, and `Store.profilePF()`,
    `Store.setProfilePF(pf)`, `Store.lookupPF(name)` and `Store.copyReceivedAsOwn(name, mode)`
    are the store-side helpers. `/pf copy <name> [image|text|all]` is registered as a normal
    command. Copying refuses when the copied result is already the user's stored PhotoFinger,
    copies text-only peer text into the current image, copies a different received image while
    keeping the current text, and accepts `all` as the default mode.
  - `Viewer.showPF(pf, entry)` is the object route, `Viewer.showProfile()` uses
    `Store.profilePF()`, and `Viewer.showEntry(entry)` wraps the cache entry through
    `PF.fromEntry()` while still using the cache entry as the received-list identity.
  - `Editor.openPF(pf)` never edits a received PhotoFinger in place: it opens a copy through
    `PF.copyForEditing()` and keeps the user's saved profile as the dirty baseline. The editor
    selftest has a draft check that remembers a peer, paints the draft, asserts the received
    image bytes did not change, and forgets the draft entry.
  - `Browser.copySelected(mode)` and the Browser footer **Copy** button copy the selected received
    entry through `Store.copyReceivedAsOwn`. The Browser API itself stays quiet; the button handler
    prints the copied profile.
  - The new `pf` suite is registered, and the Store suite pins copy behavior, the Browser suite pins
    the selected-entry copy path, and the Editor suite pins `Editor.openPF` drafts. Offline:
    **750 passed, 0 failed**. In game the PF/copy selftest path, the Browser Copy button, and a
    quick edit-window test were seen working. A real two-account peer copy/request remains
    unverified.
- **Repository exists**: `galmok/PhotoFinger`, branch `main`, private, GPL-2.0.
  CI is live (`.github/workflows/ci.yml`), packaging runs on tag only.
- **No CurseForge project yet.** `## X-Curse-Project-ID:` is deliberately absent from
  the TOC and `CF_API_TOKEN` is not set as an Actions secret. Creating the project and
  adding the id is one of the last steps; until then the packager only publishes a
  GitHub release.
- **Phase L (LibCompress) is done and released**: r88, CurseForge project 14273, 943
  in-game checks passed. It delivers everything this addon needs:
  `CompressDeflate/Zlib/Gzip`, `sub`/`rle` prefilters, `fcs32String`/`fcs32Hex`,
  `GetLoggedEncodeTable()`, and capability negotiation.
  r88 added the zlib round-trip guard, the Deflate level 0 workaround, PhotoFinger's exact
  one-color card edge test, and retail interface numbers `120105`/`120107`.
- Two decisions from the original plan were **superseded** by r87:
  - the `portable` flag became `:Compress(data, capability)` plus
    `LibCompress.COMPRESS_CAPABILITY`;
  - the protocol does **not** need an `enc=` field, because the LibCompress header byte
    already describes the codec and the prefilter.

## Environment

- Add-on folder: `H:\Games\World of Warcraft\_retail_\Interface\Addons\PhotoFinger`
  - this is also the git working copy.
- Client: retail 12.1.0.
- `Libs\LibCompress` is a **junction** to `C:\Users\bme\source\repos\LibCompress`. Never
  delete a junction with Explorer or `Remove-Item -Recurse`; use
  `cmd /c rmdir "<path>"` or `(Get-Item <path>).Delete()`.
- `Libs\ChatThrottleLib` (v29) and `Libs\LibStub` are ordinary folders.
- **All of `Libs/` is gitignored.** Git must never walk into the junction; it does not,
  because the ignore stops it. The libraries come from `.pkgmeta` externals at build
  time.

## Packaging and CI

- `.pkgmeta` fetches all three libraries as externals and lists them as
  `embedded-libraries`. The TOC loads them from `Libs/` and declares **no**
  `## Dependencies:` - the add-on carries its own copy and there is no download gate.
  A declared dependency must not also be embedded, because the client would then load
  two copies; LibStub's `NewLibrary` returns nil for an equal or higher minor and all
  three libraries bail out on nil, so a second copy is only wasted bytes.
- LibCompress has **no public CurseForge SVN** (`repos.curseforge.com/wow/libcompress`
  answers 401), so its external url is `https://github.com/galmok/LibCompress.git`.
  `curse-slug: libcompress` only records the CurseForge relation for author rewards -
  the `url` is what actually gets fetched.
- ChatThrottleLib is CurseForge project **13662** (slug `chatthrottlelib`), LibStub is
  `libstub`, LibCompress is project **14273** (slug `libcompress`).
- Locally the libraries sit in `Libs/` exactly where the packager will put them:
  `LibStub` and `ChatThrottleLib` are ordinary folders, `LibCompress` is the junction.
  Nothing in `Libs/` is committed.
- CI: hex escape guard, luacheck (warnings fail the build), packager on tag.
- The packager is a bash script, not a container, so `.pkgmeta` can be dry run on
  Git Bash from a throwaway clone (it needs `git` and `svn`, and `-z` because there is
  no `zip`): clone, tag it, then
  `GITHUB_REF=refs/tags/<tag> GITHUB_REPOSITORY=galmok/PhotoFinger GITHUB_SHA=$(git rev-parse HEAD) GITHUB_WORKSPACE=$PWD bash ../release.sh -d -z -l`.
  Verified: the zip carries `PhotoFinger.toc`, `Core.lua`, `Util.lua`, `Codec.lua`,
  `LICENSE` and exactly `Libs/LibStub/LibStub.lua`, `Libs/LibCompress/{LibCompress.lua,
  lib.xml}`, `Libs/ChatThrottleLib/ChatThrottleLib.lua` - every file the TOC names.
- `image.jpg`, `full-pf-lc.json` and `session-pf-lc.md` are gitignored and package
  ignored. `image.jpg` is personal artwork and must never be committed.

## Code layout (agreed)

Delete `PhotoFinger.xml`; load everything from the TOC. Modules over
`local _, ns = ...`, one file each:

`Core` `Util` `UI/Report` `Codec` `Image` `PF` `Store` `Comm` `UI/Viewer` `UI/Editor` `UI/Browser`
`UI/Menu` `UI/Tooltip` `UI/Options` `UI/Inspect`

Stay dependency-free apart from the three libraries; no AceAddon (a lifecycle library is
scope creep and another download gate).

## What exists right now

Loaded by the TOC in this order: `Core` `Util` `UI/Report` `Codec` `Image` `PF` `Store` `Comm`
`UI/Viewer` `UI/Editor` `UI/Browser` `UI/Menu` `UI/Tooltip` `UI/Options` `UI/Inspect`. All
modules share one namespace table via `local _, ns = ...`. `PF` loads after `Image` and before
`Store`; Store wraps profile records and received cache entries in it, and the UI modules read the
backward-compatible fields plus the PF methods. Editor loads after Viewer because
it reads `ns.Viewer.POOL_CAP` and renders through `ns.Viewer.runs`.

- `Core.lua` - `ns.addon` (frame, `Subscribe`/`Unsubscribe`/`Dispatch` event bus with
  pcall isolation, `isInternal`, `Locked`, `InCombat`, `OnLockdown`, `CTL` taken from
  `_G` at `ADDON_LOADED`), `ns.prefix = "PhotoFinger"`, `ns.RegisterCommand`,
  `ns.RegisterTests`, the `/pf` parser and the aggregated `selftest` command. Events
  named with `ns.prefix` are bus-only and never reach `frame:RegisterEvent`.
- `Util.lua` - `ns.Util`: `Print` `Printf` `Errorf` `Split` `Hex` `Unhex` `Noise`
  `ContainsByte` `PrintableOnly` `Now` (ms for timing) `stamp` (server seconds for
  persisted data) `formatStamp` `Bytes`, and the text normalisers `oneLine(text, limit)`
  (control bytes to spaces, cut on a code point boundary), `utf8Cut`, `utf8Split(text, size)`
  (pieces that are each whole UTF-8) and `utf8Clean`.
- `UI/Report.lua` - `ns.Report`: `open(text)` `close` `isOpen` `text` `frame` `editBox`
  `scrollFrame` `closeButton` `failure`. It is the copyable `/pf selftest report` / `/pf report`
  window: an unnamed dialog with a `UIPanelScrollFrameTemplate` viewport containing one multiline
  `EditBox`, Ctrl+A/Ctrl+C copy, a close button, and no named globals. The suite does not assert
  `GetScrollChildFrame()`; that read-back is not safe in game and the visual scroll is settled by an
  in game look.
- `Codec.lua` - `ns.Codec`: `Compress(data, capability, filter, level)` `CompressRaw(...)`,
  `Decompress` `Encode`/`Decode` (addon table) `EncodeLogged`/`DecodeLogged`,
  `ToBase64`/`FromBase64(text, limit)`, `Checksum`/`ChecksumHex`, `capability`, `probeText()`.
  `Compress` decompresses its own candidate; if it does not return the original bytes it tries
  same-capability prefiltered candidates and capability 1, choosing the smallest verified result.
  `CompressRaw` bypasses that fallback for the `/pf codecprobe` diagnostic. `/pf codecprobe` and
  `/pf codecvars` also store the exact probe strings in `_G.PhotoFingerProbe` (`bytes`, `max_none`,
  `max_sub`, `max_rle`, and `_payload` and `_base64` variants) so the user can test `C_EncodingUtil`
  manually without calling it from the add-on. Decodes are wrapped so malformed input returns nil
  instead of raising.
- `Image.lua` - `ns.Image`: `new` `copy` `validate` `serialize` `deserialize`
  `quantize(img, fmt, maxColors)` `setPixel` `setIndex` `setPalette` `colorAt` `indexAt`
  `paletteColor` `paletteSize`
  `checksum` `checksumHex` `describe` `testCard` `formats` `expectedPixelBytes`,
   `toImportText(img)` `fromImportText(text, limit)` `importCost(img)` `defragment(img)`,
   `reformat(img, fmt)`, `emptyPixels(img)` `resize(img, w, h)`, plus
   `IMPORT_MAGIC`/`IMPORT_WRAP`/`IMPORT_LIMIT`, `MIN_DIM`/`MAX_DIM`/`TRANSPARENT`.
   The optional `maxColors` clamps median cut below the format ceiling - the editor needs the
   palette to fit its swatch row - and the shortcut that returns a copy for
   `fmt == img.fmt` is skipped when that clamp would actually reduce the palette.
   `reformat` changes only the storage (palette and indexes carried across untouched) and refuses
   when the palette does not fit the smaller format or either side is rgb24; `quantize` is the lossy
    step and stays separate from it.
- `PF.lua` - `ns.PF`: `new` `fromImage` `fromEntry` `is`, plus methods `hasImage` `planText`
  `description` `displayName` `updated` `checksum` `describe` `canonicalBytes` `equals`
  `matches` `copyForEditing` `copyAsOwn`. PF objects are runtime wrappers over `Image` plus a
  normalized plan string. `PF.normalizePlan`, `PF.imagesEqual`, `PF.matchesImagePlan`,
  `PF.canonicalImageBytes` and `PF.imageChecksum` are the helpers behind identity.
- `Store.lua` - `ns.Store`: `init` `profile` `setProfile` `profileImage` `description`
  `profilePF` `setProfilePF` `lookupPF` `copyReceivedAsOwn` `encode` `decode` `setting`
  `setSetting` `remember` `lookup` `purge` `forget` `order`, and `Store.received` (memory only,
  keyed by lowercased name). Entries are wrapped as `ns.PF` objects but keep their own
  `key`, so the UI can hold an identity rather than a name. `setProfile` decodes the record it
  just encoded and refuses with the reason when it does not read back, so an unreadable profile
  is never installed.
- `Comm.lua` - `ns.Comm`: `receive` `request` `simulate` `allowed` `isFriend`
  `abortAll` `flushQueued` `pending` `transport` (replaceable) `stats` `capability`
  `scenarios` `limits`, plus `POLICY_DEFAULT` and `POLICIES` as the single source for the
  five responder values.
- `UI/Viewer.lua` - `ns.Viewer`: `runs` `show` `showProfile` `showEntry` `close`
  `isOpen` `current` `step` `setZoom` `zoom` `zoomIn` `zoomOut` `frame` `receivedOrder`
  `indexOf` `poolSize` `showPF`, plus `MIN_ZOOM`/`MAX_ZOOM`/`POOL_CAP`.
- `UI/Editor.lua` - `ns.Editor`: `open(startOrSize)` `openPF(pf)` `close` `reset` `isOpen` `refresh` `image`
  `palette` `colour` `cardIndexForOption(index)` `tool` `zoom` `size` `plan` `setPlan` `planDirty()` `setTool` `setColour` `addColour`
  `paint(x, y, which)` `paintAt(box, api, button)` `resize(w, h)` `clearCard` `undo` `canUndo`
  `dirty` `contentDirty` `commit` `estimate(img)` `setZoom` `zoomIn` `zoomOut` `frame` `canvas` `planBox`
  `available(api, box)` `pointer(api, box)` `cellAt(offsetX, offsetY, w, h, pixelSize)`
   `planGauge()` `letterLimit()` `markShown(name)` `swatchMarkShown(index)` `focus()`
   `focusCalls()`
  `addNextColour()` `pageSwatches(delta)` `swatchWindow()` `infoText()` `editRoute()` `checkerCells()` `hoverOn(b, api, lines)`
   `hoverOff(api)` `toolTip(name)` `sizeTip(size)` `swatchTip(index)` `buttonTip(kind)`
   `reduceFormat()` `ladderStep()` `formatName(fmt)`, plus `SIZES`/`MIN_ZOOM`/`MAX_ZOOM`/`MAX_PALETTE`/`PLAN_LIMIT`/`POOL_CAP`/
   `CRAYONS` and the exported layout arithmetic `PADDING`/`MIN_WIDTH`/`HEADER_WIDTH`/
   `FOOTER_WIDTH`/`SWATCH_WIDTH`/`SWATCH_PER_ROW`, which the suite asserts the frame honours. It
   paints any **paletted** card
   (index 0 transparent) with a swatch row that is a **color-option workspace**: opening a card seeds
   its options from the card, `addColour` and the picker add options without rewriting the card
   palette, and painting with an option is what adds it to the card (widening pal4 back to pal8 when
   a 16th card color is needed). It refuses a truecolor card until the user steps it
   down the ladder with **Reduce** (`truecolor -> 8-bit -> 4-bit`), renders through `ns.Viewer.runs` and its own
   texture pool, and `commit` returns the checksum hex it stored. `paintAt` is the click route:
  it takes the surface and the table that answers `GetCursorPosition`, so the checks drive a
  cursor they own instead of replacing a client global. Every control the window creates is
  recorded in a module list, and the suite clicks each one, because a handler naming a function
  that does not exist only fails when a user presses it.
- `UI/Browser.lua` - `ns.Browser`: `open` `close` `isOpen` `refresh` `entries`
  `rowCount` `select` `selectEntry` `selected` `view` `rerequest` `copySelected` `purgeSelected`
  `scrollHeight` `frame`, plus `ROW_H`/`VISIBLE_ROWS`/`MAX_ROWS`.
- `UI/Menu.lua` - `ns.Menu`: `register` `registered` `populate` `onPopulate`
  `playerName` `isSelf` `isFriendlyPlayer` `request` `view` `viewSelf` `purge`, plus `tags`.
  The module is not called `Menu` because the file calls the client framework by its global
  name. `playerName(unit, api)`, `isSelf` and `isFriendlyPlayer(unit, api)` are the add-on's
  general unit resolvers, not menu specific: the tooltip uses them too, and the `api` argument
  is what lets the checks drive a unit world they own.
- `UI/Tooltip.lua` - `ns.Tooltip`: `register` `registered` `available(api)` `lineFor(name)`
  `selfLine` `onUnit(tooltip, unit)`, plus `install(tooltip, api)`, `hooked()` (which route the
  client allowed: `processor`, `hooked` or `script`), `failure()` and `clearFailure()`. The
  collector route is `TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, fn)`,
  which retail has; the script route is `OnTooltipSetUnit`, which Classic Era and TBC have and
  12.1.5 does not. Gated by the persisted `tooltip` setting (default on), and development mode
  adds the line even when nothing is stored.
- `UI/Options.lua` - `ns.Options`: `register` `registered` `handedOver` `category`
  `controls` `available(api)`, plus `POLICY_TEXT` labels and tooltips. The controls it
  registers are recorded in `controls()` because the client's `Setting` object is not
  documented; a dropdown entry also carries `choices`, the function handed to
  `CreateDropdown`. Registration is a silent skip when the client has no settings layout or
  no dropdown family, which keeps Classic loadable.
- `UI/Inspect.lua` - `ns.Inspect`: `register` `registered` `hooked` `entryPoint()`
  `available(api)` `unit(api)` `forSelf(api)` `label(api)` `act` `place(api, parent)`
  `onInspectUnit` `drop(parent)` `placed(parent)` `shown(parent)` `button(parent)`
  `anchoredFor(parent)` `markSize()` `hoverOn(b, api)` `hoverOff(api)`. The button carries the
  mark `PF`; `label(api)` is the sentence shown on hover and printed by the command. Buttons are
  recorded per window rather than one module level button,
  so a check that places one on its own frame can never move or hide the button belonging to
  the user's inspect window. `/pf inspect` is the development diagnostic.

Slash commands: `help` `version` `selftest [report|copy]` `report` `profile`
`testcard [size] [pal8|pal4|truecolor]` `purge` `copy <name> [image|text|all]` `who`
`stats` `policy [value] [name]` `request <name>` `plan <name>`
`inject <scenario> [keep]` `view [name|me]` `zoom [n]` `next` `prev` `browse [name]`
`menu [on|off]` `tooltip [on|off]` `inspect` `edit [new] [16|32|64]` `codecprobe` `codecvars`
`advanced`. Of these, `inject`, `stats`, `testcard`, `tooltip`, `inspect`, `editor`, `codecprobe`,
`codecvars` and `report` are marked development only and are hidden until `advanced` is on. `policy`, `menu` and `advanced` all take a bare call: `policy` prints,
`menu` and `advanced` toggle.

Test suites register themselves with `ns.RegisterTests(name, fn)`; `fn` receives a
`check(label, ok, detail)` callback and the runner totals the result. Suites: core, report,
codec, image, pf, store, comm, viewer, editor, browser, menu, tooltip, options, inspect.

## Phase 0 - skeleton and repairs (done)

- TOC: `## Interface: 11509, 20506, 120100, 120105, 120107` (Classic Era first, no UTF-8 BOM),
  `## SavedVariables: PhotoFingerDB`, `## IconTexture:`, `## Version: @project-version@`.
  No `## Dependencies:` - the libraries are embedded. `## X-Curse-Project-ID:` is added
  when the CurseForge project exists.
- The current TOC loads `Photofinger.xml`/`Photofinger.lua`; the files are
  `PhotoFinger.xml`/`PhotoFinger.lua`. Fix the case, and the
  `addonName == "Photofinger"` comparison against the real folder name `PhotoFinger`.
- Load `Libs\LibStub\LibStub.lua`, `Libs\LibCompress\lib.xml`,
  `Libs\ChatThrottleLib\ChatThrottleLib.lua`.
- Fix the double `SetScript("OnEvent", ...)`.
- ChatThrottleLib is a **global**, not LibStub-based: take `_G.ChatThrottleLib` at
  `ADDON_LOADED` and refuse to send if it is missing. The commented-out
  `LibStub:GetLibrary` line in the old code is a bug.
- Delete `HideBitmapOld` and the debug prints.
- Slash command stub `/pf`, and `/pf selftest`.

## Hard constraints

- Addon channel: prefix at most 16 characters, message at most 255 bytes, NUL illegal,
  10 messages per prefix then 1 per second refill. Every outbound byte goes through
  ChatThrottleLib at `BULK` priority with a per-peer `queueName`; assert 255 bytes
  locally; keep a ~8 msg/s internal limiter as a can't-happen safety net.
- Honour `AreOutgoingAddonChatMessagesRestricted()` and `ADDON_MESSAGE_LOCKDOWN` with
  backoff and a friendly message.
- The client has no pixel readback (`GetTexel` is gone), and image files cannot be read from
  Lua at all. **No preset cards are shipped**, so there is no build-time conversion step; the
  user's own artwork arrives as PF1 text. Drop `image.jpg` and do not add `tools/pfconv.py`.
- All product compression through LibCompress. Add-on paths, including `/pf codecprobe` and
  `/pf codecvars`, must not call `C_EncodingUtil` directly; those commands store the exact
  candidate strings in `_G.PhotoFingerProbe` so the user can call `C_EncodingUtil` manually without
  the add-on tainting the probe.
- Lossy quantization (pal4/pal8) lives in `Image.lua`, never in LibCompress.

## Image model

- `w`, `h`, `fmt` = `rgb24` | `pal8` | `pal4` (one index reserved transparent), palette
  stored in the image header.
- Flow: pixels -> `Image.lua` packing/palette -> `LibCompress:Compress(bytes, cap,
  filter)` -> `GetAddonEncodeTable():Encode()` -> chunks. Inbound reverses it.
- Checksum: `fcs32String` over the **canonical decoded pixels**, not the encoded bytes,
  so re-encoding never changes the digest. Send the printable form with `fcs32Hex`.
- Budget expectations: 32x32 about 300-900 bytes encoded, 2-5 chunks; 64x64 pal8 about
  2-4 KB, 10-20 chunks (roughly 3-6 s at CTL BULK). The editor shows the estimate before
  committing.
- **Wire format decided in phase 1.** `Image.serialize` produces the canonical bytes the
  checksum runs over: `fmt, w, h` as three bytes, then for paletted formats a palette
  count byte and `count * 3` RGB bytes, then the pixel data. Format codes are frozen:
  `1 = rgb24`, `2 = pal8`, `3 = pal4`. pal4 packs two pixels per byte, **high nibble
  first**, and pads the trailing low nibble with transparent. Index 0 is transparent in
  both paletted formats, so the usable palette is 255 / 15 entries, and the palette is
  stored 1-based with no entry for transparent. `MAX_DIM` is 64.
- `Image.validate` rejects an index past the end of the palette, not just past the
  format maximum, so a truncated palette cannot silently turn opaque pixels transparent.
- Quantization is median cut on the unique colours, weighted by pixel count, with the
  split channel first in the comparator so the palette never depends on traversal order
  or on `table.sort` stability. Palette entries a pixel never lands on are dropped.
- Measured offline (pure Lua codecs, no `C_EncodingUtil`, so in game these are smaller):
  32x32 pal8 368 B / 2 chunks, 32x32 rgb24 979 B / 5 chunks, 64x64 pal8 1133 B / 5
  chunks, 64x64 rgb24 3278 B / 14 chunks. Worst case 64x64 rgb24 noise is 12391 B /
  51 chunks, which is the number the budget has to survive.

## Interchange format: PF1

Artwork that comes from outside the game (a browser page, a text file, a paste) arrives as
**PF1** text. It is **not** the wire format: the wire carries compressed, addon-encoded frames
through ChatThrottleLib and never leaves the game. PF1 carries the canonical bytes
`Image.serialize` defines, base64'd, so a person or another program can hold them.

    PF1 fmt=2 w=32 h=32 len=1076 sum=79e2dc0f pal=16
    <base64, wrapped at 64 characters per line>

- `fmt` is the frozen format code (`1 rgb24`, `2 pal8`, `3 pal4`); `pal` is informational and
  only present for paletted formats; `len` is the decoded byte count; `sum` is the same FCS32
  hex `Image.checksumHex` reports, so an imported card and a peer's card show the same digest.
- The body is **exactly** `Image.serialize` output: header, palette, pixels. Nothing is
  compressed. `len=` is what lets a paste that an edit box cut off be reported as truncation
  instead of a checksum mismatch.
- **Alphabet: standard base64** (`A-Za-z0-9+/`, `=` padding), implemented in `Codec.ToBase64`
  and `Codec.FromBase64` - arithmetic only, no bit library. Whitespace (space, tab, CR, LF)
  is ignored anywhere, so a text editor may rewrap it at any width.
- The three library alphabets are **not** usable as a user-facing format and must not be reused
  for it: the addon encode table escapes with `\001` (a control character) and the logged table
  escapes every non printable byte, up to +100% on binary data. Both exist to get bytes through
  a channel; PF1 exists to survive a clipboard, an editor and a SavedVariables string, and to be
  producible by `btoa` in a browser or `base64` / `certutil -encode` on a command line.
- Limits: decoded length at most `IMPORT_LIMIT` = 65536 bytes, dimensions `MIN_DIM`..`MAX_DIM`,
  palette count consistent with the data. `Image.fromImportText` checks the declared `len`,
  the checksum, then `Image.validate`, and returns a reason string for each refusal.
- Measured cost (`Image.importCost` is exact, not an estimate): 32x32 pal8 ≈ 1.5 K characters
  (1076 canonical bytes), 64x64 pal8 ≈ 6.7 K, 64x64 pal4 ≈ 4 K, 64x64 rgb24 ≈ 16.6 K. 32x32
  pal8 is the size that pastes in one go.
- **A browser page must not reimplement LibCompress.** Byte identity with our deflate/huffman +
  `sub`/`rle` prefilters is a large brittle surface and a mismatch is invisible until a decode
  fails. The page quantizes and previews (it needs the palette anyway), then emits PF1; the
  add-on compresses once for SavedVariables and once more for the wire. If paste ever needs to
  shrink, the safe step is a shared trivial RLE in ~30 lines on both sides, never DEFLATE.

## Editor plan

`UI/Editor.lua` is the phase 4 surface that makes an own card real; `Store.setProfile` and
`/pf testcard` are the only other ways to get one. Agreed shape, in this order:

1. **In-game painter - built, offline verified, no in game look yet.** A grid on `Image.new` /
   `setIndex` / `setPalette` / `quantize`, drawn through the Viewer's run-length rendering:
   pencil, fill, erase (right click erases), 16/32/64 size buttons that resize the card and keep
   the pixels that still fit, transparent index 0, undo 24 deep, Clear, the `.plan` line, a live
   cost line from `Image.importCost` (PF1 characters and canonical bytes), and **Save** through
   `Store.setProfile`. `commit` hands back the checksum hex, because that is the number a person
   compares against a paste or a peer's card. The window follows the Viewer's chrome rules:
   `ns.dialogBackdrop`, header and footer bands so no control sits on the picture, `DIALOG`
   stratum, `SetToplevel(true)`, raise on mouse down, wheel zooms.
   Settled by that increment:
   - **No colour picker.** Nothing about a colour picker has been probed on this client, so the
     palette is a fixed **crayon box** (`Editor.CRAYONS`) capped at `MAX_PALETTE` 32 swatches;
     `addColour` is the seam a future picker would call, and it refuses when the box is full. A
     card loaded for editing is quantized with that cap, which is why `Image.quantize` takes
     `maxColors`.
   - **Undo snapshots before the change.** The first build pushed the copy afterwards, so undo
     restored the state the user had just created. A refusal pushes nothing, and a change that
     turns out to do nothing pops the snapshot it had pushed.
   - **A blank card gets a blank description.** Opening the stored card (or a passed image) seeds
     the description box from `Store.description()`; `/pf edit 32` seeds nothing, or the old plan
     would be quietly saved onto a card meant to be new.
   - **Every control is recorded and clicked by the suite.** The Clear button pointed at
     `Editor.clear()`, which does not exist: offline every API level check passed and the user
     would have met a Lua error on the first click. `build()` records each button and the
     description box, and the suite calls every handler in a contained pcall.
   - **The click route takes its api.** `paintAt(box, api, button)` resolves the pointer from the
     surface and the api it is given, so the checks hold their own `GetCursorPosition` instead of
     replacing the client global during the user's own `/pf selftest`.
   - **Unprobed client API:** the click-to-pixel mapping uses `GetCursorPosition` plus
     `GetEffectiveScale`/`GetLeft`/`GetBottom` (documented and widely used, never printed here),
     and the description `EditBox` is created **without a template** because no edit box template
     name has been probed; `available(api, box)` names the part the client did not answer and
     `/pf editor` prints it. The in game look is what decides these.
2. **PF1 paste import.** A multiline `EditBox` and a `Paste`/`Load` button: `fromImportText` →
   preview → confirm → `Store.setProfile`. **Never the chat box**: long text there is split into
   real chat messages. Measure the multiline paste ceiling (`SetMaxLetters`, truncation) in game
   before choosing a chunked-paste size; if one paste is not enough, accumulate lines with a
   progress line and parse only on commit.
3. **`pfedit.html`**, a single local page (opened with `file://`, no network, no install):
   load or drop an image, downscale/crop to 16/32/64, median-cut to pal4/pal8 for the preview,
   show the palette and the same cost line, and a **Copy PF1 text** button using
   `navigator.clipboard` so Ctrl+V in game works. The add-on also accepts `rgb24` and calls
   `Image.quantize`, so the page's palette work never has to match Lua bit for bit.
4. Later, if 64x64 paste turns out to be painful: a SavedVariables route for the same PF1 text
   (a field read once at load), which has no length limit.
- `tools/pfconv.py` is **dropped**: no preset cards are shipped, so no build-time Python step.
  Users never run Python; they have a browser, which is what the page is for.

## Viewer rendering

- There is no pixel readback, so an image is drawn as one colour texture per
  **horizontal run** of identical opaque pixels. Runs never span a row, and
  transparent pixels emit nothing.
- Measured run counts (test card, offline): 32x32 = 395 runs against 1024 pixels,
  64x64 = 1315 against 4096. The format does not matter - pal8 and pal4 quantize to the
  same regions. Worst case is a 64x64 noise image at one run per pixel = 4096.
- `POOL_CAP` is therefore **4096**: the legal worst case at `MAX_DIM` must render rather
  than be refused. A cap of 2048 was the first guess and would have rejected a legal
  64x64 image. The selftest pins this with `viewer/the pool covers the worst case at
  MAX_DIM`.
- Textures are created once, reused across images and zoom changes, and released from
  `count + 1` upwards. Zoom is an integer pixel size applied per texture; there is no
  shared `PIXEL_SIZE` to mutate.
- The frame sizes itself to the image and is draggable but **not** resizable:
  `SetResizable` alone gives no grip, and a resized frame would clip content that is
  anchored to the frame rather than scaled.
- `showEntry` refuses while `ns.addon.Locked()` is true, which keeps frame creation out
  of the combat lockdown path.
- Layout: a **header band** (name at the left, close button at the right) above the image
  and a **footer band** (`-`/`+`, status line, `.plan` line) below it. `HEADER` and
  `FOOTER` are those band heights and `fit` adds both to the frame height, so no control
  can ever land on the picture. The first build put the buttons in the same 34 px strip
  as the two text lines and they sat on top of the icon.
- The wheel **zooms**; paging is `/pf next` and `/pf prev` only. One wheel cannot do both
  without the user guessing which one it is.
- `zoomIn`/`zoomOut` are public so the buttons, the wheel and a future Browser toolbar
  all go through the same clamp, and the harness can call them directly.

## Browser

- A scrolling list of `Store.received`, newest first. A row is **name** plus one info
  line (`describe + received time`, and the checksum only in advanced mode). The `.plan`
  text is deliberately **not** in the list - it belongs to the Viewer, and showing it
  made the rows unreadable. Rows are `Button` frames inside a
  `UIPanelScrollFrameTemplate` scroll child whose height is `rowCount * ROW_H`; the
  template derives the scroll range from that height, so nothing sets the range by hand.
  The template puts its scrollbar just **outside** the right edge of the scroll frame, so
  the scroll frame is inset by `SCROLLBAR` or the bar hangs off the window.
- Left click selects, right click selects **and** opens the Viewer. The footer has
  `View`, `Copy`, `Re-request` and `Purge`, enabled when something is selected, with
  `View` additionally requiring an image so a plan-only entry cannot be "viewed". `Copy`
  uses `Store.copyReceivedAsOwn(..., "all")`, so it copies image and text when both exist,
  refuses when the result is already the user's stored profile, and the Browser API itself
  stays quiet; the button prints the copied profile.
- `Store.remember` dispatches `PhotoFingerReceived` on the existing event bus; the
  Browser refreshes when it hears that and it is open, so a finished transfer appears
  without reopening the window.
- Selection is held as `selectedKey`, the entry's own `key`, not a name: entries carry
  `key` precisely so a purge or a rename cannot leave the UI pointing at the wrong
  person. `refresh` drops a selection whose entry is gone **before** painting, or a
  stale key would highlight a row that no longer belongs to it.
- `MAX_ROWS` is 64. Beyond that the list shows the newest 64 and the status line says
  `N received, showing 64`; the cache is memory only, so a hard cap is honest.
- `Browser.refresh()` populates `entries()` before the window exists but must not paint
  before `build()` has created `scrollChild`.

## Advanced mode

- `ns.advanced()` reads the persisted `advanced` setting; `/pf advanced` (or
  `on`/`off`) toggles it. It is off by default and gates everything that is only useful
  while developing.
- `ns.RegisterCommand(name, help, handler, advanced)` - the fourth argument marks a
  command as development only. `inject`, `stats`, `testcard`, `tooltip`, `inspect` and `editor`
  are marked; `usage()`
  hides them and prints how many are hidden, but always lists `advanced` itself so the
  gate is discoverable.
- What it reveals: the checksum in the Browser info line, and the run/texture count in
  the Viewer status line. Anything else diagnostic belongs behind the same flag rather
  than on the face of the UI.

## Window chrome

- Both windows use `ns.dialogBackdrop` from `Core.lua` - the stock
  `Interface\DialogFrame\UI-DialogBox-Border` with `edgeSize = 32` and insets around 11.
  `edgeSize` must match the corner size of the art: an `edgeSize` of 12 tiles the 32 px
  border and draws a thin ring just **inside** the frame edge, which is what the first
  build looked like.
- Both windows are `SetFrameStrata("DIALOG")` and `SetToplevel(true)`, and raise
  themselves on `OnMouseDown`. They share a stratum, so whichever was clicked last is
  the one on top; `showEntry` and `open` also `Raise()` so opening the Viewer from the
  Browser puts the Viewer in front.
- The title is **centred** in the header band (`SetJustifyH("CENTER")` between a TOPLEFT
  and a TOPRIGHT anchor), because that is what retail panels do.
- There is **no Escape handling**, on purpose. In retail Escape belongs to the window
  anchoring system, and joining it would make these windows snap to other panels and
  displace them. The close button is the dismissal. Do not add a global Escape hook: it
  swallows the key while the user is typing or has a popup open.
- Retail hands out **FileDataIDs, not texture paths** - `GetTexture()` returns `374155`,
  not a filename. Hardcoding those numbers would break across client versions and the
  other interfaces in the TOC, so nothing in this add-on refers to a FileDataID.
- The Browser API does not print. `rerequest()` returns the transfer id and
  `purgeSelected()` returns the name it forgot; the button handlers produce the chat
  feedback. A suite that calls the API then stays quiet.

## Protocol v2

- Prefix `PhotoFinger` (11 characters), whisper only. Every frame goes through
  ChatThrottleLib at `BULK` with a per-peer `queueName` of `PhotoFinger:<name>`. CTL
  **errors** above 255 bytes, so assert the length locally before calling.
- Data frames are compact binary: `D` + 8 byte transfer id + 2 byte chunk index + payload.
  Overhead is 11 bytes, so a chunk carries at most 244 bytes. The index is a **base 255
  pair** (`floor((i-1)/255)+1`, `((i-1)%255)+1`), not a big endian integer: a plain
  16 bit index puts a literal NUL in the high byte of every frame under 256 chunks, and
  NUL is illegal on the addon channel. This only showed up in the harness.
- Control frames are printable: `<OP> v=2 t=<id>[ k=v]...`. One byte opcode, single
  space separated fields. `T` is the exception: everything after the fields is free text.
- Opcodes and their fields:
  - `Q v=2 t=<id> c=<cap>[ p=1]` - request; `p=1` asks for the `.plan` text only.
  - `S v=2 t=<id> c=<cap> n=<chunks> len=<bytes>` - responder accepts and announces size.
  - `H v=2 t=<id> w= h= fmt= sum= n= len= c= p=` - image header, ahead of the chunks;
    `p=` is the number of `T` pieces that follow, so completion needs all chunks and all
    plan pieces.
  - `D<id><index><payload>` - one chunk.
  - `T v=2 t=<id> i=<piece> <text>` - `.plan`. 512 characters does not fit in one 255
    byte message, so the plan is split into pieces of at most 200 characters.
  - `K v=2 t=<id>` - complete, checksum verified.
  - `N v=2 t=<id> r=<reason>` - refuse or abort.
- Reasons: `busy policy combat locked size version rate sum timeout unknown`.
- `emit` is the single choke point and asserts, in order: length, no NUL, not locked
  down, internal limiter. The lockdown check lives there rather than in the transport so
  it still holds when the transport is replaced by the harness.
- Flow: `Q` -> `S` -> `H` -> `D`* -> `T`; the requester runs `fcs32` over the
  concatenated chunk payloads and answers `K`, or `N r=sum`. A `T` whose image fails is
  discarded.
- Payload bytes are `Encode(Compress(Image.serialize(img), min(both capabilities),
  "auto"))` through the addon encode table. Capability 1 is the floor; `c=` carries
  `LibCompress.COMPRESS_CAPABILITY`.
- Limits: 64 KB payload, 1024 chunks, 2 concurrent inbound transfers, 30 second timeout,
  2 second per sender reply cooldown, duplicate suppression by checksum.
- `Comm.transport` is replaceable, which is what lets the whole state machine run in the
  offline harness and under `/pf inject` with a single account.
- Policy: request/response only, unsolicited `H`/`D`/`T` dropped unless a request is
  outstanding. Default responder set party + raid + guild + friends, configurable from
  friends-only to everyone.
- Combat: `PLAYER_REGEN_DISABLED` refuses, kills in-flight transfers and discards
  partial data; outgoing requests are queued and flushed on `PLAYER_REGEN_ENABLED`; no
  frame creation from remote events while locked down.
- Description: `.plan` text up to 512 characters, sent with the image (`H`+`T`) or alone
  (`T`), on `SendAddonMessageLogged` with `GetLoggedEncodeTable()`; image bytes stay on
  the normal addon channel. Reception is `CHAT_MSG_ADDON_LOGGED`, also combat-gated.

## Storage

- `PhotoFingerDB = { version, profile = { w, h, fmt, image, desc, sum, updated },
  settings, layout }`.
- `profile.image` is `ToBase64(Compress(Serialize(img), "max", "auto"))`, and the record
  carries `enc = "b64"`, so SavedVariables stays printable text. `"max"` is correct here
  because there is no peer; on the wire the capability must come from the handshake. Older
  records without `enc` are read through `DecodeLogged` for compatibility.
- Received PhotoFingers are **memory only**, with `/pf purge`. Migrate from the old
  `PhotofingerSavedBitmapData`, which is cleared once migrated.

## Phase 4 surfaces

The point of the add-on is that sending is easy, so the ranking of surfaces is a design
decision, not an implementation detail:

1. **Unit right-click menu - the primary way to send and request.** `Menu.AddItems` is
   **gone in 12.1.5** (`type(Menu)` is `table`, `type(Menu.AddItems)` is `nil`), and so
   is the legacy `UnitPopup` surface (`UnitPopup_OnUnits`, `UnitPopupButtons`,
   `UnitPopup1` all nil). The framework is still there, reshaped. `Menu` has **no
   metatable**, so these seven are the whole namespace:

       CreateMenuElementDescription  CreateRootMenuDescription  GetManager
       GetOpenMenuTags               ModifyMenu                 PopulateDescription
       PrintOpenMenuTags

   What the addons installed here that run on this client actually call (PetTracker,
   Sushi 3.2):

       Menu.ModifyMenu('MENU_WORLD_MAP_TRACKING', function(_, drop) ... end)
       MenuUtil.CreateContextMenu(self, function(_, drop) ... end)
       MenuUtil.CreateRootMenuDescription(MenuVariants.GetDefaultMenuMixin())
       Menu.PopulateDescription(cb, self, root)
       Menu.GetManager():OpenMenu(owner, root, anchor)
       Menu.GetManager():CloseMenus()

   The second argument of the callback is the item builder, and the item methods are
   `CreateTitle`, `CreateDivider`, `CreateCheckbox(label, getter, setter, key)`,
   `CreateRadio(label, getter, setter, key)`, `CreateButton(label)` (a submenu parent),
   `CreateTemplate(name)` with `AddInitializer`, `SetTag`, `SetMinimumWidth`,
   `SetTitleAndTextTooltip`.

   `ModifyMenu` keys off a **tag** that the menu's own code sets with `SetTag`, and
   `GetOpenMenuTags`/`PrintOpenMenuTags` exist to discover tags. The open question is
   whether the unit menu sets one at all: PetTracker monkey patches Blizzard's
   `Setup_Dropdown` just to add `rootDescription:SetTag('MENU_WORLD_MAP_TRACKING')`,
   because Blizzard forgot it, and `ModifyMenu` against an untagged menu does **nothing
   silently**.

   Probed so far, right-clicking a player nameplate:

   - `hooksecurefunc(Menu.GetManager(), "OpenMenu", ...)` never fired. Either the unit
     menu is not opened through the manager, or `GetManager()` hands out a fresh object
     per call and the hook was attached to a throwaway.
   - `hooksecurefunc(MenuUtil, "CreateContextMenu", ...)` **did** fire. So
     `MenuUtil.CreateContextMenu(owner, setupfn)` is the choke point every right-click
     menu goes through. The owner argument is nil, so the unit cannot come from it. It has
     to come from the description the setup callback receives, which is exactly what
     `ModifyMenu`'s callback is handed - there is no `Menu.GetSelectedData()` in this
     client, the seven functions above are the whole namespace.
   - `C_Timer.After(4, function() Menu.PrintOpenMenuTags() end)` armed and then a player
     right-clicked printed **nothing**, so the unit menu is not in the manager's open-menu
     list either. Combined with the dead `OpenMenu` hook that points at
     `MenuUtil.CreateContextMenu` being a **legacy** wrapper over the old dropdown system
     rather than a call into the new manager.
   - Legacy globals: `ToggleDropDownMenu` is a **function**, but `UnitPopup_ShowMenu`,
     `DropDownMenu_Initialize` and `UIDROPDOWNMENU_OPEN_MENU` are all nil. So the old
     dropdown system is not the unit menu's implementation either.
   - The call is `MenuUtil.CreateContextMenu(nil, function)`: `ARGS 1:nil 2:function`.
     The owner really is nil (which is why the earlier probe printed `nil nil` - `o` was
     nil, not an unnamed frame), and the second argument is a setup callback, which is the
     new framework's shape. So the unit is captured in Blizzard's closure and the add-on
     has to read it off the description the callback receives.

   Read the description and its tag by wrapping the call once (a probe only - it taints a
   Blizzard global, `/reload` to undo), then right-click a player:

       /run do local f=MenuUtil.CreateContextMenu MenuUtil.CreateContextMenu=
            function(o,cb,...) return f(o,function(l,d,...)
            print("D",type(d),l,d and d.GetTag and d:GetTag())
            return cb(l,d,...) end,...) end end

   **SetRoleButtons** (downloaded to `C:\Users\bme\Downloads\SetRoleButtons`, not
   installed) is the missing piece: it adds role buttons to unit menus, so the unit menus
   **do** set tags, and it shows how to read the unit:

       Menu.ModifyMenu("MENU_UNIT_SELF", function(owner, rootDescription, contextData)
           local unit = contextData.unit
           rootDescription:Insert(MenuUtil.CreateRadio(label, getter, setter), 6)
       end)

   Tags it names: `MENU_UNIT_SELF`, `MENU_UNIT_PARTY`, `MENU_UNIT_RAID_PLAYER`. The
   callback is `(owner, rootDescription, contextData)` and **`contextData.unit` is the
   unit**, which is exactly what a send/request item needs. Its own annotation calls the
   second argument a `RootMenuDescriptionProxy`. Elements can be created standalone with
   `MenuUtil.CreateTitle` / `CreateDivider` / `CreateRadio` and placed at an index with
   `rootDescription:Insert(element, index)` instead of being appended with
   `rootDescription:CreateX(...)` - that is how it controls position. (`MenuUtil:CreateDivider()`
   in that file is a colon call, i.e. it passes `MenuUtil` as the first argument; use dot
   calls.)

   That addon's TOC says `## Interface: 20505` (Classic Era), so it is a strong hint and
   not proof that these tags survive in 12.1.5. **Verified in game**: after

       /run Menu.ModifyMenu("MENU_UNIT_SELF",function(o,d,c)
            d:CreateTitle("PFTEST "..tostring(c and c.unit)) end)

   right-clicking your own portrait shows `PFTEST player`. So `ModifyMenu` works, the
   description is the item builder, and `contextData.unit` is the unit (`"player"` for
   self). The unit menu is therefore a real surface, and the chat-link fallback stays in
   reserve only for menu types that turn out to have no tag.

   Still unknown: the tags for the menu types that matter most - nameplate, guild roster,
   friends list, chat link, target frame. Discover them by wrapping the description
   factory once (probe only, `/reload` to undo) and opening each menu in turn:

       /run do local f=Menu.CreateRootMenuDescription Menu.CreateRootMenuDescription=
            function(...) local d=f(...) local s=d.SetTag
            d.SetTag=function(_,t,...) print("PF-TAG",t) return s(_,t,...) end
            return d end end

   **Tags found that way in 12.1.5** (typed by hand; `MENU_CONTECTS_MENU` is **not** a
   typo for `MENU_CONTACTS_MENU` - the user checked, so that is what the client prints):

       MENU_UNIT_SELF   MENU_UNIT_PLAYER   MENU_UNIT_ENEMY_PLAYER   MENU_UNIT_TARGET
       MENU_UNIT_PET    MENU_FRIENDS_STATUS   MENU_CONTECTS_MENU

   `MENU_UNIT_PLAYER` is the one that matters most: it is the menu for **another** player,
   which is what a request needs. The prefix is not uniform - `MENU_FRIENDS_STATUS` and
   `MENU_CONTECTS_MENU` have no `_UNIT_` - so never assume a tag name and never "correct"
   one: read it and use it verbatim. The last two also fire without an explicit
   right-click, so a tag is not proof of a context menu.
   Not yet observed: guild roster, party and raid (SetRoleButtons names `MENU_UNIT_PARTY`
   and `MENU_UNIT_RAID_PLAYER`); registering a tag that does not exist is harmless,
   because `ModifyMenu` against an unknown tag does nothing at all.

   The framework is used for far more than right-click menus: opening profession windows,
   reputation tabs, currencies and even crossing the safe-zone boundary all print tags, and
   there is a `MENU_UNIT_OTHERPET` as well. Only the unit tags are interesting here, and
   **no items go on the enemy-player or pet menus** - you cannot request a card from a
   hostile player and a pet is not a player.

   `UnitName(unit)` returns the name without the realm, and `Store` keys and `Comm.request`
   both use that short name, which is also what `C_FriendList` wants. Cross-realm requests
   are therefore unproven territory: if they fail, look there first, and do not fix it by
   mixing `UnitName`'s second return value into the keys without checking what the addon
   channel and the friend list expect.

   The `ModifyMenu` callback runs **every time the menu opens**, which is what makes
   conditional items possible: check `Store.lookup(name)` inside the callback and only
   create `View PhotoFinger` when there is something to view. Still to be settled before
   writing the items: what `contextData.unit` is per tag - a unit token such as `target`
   or `nameplate1`, or something else - because the item needs a player name and
   `UnitName(u)` must not be called with nil. A probe that built a menu item for
   `MENU_UNIT_PLAYER` raised `attempt to call a nil value`, so the argument shape for
   that tag is not confirmed to be the `(owner, rootDescription, contextData)` that
   `MENU_UNIT_SELF` handed over. Read it with a probe that only prints, never calls a
   method on an argument, then open the menu:

       /run Menu.ModifyMenu("MENU_UNIT_PLAYER",function(a,b,c)
            print("PF",type(a),type(b),type(c),c and c.unit,
            b and b.GetTag and b:GetTag()) end)

   Tags cannot be read by typing a command, because focusing the chat box closes the
   menu. Read them from a timer instead - run this, then right-click a player and touch
   nothing:

       /run C_Timer.After(4,function() Menu.PrintOpenMenuTags() end)

   If the unit menu has a tag, `Menu.ModifyMenu(tag, ...)` is the send/request entry
   point. If it has none, the primary send path falls back to the chat link
   (`hooksecurefunc("SetItemRef")`, listed under phase 5) plus `/pf request <name>`, and
   the Inspect button moves up the ranking. Do not invent a menu API: an add-on that
   calls a nil function fails at the moment the user right-clicks, which is the worst
   possible time to find out.
2. **`GameTooltip` line - passive, read only. Written and hooked through the tooltip data collector: `UI/Tooltip.lua`.**
   It adds one line naming what is stored for the unit under the cursor - `PhotoFinger: 64x64 pal8  2026-10-17 14:22` for another player,
   `my PhotoFinger: 32x32 pal8  <updated>` for self. **Nothing stored means no line at all**,
   not a `no PhotoFinger` line: a line on every tooltip in the game is noise, and the plan's
   `no PhotoFinger` wording is deliberately dropped. The unit resolver is `ns.Menu.playerName`
   / `ns.Menu.isSelf`, so pets, creatures and unresolvable units get nothing. The persisted
   `tooltip` setting (default on) is a checkbox in the options panel and is read at tooltip
   time, so it needs no re-hook. It is awareness and discovery only: a tooltip cannot carry a
   button, so it must never be presented as the way to send.

   **`OnTooltipSetUnit` does not exist on `GameTooltip` in 12.1.5.** Both script calls reject
   the *name*: `GetScript("OnTooltipSetUnit")` raises `bad argument #2 to '?' (Usage: local
   script = self:GetScript(scriptTypeName [, bindingType]))` and `HookScript` answers with its
   own usage line the same way. AllTheThings hooks `OnTooltipSetUnit` in its installed source,
   which proves the name used to exist, not that this client has it - and it also contains the
   call, which is why it never surfaced the problem. `OnShow`, `OnHide` and `OnUpdate` **are**
   known names and each already has a Blizzard handler.

   What the frame does expose, probed: `SetUnit`, `GetUnit`, `SetBagItem`, `ClearLines` and
   `SetOwner` are functions; `SetItem`, `GetUnitID` and `GetTooltipCompareTo` are nil. Wrapping
   the method is **not** a route: `SetUnit` exists and `hooksecurefunc(GameTooltip, "SetUnit",
   fn)` installs without error, but it never fires for a unit tooltip, because the collector
   drives the tooltip rather than calling that method through the Lua table. The earlier
   conclusion that "no data collector namespace is reachable" was a probe of the wrong names -
   `C_TooltipDataCollector`, `C_DataCollector` and the `GameTooltipDataCollector*` guesses are
   indeed nil, while the real API is

       TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, fn)  -- (tooltip, data)

   with `tooltip:GetUnit()` answering `name, unit`. That is the route `install` takes on this
   client; the script route stays second because Classic Era and TBC in the TOC have it, and
   `hooked()` reports which one the client allowed. A post call processor cannot be
   unregistered, so it is registered once at `ADDON_LOADED` and the callback is contained.
3. **`InspectFrame` button - the inspected player: ask for a card, or open the one stored.** A
   button, not a tab: a 4th tab is phase 5 and guarded. The plan's original API names were
   **probed in 12.1.5 and most of them are wrong**:

       /run print(type(InspectFrame), type(InspectUnit), type(InspectFrameUnit),
            type(InspectFrame_Show), type(GetInspect))
       ->  nil  function  nil  nil  nil

   - `InspectFrame` is **nil at `ADDON_LOADED`** and exists once the window has been opened
     (name `InspectFrame`, 338 x 424), so the module cannot hook the frame at load time: it
     has to create and place its button when the frame first appears.
   - **`InspectUnit` is a function** (`/run print(InspectUnit)` gives `function:
     000001F7...`), i.e. the "inspect this unit" entry point, **not** a unit token. The old
     plan's assumption that the inspected unit is readable from that global is false.
   - `InspectFrameUnit`, `InspectFrame_Show` and `GetInspect` do not exist.
   - `INSPECT_READY` registers fine; **`INSPECT_UNIT_CHANGED` is not an event** -
     `RegisterEvent` raised `Attempt to register event "INSPECT_UNIT_CHANGED"`.

   The two remaining questions are **answered**:

       /run print(InspectFrame and InspectFrame.unit, type(InspectFrame and InspectFrame.unit))
       ->  target  string
       /run print(InspectFrameTab1 and InspectFrameTab1:GetName(), InspectModelPane1,
            InspectPaperDollFrame)
       ->  InspectFrameTab1  nil  table: InspectPaperDollFrame

   So the inspected unit lives in **`InspectFrame.unit`, a unit token** ("target" for an
   inspect opened from a target), which the add-on hands to `ns.Menu.isSelf` - the same
   resolver the menu and the tooltip use. `InspectFrameTab1` and `InspectPaperDollFrame`
   exist; `InspectModelPane1` does not.

   **`UI/Inspect.lua` is written and offline verified.** It places one `UIPanelButtonTemplate`
   button, not a tab, and the button **follows the unit being inspected**: a friendly player
   with nothing stored gets *Request PhotoFinger*, one with a card stored gets *View
   PhotoFinger*, and self gets *My PhotoFinger* when a card is stored. A pet, a creature, a
   hostile player or an unresolved unit gets no button, because the label comes from
   `ns.Menu.playerName` / `ns.Menu.isSelf` - the same resolvers the menu and the tooltip use,
   so the surfaces cannot disagree.

   The first build showed the button **only for self**, and the in game run killed that design:
   **12.1.5 has no self inspect** - `/inspect` with nothing targeted does nothing at all, so a
   self only button is unreachable code. It also anchored the button to the tab strip, which
   the user could not see behind the window's own artwork; the button now sits under the window's
   close button (`TOPRIGHT` to the close button's `BOTTOMRIGHT`, -10) with a top-right corner
   fallback, because the close button is the one part of this window whose position is known for
   sure. `InspectFrame.CloseButton` is tried first and then the named
   `InspectFrameCloseButton` global; `anchoredFor(parent)` records which anchor was used, since
   `SetPoint` is invisible to the harness.

   The button is created when the window exists, because it cannot be created at load time:
   `hooksecurefunc(_G, "InspectUnit", PFInspect.onInspectUnit)` runs **after** the client's own
   call, so the frame is there by then, and `INSPECT_READY` is the second chance for a client
   whose entry point differs. `place(api, parent)` takes both as arguments: the checks pass a
   frame they create themselves, which is a real frame on every client, so the placement
   assertions do not depend on whether the user happens to have an inspect window open during
   `/pf selftest`, and buttons are recorded **per window** so the suite can never move or hide
   the button belonging to the user's window. `drop(parent)` releases one. `place` refuses a
   parent that is not a real widget, because a stand in api is a plain table and `CreateFrame`
   would raise on it in game. `/pf inspect` (development only) reports the entry point type the
   client offered at register time, the hook route, the inspected unit, whether it is self, the
   label the button would carry, which anchor was used and whether the button is shown.
   Offline: 466 passed, 0 failed. **The behaviour is confirmed in game**: the button follows the
   inspected player, both labels are right, the click sends the request, hostile and creature
   targets add no button, and `/pf inspect` reports the anchor. What the in game look changed is
   the **shape**: the first build was a 140 px button labelled with the action, and it covered
   the window's own text. The button is now a 40 x 22 square marked **`PF`**, held off the window
   edge and below the close button by 8 px, and the hover line names the action the click would
   take. `hoverOn(b, api)` takes the tooltip from `api`, so the checks drive a tooltip they own
   instead of reading harness fields off the client's `GameTooltip`, and it is contained, because
   a hover nicety must never be what raises over the user's own window. `markSize()` is asked for
   the size instead of reading `GetWidth()` back: the client hands geometry out as floats.
4. **Options panel** via `Settings.RegisterAddOnCategory` plus one of the two category
   registrations: `Settings.RegisterCanvasLayoutCategory` (own frame, more control) or
   `Settings.RegisterVerticalLayoutCategory` (Blizzard lays it out). Register the category
   only once. It owns the responder policy, the `advanced` toggle and the `menu` toggle.
   SetRoleButtons shows the vertical route working with `Settings.RegisterProxySetting(category, name, type, label, default, getter, setter)`,
   `Settings.CreateCheckbox(category, setting, tooltip)`, `Settings.CreateSliderOptions`
   and `Settings.CreateSlider`; that addon's TOC is Classic Era, so it was confirmed on
   this client instead. **All six are functions in 12.1.5**: `RegisterCanvasLayoutCategory`,
   `RegisterVerticalLayoutCategory`, `RegisterAddOnCategory`, `RegisterProxySetting`,
   `CreateCheckbox` and `CreateSlider`. `CreateDropdown` is a function and
   `MinimalSliderWithSteppersMixin` is a table, but `CreateDropdownOptions` is **nil** - the
   dropdown exists but its options factory does not go by that name.

   LiteMount (installed, runs on this client, and its General panel is a
   `Settings.RegisterVerticalLayoutSubcategory`) shows the real shape:

       local function GetSettings()
           local container = Settings.CreateControlTextContainer()
           container:Add(0, NONE)
           container:Add(1, CHAT)
           return container:GetData()
       end
       local setting = Settings.RegisterProxySetting(category, name,
           Settings.VarType.Number, label, default, GetValue, SetValue)
       Settings.CreateDropdown(category, setting, GetSettings)

   So the third argument of `CreateDropdown` is a **function** returning
   `Settings.CreateControlTextContainer():GetData()`, and the setting types come from
   `Settings.VarType.Number` / `Settings.VarType.Boolean`. LiteMount also uses
   `Settings.RegisterVerticalLayoutSubcategory(topCategory, name)` for sub-pages and
   `Settings.CreateControlInitializer(template, setting, getSettings)` for canvas layouts.
   `Settings.CreateSliderOptions` exists but its object only has `SetLabelFormatter` and no
   custom text formatter, so a slider would show 1..5 rather than policy names.

   **The policy control is now that dropdown.** The first build's five checkboxes failed in
   game: the panel does not refresh the siblings, so the user could tick all five and the
   tick never moved. `UI/Options.lua` now registers one `Settings.VarType.Number` proxy
   setting holding an index into `Comm.POLICIES`, converts in the getter and the setter, and
   calls `Settings.CreateDropdown(category, setting, choices, tooltip)`. `CreateDropdown`,
   `CreateControlTextContainer` and `VarType` are part of `Options.available()`, so a client
   without the dropdown family skips the panel rather than half building it. Offline only:
   the in game panel still has to be looked at.

## Phases

0. **done** - `Core` `Util` `Codec`, TOC, `/pf` command registry, `/pf selftest`,
   `Tools/` offline harness.
1. **done** - `Image` (packing, validation, median cut) and `Store` (profile, migration,
   memory-only received cache), `/pf profile`, `/pf testcard`, `/pf purge`. Selftest is
   now a suite registry: 143 checks offline, 0 failed.
2. **done offline** - `Comm` v2, combat gate, `/pf inject` with eight scenarios
   (`round plan corrupt truncated oversize unsolicited locked limiter`), `/pf stats`,
   `/pf policy`, `/pf request`, `/pf plan`, `/pf who`.
3. `UI/Viewer` texture pool with horizontal run-length rendering, integer zoom (no
   shared `PIXEL_SIZE` mutation); `UI/Browser` scroll list with view / re-request /
   purge. **Done offline, Viewer confirmed in game.**
4. Surfaces - see **Phase 4 surfaces** above for the ranking and the APIs. The unit
   right-click menu is **done and confirmed in game** (`UI/Menu.lua`), the options panel
   (`UI/Options.lua`) with its three checkboxes and its policy dropdown is **done and confirmed
   in game**, and the `GameTooltip` line (`UI/Tooltip.lua`) is hooked through the tooltip data
   collector, also **confirmed in game**. `UI/Inspect.lua` is done and **confirmed in game**,
   with its `PF` mark and its inset from the window edge settled by an in game look. Still open:
   the conditional menu items, the inspect *View PhotoFinger* variant and the stored tooltip line
   (all three need a peer who runs the add-on), and `UI/Editor.lua`, whose first increment
   (painter) is **done offline** and needs its in game look; the PF1 paste import and
   `Tools/pfedit.html` follow it.
5. Extras: `/pf party` and `/pf guild` budgeted bulk fetch with progress line, clickable
   chat links via `hooksecurefunc("SetItemRef")`, guarded 4th inspect tab
   (`INSPECTFRAME_SUBFRAMES`, `InspectFrameTab4`, `PanelTemplates_SetNumTabs`),
   `Tools/pfedit.html`, README and release prep.

## Releasing

Same procedure as LibCompress, once the CurseForge project exists:

1. Create the project, put `## X-Curse-Project-ID: <id>` in the TOC and set the
   `CF_API_TOKEN` Actions secret.
2. Update `CHANGELOG.md`; it is the release text (`manual-changelog` in `.pkgmeta`).
3. Run the offline checks and a green `/pf selftest` in game.
4. `git tag -a rNN-alpha -m "..." && git push origin rNN-alpha`, verify the upload,
   then tag the same commit `rNN-release`.

Keep CurseForge automatic packaging **off** on the project page; the GitHub Action is
the packager.

## WoW and Lua traps hit so far

Each of these cost a run.

- `string.byte(s, i, j)` is a **range**, not three indices: `string.byte(s, o+1, o+2, o+3)`
  silently returns two values. Pass `(s, o+1, o+3)`.
- Lua 5.1 has no hex escapes: `\xc3` becomes the literal text `xc3`. CI rejects the escape
  in any `.lua` file; use decimal escapes.
- NUL is illegal on the addon channel, and that applies to binary protocol fields too. A
  plain 16 bit chunk index puts a NUL in the high byte of every frame under 256 chunks.
- ChatThrottleLib **errors** above 255 bytes, so assert the length before calling it.
- `CHAT_MSG_ADDON_LOGGED` delivers `prefix, text, channel, sender` - the same first four
  arguments as `CHAT_MSG_ADDON`.
- SavedVariables stays printable: store `ToBase64(Compress(...))` with `enc = "b64"`, not raw
  bytes. `EncodeLogged` is for the logged chat channel; do not use it as the SavedVariables
  encoder unless a record already says it used that encoding.
- **A record that is written but never read back is a claim about a codec the harness cannot run.**
  `Store.encode` compresses with capability `"max"` and prefilter `"auto"`, so the codec LibCompress
  picks depends on the payload, and the zlib family only exists where `C_EncodingUtil` does. A card
  the editor saved therefore round-tripped offline and came back as `nil` in game, which surfaced as
  two editor failures whose detail could only say `stored nothing`. `Store.setProfile` now decodes the
  record it just built and refuses with the reason before replacing the profile - silently installing
  an unreadable profile would lose the user's PhotoFinger at the next login - and the store suite saves
  and reads the editor's own card shape (32x32 8-bit, 32-entry palette, one painted pixel) plus the
  defragmented one-color card the editor actually commits, so the client-only family is covered by named
  checks rather than an editor symptom. A check that calls `commit` must keep **both** returns, because
  `Save writes the profile: nil` alone cannot say whether the refusal came before the store, during
  encode, during read-back, or after the profile was installed.
- A **channel encoding is not a text format**. LibCompress' addon encode table escapes the bytes
  it cannot send with the control character `\001`, and the logged table escapes every non
  printable byte, which inflates binary data up to 100%. Both are correct for their channel and
  wrong for something a user copies through a clipboard or a browser holds in a variable: PF1
  therefore has its own base64 layer in `Codec`, which `btoa` and `base64` can also produce.
- `GetTime()` is seconds since login and resets every session; anything persisted needs
  `time()`.
- 512 characters of `.plan` do not fit one 255 byte message; split it and announce the
  piece count.
- `table.sort` is not stable and `pairs` order is unspecified. Any comparator whose result
  ends up in a checksum must be a total order, and any algorithm that builds the palette
  must not depend on traversal order.
- LibStub's `NewLibrary` returns nil, not an error, for an equal or higher minor, and all
  three libraries bail out on nil - so an embedded copy alongside a loaded standalone copy
  is a safe no-op.
- **`printf '\377'` is octal, Lua `"\255"` is decimal.** A base64 test vector checked with a
  shell `printf` byte (`printf '\373'` = 251) did not match the same looking Lua escape
  (`"\253"` = 253) and looked like an encoder bug when both sides were right. Check a byte vector
  with the same notation the implementation uses, or print the byte value next to it.
- The local Lua is 5.5, which is stricter than the client: `string.format("%d", 3.7)` raises
  here but truncates in game, and `/` yields a float. Floor explicitly. It is also **looser**
  in the other direction: 5.5 accepts syntax the client's 5.1 rejects outright, and `luac -p`
  with the local compiler accepts it too, so nothing catches it here. **`goto` is one of those**
  - a `goto continue` in `Codec.FromBase64` compiles and passes offline and would have raised at
  load in game. No `goto`, no integer division `//`, no bit operators, no `<close>` in any file
  the client loads.
- **A `%s` argument that is a function is a client-only format failure.** The `/pf copy` handler
  passed `pf.checksum` (a method field) instead of calling `pf:checksum()`; local Lua 5.5 accepted
  it where `%s`, while the client's Lua 5.1 raised `bad argument #4 to 'format' (string expected,
  got function)`. `Tools/shim.lua` now wraps `string.format` to reject non string/number `%s`
  arguments with the client's wording. Format arguments that may be objects should be method calls
  or `tostring(...)` explicitly.
- `ns.addon.Locked` is a **function**. `if ns.addon.Locked then` is always true and
  silently blocks every view; the guard has to be `ns.addon.Locked()`.
- `EnableMouse(true)` does not enable `OnMouseWheel`. A frame that wants the wheel needs
  `EnableMouseWheel(true)` as well.
- `Store.remember` stamps with `time()`, which is whole seconds, so two remembers in one
  test can share a timestamp. Pin `when` when asserting receive order.
- A check that asserts an **absolute index** in `Store.received` breaks as soon as an
  earlier command leaves an entry behind - `store/order is newest first` failed offline
  because `/pf inject round keep` had already put `Injectpeer` in the cache. Assert
  relative order, or wipe the cache and restore it.
- A check that resolves a **unit token** passes offline because the harness made the unit
  up, and fails in game because the real player has nothing there: the first menu suite
  asserted against `"target"` and lost 7 checks in game, because nobody had a target during
  `/pf selftest`. Only the resolution itself may touch real units - `"player"` always
  exists and an invented token never does - and the logic behind it runs against stubbed
  `PFMenu.playerName` and `PFMenu.isSelf`. The same rule applies to any roster, target or
  focus dependent assertion.
- A **display name is not a unit.** `GameTooltip:GetUnit()` answers `name, unit`, and the name
  is there for a pet, a creature and a hostile player as well - gating on it wrote the
  PhotoFinger line on every tooltip in the game. Only the unit token can be asked whether it
  exists, is a player and is friendly, so anything that decides *who* a surface belongs to has
  to read the token, and a friendly gate (`UnitIsFriend("player", unit)`) belongs in the shared
  resolver so the menu and the tooltip cannot drift apart.
- A **selftest that reads a persisted setting must pin it and put it back.** The browser suite
  compared a plain row against an advanced row without pinning `advanced`: with the user's
  development mode on, the baseline already had the checksum, the check failed in game with two
  identical strings, and the suite left development mode switched off - state damage the user
  notices. Pin the setting, restore it, and assert the restore. The same applies to any check
   whose assertion is a length compare between two variants: compare for the thing that is
   supposed to appear, or a broken baseline looks like a pass.
- **Pin the persisted record, not only the settings.** The editor suite paints into the profile and
  compares what it gets back, so it inherits whatever the person's last `/pf testcard` or `/pf edit`
  left there: with a truecolor card in their SavedVariables two of its checks failed in game while the
  harness, which stores an 8-bit card at start-up, printed 0 failed. `runChecks` now stores the card
  it owns before it starts and the `selfTest` wrapper restores the real profile by identity. The same
  failure surfaced as the detail `"a different card"`, which cannot tell "the paint was refused" from
  "the stored card decoded to nil" - a detail that cannot separate the causes costs a round trip to the
  user to find out, so both checks now print the window card (`describe`), the stored card or
  `stored nothing`, the sums, and the refusal reason of the paint they performed.
- A check that reads a **harness-only field off a client global** passes offline and
  raises in game: the options suite asked for `#Settings.registered`, a recording table the
  shim hangs off the real `Settings` namespace, and got `attempt to get length of field
  'registered' (a nil value)`. Objects the client hands back (`RegisterProxySetting` returns
  a `Setting`) have undocumented fields, so the add-on records what it registered and the
  checks read that record. The same reasoning covers *mutating* a client table to exercise
  a fallback: `Options.available(api)` takes a stand-in table instead of nilling
  `Settings.RegisterAddOnCategory`, which would taint the client's own table and could
  leave the real panel broken.
- A proxy **checkbox does not become a radio group**. The settings panel does not refresh
  sibling controls, so five checkboxes written to be mutually exclusive can all be ticked at
  once and the tick never moves - that is how the responder policy looked in game. A
  mutually exclusive choice needs `Settings.CreateDropdown(category, setting, getSettings)`
  with a `Settings.CreateControlTextContainer()`, and the value has to be a number
   (`Settings.VarType.Number`) with the strings mapped in the getter and the setter.
- A setting **label that describes the wrong feature is a bug**, and the user finds it before
  the code does: the policy dropdown said *"Who may send a PhotoFinger"* and the user reasonably
  read it as *"who may push one at me"*, which is not what the gate does. PhotoFinger is
  request/response only, so the policy names who may **ask** and be answered; an unsolicited
  `H`/`D`/`T` is dropped at every setting value. Say what the control actually decides.
- A **setting with no command** looks broken the moment the user guesses the command by
  analogy: `/pf policy`, `/pf tooltip` and `/pf advanced` all exist, so `/pf menu` was typed and
  answered `unknown command`. Every persisted switch that has a command sibling needs one, and
  the suite should drive the registered handler rather than re-implement the toggle, so the
  check proves the command the user types.
- Focusing the chat box **closes** an open dropdown, so a probe that reads the state of
  an open menu cannot be typed while the menu is open. Arm it first with
  `C_Timer.After(n, ...)`, then open the menu and touch nothing.
- `Menu.ModifyMenu(tag, cb)` only fires for a menu whose own code called `SetTag(tag)`,
  and it does **nothing at all** when the tag is absent - no error, no item. A menu you
  cannot tag is a menu you cannot extend, so check for the tag before writing the item.
- Blizzard's own tag strings can be **misspelled** (`MENU_CONTECTS_MENU`). Read them from
  the client and use them verbatim; "correcting" a tag silently disables the item, because
  `ModifyMenu` against an unknown tag does nothing at all.
- `Menu.PrintOpenMenuTags()` printed nothing for the unit menu even though
  `Menu.ModifyMenu("MENU_UNIT_SELF", ...)` reaches it, so "not in the open-menu list" does
  **not** mean "has no tag". Do not conclude the fallback from that probe alone.
- A menu item's **onClick return value is the client's instruction for the menu**:
  `MenuResponse.Close`, `MenuResponse.CloseAll` and `MenuResponse.Refresh` are what the
  installed addons hand back (AllTheThings returns `Close` from its buttons, LiteMount
  returns `Refresh` to keep a menu open). Returning a value of your own leaves the menu
  open - *View my PhotoFinger* passed `PFMenu.viewSelf` straight to `CreateButton`, that
  function returns `true`, and the menu stayed up behind the Viewer. `UI/Menu.lua` now
  wraps every handler at the one place items are created: the handler's own values are
  discarded and `MenuResponse.Close` is returned when the client has it. The check calls
  every created item's handler and accepts nothing or `Close`, never a value of ours.
- A probe that prints `x and x:GetName()` prints `nil` for **two different reasons**: the
  argument is nil, or the method returned nil. Print the argument list with types
  (`for i=1,select("#",...) do ... type(select(i,...)) end`) before interpreting anything;
  the `nil nil` from the `CreateContextMenu` hook was the first case and it sent us
  hunting for an unnamed frame that did not exist.
- A global being a **table** says nothing about its methods. `type(Menu)` is `table` in
  12.1.5 while `type(Menu.AddItems)` is `nil`: the Dragonflight menu-item registration
  entry point is gone under that name. Enumerate the table and check the specific
  function you intend to call; `type(x.SomeFunc)` is the whole test and it costs one line
  in chat, whereas a nil call costs the user a Lua error at the worst possible moment.
  The same applies to a **pair**: `Settings.CreateDropdown` is a function while
  `Settings.CreateDropdownOptions` is nil, so the control exists but the way to build its
  argument does not.
- `frame:RegisterEvent()` **raises** for a name the client does not know. The internal
  event bus must not hand its own events to the frame: `PhotoFingerReceived` produced
  `Attempt to register unknown event "PhotoFingerReceived"` at load time after a client
  update. Internal events are namespaced with `ns.prefix` and `addon.Subscribe` skips
  the registration for them; `addon.isInternal(event)` is the single test for that.
- A **script name** the frame does not know is rejected by every script call, and the error
  blames the argument rather than the name. On 12.1.5 `GameTooltip`:
  `GetScript("OnTooltipSetUnit")` raises `bad argument #2 to '?' (Usage: local script =
  self:GetScript(scriptTypeName [, bindingType]))` and `HookScript("OnTooltipSetUnit", fn)`
  raises `bad argument #2 to '?' (Usage: local success = self:HookScript(scriptTypeName,
  script [, bindingType]))` - the same message pattern, so `HookScript` failing says nothing
  about whether a handler exists: **the script type is gone**. AllTheThings hooks
  `OnTooltipSetUnit` in its installed source, which is evidence for the name's history, not
  for this client - and it contains the call, so it never showed the problem either. Ask
  `GetScript` first (contained), hook when a handler exists, install your own when none does,
  and contain every call: a raise inside an `ADDON_LOADED` handler is reported by the bus as
  `the ADDON_LOADED handler failed` and looks to the user like a broken load.
  `Tools/shim.lua` refuses `HookScript` for a script with no handler, so the fallback cannot
  regress unnoticed.
- A **method existing is not a hook point**. `GameTooltip.SetUnit` is a function and
  `hooksecurefunc(GameTooltip, "SetUnit", fn)` installs without error, but it never fires for
  a unit tooltip, because Blizzard's tooltip data collector drives the tooltip instead of
  calling that method through the Lua table. The observation point retail offers is
  `TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, fn)`, whose callback is
  `(tooltip, data)`. The related trap is a **wrong-name probe**: printing
  `C_TooltipDataCollector`, `C_DataCollector` and `GameTooltipDataCollector*` as nil is not
  evidence that no collector API exists, it is evidence that those names are wrong. Probe the
  name you intend to call, and read the correct one from a source that runs on the client.
- A **selftest that builds a widget must own the parent.** The inspect suite creates its own
  frame and passes it to `Inspect.place(api, parent)`; a widget attached to a Blizzard window
  would be visible on the user's screen, and one module level button would let the suite hide or
  move the real one. Recording per window (`buttons[frame]`) keeps the two apart, and `place`
  refuses a parent that is not a real widget, because a stand in api in the checks is a plain
  table and `CreateFrame` would raise on it in game.
- A **surface gated on a state the client cannot reach is invisible**: the first inspect button
  appeared only when the inspected unit was self, and 12.1.5 has no self inspect at all -
  `/inspect` with nothing targeted does nothing - so the button could never have been seen.
  Before gating a surface on a condition, check that the client can even get there; the answer
  here came from typing `/inspect` once.
- A **button added to a Blizzard window is a guest in somebody else's layout**: a 140 px button
  labelled with its action covered the inspect window's own text. A small mark, the action named
  on hover, and an inset from the window edge is what fits - the same lesson the Viewer's header
  and footer bands learned.
- A Blizzard frame that is **nil at `ADDON_LOADED`** is not a frame you can hook: `InspectFrame`
  answered nil at load time and existed once the window had been opened. Reach such a window
  through the **function that opens it** (`hooksecurefunc(_G, "InspectUnit", fn)` runs after the
  client's own call, so the frame is there by then) plus the event that says its data is ready
  (`INSPECT_READY`), rather than by polling for the frame or assuming the load order is stable.
- A **selftest that triggers a failure must clean up the record it writes**. The tooltip suite's
  deliberately hostile `GetUnit` fake wrote `the collector callback failed: GetUnit exploded`
  into the module's failure field, and `/pf tooltip` then printed it as if the live hook were
  broken - the suite runs before the user reads the diagnostic. The suite now asserts the
  record and calls `ns.Tooltip.clearFailure()` afterwards, and a successful `install` clears it
  too. The same rule as the received-cache checks: a check may dirty add-on state only if it
  puts it back.
- `SetScript` does **not** put the handler in a field. `frame.OnMouseWheel` is nil in
  game; only `frame:GetScript("OnMouseWheel")` reads a script back. A test that called
  `window.OnMouseWheel(window, 1)` passed offline and raised in game.
- Invented ScrollFrame methods: `SetVerticalScrollStep`, `SetHorizontalScrollRange` and
  `SetVerticalScrollRange` are **not** callable on a `ScrollFrame`. `UIPanelScrollFrameTemplate`
  derives the scroll range from the scroll child's size, so set the child height and let
  the template do the rest. Nothing in the installed addons calls those three, which is
  how it was settled without a client run.
- Do **not** assert on `ScrollFrame:GetScrollChildFrame()` in a selftest. The report suite failed
  in game with `no scroll child` even though the scroll child was set, because that read-back is not
  a safe UI assertion. Check that the scroll frame and `SetScrollChild` exist, then settle the real
  scrolling behaviour by an in game look.
- Widget geometry is **floats, not what you set**. `SetHeight(92)` on a scroll child
  came back from `GetHeight()` as `92.000022888184` in game, because the client adjusts
  the child. Compare geometry with a tolerance, never with `==`; offline the shim hands
  back the exact value, so an exact compare passes here and fails there.
- `SetPoint(point, x, y)` with only offsets anchors to the **same corner of the parent**.
  A header written as `SetPoint("BOTTOMLEFT", 14, -14)` hangs the text under the window
  instead of inside it - it has to be `SetPoint("TOPLEFT", 14, -14)`. Both the Viewer
  title and the Browser title did this, and the harness cannot see it: the shim does no
  layout. A header or title is anchored from the top edge, a footer from the bottom.
- A backdrop `edgeSize` smaller than the corner size of the border art **tiles** the art.
  `UI-DialogBox-Border` has 32 px corners, so `edgeSize = 12` drew a thin ring just
  inside the frame edge. Use 32 with insets around 11.
- `Tools/shim.lua` keeps a deliberate **allowlist** of widget methods: a method that is
  not listed resolves to nil and raises, which is what makes the `UI/Viewer` paint path
  testable offline. When the add-on starts using a new widget method, add it to that
  list **only after confirming the client really has it** - the list is also what stops
  invented methods from coming back. Scripts live in a `scripts` table, not on the
  widget, so `frame.SomeScript` is nil here too and only `GetScript` reads one back.
- **An allowlist entry is a claim about the client, and a wrong claim passes offline and raises in
  game.** `SetChecked` was listed because installed addons call it - but they call it on
  **`CheckButton`** frames (TomTom's `AutoCloseCheck`, LiteMount's `ShowAllButton` in
  `Groups.xml`, Sushi's `Check` class), not on the plain `Button` + `UIPanelButtonTemplate` the
  editor builds, and the editor's `button:SetChecked(...)` raised in game at `UI/Editor.lua:528`
  while the whole suite passed here. Evidence must name the **widget type**, not just the method.
  Draw our own state instead when the client has not been seen offering it (`Editor` now paints an
  amber texture over the active tool button and `Editor.markShown` pins it), ask a name that has
  never answered through a gate or a contained call (`Editor.letterLimit()` for `GetMaxLetters`),
  and remember that the client's Lua 5.1 prints `attempt to call a nil value` with **no method
  name**, so the line number is the only clue and `/pf editor`'s per-widget `WANTED` report is what
  names the gap without a raise.
- A **button whose handler names a function that does not exist** is invisible to every
  API-level check. The editor's Clear button called `Editor.clear()`, which was never defined;
  offline the whole suite passed and in game the user would have met a Lua error the first time
  they pressed it. The fix is a check that clicks what the window created: `build()` records each
  control (`recordClickable`) and the suite calls every handler in a contained pcall, which makes
  a nil call, a wrong argument count or a raise inside a handler a failed check.
- An **undeclared local is a global write**. `working, colors, plan = nil, {}, nil` in
  `Editor.reset()` assigned a global `plan` (the plan text lives in the `EditBox`), which
  luacheck 111 would have failed CI on and which would have leaked into the client's global
  table. `Tools/globals.lua` loads the add-on over the shim and prints every global it adds:
  only `PhotoFingerDB` and `SLASH_PHOTOFINGER1` are legitimate, and anything else in that line is
  a bug in whichever module introduced it.
- **A selftest body is one function, so a name used twice in it is a redefinition.** luacheck 211
  (`unused variable 'colour'` from `local colour, index = Editor.colour()`), 421/431 (`variable
  'paintWhy' was previously defined on line 1367` for two `local painted, why` pairs, and
  `Image.lua`'s two `local transparent`) and 431 shadowing (`for _, size in ipairs(SIZES)` inside a
  body that already holds `local size` from an earlier check) all fail the build, and every one of
  them is invisible to `luac -p`, to the harness and to the game. There is no luacheck here and no
  luarocks to install one, so the scan has to ask: **is this name declared twice inside the same
   enclosing function, and is every declared name used?** - not merely "is it used somewhere in the
   file". Rename the later one, or use `_` when the value is deliberately dropped.
  The scan has to be **mechanical**, because a declaration can hide in a comma list:
  `local short, detail = Editor.infoText()` declares `detail` with no `local detail` anywhere in the
  file, so grepping for the name next to `local` is why the same 421 warning came back four rounds
  later on a different pair (`paintWhy` declared at 2120 and again at 2297, `detail` at 2148 and
  again at 2374 - CI printed both, while `luac -p`, the harness and the game were silent). The scan is
  `Tools/duplocal.awk`, run from the add-on folder, and the pairs it prints are judged by eye: a
  duplicate across two functions is not a warning, a duplicate inside one body is.

      awk -f Tools/duplocal.awk UI/Editor.lua | sort
- **A client global that `.luacheckrc` does not name fails the build as `accessing undefined
  variable`.** That file lists by name every WoW global the add-on may touch, so
  `planBox:SetFontObject(GameFontHighlightSmall or GameFontHighlight)` printed two warnings while
  `luac -p`, the harness and the game were all quiet about it. Either add the name to that list -
  which is a claim that the client has it, and the same evidence rule as the shim allowlist applies -
  or read it through `_G.<name>` and skip the call when the client answers nil, which is what the
  bare `EditBox` font fallback in `UI/Editor.lua` now does.
- **A script name is a claim about the widget type, not just about the client.** An `EditBox` is not
  a `Button`, and 12.1.5 answered `planBox:SetScript("OnClick", fn)` with `EditBox:SetScript():
  Cannot assign script handler for 'onclick' (script type not supported by this object)`, which
  raised inside the editor build and ended the suite while every offline check had passed. The shim
  used to accept any script name on any widget; it now takes the frame type from `CreateFrame` and
  refuses names in a `rejectedScripts` table per widget kind, worded as the client words them, for
  both `SetScript` and `HookScript`. Evidence for what an `EditBox` does answer comes from addons
  that run here: `OnTextChanged`, `OnEnterPressed`, `OnEscapePressed`, `OnChar`, `OnCursorChanged`,
  `OnEditFocusGained`/`Lost`, and `SetFocus()` called from code. A check that must read a script
  back off a widget whose type support is unknown does it in a `pcall`, so a refusal is a finding
  and not an aborted suite.
- **A row that grows is a claim about the window it sits in.** The editor laid the palette out as
  `ceil(#colors / SWATCH_PER_ROW)` rows growing down from under the card, so a 32 color palette drew
  over the status line and the footer buttons and the user read it as z-order fighting. A list inside
  a fixed window either pages or the window grows, and either way the arithmetic has to be asserted:
  `swatchRows()` returns 1, the number of swatches on screen is at most `SWATCH_PER_ROW`, and the
  widest recorded control still ends inside `frame:GetWidth() - PADDING`.
- **A palette entry no pixel lands on is dead weight in a stored card.** It costs header bytes, it
  changes the checksum for a color nobody sees, and a peer is handed swatches of a picture that never
   shows them. `Image.defragment` drops those entries and closes the indexes up, in the order the
   survivors appear so the operation is deterministic; pal4 has to be repacked nibble by nibble
   (high nibble first) and rgb24 has no palette to close up. The editing window is the exception: its
   swatch row keeps the colors the user queued up, because that row is a workspace and not a picture.
- **A step that changes only storage must not be implemented as a color decision.** The first
  `widenFormat` called `Image.quantize(working, "pal8")`, which is the lossy median cut: widening an
  emptied 15-color 4-bit card came back with a **1-entry palette**, because quantize builds the palette
  from the pixels and there were none, and the user's queued swatches were gone. 4-bit to 8-bit (and
  8-bit to 4-bit while the palette fits) is exact and belongs in `Image.reformat(img, fmt)`, which
  carries the palette and the indexes across untouched and refuses when the palette does not fit the
  smaller format or either side is rgb24. `quantize` stays the lossy step, and the caller decides which
  one to call - `Editor.reduceFormat` defragments and reformats when the colors in use fit and only
  quantizes when they do not.
- **A format ceiling has to live in one place, and pal4's is 15, not 16.** Index 0 is the transparent
  entry in both paletted formats, so 4-bit holds 15 palette colors: the user's "under 16 colors is
  lossless" is correct once that off-by-one is folded in, and a control that said "16 colors" would
  promise a 16th that the wire cannot carry. `FORMAT_CAP.pal4` is the only place the editor states it,
  and it drives the ladder, the widening trigger and the tooltip.
- **A state the user cannot produce is a state the user cannot review.** The top of the ladder needs a
  truecolor card, and the only route to one was a PF1 paste that does not exist yet, so the in game
  look would have stopped at 8-bit and the refusal message would never have been read. `/pf testcard`
  now takes a format word as well as a size, which is also what lets a check assert it: a development
  command is how a state gets on the screen, and writing one costs less than asking the user to type
  Lua at a prompt they are not using.
- **Code outside the format layer must not write pixel bytes.** Clear and resize both wrote one byte
  per pixel, which is pal8-shaped: on a 4-bit card Clear would have produced 256 bytes for 256 pixels
  instead of 128 and corrupted every nibble pair. The format layer owns the byte count now
  (`Image.emptyPixels(img)`, `Image.resize(img, w, h)`), and the checks pin the byte count on a 4-bit
  card rather than only the visible pixels - a corrupt card can still *look* right for the first few
  indexes.
- **A refused edit must push nothing onto the history, and one history entry is one edit.** The
  truecolor refusal runs before `remember`, so the suite can assert `canUndo()` is false after a
  refused paint and a refused Clear. The same arithmetic is why an undo check has to count the edits
  it performed: after a Reduce step and a paint, **two** undos are needed to reach the truecolor card
  again, and a check that asks for one lands on the 8-bit card and reads as a broken undo.
- **A mutation that updates part of the window leaves the rest lying.** `addColour` refreshed the
  swatch row and the buttons only, so after the 16th color widened a 4-bit card the status tooltip
  still said *4-bit is already the smallest format* while the card was 8-bit. Any state change goes
  through the one `Editor.refresh()` path; a check asserted the tooltip text, not the palette length.
- **A quad drawn as a selection marker is a claim about layering and about cleanup.** The editor's
  swatch marker sat on a layer **above** the colour face and was only ever `Show`n, so every swatch
  the user had clicked stayed a solid white box and the palette looked empty. Draw the marker
  **under** the face and inset the face, which makes it a ring, and `Hide` it on every state change
  that does not select it; the harness does no layout, so the check has to be `IsShown` on both the
  selected and the unselected control.
- **A widget created without its template is a different widget.** An `EditBox` with no template has
  no font, no caret and no click-to-focus: the text and the byte counter were visible as our own
  FontStrings while the box itself was inert. `InputBoxTemplate` is the name the addons that run on
  this client use (Sushi 3.2 `classes/edits/Box.lua`, AllTheThings' settings), `CreateFrame` **raises**
  for a template the client does not know, so the attempt is contained and the route taken is
  reported (`Editor.editRoute()`, printed by `/pf editor`).
- **"Draw nothing for transparent" is wrong for an editor.** Over a dark window an empty pixel is
  indistinguishable from a black brush, which is how the Erase tool was read. An editing surface
  needs the checkerboard convention underneath it, and its cells must follow the **card** rather
  than the zoom so the cost stays bounded (`CHECK_CELLS` squared quads) whatever the picture is.
- **A control that looks like every other control has to say what it does.** Three identical looking
  tool buttons, a colour row that only contains colours the card already uses, and a byte counter
  with no explanation all cost the user questions. `attachHover` on each control, with the text
  coming from the same tables the checks assert, is the whole fix; a hover handler is contained,
  because a tooltip must never be what raises over the user's own window.
- **An undo buffer belongs to the window, not to the save.** Clearing it in `commit` cost the user
  the ability to take a stroke back after saving, and the suite passed because it drains the history
  in an earlier check and then had nothing to lose. A check that asserts "the history survived"
  must create something to lose first.
- **A `local function` referenced by an earlier `local function` is a nil global read in game.** A
  helper declared after the builder that calls it compiles, and resolves to the global environment at
  call time. Declare helpers above the first user, or forward declare the name.
- **Undo is a snapshot taken before the change.** The editor pushed its copy of the card after
  the edit, so undo restored the state the user had just made and every later state derived from
  that history was shifted once - which is why two unrelated checks (a resize and a Clear undo)
  failed in the same run as the undo bug. When a suite raises mid-suite, fix the raise before
  reading the later failures: they are usually the same bug wearing other labels.
- A **check must not mutate a client global to drive a code path.** The editor's click check
  assigned `_G.GetCursorPosition` and restored nil: offline that is a fake, in game it replaces
  the client's function for the duration of the check and destroys it if anything raises on the
  way back. Route the dependency in instead - `paintAt(box, api, button)` - so the check owns
  both the surface and the cursor. The same reasoning covers **geometry**: writing
  `canvas.left = 100` on the real canvas is a harness field on a live widget, and the real canvas
  reports wherever the user dragged the window. A check that needs a position builds its own
  surface table (`{ GetEffectiveScale, GetLeft, GetBottom }`) and hands that in.
- **A suite that cleans up at the end of its own body does not clean up when it raises.** The
  first in game editor run reported one failure naming `UI/Editor.lua` and left the editor window
  on the user's screen: the checks, the profile save and the `savedDB.profile = savedProfile`
  restore were all in one function, so a raise skipped the restore and the runner printed only the
  message. Split it: `runChecks` does the checks, `selfTest` `pcall`s it, turns the raise into a
  labelled failure (`editor/the checks ran to the end`) and then always closes the window, resets
  the card, restores the profile and restores `Util.Printf`/`Print`/`Errorf`, asserting the
  restore. Prove the wrapper with a harness probe that makes one dependency raise.
- **A frame width written as a literal is a guess about the controls inside it.** The editor frame
  was `380` while its single toolbar row needed about `420`, and `Clear` was placed completely
  outside the window - the user saw it immediately, and every offline check passed, because the
  shim does no layout. Derive the width from the same numbers the placement loop uses
  (`Editor.HEADER_WIDTH`, `FOOTER_WIDTH`, `SWATCH_WIDTH`, `MIN_WIDTH`), and assert the result:
  record each placed control's `x` and `width`, and check that the widest one ends where the
  arithmetic says and stays inside `frame:GetWidth() - PADDING`, at every card size.
- **A limit stated in characters or bytes must be applied on a code point boundary.** The plan
  ceiling is 512 **bytes** and the wire splits it into 200 **byte** pieces, so a description in
  accents, Cyrillic or an emoji was cut in half twice over and the client printed broken glyphs.
  `Util.utf8Cut` backs up to the start of the code point, `Util.utf8Split` only breaks between
  code points (continuation bytes are `\128-\191`), `Util.utf8Clean` proves the result, and
  `Util.oneLine` also folds CR, LF, tab, NUL and the 128-159 range into spaces, because the plan
  is one line by design. Pin it with a multi byte string in a check: assert
  `utf8Clean(piece)` per piece, not just the total length.
- A **selftest that prints is noise the user reads as a report.** Clicking Save and pressing
  Enter in the description box during the check both print a "saved" line. Wrap the noisy body
  in a helper that stubs `ns.Util.Printf`/`Print`/`Errorf`, always puts them back (also around a
  raise), and assert at the end of the suite that the functions and the profile are what the
  suite found.

## Verification

Offline, from `Tools/`:

    luac -p ../Core.lua ../Util.lua ../Codec.lua ../Image.lua ../Store.lua ../Comm.lua \
        ../UI/Viewer.lua ../UI/Editor.lua ../UI/Browser.lua ../UI/Menu.lua ../UI/Tooltip.lua \
        ../UI/Options.lua ../UI/Inspect.lua
    LIBSTUB=../Libs/LibStub/LibStub.lua LIBCOMPRESS=../Libs/LibCompress/LibCompress.lua \
        PHOTOFINGER=.. lua run.lua
    LIBSTUB=../Libs/LibStub/LibStub.lua LIBCOMPRESS=../Libs/LibCompress/LibCompress.lua \
        PHOTOFINGER=.. lua globals.lua
    awk -f duplocal.awk ../UI/Editor.lua | sort

`duplocal.awk` prints the names declared twice in a file, which is the luacheck 421/431 warning CI
fails on and which no local tool otherwise catches; each pair is judged by whether both lines sit in
the same function body. Run it over any module with a long selftest body.

`Tools/shim.lua` fakes the WoW API and emulates the Lua 5.1 pattern-truncation-at-NUL
bug, so pattern mistakes fail here too. It also raises from `RegisterEvent` for a name
that is not shaped like a client event (every client event name is upper case), which is
what catches internal events being handed to the frame. It carries a fixed fake world of
units - `player` is self, `target` is another player, `focus` is a creature, anything else
does not exist - and a `Menu.ModifyMenu` plus a `Settings` layout that validate their
arguments and **record nothing on the client namespaces**: a harness-only field on a client
namespace is a trap the checks eventually read, and that is exactly how the options suite
broke in game. The checks read the add-on's own records instead. There is no
`C_EncodingUtil` offline, so the zlib family is only covered in game.

`Tools/globals.lua` loads the add-on over the shim, runs the selftest with development mode on,
and prints every global the add-on added: `PhotoFingerDB SLASH_PHOTOFINGER1` is the correct
answer, and a third name means a module wrote a global through an undeclared local. The shim
models the geometry and state methods the editor and report windows need - `GetEffectiveScale`,
`GetLeft`, `GetBottom`, `GetRight`, `GetTop`, `SetFrameLevel`, `GetFrameLevel`,
`SetMaxLetters`, `GetMaxLetters`, `SetMultiLine`, `HighlightText` - as fields with defaults, and
answers `GetCursorPosition` from `SHIM_CURSOR`, a harness field and not a client API. A check that
needs a position hands `Editor.paintAt` or `Editor.pointer` a surface table it built itself
(`{ GetEffectiveScale = ..., GetLeft = ..., GetBottom = ... }`), because the real canvas reports
wherever the user dragged the window. The allowlist is a claim about the client and not a wish:
`SetChecked` and `GetChecked` were taken out of it after `SetChecked` raised in game on a plain
`Button`; `SetMultiLine` and `HighlightText` are allowed only for the report's `EditBox`, because
LibCompressTest uses them there on this client.

The local Lua is 5.5, which is stricter than the client in two ways that matter:
`string.format("%d", 3.7)` raises here but silently truncates in the client, so floor
explicitly, and integer division `/` yields a float. Both are worth catching here, so
do not loosen the harness.

In game: `/reload`, `/pf selftest report` (or `/pf selftest` then `/pf report` for the copyable
failure list), `/pf codecprobe` for the exact failing editor payload through direct LibCompress,
base64 and logged encoding, `/pf inject` for protocol, combat and partial-data
paths (`/pf inject round keep` then `/pf who` and `/pf stats`), a two-account
request/round-trip run with `/pf stats` chunk counters, and a `/reload` persistence check.
For the Viewer: `/pf testcard 64`, `/pf view me`, `/pf zoom 1` through `/pf zoom 16` and
the mouse wheel, and `/pf next` / `/pf prev` after an `/pf inject round keep`. For the
Browser: `/pf browse`, then select a row, `View`, `Copy`, `Re-request` and `Purge`, and check the
scrollbar once more than `VISIBLE_ROWS` entries exist. `Copy` was **confirmed in game**: it copies
the selected received PhotoFinger as your own, prints a refusal when the result is already the same,
and leaves the list intact. The selftest opens both windows and
closes them again, so it deliberately leaves nothing on screen - use `/pf view me` and
`/pf browse` to look at them. For the menu: right-click another player and expect a
divider plus *Request PhotoFinger*, then *View PhotoFinger* once something is stored for
that name and *Forget PhotoFinger* in advanced mode; right-click your own portrait and
expect only *View my PhotoFinger*, and the menu must **close** when an item is clicked.
Nothing should appear for a pet or a creature, **nor for a hostile player** - the resolver
refuses anything that is not a friendly player, and the menu and the tooltip share it. For the
tooltip: hover a player who has sent a PhotoFinger and expect one line naming the size, format
and receive time; hovering anyone else adds nothing, and hovering your own portrait names your
own card. **A stored card needs a peer who runs PhotoFinger**, so with no second account use
development mode to test the hook at all: `/pf advanced` and then a **friendly** player's
tooltip shows `PhotoFinger: nothing stored  [unit]`, while a creature, a pet and a hostile
player must stay clean. If even that is absent, `/pf tooltip` prints the route the client
allowed, the refusal and whether `TooltipDataProcessor` is there. For the options
panel: Game Options, AddOns category **PhotoFinger** - expect the three checkboxes
(menu items, development mode, tooltip line) and **one** policy dropdown labelled **"Who may
ask for your PhotoFinger"** listing the five policies with exactly one selected; changing the
selection moves it, survives a `/reload`, and `/pf policy` reports the same value the dropdown
shows. Uncheck the tooltip checkbox and the tooltip line must disappear from the next tooltip
without a `/reload`. `/pf menu` must toggle the right-click items off and back on from chat.
For inspect: open the inspect window on **another player** and expect one small button marked
**`PF`** under the window's close button, inset from the window edge and clear of the window's
own text; hovering it names the action the click would take - *Request PhotoFinger* when nothing
is stored for that name, *View PhotoFinger* when a card is stored - and the click must do the same
thing the menu item does. A pet, a creature or a hostile player must add **no** button.
`/pf inspect` reports whether the close button was found or the corner fallback was used. The
selftest never opens the inspect window, so this is a look, not a check - it is also how the
button's anchor gets settled, as it did for the other two windows.
For the editor: `/pf edit` (or `/pf edit 64`) opens the painter. Expect a header band, the card on a
**checkerboard** (empty means empty, not black), a swatch row under it in which **every swatch shows
its own colour** and only the selected one carries the amber ring, and a footer band with Undo,
Clear, **`+`** (add color), the description box, the cost line and Save - **no control on the picture
and no control outside the window**. The swatch row is **one row** and a palette larger than that row
pages through it with **`<`** and **`>`**, which are hidden when there is nothing to page. Click the card and the pixel under the cursor must change; right
click on the card is an eyedropper and selects the swatch mapped to that card palette entry; the Erase
tool left-clicks pixels to the checkerboard; the wheel zooms; the size buttons resize
and keep what still fits; Undo, Clear, Add colour and Save must work from the buttons (Save reports
the checksum in chat, and `/pf view me` shows the same card) - and **Undo must still work after
Save**, because the history belongs to the window. Save reports the card it actually stored: a color
that was added but never painted with is **dropped**, and the chat line says how many were. Hovering a tool, a size, a swatch, Undo, Clear,
Add colour, Save or the status line must say what it does or what the rest of the status line holds;
the erase line must read "empty", not "black". **Click into the description box and type**: opening
the editor must not steal keyboard focus, the box itself must be the click target, it must show the
client's native caret only after a click, and it must accept text. `Editor.editRoute()` (printed by
`/pf editor`) now reports the route first: `template scroll multiline arrows font` when
`ScrollingEditBoxTemplate` answers, otherwise `plain direct mouse keyboard multiline arrows font`.
The box must be clicked by the client itself, without the add-on wiring an
`OnClick` handler, because the client refuses that assignment.
Type a description with
accents, Cyrillic or an emoji and it must stay whole, fold a new line into a space, and stop at 512
**bytes** with the counter turning red past the limit. `/pf editor` (development) prints the card,
the tool, the palette size, the window width against `MIN_WIDTH`, the description box route, and
**which client method a real widget did not answer**: if the click route is missing, the line names
which of `GetCursorPosition`, `GetEffectiveScale`, `GetLeft` or `GetBottom` the client did not answer
- the pencil painting where the user clicked is evidence they work, but no probe has printed them.
The selftest opens and closes the editor, clicks every control it created and puts the profile back,
so it leaves nothing on screen and does not print a save line - and it must leave nothing on screen
**even when one of its own checks raises**.
For the color ladder: a card opens in the **format it has** - the 8-bit card `/pf testcard 32` stores
paints straight away, and a truecolor card (`/pf testcard 32 truecolor`, or a PF1 paste once the import exists)
opens with the pencil, the fill and Clear **refused** and a line that names **Reduce colors** as the
way in. The footer **Reduce** button steps `truecolor -> 8-bit -> 4-bit`; the chat line names the
colors in use, the colors that came out, how many the format can hold, and whether nothing was lost;
hovering the button and hovering the status line say the same thing before it is pressed. 4-bit is the
bottom: the button goes dead rather than doing nothing, and the tooltip says *4-bit is already the
smallest format*. Pressing **`+`** on a 4-bit card whose 15 colors are all in use must **widen the
card to 8-bit** and add the 16th color, keeping every swatch the user had queued - not quantize them
away. Undo has to take a ladder step back, and a paint made after that step means **two** undos to
reach the truecolor card again.
Run LibCompress' own `/lctest` before touching anything above phase 0.

Each `/pf inject` scenario clears the synthetic peer's received entry before it runs, and
the selftest runs every scenario twice - once with an empty cache and once with a
PhotoFinger already in it. The second pass is what catches assertions written as "the
cache is empty" instead of "this transfer added nothing", which is exactly the bug that
only showed up in game.

## Resuming after a compaction

This file is the authoritative plan. The full original discussion is in
`full-pf-lc.json` (UTF-16; parse with Python, do not read it whole). LibCompress
behaviour and its release procedure are in
`C:\Users\bme\source\repos\LibCompress\AGENTS.md` and `ReadMe.md`. The user's own
pre-rewrite add-on is at `C:\Users\bme\OneDrive\WoW\Photofinger\Photofinger.lua`:
**read only, never modify** - it is evidence for client APIs that ran on this family,
including the color picker call quoted under the picker above.

To re-establish ground truth in one command, from `Tools/`:

    LIBSTUB=../Libs/LibStub/LibStub.lua LIBCOMPRESS=../Libs/LibCompress/LibCompress.lua \
        PHOTOFINGER=.. lua run.lua

It should print `750 passed, 0 failed`. If it does not, fix that before anything else.
The Viewer and the Browser are confirmed in game. The open item before a release is a real
two-account `/pf request` run - the owner has no second account, so this needs a fresh one
or a willing friend.

Next up is phase 4: the options panel, its three checkboxes, its policy dropdown and the menu
item that closes the menu are **confirmed in game**, as is `/pf menu` toggling the items.
`UI/Menu.lua` is done and confirmed apart from the conditional *View PhotoFinger* / *Forget
PhotoFinger* items. `UI/Tooltip.lua` is written and its script calls are contained; **12.1.5
has no `OnTooltipSetUnit` script on `GameTooltip`**, so it hooks
`TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, fn)` instead and that is
**confirmed in game**, including the options checkbox that turns the line off and on with no
`/reload`. The friendly gate is **confirmed in game** too: the dev-mode line is gone from a pet,
a creature and a hostile player, a friendly player still gets it, and a hostile player's menu
carries no PhotoFinger item. The phase 4 items still without an in game look all need a second
account that runs PhotoFinger: the conditional *View PhotoFinger* / *Forget PhotoFinger* menu
items, the stored card line in a tooltip, and the first real two-account `/pf request`.
`UI/Inspect.lua` is **written and confirmed in game** (466 passed). Its API findings are settled
(`InspectFrame.unit` is the unit token, `InspectUnit` is the entry point to hook,
`INSPECT_UNIT_CHANGED` is not an event) and its behaviour is right in game; the look changed its
**shape** - a 40 x 22 square marked `PF` with the action named on hover, instead of a 140 px
labelled button over the window's own text - and its *View PhotoFinger* variant still needs a
peer who runs the add-on before it can be seen. `UI/Editor.lua` is **written and offline verified**
(710 passed): the painter window, the crayon box, the sizes, undo, Clear, the description box and
Save through `Store.setProfile`; the third round made the swatch row **one row** that pages with
`<` and `>`, turned *Add color* into a bare `+`, and made Save store the card with **only the colors
it uses** (`Image.defragment`). The **fourth round** is the color ladder the user asked for: opening a
card **keeps its format** (a truecolor import is not quietly turned into 8-bit), a truecolor card
refuses the pencil and names the way in, a footer **Reduce** button steps `truecolor -> 8-bit ->
4-bit`, a 4-bit card **widens** to 8-bit when it needs a 16th color, and the steps that change only
storage go through `Image.reformat`, which merges nothing. The **fifth round** answers the user's
editor requests: `MAX_PALETTE` is 255 for `pal8`, the crayon box has 28 colors, right-clicking a
swatch recolors it, `+` opens the client `ColorPickerFrame` when `SetupColorPickerAndShow` and
`GetColorRGB` are present and falls back to the next crayon otherwise, Return no longer saves, and the
Viewer decodes stored escaped newlines for display. The **description caret round** now matches the
user's click-to-focus rule: the description field is a direct multiline `EditBox` child of the editor
frame with `EnableMouse(true)`, `SetAutoFocus(false)`, `OnEscapePressed` to `ClearFocus`, and no
overlay button, scroll child, custom cursor, or open-time `SetFocus`. That round is **not yet seen in
game**: the look has to settle the ladder buttons, the picker, right-click recolor, the right-click
eyedropper, and the native description caret after click; still open there is the click-to-pixel probe
print (`GetCursorPosition` with `GetEffectiveScale`/`GetLeft`/`GetBottom` - the pencil paints where the
user clicks, but no probe has printed them). After those come the PF1 **paste import** in the same
window, then `Tools/pfedit.html`, then phase 5.