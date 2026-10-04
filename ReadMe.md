# PhotoFinger

Sends a small bitmap plus a line of text (a `.plan`) to another player over the addon
chat channel and displays it. Named after Unix `finger`: a player's profile card.

Status: pre-release rewrite. See `AGENTS.md` for the plan and the phase list.

## Requirements

Retail 12.1, Classic Era 1.15.9 and Cataclysm 4.4.4. The release package embeds
[LibStub](https://www.curseforge.com/wow/addons/libstub),
[LibCompress](https://www.curseforge.com/wow/addons/libcompress) and
[ChatThrottleLib](https://www.curseforge.com/wow/addons/chatthrottlelib), so there is
nothing else to install.

## Building locally

The `Libs` directory is not in the repository. Fetch the libraries once:

    svn export https://repos.curseforge.com/wow/libstub/trunk Libs/LibStub
    svn export https://repos.curseforge.com/wow/chatthrottlelib/trunk Libs/ChatThrottleLib
    git clone https://github.com/galmok/LibCompress Libs/LibCompress

## Checks

    luac -p *.lua
    luacheck .

In game: `/reload`, then `/pf selftest`.

## License

GPL v2.
