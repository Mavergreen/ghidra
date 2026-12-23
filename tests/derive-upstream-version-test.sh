#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/derive-upstream-version-test.sh
#          build/derive-upstream-version.sh turns components/ghidra/version's TAG into UPSTREAM_VERSION,
#          written to the file and printed; a TAG of any other shape is refused and the file left alone.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
t="$(mktemp -d "${TMPDIR:-/tmp}/derive-upstream.XXXXXX")"
trap 'rm -rf "$t"' EXIT
fail() { echo "derive-upstream-version-test: FAIL: $*" >&2; exit 1; }
mkdir -p "$t/build" "$t/components/ghidra"
cp "$here/../build/derive-upstream-version.sh" "$t/build/"
pin() { printf 'REPO=https://github.com/NationalSecurityAgency/ghidra\nTAG=%s\n' "$1" > "$t/components/ghidra/version"; }

for c in "Ghidra_12.2_build 12.2" "Ghidra_12.2.1_build 12.2.1"; do
  tag="${c% *}"; want="${c#* }"
  pin "$tag"; rm -f "$t/UPSTREAM_VERSION"
  got="$(sh "$t/build/derive-upstream-version.sh")" || fail "$tag was refused"
  [ "$got" = "$want" ] || fail "$tag printed $got, not $want"
  [ "$(cat "$t/UPSTREAM_VERSION")" = "$want" ] || fail "$tag wrote '$(cat "$t/UPSTREAM_VERSION")', not $want"
done

echo 12.2 > "$t/UPSTREAM_VERSION"
for bad in v12.2 12.2 Ghidra_12.2 Ghidra__build Ghidra_12.x_build Ghidra_12..2_build Ghidra_.2_build \
  Ghidra_12._build Ghidra_12.2_build_x ''; do
  pin "$bad"
  if sh "$t/build/derive-upstream-version.sh" > "$t/o" 2>&1; then fail "TAG '$bad' was not refused: $(cat "$t/o")"; fi
  grep -qF "TAG '$bad' is not" "$t/o" || fail "the refusal of '$bad' does not name it: $(cat "$t/o")"
  [ "$(cat "$t/UPSTREAM_VERSION")" = 12.2 ] || fail "a refused TAG '$bad' changed UPSTREAM_VERSION"
done
echo "derive-upstream-version-test: PASS"
