# PhotoFinger

PhotoFinger sends a small bitmap plus a line or block of text (`.plan`) to another player over the
addon chat channel and displays it. The name is from Unix `finger`: a player's "profile card". It is
not released yet, so storage, protocol and UI are still free to change.

This file is a compact index and stable constraints file. The long design/history is split into
`docs/` to keep the default context cheap. Keep this file under about 180 lines. Do not append long
phase narratives here; move them to the right doc.

## Read order

- `docs/CURRENT.md` - read before continuing implementation. This has the detailed current state,
  exact unresolved items, and next moves.
- `docs/VERIFY.md` - read before calling a phase done or asking for an in-game check.
- `docs/DESIGN.md` - architecture, image model, PF1, protocol v3, storage, Viewer/Browser/Editor
  design, and phase plan.
- `docs/WOW-API.md` - WoW client API probes and decisions: menu, tooltip, inspect, options, edit
  boxes, scroll frames, window chrome, import/export text surfaces, codec probes.
- `docs/PITFALLS.md` - traps already paid for in this codebase. Read before touching UI, shim, CI,
  SavedVariables, codec paths, or WoW widget patterns.
- `docs/RELEASE.md` - packaging, CI, `.pkgmeta`, CurseForge and tagging.

Every detailed fact should live in exactly one doc. `AGENTS.md` should only keep the short current
snapshot and rules needed to avoid immediate damage.

## Environment

- Primary add-on folder and git working copy:
  `C:\Users\bme\source\repos\PhotoFinger`
- Retail game access:
  `H:\Games\World of Warcraft\_retail_\Interface\Addons\PhotoFinger`
  is a junction to the primary folder.
- WoW Forever access:
  `H:\Games\World of Warcraft\_forever_\Interface\AddOns\PhotoFinger`
  is also a junction to the primary folder.
- Prefer starting tools, shells and opencode from the primary folder, not through a game junction,
  so a running session does not lock the retail or Forever add-on directory.
- Client: retail 12.1.0.
- `Libs\LibCompress` is a junction to `C:\Users\bme\source\repos\LibCompress`. Never delete a
  junction with Explorer or `Remove-Item -Recurse`; use `cmd /c rmdir "<path>"` or
  `(Get-Item <path>).Delete()`.
- `Libs\ChatThrottleLib` and `Libs\LibStub` are ordinary folders.
- `Libs/` is gitignored and package ignored. The libraries come from `.pkgmeta` externals.
- `docs/` is package ignored, but committed for development.

## Hard rules

- Addon channel prefix is at most 16 characters. Messages are at most 255 bytes. NUL is illegal,
  including in binary protocol fields. Every outbound byte uses ChatThrottleLib at `BULK` priority
  with a per-peer queue name; resolve `_G.ChatThrottleLib` at send time because another add-on can
  replace the global after load.
- Honour `AreOutgoingAddonChatMessagesRestricted()`, `ADDON_MESSAGE_LOCKDOWN`, protected-frame combat
  lockdown, and internal rate limiting. PhotoFinger's self-imposed combat refusal is a three-way
  `combatAnswerMode` (`silent busy answer`, default `busy`), but enforced outgoing restrictions still
  block sends.
- Do not call `C_EncodingUtil` directly from add-on paths, including `/pf codecprobe` and
  `/pf codecvars`. Store probe strings in `_G.PhotoFingerProbe` so the user can test manually.
- The client loads Lua 5.1. No `goto`, no integer division `//`, no bit operators, no hex escapes,
  no `<close>`, and no other modern Lua syntax in any file the client loads.
- `Tools/globals.lua` checks the globals the add-on adds. Expected answer:
  `PhotoFingerDB SLASH_PHOTOFINGER1`.
- Avoid named frames from the add-on unless a Blizzard template or global lookup genuinely requires
  it. Named frames become globals and can fail the global checker.
- `Tools/shim.lua` widget allowlists are claims about the client. Do not add a method or script name
  to the allowlist unless a running addon or in-game probe proves it.
- WoW has `GameFontMono`, but it is not a reliable true monospace UI font. Import/export PF1 text
  correctness does not require visual monospace alignment; PF1 whitespace and line breaks are
  ignored. Do not supply a custom font unless the user asks for it.

## Verification

From `Tools/`:

```powershell
luac -p ../Core.lua ../Util.lua ../UI/Report.lua ../Codec.lua ../Image.lua ../PF.lua ../Store.lua `
    ../Comm.lua ../UI/Viewer.lua ../UI/Editor.lua ../UI/Browser.lua ../UI/Menu.lua `
    ../UI/Tooltip.lua ../UI/Options.lua ../UI/Inspect.lua

$env:LIBSTUB="../Libs/LibStub/LibStub.lua"
$env:LIBCOMPRESS="../Libs/LibCompress/LibCompress.lua"
$env:PHOTOFINGER=".."
lua run.lua
lua globals.lua
node test_pfedit.mjs
```

Expected:

- `848 passed, 0 failed`
- `NEW GLOBALS: PhotoFingerDB SLASH_PHOTOFINGER1`
- `pfedit core checks passed`

If the expected count changes, update `docs/CURRENT.md`, `docs/VERIFY.md` and this file only for the
short count line. Also run the duplicate-local scan for long selftest bodies when CI is next touched.

## Current snapshot

