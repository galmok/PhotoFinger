# WoW API findings

This file records client API probes and decisions: menus, tooltips, options, inspect, edit boxes,
scroll frames, window chrome, import/export text surfaces, and anything else that belongs to the
client rather than PhotoFinger's own data model.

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

    Source reading closes the chat-link gap without inventing a tag.
    `Blizzard_UIPanels_Game/Mainline/ItemRefHandlers.lua` sends a right-click on a player chat
    link to `FriendsFrame_ShowDropdown(name, 1, ...)`, and `FriendsFrame_ShowDropdown` ends in
    `UnitPopup_OpenMenu("FRIEND", contextData)`. `Blizzard_UnitPopupShared/UnitPopupShared.lua`
    tags that menu as `"MENU_UNIT_"..which`, so the chat/friend menu tags are
    `MENU_UNIT_FRIEND` and `MENU_UNIT_FRIEND_OFFLINE`. The context carries a player name (and
    may split a realm into `contextData.name` and `contextData.server`), not necessarily a live
    unit token. This is source evidence; the tag and the visible item still need an in-game
    chat-link check.

   The framework is used for far more than right-click menus: opening profession windows,
   reputation tabs, currencies and even crossing the safe-zone boundary all print tags, and
   there is a `MENU_UNIT_OTHERPET` as well. Only the unit tags are interesting here, and
   **no items go on the enemy-player or pet menus** - you cannot request a card from a
   hostile player and a pet is not a player.

    `UnitName(unit)` returns the name without the realm on retail, and retail `Store` keys use
    that short name because `C_FriendList` wants it. Cross-realm requests are still unproven
    territory: if they fail, look there first, and do not fix it by mixing `UnitName`'s second
    return value into the keys without checking what the addon channel and the friend list expect.
    The development-only `/pf friendcheck <name>` command prints the target spelling, the lookup
    spelling, the friend result, friend-list counts from `C_FriendList`, legacy globals and Battle.net
    friends, and whether `Comm.allowed` would allow that name; use it on the responder before changing
    the friend matchers. On at least one client, `C_BattleNet.GetFriendNumAccounts` is absent while
    `C_BattleNet.GetFriendAccountInfo` works, so PhotoFinger falls back to a bounded Battle.net scan.
    A probe on that client saw Battle.net records with top-level `accountName`, `battleTag`,
    `customMessage`, `note`, and `gameAccountInfo` fields `clientProgram` and `richPresence`, but no
    WoW character name for an App-only friend. Friends-policy can only match a real WoW sender when
    a game-client name such as `gameAccountInfo.name` or another game-account array is present.

    WoW Forever is different: regional unique names are two-part character names, not realm
    suffixes. Forever source (`Blizzard_UnitPopupShared/UnitPopupShared.lua`) sets
    `contextData.name` and `contextData.surname` from `UnitNameUnmodified(unit)` for unit menus,
    and only splits a name-only context when `RegionalUniqueNamesEnabled()` is false. The addon
    now keeps the second name for Forever through `Util.unitLookup`, `Util.playerLookup`, and
    `Util.playerTarget`; `/pf request First-Last` becomes a space target there. In-game confirmation
    is still required because the exact client whisper target for two-name players was inferred
    from the name model and needs a real request check.

    The modern menu framework also supports ordinary submenus. Source reading from
    `Blizzard_Menu/Menu.lua` and `Blizzard_Menu/MenuUtil.lua` confirms it: element descriptions
    are child collections, an element with children reports `CanOpenSubmenu()`, and `MenuUtil`
    attaches `CreateButton`, `CreateDivider`, and similar inserters to the element description
    returned by `CreateButton`. The add-on now creates target unit-menu actions directly after a
    divider because a target menu with only *Request PhotoFinger* does not need a submenu; self menus
    keep a top-level `PhotoFinger` submenu.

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
   only once. It owns the responder policy and combat-answer dropdowns plus the `advanced`, `menu`,
notification, Viewer auto-open and received-persistence checkboxes.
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
