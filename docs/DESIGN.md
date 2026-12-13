# Design and protocol

This is the authoritative detail for the add-on's architecture, image model, PF1 format, UI design,
protocol, storage, and phase plan.

## Code layout (agreed)

Delete `PhotoFinger.xml`; load everything from the TOC. Modules over
`local _, ns = ...`, one file each:

`Core` `Util` `UI/Report` `Codec` `Image` `PF` `Store` `Comm` `UI/Viewer` `UI/Editor` `UI/Browser`
`UI/Menu` `UI/Tooltip` `UI/Options` `UI/Inspect`

Stay dependency-free apart from the three libraries; no AceAddon (a lifecycle library is
scope creep and another download gate).


## Phase 0 - skeleton and repairs (done)

- TOC: `## Interface: 11509, 20506, 16001, 120100, 120105, 120107` (Classic Era first, Forever `16001`, no UTF-8 BOM),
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
  locally; keep a token bucket as a can't-happen safety net: 10 burst, 1 msg/s in instances,
  and 4 msg/s outside where the documented whisper exemption applies.
- Honour `AreOutgoingAddonChatMessagesRestricted()` and `ADDON_MESSAGE_LOCKDOWN` with
  backoff and a friendly message. PhotoFinger's own combat answer mode is three-way
  (`combatAnswerMode`: `silent busy answer`, default `busy`), but it must not become a bypass of those
  enforced restrictions.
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

Artwork and text that come from outside the game (a browser page, a text file, a paste) arrive as
**PF1** text. It is **not** the wire format: the wire carries compressed, addon-encoded frames
through ChatThrottleLib and never leaves the game. PF1 carries the canonical bytes
`Image.serialize` defines, plus an optional description blob, base64'd, so a person or another
program can hold a complete PhotoFinger backup.

    PF1 fmt=2 w=32 h=32 len=1076 sum=79e2dc0f pal=16 dlen=17 dsum=8f21e4b7
    <base64, wrapped at 64 characters per line>

- `fmt` is the frozen format code (`1 rgb24`, `2 pal8`, `3 pal4`); `pal` is informational and
  only present for paletted formats; `len` is the decoded image byte count; `sum` is the same FCS32
  hex `Image.checksumHex` reports, so an imported card and a peer's card show the same digest.
- `dlen` and `dsum` are optional and describe the **description bytes** that follow the image bytes
  in the same base64 stream. `dlen` is the raw description length and `dsum` its FCS32 hex. When
  they are absent the body is image-only, which keeps old PF1 card text readable. A complete backup
  from `/pf export` includes them.
- The body is **exactly** `Image.serialize` output followed by the description bytes. Nothing is
  compressed. `len=` plus `dlen=` is what lets a paste that an edit box cut off be reported as
  truncation instead of a checksum mismatch.
- **Alphabet: standard base64** (`A-Za-z0-9+/`, `=` padding), implemented in `Codec.ToBase64`
  and `Codec.FromBase64` - arithmetic only, no bit library. Whitespace (space, tab, CR, LF)
  is ignored anywhere, so a text editor may rewrap it at any width.
- The three library alphabets are **not** usable as a user-facing format and must not be reused
  for it: the addon encode table escapes with `\001` (a control character) and the logged table
  escapes every non printable byte, up to +100% on binary data. Both exist to get bytes through
  a channel; PF1 exists to survive a clipboard, an editor and a SavedVariables string, and to be
  producible by `btoa` in a browser or `base64` / `certutil -encode` on a command line.
- Limits: decoded length at most `IMPORT_LIMIT` = 65536 bytes, description at most
  `Image.PLAN_LIMIT` = 512 raw bytes, dimensions `MIN_DIM`..`MAX_DIM`, palette count consistent with
  the data. `Image.fromImportPFText` checks the declared `len`, `dlen`, image checksum, description
  checksum, UTF-8 validity, then `Image.validate`, and returns a reason string for each refusal.
  `Image.fromImportText` remains the image-only wrapper.
