# Current state

This is the detailed live project state. AGENTS.md only summarizes it; edit this file when the
in-game/offline state changes.

## Current next move

The docs split is complete and the local PF1 round trip is **confirmed in game**: `/pf export`, copy
the text, `/pf import`, paste it, press **Import**, and the editor opens with the imported card and
description while the import window closes. Nothing saves until the user presses **Save** in the
editor. The editor status line now shows the wire message count as well as the paste cost; color
runs stay in advanced tooltip detail. Chat player-link menu support is implemented offline through
`MENU_UNIT_FRIEND`, `MENU_UNIT_FRIEND_OFFLINE`, and name-only contexts; the visible chat right-click
menu still needs an in-game check. WoW Forever two-name request handling is also implemented offline:
`RegionalUniqueNamesEnabled()`, `UnitNameUnmodified`, `contextData.name`/`contextData.surname`, and
space targets for Forever names are wired through `Util`, `Menu`, `Comm`, and slash commands. This
still needs a Forever in-game check; `/pf request First-Last` must now ask the space-separated full
name rather than the first name. Target right-click items are placed directly after a divider, while
self menus use a `PhotoFinger` submenu with *View my PhotoFinger*, *Edit my PhotoFinger*, and *Browse
PhotoFingers*; target menus need an in-game action check. Protocol v3 adds a saved profile
`gid`, sends that `gid` with responses, and
lets a request carrying the same `gid` end with `U`/unchanged instead of a full transfer. Friends policy
lookup now scans friend entries, lower-cases name forms, accepts split friend fields, Battle.net account
names, BattleTags, game-account names and legacy global friend functions with a bounded Battle.net scan,
and exposes the
development-only
`/pf friendcheck <name>` command plus an advanced-mode sender line when a request is policy-refused. The
current friend-test build is `r10-alpha`. `UI/Notify.lua` announces
received/failed transfers, refreshes open Browser/Viewer status lines, and auto-opens the Viewer outside
combat by default. The visible toast has a dialog/tooltip backdrop and was confirmed in game after the
font and vertical placement fixes. GUID generation now guards missing random-seed functions after the
Forever selftest raised on `math.randomseed`. Received PhotoFingers can now optionally persist in
SavedVariables (`persistReceived`, default off), and the Browser action is a selected `Delete` rather
than a `Purge`. The selftest sets `ns.selfTesting`, which keeps Notify from printing or auto-opening
windows during checks and suppresses `Util.Print`, `Util.Printf` and `Util.Errorf` chatter from
commands exercised by tests; the final selftest line still prints after the flag is restored. PhotoFinger's self-imposed combat answer behavior is a three-way
`combatAnswerMode` setting (`/pf combat silent|busy|answer`, or the options dropdown, default `busy`):
`silent` drops, `busy` sends a `combat` refusal shown as *busy: in combat*, and `answer` transfers
normally; enforced outgoing message restrictions and the internal limiter still refuse sends. `Tools/pfedit.html` now converts common image files to/from PF1 text,
uses 16/32/64 sizes and the add-on's **Description** wording, and can save PNG/JPEG/WebP through
one save dialog when the browser supports it. The PF1 text buttons are **Copy PF1**, **Save PF1**,
**Read PF1**, and **Load PF1**; reading or loading PF1 clears any stale image filename used by
**Save image...**. `Tools/pfedit.html` is also published through GitHub Pages from `site/index.html`,
`site/.nojekyll`, and `Tools/pfedit.html` at `https://galmok.github.io/PhotoFinger/`. The PF1 import
window and export report window show that root URL in a click-to-highlight EditBox; the normal
selftest report hides it. The URL EditBox
uses `Util.createURLBox`, which guards optional templates, methods and scripts so older clients cannot
half-build the import window. The import URL helper creates children on the import frame and anchors to
the selected frame inset, so it uses the same visible parent as the import scroll frame. Offline:
`848 passed, 0 failed`.

