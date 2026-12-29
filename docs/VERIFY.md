# Verification

Offline and in-game verification commands, expected outputs, and the visual checks that still need
a human look.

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
    node test_pfedit.mjs

Expected offline results are `848 passed, 0 failed`,
`NEW GLOBALS: PhotoFingerDB SLASH_PHOTOFINGER1`, and `pfedit core checks passed`. The Node check
uses `Tools/print_pf1.lua` to produce a Lua-generated PF1 block and checks that the browser page's
PF1 core parses, re-serializes and quantizes it correctly.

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
paths (`/pf inject round keep` then `/pf who` and `/pf stats`, plus `/pf inject unchanged keep` for
the `gid` short answer; plain `inject` scenarios do not update `/pf stats` unless they use `keep`), a
two-account
request/round-trip run with `/pf stats` chunk counters, then request the same player again and expect
the `unchanged` counter to rise instead of another full transfer, and a `/reload` persistence check.
With **Keep received PhotoFingers** enabled in the options panel, a received PhotoFinger and its plan
must still appear after `/reload`; `/pf purge` clears both the live cache and persisted records. With
the option disabled, received entries remain live until reload but no persisted records are left.
For the Viewer: `/pf testcard 64`, `/pf view me`, `/pf zoom 1` through `/pf zoom 16` and
the mouse wheel, and `/pf next` / `/pf prev` after an `/pf inject round keep`. For the
Browser: `/pf browse`, then select a row, `View`, `Copy`, `Re-request` and `Delete`, and check the
scrollbar once more than `VISIBLE_ROWS` entries exist. `Copy` was **confirmed in game**: it copies
the selected received PhotoFinger as your own, prints a refusal when the result is already the same,
and leaves the list intact. The selftest should be quiet:
it suppresses Notify and `Util.Print`/`Util.Printf`/`Util.Errorf` chatter from handlers it runs, opens
any windows it needs and closes them again, and deliberately leaves nothing on screen - use
`/pf view me` and
`/pf browse` to look at them. For the menu: right-click another player and expect a
divider plus direct items: *Request PhotoFinger*, then *View PhotoFinger* once something is stored for
that name and *Forget PhotoFinger* in advanced mode; right-click a player
name in chat and expect the same direct items under Blizzard's `MENU_UNIT_FRIEND` menu, even when the menu
context has only a player name and no live unit token; on WoW Forever, right-click a two-name player and
confirm the request target keeps both names with a space, including `/pf request First-Last`
normalizing to the space form; right-click your own portrait and expect a `PhotoFinger` submenu with
*View my PhotoFinger*, *Edit my PhotoFinger*, and *Browse PhotoFingers*. Target menus must stay direct,
and the menu must **close** when an item is clicked.
Nothing should appear for a pet or a creature, **nor for a hostile player unit** - the resolver
refuses anything that is not a friendly player, and the menu and the tooltip share it. For the
tooltip: hover a player who has sent a PhotoFinger and expect one line naming the size, format
and receive time; hovering anyone else adds nothing, and hovering your own portrait names your
own card. **A stored card needs a peer who runs PhotoFinger**, so with no second account use
development mode to test the hook at all: `/pf advanced` and then a **friendly** player's
tooltip shows `PhotoFinger: nothing stored  [unit]`, while a creature, a pet and a hostile
player must stay clean. If even that is absent, `/pf tooltip` prints the route the client
allowed, the refusal and whether `TooltipDataProcessor` is there. For the options
panel: Game Options, AddOns category **PhotoFinger** - expect the current checkbox set
(menu items, development mode, tooltip line, notifications, auto-open Viewer, and keep received),
**one** combat dropdown labelled **"Answering while you are in combat"** with exactly one selected, and
**one** policy dropdown labelled **"Who may ask for your PhotoFinger"** listing the five policies with
exactly one selected; changing either selection moves it, survives a `/reload`, and `/pf policy` or
`/pf combat` reports the same value the dropdown shows. For a friend-policy failure, the
development-only `/pf friendcheck <name>` command reports the stored policy, target spelling, friend
lookup result and friend-list counts from `C_FriendList`, legacy globals and Battle.net friends,
including a bounded Battle.net scan when the count function is missing; when the lookup fails it also
prints the first ten visible friend names from those surfaces. With development mode on, a
policy refusal on the responder also prints the exact sender string it checked. Uncheck the tooltip checkbox and the tooltip line must disappear from the next tooltip
without a `/reload`. `/pf menu` must toggle the right-click items off and back on from chat.
For combat answering: `/pf combat` reports the current mode, `/pf combat answer` allows normal
transfers while in combat, `/pf combat busy` restores the default busy refusal, and
`/pf combat silent` drops requests without answering.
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
the tool, the palette size, the window width against `MIN_WIDTH`, the description box route, the
import window route, and
**which client method a real widget did not answer**: if the click route is missing, the line names
which of `GetCursorPosition`, `GetEffectiveScale`, `GetLeft` or `GetBottom` the client did not answer
- the pencil painting where the user clicked is evidence they work, but no probe has printed them.
The selftest opens and closes the editor, clicks every control it created and puts the profile back,
so it leaves nothing on screen and does not print a save line - and it must leave nothing on screen
**even when one of its own checks raises**.
For the import route: `/pf advanced` then `/pf export` opens the copyable report window, titled
**Export PhotoFinger**, with the stored card and description as PF1 text; copy it with
Ctrl+A/Ctrl+C. Then `/pf import` opens a separate multiline
import window. In game the preferred route is `route basic`: `BasicFrameTemplateWithInset` plus the
classic `UIPanelScrollFrameTemplate` EditBox surface, with the scroll frame click-to-focus and
`OnShow` focus path that was proven by the user's DevForge snippet. The caret must blink, long text
must be clipped inside the viewport instead of covering the Import/Cancel buttons, and the scrollbar
must move the text. `/pf editor` prints the import route and focus state; `focus false` after typing
`/pf editor` is expected because the chat line steals focus, so use it to confirm `route basic`, not
to claim the box was not focused. The font may look proportional even though the add-on asks
`GameFontMono` first; do not treat that as an import failure because PF1 ignores line breaks and
whitespace. Paste the PF1 block,
press Import, and expect the editor to open with the imported card while the import window closes.
The import window and export report window should show the GitHub Pages converter URL in a small
EditBox; clicking it should highlight the URL so Ctrl+C copies it, and typing in that small box should
not damage the URL. The normal `/pf selftest report` window should hide that converter URL box and not
reserve its top space. Nothing
is saved until Save in the editor. Bad text names the refusal, an empty import refuses, and
an import while the editor has unsaved changes refuses instead of overwriting the user's work. If
the import caret is missing while `/pf editor` says `route basic`, the DevForge-shaped surface has
stopped working and needs a fresh Blizzard edit route; if the scrollbar is wrong, report `/pf editor`'s
route and the actual widget observed before changing the surface again.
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