- Measured cost (`Image.importCost` is exact, not an estimate): 32x32 pal8 ≈ 1.5 K characters
  (1076 canonical bytes), 64x64 pal8 ≈ 6.7 K, 64x64 pal4 ≈ 4 K, 64x64 rgb24 ≈ 16.6 K. A description
  adds its raw bytes to the same base64 stream (up to 512 raw bytes, roughly 700 more characters).
  32x32 pal8 is the size that pastes in one go.
- **QOI is not the wire format.** QOI is a clean RGBA format and was benchmarked offline for the
  16/32/64 card sizes, but PhotoFinger's size lever is palette quantization (`pal8`/`pal4`) before
  LibCompress and base64. For noisy cards the current path was much smaller: 32x32 pal4 encoded about
  `563` bytes versus `1507` base64 bytes for QOI plus compression; 64x64 pal4 encoded about `1786`
  bytes versus `5503`. A QOI path would only become interesting if the image model changed toward
  uncompressed truecolor, and that would undo the current palette model.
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
 2. **PF1 paste import is done offline.** `Editor.importText(text)` calls `fromImportText`, wraps
    the result through `PF.fromImage`, and opens an editor draft with `openPF`; it parses empty and
    malformed text to named refusals and refuses when the editor already has unsaved changes. The
    UI route is a separate multiline `EditBox` window opened by `/pf import` (development) with
    **Import** and **Cancel**; Import opens the preview and only `Store.setProfile` through the
    editor Save confirms it. **Never the chat box**: long text there is split into
    real chat messages. Measure the multiline paste ceiling (`SetMaxLetters`, truncation) in game
    before choosing a chunked-paste size; if one paste is not enough, accumulate lines with a
    progress line and parse only on commit.
3. **`pfedit.html`**, a single browser page: load or drop an image, resize to the add-on sizes
    16/32/64, median-cut to pal4/pal8 for the preview, and **Copy PF1** so Ctrl+V in game works.
    The page is also hosted from GitHub Actions Pages at `https://galmok.github.io/PhotoFinger/`, with
    `site/index.html` as the help root and `Tools/pfedit.html` copied into the Pages artifact. The
    add-on import and export windows point users to the root URL through `Util.createURLBox`. The add-on also accepts `rgb24` and calls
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
  `View`, `Copy`, `Re-request` and `Delete`, enabled when something is selected, with
  `View` additionally requiring an image so a plan-only entry cannot be "viewed". `Copy`
  uses `Store.copyReceivedAsOwn(..., "all")`, so it copies image and text when both exist,
  refuses when the result is already the user's stored profile, and the Browser API itself
  stays quiet; the button prints the copied profile.
- `Store.remember` dispatches `PhotoFingerReceived` on the existing event bus; the
  Browser refreshes when it hears that and it is open, so a finished transfer appears
  without reopening the window. `UI/Notify.lua` also announces receives, refusals,
  timeouts and unchanged answers. `UI/Options.lua` controls chat/toast notifications
  (`notify`), auto-opening the Viewer (`autoOpenViewer`), received persistence
  (`persistReceived`), and combat answering mode (`combatAnswerMode`); auto-open defaults on,
  persistence defaults off, combat answering defaults to `busy`, and auto-open still skips combat.
- Selection is held as `selectedKey`, the entry's own `key`, not a name: entries carry
  `key` precisely so a delete/purge or a rename cannot leave the UI pointing at the wrong
  person. `refresh` drops a selection whose entry is gone **before** painting, or a
  stale key would highlight a row that no longer belongs to it.
- `MAX_ROWS` is 64. Beyond that the list shows the newest 64 and the status line says
  `N received, showing 64`; the received cache itself is capped at 200 entries to keep the
  optional SavedVariables list bounded.
