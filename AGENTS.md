# PhotoFinger

Sends a small bitmap plus a line of text (`.plan`) to another player over the addon chat
channel and displays it. Named after Unix `finger`: a player's "profile card". Never
released, so storage, protocol and UI are all free to change.

This file is the authoritative plan. It was reconstructed from the original design
session (`full-pf-lc.json`, messages 0, 47, 49, 54, 55) after chat compactions lost it.
Read it before continuing.

## Status

- **Phase 0 has not started.** Original code untouched: `PhotoFinger.lua` (393 lines),
  `PhotoFinger.xml`, `image.jpg`.
- **Phase L (LibCompress) is done and released**: r87, CurseForge project 14273, 931
  in-game checks passed. It delivers everything this addon needs:
  `CompressDeflate/Zlib/Gzip`, `sub`/`rle` prefilters, `fcs32String`/`fcs32Hex`,
  `GetLoggedEncodeTable()`, and capability negotiation.
- Two decisions from the original plan were **superseded** by r87:
  - the `portable` flag became `:Compress(data, capability)` plus
    `LibCompress.COMPRESS_CAPABILITY`;
  - the protocol does **not** need an `enc=` field, because the LibCompress header byte
    already describes the codec and the prefilter.

## Environment

- Add-on folder: `H:\Games\World of Warcraft\_retail_\Interface\Addons\PhotoFinger`
- Client: retail 12.1.0.
- `Libs\LibCompress` is a **junction** to `C:\Users\bme\source\repos\LibCompress`. Never
  delete a junction with Explorer or `Remove-Item -Recurse`; use
  `cmd /c rmdir "<path>"` or `(Get-Item <path>).Delete()`.
- `Libs\ChatThrottleLib` (v29) and `Libs\LibStub` are ordinary folders.
- No git repository yet. `git init` before rewriting, then reuse the LibCompress CI and
  packaging setup.

## Code layout (agreed)

Delete `PhotoFinger.xml`; load everything from the TOC. Modules over
`local _, ns = ...`, one file each:

`Core` `Util` `Codec` `Image` `Store` `Comm` `UI/Viewer` `UI/Editor` `UI/Browser`
`UI/Tooltip` `UI/Inspect` `UI/Options`

Stay dependency-free apart from the three libraries; no AceAddon (a lifecycle library is
scope creep and another download gate).

## Phase 0 - skeleton and repairs

- TOC: `## Interface: 11509, 20506, 120100` (Classic Era first, no UTF-8 BOM),
  `## Dependencies: LibStub, LibCompress, ChatThrottleLib` (all three required, in that
  order), `## SavedVariables: PhotoFingerDB`, `## IconTexture:`, `## Version:`,
  `## X-Curse-Project-ID:`.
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
- The client has no pixel readback (`GetTexel` is gone), and `image.jpg` cannot be read
  from Lua. Bundled artwork must be converted offline (`tools/pfconv.py`) into a Lua
  string constant; drop `image.jpg`.
- All compression through LibCompress. Never call `C_EncodingUtil` from the addon.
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

## Protocol v2

- Printable `key=value` control frames; binary payload in data frames.
- Opcodes: `Q` query, `S` start, `H` header, `D` data, `T` text, `N` not-ok, `K` ok.
  Field lists still to be written down in phase 3.
- Header carries `v=`, `w=`, `h=`, `fmt=`, `sum=`, `n=`, `len=` - self-describing, so a
  future format change is a new value, not a protocol break.
- Capability handshake: exchange `LibCompress.COMPRESS_CAPABILITY`, compress with the
  lower of the two. Capability 1 is the floor.
- Limits: 64 KB payload, 1024 chunks, at most 2 concurrent inbound transfers, 30 second
  timeout, per-sender reply cooldown, duplicate suppression by checksum.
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
- Received PhotoFingers are **memory only**, with `/pf purge`. Migrate from the old
  `PhotofingerSavedBitmapData`.

## Phases

0. Skeleton and repairs, as above; must load with no errors.
1. `Store` + `Image` + `/pf selftest` (codec edges: 1x1, flat, worst-case noise).
2. `Comm` v2, combat gate, `/pf inject` harness so protocol paths are testable with one
   account.
3. `UI/Viewer` texture pool with horizontal run-length rendering, integer zoom (no
   shared `PIXEL_SIZE` mutation); `UI/Browser` scroll list with view / re-request /
   purge.
4. Surfaces: options via `Settings.RegisterCanvasLayoutCategory` +
   `RegisterAddOnCategory`; `GameTooltip` `OnTooltipSetUnit` line; **button** on
   `InspectFrame` (hook `InspectFrame_Show` and `INSPECT_READY`, per-unit cache, manual
   fetch only, last-fetched stamp); `.plan` display.
5. Extras: `/pf party` and `/pf guild` budgeted bulk fetch with progress line, clickable
   chat links via `hooksecurefunc("SetItemRef")`, guarded 4th inspect tab
   (`INSPECTFRAME_SUBFRAMES`, `InspectFrameTab4`, `PanelTemplates_SetNumTabs`),
   `tools/pfconv.py`, README and release prep.

## Verification

`/pf selftest` for codec edges, `/pf inject` for protocol, combat and partial-data
paths, a two-account request/round-trip run with `/pf stats` chunk counters, and a
`/reload` persistence check. Run LibCompress' own `/lctest` before touching anything
above phase 0.

## Resuming after a compaction

This file is the authoritative plan. The full original discussion is in
`full-pf-lc.json` (UTF-16; parse with Python, do not read it whole). LibCompress
behaviour and its release procedure are in
`C:\Users\bme\source\repos\LibCompress\AGENTS.md` and `ReadMe.md`.
