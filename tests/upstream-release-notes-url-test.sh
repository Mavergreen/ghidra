#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/upstream-release-notes-url-test.sh
#          build/upstream-release-notes-url.sh prints the What's New link upstream's own release body
#          carries for that version.
# spec: tests/fixtures/ghidra-release-body.md
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "upstream-release-notes-url-test: FAIL: $*" >&2; exit 1; }
H="$REPO/build/upstream-release-notes-url.sh"
BODY="$REPO/tests/fixtures/ghidra-release-body.md"
v="$(sed -n 's/.*blob\/Ghidra_\([0-9.]*\)_build\/.*WhatsNew.*/\1/p' "$BODY")"
[ -n "$v" ] || fail "the fixture body links no What's New"
got="$(sh "$H" "$v")" || fail "exit $?"
grep -qF "($got)" "$BODY" || fail "upstream's release body does not link $got"
[ "$(sh "$H" 9.8.7)" = https://github.com/NationalSecurityAgency/ghidra/blob/Ghidra_9.8.7_build/Ghidra/Configurations/Public_Release/src/global/docs/WhatsNew.md ] \
  || fail "9.8.7: $(sh "$H" 9.8.7)"
if sh "$H" >/dev/null 2>&1; then fail "printed a URL for no version"; fi
echo "upstream-release-notes-url-test: PASS"