- `Browser.refresh()` populates `entries()` before the window exists but must not paint
  before `build()` has created `scrollChild`.


## Advanced mode

- `ns.advanced()` reads the persisted `advanced` setting; `/pf advanced` (or
  `on`/`off`) toggles it. It is off by default and gates everything that is only useful
  while developing.
- `ns.RegisterCommand(name, help, handler, advanced)` - the fourth argument marks a
  command as development only. `inject`, `stats`, `testcard`, `tooltip`, `inspect`, `editor`,
  `import` and `export` are marked; `usage()`
  hides them and prints how many are hidden, but always lists `advanced` itself so the
  gate is discoverable.
- What it reveals: the checksum in the Browser info line, and the run/texture count in
  the Viewer status line. Anything else diagnostic belongs behind the same flag rather
  than on the face of the UI.


## Protocol v3

- Prefix `PhotoFinger` (11 characters), whisper only. Every frame goes through
  ChatThrottleLib at `BULK` with a per-peer `queueName` of `PhotoFinger:<name>`. CTL
  **errors** above 255 bytes, so assert the length locally before calling. CTL is global and
  may be replaced with a newer copy after load, so `Comm.lua` resolves `_G.ChatThrottleLib`
  at send time rather than trusting the cached table forever.
- Data frames are compact binary: `D` + 8 byte transfer id + 2 byte chunk index + payload.
  Overhead is 11 bytes, so a chunk carries at most 244 bytes. The index is a **base 255
  pair** (`floor((i-1)/255)+1`, `((i-1)%255)+1`), not a big endian integer: a plain
  16 bit index puts a literal NUL in the high byte of every frame under 256 chunks, and
  NUL is illegal on the addon channel. This only showed up in the harness.
- Control frames are printable: `<OP> v=3 t=<id>[ k=v]...`. One byte opcode, single
  space separated fields. `T` is the exception: everything after the fields is free text.
- Opcodes and their fields:
  - `Q v=3 t=<id> c=<cap>[ p=1][ gid=<last seen guid>]` - request; `p=1` asks for the
    `.plan` text only. If the sender's current profile has the same `gid`, it answers with
    `U` instead of sending the profile again.
  - `S v=3 t=<id> c=<cap> n=<chunks> len=<bytes> gid=<current guid>` - responder accepts
    and announces size.
  - `H v=3 t=<id> w= h= fmt= sum= gid= n= len= c= p=` - image header, ahead of the chunks;
    `p=` is the number of `T` pieces that follow, so completion needs all chunks and all
    plan pieces.
  - `D<id><index><payload>` - one chunk.
  - `T v=3 t=<id> i=<piece> <text>` - `.plan`. 512 characters does not fit in one 255
    byte message, so the plan is split into pieces of at most 200 characters.
  - `U v=3 t=<id>` - unchanged; the requester already offered the sender's current `gid`.
  - `K v=3 t=<id>` - complete, checksum verified.
  - `N v=3 t=<id> r=<reason>` - refuse or abort.
- Reasons: `busy policy combat locked size version rate sum guid timeout unknown`.
- `emit` is the single choke point and asserts, in order: length, no NUL, not locked
  down, internal limiter. The lockdown check lives there rather than in the transport so
  it still holds when the transport is replaced by the harness.
- Flow: `Q` -> `U` or `S` -> `H` -> `D`* -> `T`; the requester runs `fcs32` over the
  concatenated chunk payloads and answers `K`, or `N r=sum`. A `T` whose image fails is
  discarded. `U` ends the request without a transfer when the `gid` already matches.
- Payload bytes are `Encode(Compress(Image.serialize(img), min(both capabilities),
  "auto"))` through the addon encode table. Capability 1 is the floor; `c=` carries
  `LibCompress.COMPRESS_CAPABILITY`.
