# Build ingredients

Everything baked into the shipped `.pkg`, and how a change to it reaches a release. An *ingredient*
is an input to the product; the *own upstream* is the thing this repo exists to port.

| Ingredient | Pinned in |
|---|---|
| Ghidra release zip (own upstream: every jar, script, spec and doc) | `components/ghidra/version` (`TAG`, `ZIP`, `ZIP_SHA256`) |
| Ghidra source tarball (the C and C++ of the Mac natives) | `components/ghidra/version` (`REPO`, `DIGEST`, `SRC_SHA256`) |
| clang22 | `components/clang22/version` |
| Recaulk | `components/recaulk/version` |
| jdk25 (run time, not baked in: the pkg requires it) | none |

## Runtime requires

- jdk25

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
