# Changelog

## r10-alpha

Friends-policy lookup now stores legacy and Battle.net friend API functions in local variables before
calling them, which keeps Luacheck clean. No gameplay behavior changed from `r09-alpha`. Offline checks:
`848 passed, 0 failed`.

## r09-alpha

Friends-policy matching is stricter about spelling but broader about accepted forms: it now checks
lower-case names, split friend fields, combined name/realm or first/last spellings, legacy global friend
functions, Battle.net account names, BattleTags and game-account names before refusing a request. Some
clients have no Battle.net friend count function, so PhotoFinger now scans a bounded Battle.net list when
needed. The responder can run the development-only `/pf friendcheck <name>` command to see the stored
policy, target spelling, friend lookup result, friend-list counts from each API and, when the lookup
fails, the first visible friend names from those surfaces. In development mode, a policy refusal also
prints the exact sender string it checked. Offline checks: `848 passed, 0 failed`.

## r08-alpha

PhotoFinger now has a GitHub Pages site for the browser converter at
`https://galmok.github.io/PhotoFinger/`. The PF1 import and export report windows show that URL in a
read-mostly edit box that highlights the URL when clicked. URL box creation is guarded so a missing
template or script on older clients cannot half-build the import window. The import URL box is created
on the window frame and anchored through the inset, matching the working report window, and the import
window's top spacing is tightened. The converter URL now shows only in export/import surfaces; the
normal selftest report hides it. Offline checks are now `829 passed, 0 failed`.

Combat answering is now a three-way setting: `/pf combat silent|busy|answer`, mirrored by a settings
dropdown. `silent` drops requests while in combat, `busy` answers with a `combat` refusal shown as
*busy: in combat*, and `answer` lets PhotoFinger transfer normally. The default is `busy`. This only
changes PhotoFinger's own refusal behavior; enforced outgoing message restrictions and the internal
limiter still stop sends. The offline protocol harness has `combatbusy` and `combatanswer` scenarios.
The selftest now suppresses normal `Util` chat output while test suites run, so slash-command checks do
not leave test messages in the chat log. Offline checks are now `841 passed, 0 failed`.

`Tools/pfedit.html` now has the first standalone converter page: load, drag or paste an image,
convert it to PhotoFinger's PF1 text, copy/save/import PF1, and save the current card as
PNG/JPEG/WebP. Saving now uses the browser save-as dialog when available; image saving is one
**Save image...** button with the format chosen in the dialog. The page uses the add-on card sizes
16x16, 32x32 and 64x64, removes the redundant **Convert loaded image** button, and labels the
optional text **Description**, the file reader **Load PF1**, and the text-box reader **Read PF1**.
Reading or loading PF1 text now clears the old image filename, so **Save image...** does not reuse a
filename from an earlier **Open image** action. Offline checks now include `node test_pfedit.mjs`,
which round-trips a Lua-generated PF1 block through the page's JS core.

## r07-alpha

Selftest is now quiet: it no longer prints transfer messages or auto-opens the Viewer while the
built-in checks run. GUID generation no longer fails on clients without `math.randomseed`, and the
status toast now uses a visible dialog backdrop with better text placement. Target right-click menus
are direct divider-separated items again, while your own menu keeps the `PhotoFinger` submenu.
Received PhotoFingers can optionally be kept in SavedVariables through the new **Keep received
PhotoFingers** option, capped at 200 entries; the Browser button is **Delete** for the selected entry.
Offline checks: `826 passed, 0 failed`.

## r06-alpha

Transfer results are now visible without opening the Browser first. PhotoFinger prints a short line
and shows a small toast for received cards, refusals, timeouts and unchanged answers; Browser and
Viewer status lines show progress while a transfer is waiting. The Viewer auto-opens for received
image cards by default, but combat is respected. Two new options control notifications and auto-open.
Offline checks: `812 passed, 0 failed`.

## r05-alpha

Chat sending now keeps a Blizzard-friendly message budget and avoids stale ChatThrottleLib
references. The add-on resolves the current global `ChatThrottleLib` for every send, and its own
limiter uses a 10-message burst with 1 message/sec in instances or 4 messages/sec outside instances.
The per-prefix allowance is still Blizzard's responsibility, but this keeps PhotoFinger from trying
to outrun it. Offline checks: `808 passed, 0 failed`.

## r04-alpha

Friends-policy checks are broader: the add-on now accepts the chat sender name, target spelling, and
storage spelling when matching the friend list, and scans `C_FriendList.GetFriendInfoByIndex` as a
fallback so cross-realm names and WoW Forever two-name friends can match. Use `/pf policy everyone`
to test without relying on friend/guild/party state. Offline checks: `808 passed, 0 failed`.

## r03-alpha

Protocol v3. Each saved PhotoFinger now has a 16 character `gid`; requests include the last `gid` they
received, and a peer holding the same profile answers with `U`/unchanged instead of sending the full
card again. This avoids repeated full transfers when nothing changed and gives a stronger identity than
the 32-bit checksum. Both sides must use r03-alpha or newer; v2 peers will be refused as version
mismatches. SavedVariables is migrated by adding a `gid` to the existing profile. Offline checks:
`804 passed, 0 failed`.

## r02-alpha

Right-click menus now place their actions under a `PhotoFinger` submenu. Your own portrait menu adds
*Edit my PhotoFinger* and *Browse PhotoFingers* alongside *View my PhotoFinger*. Chat player names and
friend menus also get the PhotoFinger request surface. WoW Forever two-name characters are handled as
full names: menu and request targets keep the second name, and `/pf request First-Last` normalizes to
the space-separated target. Offline checks pass; the real two-account peer transfer still needs testing.

## r01-alpha

First alpha build. PhotoFinger sends small `pal1`, `pal4`, `pal8` and `pal24` images plus
a plan through the addon chat channel. Offline checks pass and the packager path is
validated. The add-on is still pre-release: storage, protocol and UI may change, and the
two-account peer transfer path still needs real in-game validation.
