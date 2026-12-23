#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/skeleton-test.sh
# spec: .superpowers/specs/2026-12-22-ghidra-design.md "The how (decided)"
set -eu
cd "$(dirname "$0")/.."
fail() { echo "skeleton-test: FAIL: $*" >&2; exit 1; }

for f in .gitignore comment-reasons .claude/settings.json build/msc.sh build/lib.sh build/version.sh \
         README.md INGREDIENTS.md components/ghidra/version components/clang22/version \
         components/recaulk/version .mavericks-intree; do
  [ -f "$f" ] || fail "missing $f"
done

for k in REPO TAG ZIP ZIP_SHA256 DIGEST SRC_SHA256; do
  grep -q "^$k=" components/ghidra/version || fail "components/ghidra/version lacks $k="
done

for s in Versioning 'Declared state' Trust 'Runtime requires' 'Conformance deviations'; do
  grep -qx "## $s" INGREDIENTS.md || fail "INGREDIENTS.md lacks '## $s'"
done
grep -qxF -- "- trust: deviates: QUEUE 286: TLS goes through jdk25's frozen build-time cacerts; ends when jdk25 complies" \
  INGREDIENTS.md || fail "INGREDIENTS.md lacks the trust line, verbatim"

grep -qF 'not been read or edited by a human' README.md \
  || fail "README.md lacks the unreviewed marker that holds back the first release"

. build/msc.sh
cmp build/msc.sh "$SHIPYARD_SCRIPTS/templates/msc.sh" || fail "build/msc.sh differs from shipyard's template"

echo "skeleton-test: PASS"