- Limits: 64 KB payload, 1024 chunks, 2 concurrent inbound transfers, 30 second timeout,
  2 second per sender reply cooldown, duplicate suppression by checksum, sender-side cache
  suppression by profile `gid`.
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

- `PhotoFingerDB = { version, profile = { w, h, fmt, gid, image, desc, sum, updated },
  settings, layout, received }`. `gid` is a 16 character profile/version id used by the wire
  protocol. Saving the same image and plan keeps the same `gid`; saving a changed profile makes
  a new one.
- `profile.image` is `ToBase64(Compress(Serialize(img), "max", "auto"))`, and the record
  carries `enc = "b64"`, so SavedVariables stays printable text. `"max"` is correct here
  because there is no peer; on the wire the capability must come from the handshake. Older
  records without `enc` are read through `DecodeLogged` for compatibility.
- Received PhotoFingers are live entries keyed by lowercased name. They persist in
  `PhotoFingerDB.received` only when `settings.persistReceived` is enabled; disabled is the
  default. A persisted image record uses the same `b64` encoding as the profile, and a plan-only
  record uses `enc = "none"`. Turning persistence on writes the current live cache, turning it
  off clears the persisted records, and the received cache is capped at 200 entries.
- `Delete` in the Browser removes one selected entry from the live cache and, when persistence
  is enabled, its persisted record. `/pf purge` clears the whole received cache. Migrate from the
  old `PhotofingerSavedBitmapData`, which is cleared once migrated.


## Phases

0. **done** - `Core` `Util` `Codec`, TOC, `/pf` command registry, `/pf selftest`,
   `Tools/` offline harness.
1. **done** - `Image` (packing, validation, median cut) and `Store` (profile, migration,
   memory-only received cache), `/pf profile`, `/pf testcard`, `/pf purge`. Selftest is
   now a suite registry: 143 checks offline, 0 failed.
2. **done offline** - `Comm` v3, combat answer gate, `/pf inject` with eleven scenarios
   (`round plan unchanged corrupt truncated oversize unsolicited locked combatbusy combatanswer
    limiter`), `/pf stats`,
   `/pf policy`, `/pf request`, `/pf plan`, `/pf who`.
3. `UI/Viewer` texture pool with horizontal run-length rendering, integer zoom (no
   shared `PIXEL_SIZE` mutation); `UI/Browser` scroll list with view / re-request /
   purge. **Done offline, Viewer confirmed in game.**
4. Surfaces - see **Phase 4 surfaces** above for the ranking and the APIs. The unit
   right-click menu is **done and confirmed in game** (`UI/Menu.lua`), the options panel
   (`UI/Options.lua`) with its five checkboxes and its policy dropdown is **done and confirmed
   in game**, and the `GameTooltip` line (`UI/Tooltip.lua`) is hooked through the tooltip data
   collector, also **confirmed in game**. `UI/Inspect.lua` is done and **confirmed in game**,
   with its `PF` mark and its inset from the window edge settled by an in game look. Still open:
   the conditional menu items, the inspect *View PhotoFinger* variant and the stored tooltip line
   (all three need a peer who runs the add-on), and `UI/Editor.lua`, whose first increment
   (painter) is **done offline** and needs its in game look; the PF1 paste import and
   `Tools/pfedit.html` follow it.
5. Extras: `/pf party` and `/pf guild` budgeted bulk fetch with progress line, chat
     player-link request menu via `MENU_UNIT_FRIEND` / `MENU_UNIT_FRIEND_OFFLINE` and name-only
     contexts (offline; in-game chat link check pending), guarded 4th inspect tab
    (`INSPECTFRAME_SUBFRAMES`, `InspectFrameTab4`, `PanelTemplates_SetNumTabs`),
    README and release prep. The first `Tools/pfedit.html` conversion surface is done: image
    load/drag/paste, 16/32/64 size selection, Description text, Copy/Save/Read/Load PF1, and one
    PNG/JPEG/WebP save-as dialog when available.