QOI was evaluated offline against the current palette + LibCompress + base64 path. It did not win for
the existing card model: simple flat/noisy 16-64 cards were still smaller through `Image.serialize`,
palette quantization, compression and base64 than QOI RGBA + base64, and QOI + compression was also
larger in the checked samples. Do not replace PF1 with QOI unless the image model changes toward
truecolor without palette quantization. The next in-game move is the `r10-alpha` peer transfer: both
accounts should run the tagged build, the responder should run `/pf friendcheck <RequesterName>` under
`/pf policy friends` and require `friend=true allowed=true`, then the requester requests and both sides
check `/pf stats`. Continue the editor visual checklist afterward: wire-cost line, color ladder, picker
session, description caret/paste behavior, and re-request `unchanged`. Do not chase monospaced import
font rendering unless the user wants visual PF1 alignment.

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
- **Phase 2 is done and verified in game.** `Comm.lua` implements protocol v3 with profile
  `gid` cache suppression, the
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
  join, and a plain template frame does not close on Escape either. All add-on dialog windows
   therefore keep their own `BackdropTemplate` + `ns.dialogBackdrop` chrome with the title
   centred in the header band, and the close button is the only way to dismiss them.
   `UIPanelDialogTemplate` is **not** used for the report/export or import window: in game it drew
   template decorations/close art outside the frame and added a second close button, so those windows
   use the same custom add-on chrome as Viewer, Browser and Editor. The import window is a narrow
   exception: the user's working DevForge snippet used `BasicFrameTemplateWithInset` and gave a caret,
   so `/pf import` now tries that template only when `TitleText` and `InsetBg` read back. Report,
   Viewer, Browser and Editor still use the custom chrome.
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
- **Chat-name menu support is implemented offline.** `UI/Menu.lua` now registers
  `MENU_UNIT_FRIEND` and `MENU_UNIT_FRIEND_OFFLINE`, and `PFMenu.contextName(contextData)` accepts a
  name-only context so a player link in chat can produce *Request PhotoFinger* even though the menu
  context has a name and no live unit token. This comes from `UnitPopupManager:OpenMenu`, which tags
  `UnitPopup_OpenMenu("FRIEND")` as `MENU_UNIT_FRIEND`. It still needs an in-game check on an actual
  chat player link.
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
    **750 passed, 0 failed** at the copy commit. In game the PF/copy selftest path, the Browser Copy button, and a
    quick edit-window test were seen working. A real two-account peer copy/request remains
    unverified.
- **PF1 paste import is done offline.** `UI/Editor.lua` now has `Editor.importText(text)`,
  `Editor.exportText()`, a separate `EditBox` import window, and development commands `/pf import`
  and `/pf export`. `/pf export` uses the Report window because both are plain text copy/inspect
  tasks; `/pf import` is separate because it needs **Import** and **Cancel**. If the user later
  wants export split from the report, that is a UI split, not a protocol change. `importText` parses PF1 through `Image.fromImportPFText`, wraps the image and
  optional description through `PF.fromImage`, opens it as an editor draft through `Editor.openPF`,
  and saves nothing until the user presses Save in the editor. Empty input, malformed PF1 text,
  bad description checksums and unsaved editor changes are named refusals; valid import opens a
  copy, never a received object. `exportText` builds PF1 text from the stored profile so a card and
  its text can be copied out of the game for backup/testing; `/pf export` puts it in the copyable
  report window instead of the chat box. The import window uses the same add-on dialog chrome as
  the Browser, Editor, Viewer and report (`BackdropTemplate` + `ns.dialogBackdrop`), not a Blizzard
  dialog template, because the imported `UIPanelDialogTemplate` route drew its own top close button
   and border art in the wrong places. Its margins are `SIDE = 20`, `TOP = 40`, `BOTTOM = 64`, with
   **Import** / **Cancel** in the bottom band; the top-right close button is currently not present,
   because Cancel closes the window and the top close button is a possible focus difference being
   bisected. The user's DevForge snippet proved the working surface: `BasicFrameTemplateWithInset`
   + `UIPanelScrollFrameTemplate` + multiline `EditBox`, `ScrollFrame:EnableMouse(true)` with
   `OnMouseDown` -> `EditBox:SetFocus()`, `SetScrollChild`, `OnShow` sizing, `UpdateScrollChildRect`,
   `SetFocus`, and an `OnCursorChanged` viewport-follow routine that uses
   `GetVerticalScrollRange`, `GetVerticalScroll` and `SetVerticalScroll`. The production import window
   now tries that route first as `route "basic"` (named only through `BasicFrameTemplateWithInset`,
   with `TitleText` and `InsetBg` read back from the template); if the template is unavailable it falls
   back to `route "custom"` using the add-on dialog chrome. It no longer uses the import `importFit`
   child-height routine, initial single-space text, or `HighlightText`; the working pattern sets only
   the EditBox width from the scroll frame on `OnShow`, lets `UpdateScrollChildRect()` own the scroll
   range on text change, follows the caret in `OnCursorChanged`, and focuses from `OnShow`.
    The import window keeps an `OnTextChanged` handler for pasted text and an `OnCursorChanged` handler
    that keeps the caret visible. Both call the contained helpers in `UI/Editor.lua`: `importUpdateScroll()`
    for `UpdateScrollChildRect()`, and `importScrollToCaret()` for
    `GetVerticalScrollRange` / `GetVerticalScroll` / `SetVerticalScroll`. The earlier
    `ScrollingEditBoxTemplate` + `MinimalScrollBar` route was removed after an in game look because it
    produced a blinking caret but the wrong modern scrollbar and overflowed the bottom of the window.
    `/pf import` with no argument opens an empty box; `Editor.importText` trims leading and trailing
    whitespace before parsing. `/pf editor` reports the import route and `focus` state from
    `HasFocus`/`GetFocus`/`IsFocused`, and `/pf editor focusimport` / `/pf editor clearimport` are the
    import caret diagnostic route. The editor selftest closes the import window even when the suite
    raises. **The DevForge-shaped route is confirmed in game**: `/pf editor` reports `route basic`, the
    import window has a blinking caret, the scrollbar works, and `/pf editor`'s `focus false` after
    typing the diagnostic command is expected because focusing the chat line steals focus. The import
    window is now `760` wide and asks `GameFontMono` first, matching the report/export width. In game
    the visible text still looks proportional to the user, so the `GameFontMono` font object may be
    unavailable or may not be a true monospaced face. This is cosmetic: PF1 ignores whitespace and
    line breaks, so wrapped base64 lines still import correctly. Do not supply a custom font unless
    the user wants visual alignment. If needed, a tiny `/pf editor` diagnostic could report the font
    object the import box selected, but that is lower priority than the editor visual checklist.
    Offline: **826 passed, 0 failed**.
