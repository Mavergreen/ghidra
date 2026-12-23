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

for c in "Ghidra_11.4_build 11.4" "Ghidra_11.4.1_build 11.4.1"; do
  tag="${c% *}"; want="${c#* }"
  pin "$tag"; rm -f "$t/UPSTREAM_VERSION"
  got="$(sh "$t/build/derive-upstream-version.sh")" || fail "$tag was refused"
  [ "$got" = "$want" ] || fail "$tag printed $got, not $want"
  [ "$(cat "$t/UPSTREAM_VERSION")" = "$want" ] || fail "$tag wrote '$(cat "$t/UPSTREAM_VERSION")', not $want"
done

echo 11.4 > "$t/UPSTREAM_VERSION"
for bad in v11.4 11.4 Ghidra_11.4 Ghidra__build Ghidra_11.x_build Ghidra_11..4_build Ghidra_.4_build \
  Ghidra_11._build Ghidra_11.4_build_x ''; do
  pin "$bad"
  if sh "$t/build/derive-upstream-version.sh" > "$t/o" 2>&1; then fail "TAG '$bad' was not refused: $(cat "$t/o")"; fi
  grep -qF "TAG '$bad' is not" "$t/o" || fail "the refusal of '$bad' does not name it: $(cat "$t/o")"
  [ "$(cat "$t/UPSTREAM_VERSION")" = 11.4 ] || fail "a refused TAG '$bad' changed UPSTREAM_VERSION"
done
echo "derive-upstream-version-test: PASS"
