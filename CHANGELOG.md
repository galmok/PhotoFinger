# Changelog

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