- **Editor wire cost visibility.** The editor status line now says
  `about N messages about M chars`. The tooltip breaks that number down as
  `wire: N messages: 2 control + X data chunks + Y plan pieces`, using the sender's response shape:
  one `S`, one `H`, base64 `D` chunks capped at 244 encoded payload bytes each, then one `T` frame per
  200-byte plan piece. Color runs remain advanced tooltip detail. The estimate is cached on open and
  refreshed about three seconds after card or description changes through the editor `OnUpdate`.
  `Comm.transferEstimate()` is the public estimate; `Editor.transferEstimate()` and
  `Editor.refreshTransferCost()` are the UI wrappers. Offline: **826 passed, 0 failed**.
- **QOI evaluation.** A temporary offline benchmark encoded the add-on's 16/32/64 test cards, flat
  cards and noisy truecolor cards as QOI RGBA, verified decode, then compared base64 QOI bytes with
  the current sender estimate. QOI wins only as raw pixels for flat images before compression; once
  the current format is serialized, compressed and base64 encoded, the current palette path is smaller.
  For noisy 32x32 pal4 the current encoded payload was `563` bytes versus `1507` base64 bytes for
  QOI + compression; for noisy 64x64 pal4 it was `1786` versus `5503`. Keep PF1 as the wire format and
  keep palette quantization as the size lever.
- **Import/export text surface scope correction.** The `/pf export` error
  `Report.lua:95: attempt to call a nil value` was **not** the old Blizzard helper itself: it was
  `fit()` resolving as a nil global inside the report `OnTextChanged` handler because `local function fit`
  was declared after `build()`. A local function is not an upvalue until it is declared, so the closure
  in `build()` could not see the later `fit`. `lineCount` and `fit` are now above `build()`. The
  report window is restored to the known-good pattern: classic `UIPanelScrollFrameTemplate` + multiline
  `EditBox`, `SetText`, `fit()`, `SetScrollChild`, `UpdateScrollChildRect`, `Show`, `Raise`, `SetFocus`,
  `HighlightText`, and no `ScrollFrame` mouse/click script. The import window mirrors that pattern,
  keeping only an `OnTextChanged` handler for the paste case. The legacy `ScrollingEdit_OnTextChanged`,
  `ScrollingEdit_OnCursorChanged` and `ScrollingEdit_OnUpdate` globals are not used.
- **Repository exists**: `galmok/PhotoFinger`, branch `main`, public, GPL-2.0.
  CI is live (`.github/workflows/ci.yml`), packaging runs on tag only. GitHub Pages deployment is
  live through `.github/workflows/pages.yml`; the root page is
  `https://galmok.github.io/PhotoFinger/` and the converter page is
  `https://galmok.github.io/PhotoFinger/pfedit.html`.
