# Packaging and release

This file records the repository/package facts and the release procedure.

## Packaging and CI

- `.pkgmeta` fetches all three libraries as externals and lists them as
  `embedded-libraries`. The TOC loads them from `Libs/` and declares **no**
  `## Dependencies:` - the add-on carries its own copy and there is no download gate.
  A declared dependency must not also be embedded, because the client would then load
  two copies; LibStub's `NewLibrary` returns nil for an equal or higher minor and all
  three libraries bail out on nil, so a second copy is only wasted bytes.
- LibCompress has **no public CurseForge SVN** (`repos.curseforge.com/wow/libcompress`
  answers 401), so its external url is `https://github.com/galmok/LibCompress.git`.
  `curse-slug: libcompress` only records the CurseForge relation for author rewards -
  the `url` is what actually gets fetched.
- ChatThrottleLib is CurseForge project **13662** (slug `chatthrottlelib`), LibStub is
  `libstub`, LibCompress is project **14273** (slug `libcompress`).
- Locally the libraries sit in `Libs/` exactly where the packager will put them:
  `LibStub` and `ChatThrottleLib` are ordinary folders, `LibCompress` is the junction.
  Nothing in `Libs/` is committed.
- GitHub Pages: `.github/workflows/pages.yml` builds a tiny static site from `site/index.html`,
  `site/.nojekyll`, and `Tools/pfedit.html`. Pages must use **GitHub Actions** as its publishing
  source. This is separate from CurseForge packaging; the browser converter is not inside the add-on
  zip.
- CI: hex escape guard, luacheck (warnings fail the build), packager on tag. The
  packager path has been validated with throwaway alpha tags: package, GitHub release,
  and CurseForge preview upload all succeeded after `CF_API_TOKEN` was set.
- The packager is a bash script, not a container, so `.pkgmeta` can be dry run on
  Git Bash from a throwaway clone (it needs `git` and `svn`, and `-z` because there is
  no `zip`): clone, tag it, then
  `GITHUB_REF=refs/tags/<tag> GITHUB_REPOSITORY=galmok/PhotoFinger GITHUB_SHA=$(git rev-parse HEAD) GITHUB_WORKSPACE=$PWD bash ../release.sh -d -z -l`.
  Verified: the zip carries `PhotoFinger.toc`, `Core.lua`, `Util.lua`, `Codec.lua`,
  `LICENSE` and exactly `Libs/LibStub/LibStub.lua`, `Libs/LibCompress/{LibCompress.lua,
  lib.xml}`, `Libs/ChatThrottleLib/ChatThrottleLib.lua` - every file the TOC names.
- `image.jpg`, `full-pf-lc.json` and `session-pf-lc.md` are gitignored and package
  ignored. `image.jpg` is personal artwork and must never be committed.


## Releasing

Same procedure as LibCompress, once the CurseForge project exists:

1. The CurseForge project now exists in preview: project id `1839761`. The TOC carries
   `## X-Curse-Project-ID: 1839761`. `CF_API_TOKEN` is set as the Actions secret and the
   first real alpha upload `r01-alpha` succeeded; `r02-alpha` was uploaded successfully from
   CI run `47377952224`, protocol v3 `r03-alpha` from CI run `47535062214`, friends-policy
   lookup fix `r04-alpha` from CI run `47541897822`, prefix-budget fix `r05-alpha` from
   CI run `47653235462`, transfer notifications `r06-alpha` from CI run `47658134019`, and
   selftest/menu/persistence `r07-alpha` from CI run `47673098842`, GitHub Pages/converter/combat
   answer `r08-alpha` from CI run `49130090655`, Battle.net friends-policy matching `r09-alpha`
   from CI run `52499394442` (package succeeded but Luacheck failed), and the clean
   friend-policy build `r10-alpha` from CI run `52499767527`.
2. Update `CHANGELOG.md`; it is the release text (`manual-changelog` in `.pkgmeta`).
3. Run the offline checks and a green `/pf selftest` in game.
4. `git tag -a rNN-alpha -m "..." && git push origin rNN-alpha`, verify the upload,
   then tag the same commit `rNN-release`.

Keep CurseForge automatic packaging **off** on the project page; the GitHub Action is
the packager.
