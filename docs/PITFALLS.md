# WoW and Lua traps

These are the mistakes already paid for. Read this before changing add-on code, the shim, CI,
or anything that touches WoW widgets.

## WoW and Lua traps hit so far

Each of these cost a run.

- `string.byte(s, i, j)` is a **range**, not three indices: `string.byte(s, o+1, o+2, o+3)`
  silently returns two values. Pass `(s, o+1, o+3)`.
- Lua 5.1 has no hex escapes: `\xc3` becomes the literal text `xc3`. CI rejects the escape
  in any `.lua` file; use decimal escapes.
- The Forever 1.60.1 client raised `attempt to call a nil value` for `math.randomseed` while the
  guid helpers ran. Never assume the random seed function exists: guard it and use a fallback
  generator when the standard random path is absent or unusable.
- NUL is illegal on the addon channel, and that applies to binary protocol fields too. A
  plain 16 bit chunk index puts a NUL in the high byte of every frame under 256 chunks.
- A `CreateFontString(nil, "OVERLAY")` without a font template raises `Font not set` when the
  first `SetText` happens. Existing UI code either uses a template string such as
  `"GameFontNormal"` or applies a font object before writing text; new UI needs the same care.
- A borderless notification frame can be created and shown without an error but still be too
  subtle to see over ordinary UI. Status toasts need visible dialog chrome or an equivalent
  opaque background, plus a high enough frame strata, before the behavior can be considered proven.
- Making received PhotoFingers persistent means SavedVariables can keep growing with every peer.
  Keep persistence opt in, clear the persisted records when the option is turned off, and cap the
  received cache instead of letting one account permanently collect every card it ever sees.
- Suites call `Store.remember` for data setup, and `Store.remember` dispatches `PhotoFingerReceived`.
  Notify must know when the selftest is running or those internal receives print chat lines and
  auto-open Viewer windows while the checks are running.
- ChatThrottleLib **errors** above 255 bytes, so assert the length before calling it. It is a
  global and another addon can load a newer copy after startup; do not keep calling an old cached
  table forever. Blizzard also throttles per addon prefix (10 burst, 1/s refill in instances;
  whisper outside instances is documented as exempt), so message count matters as much as bytes.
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
- A combat-answer mode must **not** redefine Blizzard lockdown. `combatAnswerMode` only chooses
  whether the add-on silently drops, sends a busy refusal, or answers itself; protected-frame
  windows still use `addon.Locked()`, and sends still refuse on `addon.OutgoingRestricted()` and
  the limiter. Keep the mode gate in the chat path, not in protected-frame creation.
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
- **A selftest that drives slash-command handlers must keep the handlers from printing into chat.**
  Command checks are useful, but `Util.Print` inside `/pf combat` or `/pf menu` makes `/pf selftest`
  noisy. Use the existing `ns.selfTesting` flag to suppress `Util.Print`, `Util.Printf` and
  `Util.Errorf`, and restore the flag before the runner prints its own summary/problems.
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
- **A read-only URL EditBox is not safe without guards.** `InputBoxTemplate`,
  `SetCursorPosition`, `SetFontObject`, `OnEditFocusGained` and `OnMouseUp` are convenience claims,
  not guaranteed widget behaviour on every client the add-on loads. Build small helper widgets through
  a helper that checks the method before calling it and uses `pcall` for optional `SetScript` names.
  If a window build can fail after creating a frame, clear the saved UI table before returning an
  error; otherwise a later open early-returns on the half-built frame and indexes missing children.
  Also separate the widget parent from the anchor: the import inset can be a good point source but a
  worse `CreateFontString` or `EditBox` parent than the dialog frame itself.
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