- Offline: expected `848 passed, 0 failed`; expected globals are correct. `r10-alpha` is the current
  friend-test build; it broadens friends-policy matching through Battle.net account names, BattleTags and
  game-account names. Combat answering has three
  modes through `/pf combat silent|busy|answer` or the options dropdown: `silent` drops, `busy` answers
  with a `combat` refusal shown as *busy: in combat*, and `answer` transfers normally. Default is
  `busy`; enforced outgoing message restrictions and the internal limiter still stop sends. Protocol
  v3 adds a profile
  `gid`, sends it in `Q`/`S`/`H`, stores it in saved and received entries, and answers a matching
  request with `U`/unchanged instead of a full transfer. Chat-name menu support is implemented offline
  through `MENU_UNIT_FRIEND` and `MENU_UNIT_FRIEND_OFFLINE`, but still needs an in-game check on a
  player link in chat.
- WoW Forever two-name handling is implemented offline: menu and unit names use the second name when
  `RegionalUniqueNamesEnabled()` is true, and `/pf request First-Last` normalizes to a space target.
  This still needs a Forever in-game check.
- Target right-click menus place PhotoFinger actions directly after a divider. Self menus use a
  `PhotoFinger` submenu containing *View my PhotoFinger*, *Edit my PhotoFinger*, and *Browse
  PhotoFingers*; target menus still need an in-game confirmation that the actions close the menu.
- `Tools/pfedit.html` is published through the GitHub Actions Pages workflow from `site/index.html`,
  `site/.nojekyll`, and `Tools/pfedit.html` to `https://galmok.github.io/PhotoFinger/`. The PF1 import
  import window and export report window show that root URL in a click-to-highlight EditBox; the
  normal selftest report hides it.
- Full PF1 export/import is confirmed in game locally: `/pf export`, paste into `/pf import`, press
  **Import**, and the editor opens with the imported card/description while import closes.
- `/pf import` now uses the user's proven DevForge pattern in game: `route basic`,
  `BasicFrameTemplateWithInset`, `UIPanelScrollFrameTemplate`, multiline `EditBox` scroll child,
  `OnShow` focus, scroll-frame click focus and caret-following `OnCursorChanged`. The blinking caret
  and scrollbar are confirmed working.
- Import window is now `760` wide, matching report/export. The user observes the visible import font
  as not monospaced; this is cosmetic only unless visual alignment becomes important.
- Confirmed in game: report/export, `/pf import`, right-click menu items and `/pf menu`, the older
  options panel/policy dropdown, tooltip collector route and friendly gate, inspect `PF` button, and
  the Viewer surface. The new notify/auto-open checkboxes and status toast need an in-game look.
- Still unverified by a real two-account peer: conditional *View PhotoFinger* / *Forget PhotoFinger*
  menu items, the stored-card tooltip line, inspect *View PhotoFinger*, and a full request transfer.
  The first real request did reach the peer add-on and was refused by `policy`; `/pf policy everyone`
  made the basic peer path work. `r04-alpha` broadens friend-list matching, `r05-alpha` tightens
  sending against the prefix budget, and `r10-alpha` broadens friend matching through Battle.net account
  names, BattleTags and game-account names.
- Editor: the window has been seen and several paths work in game, but later rounds such as picker
  sessions, ladder details, description caret/paste behavior, and import/editor interaction still
  depend on the detailed notes in `docs/CURRENT.md`. The status line now shows wire message count;
  color runs stay in advanced tooltip detail.
- QOI was evaluated offline against the current palette + zlib + base64 pipeline. QOI did not win for
  the current card model, especially after quantizing to pal4/pal8; do not replace PF1 with QOI now.

## Next move

The next peer-transfer check is to run `r10-alpha` on both accounts, run `/pf policy everyone`
on both, then request again and inspect `/pf stats`. For friend-policy testing, set the responder to
`/pf policy friends`, run `/pf friendcheck <RequesterName>` there, and require `friend=true` and
`allowed=true` before requesting. If it still refuses, run `/pf advanced` on the responder and compare
the `policy refused a request from <sender>` line with the `friendcheck` target. If the responder is in
combat, use `/pf combat answer` there, confirm the transfer still times out only when enforced outgoing
restrictions/limiter say so, then `/pf combat busy` to restore the default busy refusal. Use `/pf policy
group+guild+friends` after that to check mutual friend/guild/party state.

The next UI checks are the import/export URL EditBox spacing and report visibility, optional received
persistence, the Forever two-name request path, and the chat player-link menu. The self submenu,
direct target menu items, toast placement and selftest silence were confirmed by the user. For the
URL box, open `/pf import`, `/pf export`, and `/pf selftest report`; confirm the import/export
converter URL highlights on click and Ctrl+C copies it, while the selftest report hides it. For persistence, enable **Keep received PhotoFingers**, receive a PF, `/reload`,
and confirm it remains in Browser. For the chat menu: right-click a player
with a space and `/pf request First-Last` no longer asks only the first name; then right-click a player
name in chat and confirm the `MENU_UNIT_FRIEND` menu has a divider plus the *Request PhotoFinger* item.
After that continue the editor visual checklist: wire-cost line, color ladder, picker session, description
caret/paste behavior, `/pf inject unchanged keep`, and the two-account peer transfer plus re-request
`unchanged` counter. Do not spend more effort on QOI unless a new image model makes truecolor/QOI competitive;
the current palette model wins offline.
