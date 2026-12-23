# Build ingredients

Everything baked into the shipped `.pkg`, and how a change to it reaches a release. An *ingredient*
is an input to the product; the *own upstream* is the thing this repo exists to port.

| Ingredient | Pinned in | Moved by |
|---|---|---|
| Ghidra release zip (own upstream: every jar, script, spec and doc) | `components/ghidra/version` (`TAG`, `ZIP`, `ZIP_SHA256`) | Renovate moves `TAG` alone; `.github/workflows/pins-bot.yml` fills `ZIP` and `ZIP_SHA256` on its branch |
| Ghidra source tarball (the C and C++ of the Mac natives) | `components/ghidra/version` (`REPO`, `DIGEST`, `SRC_SHA256`) | `.github/workflows/pins-bot.yml` fills `DIGEST` and `SRC_SHA256` on the same branch |
| clang22 | `components/clang22/version` | Renovate (`.github/renovate.json`) |
| Recaulk | `components/recaulk/version` | Renovate (shipyard's preset) |
| jdk25 (run time, not baked in: the pkg requires it) | none | none: nothing pinned |

## Runtime requires

- jdk25, at least 25.0.5.1-mavericks.23, the release this product was first accepted with (the pkg declares `jdk25>=25.0.5.1-mavericks.23`)

## Versioning

- port

## Declared state

- upstream: components/ghidra/version:TAG
- ghidra-source: components/ghidra/version
- clang22: components/clang22/version
- recaulk: components/recaulk/version

## Trust

- trust: deviates: QUEUE 286: TLS goes through jdk25's frozen build-time cacerts; ends when jdk25 complies

## Conformance deviations

Mac libraries inside upstream's jars, which artifact conformance cannot see until it reads into jars
(shipyard QUEUE "Conformance cannot see Mach-O inside jars"); each ships as upstream built it,
at these paths under `Mavericks Ghidra.app/Contents/Resources/ghidra/`:

JNA 5.14.0, `Ghidra/Framework/Pty/lib/jna-5.14.0.jar`, carries `darwin-x86-64/libjnidispatch.jnilib`
(minos 10.3, sdk 11.1; shipyard's compat guard, its SDK rule excused, found no post-10.9 imports).

JNA 5.12.1, GhidraServer's YAJSW `Ghidra/Features/GhidraServer/data/yajsw-stable-13.18/lib/core/jna/jna-5.12.1.jar`,
carries `darwin-x86-64/libjnidispatch.jnilib` (minos 10.3, sdk 11.1; no post-10.9 imports by the compat guard).

FlatLaf 3.5.4, `Ghidra/Framework/Gui/lib/flatlaf-3.5.4.jar`, carries `libflatlaf-macos-x86_64.dylib`
(minos 10.14, sdk 13.3; no post-10.9 imports by the compat guard). FlatLaf loads it only on 10.14 and
later, so 10.9 never loads it (measured with jdk25 on 10.9).

sigar 1.6.4, GhidraServer's YAJSW
`Ghidra/Features/GhidraServer/data/yajsw-stable-13.18/lib/extended/sigar/sigar-lib-1.6.4.jar`, carries
`libsigar-universal64-macosx.dylib` (no version load command). It belongs to GhidraServer's service
wrapper, which this product does not support.

- on-target:codebrowser: the decompiler window and CodeBrowser are exercised only by hand on the real box; exit: a scripted CodeBrowser smoke in the Aqua session
- unpinned:scripts/fetch-requires.sh: on-mavericks and on-mavericks-gui install, through it, what the pkg requires (jdk25 and its closure) at its latest release, because that is what a user's install of the pkg brings and a pin would make each jdk25 release rebuild this product; CI only, nothing it fetches ships; exit: the family's package dependency handling at flag day, which installs a dependent product for a 10.9 test job; then this line goes
