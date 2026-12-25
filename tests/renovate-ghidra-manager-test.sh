#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/renovate-ghidra-manager-test.sh
#          .github/renovate.json's managers against the pin files they name: the Ghidra one captures the
#          version inside TAG, reads the same from upstream's tag shape, and writing a new version over
#          the capture leaves a release tag, and neither takes tag text that is not a version; clang22's captures the whole pin and compares -mavericks.N.
# spec: .github/renovate.json; measured with Renovate 45.47.6: a whole-tag capture is rewritten as the bare version
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "renovate-ghidra-manager-test: FAIL: $*" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "no jq -- skipping"; exit 77; }
J="$REPO/.github/renovate.json"
m() {  # m <depName> <jq filter on that manager>
  jq -er --arg d "$1" ".customManagers[] | select(.depNameTemplate == \$d) | $2" "$J" || fail "$1: no $2"
}
covers() {  # covers <depName> <path>
  p="$(m "$1" '.managerFilePatterns[0]')"; p="${p#/}"; p="${p%/}"
  printf '%s\n' "$2" | grep -qE "$p" || fail "$1: $p does not name $2"
}
G=NationalSecurityAgency/ghidra
covers "$G" components/ghidra/version
[ "$(m "$G" .datasourceTemplate)" = github-releases ] || fail "datasource"
re="$(m "$G" '.matchStrings[0]')"
ev="$(m "$G" .extractVersionTemplate)"
extract() { jq -nr --arg s "$1" --arg re "$2" --arg g "$3" '$s | capture($re) | .[$g]'; }
file="$(cat "$REPO/components/ghidra/version")"
tag="$(sed -n 's/^TAG=//p' "$REPO/components/ghidra/version")"
want="${tag#Ghidra_}"; want="${want%_build}"
[ "$(extract "$file" "$re" currentValue)" = "$want" ] || fail "the match captures '$(extract "$file" "$re" currentValue)' from the pin file, not $want"
[ "$(extract "$tag" "$ev" version)" = "$want" ] || fail "extractVersionTemplate reads '$(extract "$tag" "$ev" version)' from $tag, not $want"
[ "$(extract Ghidra_9.8.7_build "$ev" version)" = 9.8.7 ] || fail "extractVersionTemplate on Ghidra_9.8.7_build"
[ "$(extract 'TAG=Ghidra_9.8.7_build' "$re" currentValue)" = 9.8.7 ] || fail "the match on TAG=Ghidra_9.8.7_build"
# spec: scripts/pins-bot.sh -- a moved TAG reaches the pins job's shell and pin-ghidra.sh's URLs, so only a
#       version (digits and dots, as every upstream release tag is) may be read or written there
for bad in '9.8.7;x' '9.8.7 x' '9.8.7$(x)' '9.8.7/../x' 'x9.8.7' '9..8' '.9.8'; do
  [ -z "$(extract "TAG=Ghidra_${bad}_build" "$re" currentValue)" ] || fail "the match takes TAG=Ghidra_${bad}_build"
  [ -z "$(extract "Ghidra_${bad}_build" "$ev" version)" ] || fail "extractVersionTemplate takes Ghidra_${bad}_build"
done
for bad in 'TAG=Ghidra_9.8.7_buildX' 'TAG=Ghidra_9.8.7_build.1' 'TAG=Ghidra_9.8.7_build_2'; do
  [ -z "$(extract "$bad" "$re" currentValue)" ] || fail "the match takes $bad"
done
[ "$(extract 'TAG=Ghidra_9.8.7_build
ZIP=x' "$re" currentValue)" = 9.8.7 ] || fail "the match on a TAG line with more lines after it"
moved="$(jq -nr --arg s "$file" --arg re "$re" --arg old "$want" '$s | match($re).captures[0] as $c | .[0:$c.offset] + "99.1" + .[$c.offset + $c.length:]')"
printf '%s\n' "$moved" | grep -qx 'TAG=Ghidra_99.1_build' || fail "a bump would write: $(printf '%s\n' "$moved" | grep TAG)"

C=Mavergreen/clang-22
covers "$C" components/clang22/version
re="$(m "$C" '.matchStrings[0]')"
pin="$(cat "$REPO/components/clang22/version")"
[ "$(extract "$pin" "$re" currentValue)" = "$pin" ] || fail "clang22: the match on $pin"
v="$(m "$C" .versioningTemplate)"
[ "$(extract "$pin" "${v#regex:}" build)" = "${pin##*-mavericks.}" ] || fail "clang22: the versioning does not compare -mavericks.N of $pin"

for who in '342268518+mavergreen-pins-bot[bot]' '41898282+github-actions[bot]'; do
  jq -e --arg a "$who@users.noreply.github.com" '.gitIgnoredAuthors | index($a)' "$J" >/dev/null || fail "gitIgnoredAuthors lacks $who"
done
echo "renovate-ghidra-manager-test: PASS"