- **CurseForge project exists as a preview.** Project id is `1839761`, and the TOC now
  carries `## X-Curse-Project-ID: 1839761`. Automatic CurseForge packaging should remain
  off on the project page; the GitHub Action is the packager. The full packager path is
   proven, and `r01-alpha`, `r02-alpha`, protocol v3 `r03-alpha`, friends-policy fix `r04-alpha`,
    prefix-budget fix `r05-alpha`, transfer notifications `r06-alpha` and selftest/menu/persistence
    `r07-alpha`, GitHub Pages/converter/combat answer `r08-alpha`, Battle.net friends-policy matching
    `r09-alpha` (package succeeded but Luacheck failed), and clean friend-policy build `r10-alpha` have
    been deployed to the
    CurseForge preview project with `CF_API_TOKEN` set as a
    GitHub Actions secret.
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
- `UI/Report.lua` - `ns.Report`: `open(text, heading)` `close` `isOpen` `text` `title` `frame` `editBox`
  `scrollFrame` `closeButton` `failure`. It is the copyable `/pf selftest report` / `/pf report`
  window: an unnamed `BackdropTemplate` dialog using `ns.dialogBackdrop`, a `UIPanelScrollFrameTemplate` viewport containing one multiline
  `EditBox`, local scroll-range sizing only (no cursor-following scripts and no legacy `ScrollingEdit_On*` globals), a centered custom title, one bottom **Close** button, Ctrl+A/Ctrl+C copy, and no named globals. `open(text, heading)` titles
  the same window for another task: no heading resets it to `ns.Report.DEFAULT_TITLE`
  (**PhotoFinger selftest report**), while `/pf export` titles it **Export PhotoFinger**. The suite
  pins and restores the title, because a command that opened the report earlier can otherwise leave
  the last heading behind and make the default-title check fail. The suite does not assert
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
- `Store.lua` - `ns.Store`: `init` `start` `profile` `setProfile` `profileImage` `description`
  `profilePF` `setProfilePF` `lookupPF` `copyReceivedAsOwn` `encode` `decode` `setting`
  `setSetting` `persistEnabled` `saveReceived` `deleteReceived` `loadReceived`
  `syncReceivedPersistence` `enforceReceivedLimit` `remember` `lookup` `purge` `forget` `order`,
  and `Store.received` keyed by lowercased name. Received entries persist only when
  `persistReceived` is enabled, capped at 200 entries. Entries are wrapped as `ns.PF` objects but keep their own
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
- `UI/Editor.lua` - `ns.Editor`: `open(startOrSize)` `openPF(pf)` `openImport(text)` `closeImport()`
  `isImportOpen()` `importBox()` `importRoute()` `importText(text)` `exportText()` `close` `reset` `isOpen` `refresh` `image`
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
  `rowCount` `select` `selectEntry` `selected` `view` `rerequest` `copySelected` `deleteSelected`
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
`stats` `policy [value] [name]` `combat [silent|busy|answer]` `request <name>` `plan <name>`
`inject <scenario> [keep]` `view [name|me]` `zoom [n]` `next` `prev` `browse [name]`
`menu [on|off]` `tooltip [on|off]` `inspect` `edit [new] [16|32|64]` `import` `export` `codecprobe` `codecvars`
`advanced`. Of these, `inject`, `stats`, `testcard`, `tooltip`, `inspect`, `editor`, `import`, `export`, `codecprobe`,
`codecvars` and `report` are marked development only and are hidden until `advanced` is on. `policy`, `menu`, `combat` and `advanced` all take a bare call:
`policy` and `combat` print the current value, `menu` and `advanced` toggle, and `combat
silent|busy|answer` sets the combat answer mode.

Test suites register themselves with `ns.RegisterTests(name, fn)`; `fn` receives a
`check(label, ok, detail)` callback and the runner totals the result. Suites: core, report,
codec, image, pf, store, comm, viewer, editor, browser, menu, tooltip, options, inspect.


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

It should print `826 passed, 0 failed`. If it does not, fix that before anything else.
The Viewer and the Browser are confirmed in game. The first real two-account request reached the
peer add-on and refused with `policy`; `/pf policy everyone` then made the basic peer path work.
Friends-policy matching is now broader in r04, and r05 keeps sending inside the Blizzard prefix
budget. Mutual friend/guild/party state still needs confirmation.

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
user clicks, but no probe has printed them). The PF1 **paste import** is now done offline as
`Editor.importText` and a separate `/pf import` window, but it needs an in game look for the
multiline paste ceiling and scroll child. `Tools/pfedit.html` now has the first conversion
surface: load/drag/paste an image, convert it to PF1 at 16/32/64, copy/save/read/load PF1, and save
the current card as PNG/JPEG/WebP. The Pages workflow now publishes that page plus a small root help page
under `site/`. The GitHub Pages workflow is verified. Next are the in-game import and export report
URL box check, browser polish checks, in-game editor checks, peer checks, then phase 5.
