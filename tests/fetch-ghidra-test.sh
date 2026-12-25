#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/fetch-ghidra-test.sh
#          build/fetch-ghidra.sh against a fixture release zip and source tarball served as file:// URLs:
#          it prints zip= and src=, and refuses an empty pin, a wrong hash, and a zip of another version;
#          --zip-only prints zip= alone, never fetching the source.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "fetch-ghidra-test: FAIL: $*" >&2; exit 1; }
T="$(mktemp -d "${TMPDIR:-/tmp}/fetch-ghidra.XXXXXX")"
trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd)"
SHIPYARD_SCRIPTS="$(. "$REPO/build/msc.sh" && echo "$SHIPYARD")"; export SHIPYARD_SCRIPTS

R="$T/repo"; mkdir -p "$R/build" "$R/components/ghidra"
cp "$REPO/build/fetch-ghidra.sh" "$REPO/build/derive-upstream-version.sh" "$REPO/build/msc.sh" "$R/build/"
C=0123456789012345678901234567890123456789
Z=0000000000000000000000000000000000000000000000000000000000000000
ZIP=ghidra_9.9_PUBLIC_20000101.zip

mkdir -p "$T/src/ghidra-$C" "$T/codeload/NationalSecurityAgency/ghidra/tar.gz" "$T/releases/Ghidra_9.9_build"
echo source > "$T/src/ghidra-$C/file.txt"
( cd "$T/src" && tar cf - "ghidra-$C" | gzip -n > "$T/codeload/NationalSecurityAgency/ghidra/tar.gz/$C" ) || exit 1
mkzip() {  # mkzip <application.version>
  rm -rf "$T/z" "$T/releases/Ghidra_9.9_build/$ZIP" "$T/cache"
  mkdir -p "$T/z/ghidra_9.9_PUBLIC/Ghidra"
  printf 'application.name=Ghidra\r\napplication.version=%s\r\n' "$1" > "$T/z/ghidra_9.9_PUBLIC/Ghidra/application.properties"
  ( cd "$T/z" && zip -qr "$T/releases/Ghidra_9.9_build/$ZIP" ghidra_9.9_PUBLIC )
}
sha() { shasum -a 256 < "$1" | cut -c1-64; }
pins() {  # pins: the good pin file, then each KEY=value argument replaces its line
  printf 'REPO=https://github.com/NationalSecurityAgency/ghidra\nTAG=Ghidra_9.9_build\nZIP=%s\nZIP_SHA256=%s\nDIGEST=%s\nSRC_SHA256=%s\n' \
    "$ZIP" "$(sha "$T/releases/Ghidra_9.9_build/$ZIP")" "$C" "$(sha "$T/codeload/NationalSecurityAgency/ghidra/tar.gz/$C")" \
    > "$R/components/ghidra/version"
  for kv; do
    sed "s|^${kv%%=*}=.*|$kv|" "$R/components/ghidra/version" > "$T/pin" && cp "$T/pin" "$R/components/ghidra/version"
  done
}
run() {  # run [--zip-only]
  rc=0
  MAVERICKS_SOURCE_CACHE="$T/cache" MAVERICKS_CODELOAD="file://$T/codeload" GHIDRA_RELEASES_URL="file://$T/releases" \
    SHIPYARD_FETCH_TRIES=1 sh "$R/build/fetch-ghidra.sh" "$@" "$T/out dir" > "$T/o" 2> "$T/e" || rc=$?
}
refused() {  # refused <what> <text stderr must hold>...
  what=$1; shift
  run
  [ "$rc" != 0 ] || fail "$what was not refused"
  [ ! -s "$T/o" ] || fail "$what: refused, yet printed $(cat "$T/o")"
  for s; do grep -qF -- "$s" "$T/e" || fail "$what: stderr does not name '$s': $(cat "$T/e")"; done
}

mkzip 9.9; pins
run; [ "$rc" = 0 ] || fail "correct pins: exit $rc: $(cat "$T/e")"
[ "$(wc -l < "$T/o" | tr -d ' ')" = 2 ] || fail "not two lines: $(cat "$T/o")"
zip="$(sed -n 's/^zip=//p' "$T/o")"; src="$(sed -n 's/^src=//p' "$T/o")"
cmp -s "$zip" "$T/releases/Ghidra_9.9_build/$ZIP" || fail "zip=$zip is not the release zip"
[ "$src" = "$T/out dir/src" ] || fail "src=$src is not OUTDIR/src"
[ "$(cat "$src/file.txt")" = source ] || fail "$src does not hold the source"

for k in REPO TAG ZIP ZIP_SHA256 DIGEST SRC_SHA256; do
  pins "$k="
  refused "an empty $k" "$k is empty"
done

mkzip 9.9; pins "ZIP_SHA256=$Z"
refused "a wrong ZIP_SHA256" ZIP_SHA256
pins "SRC_SHA256=$Z"
refused "a wrong SRC_SHA256" SRC_SHA256

mkzip 9.8; pins
refused "a zip of another version" 9.8 9.9

mkzip 9.9; pins "SRC_SHA256=$Z"; rm -rf "$T/out dir"
run --zip-only; [ "$rc" = 0 ] || fail "--zip-only: exit $rc: $(cat "$T/e")"
[ "$(cat "$T/o")" = "zip=$T/cache/$ZIP" ] || fail "--zip-only printed: $(cat "$T/o")"
[ ! -e "$T/out dir/src" ] || fail "--zip-only fetched the source"
pins "ZIP_SHA256=$Z"
run --zip-only; [ "$rc" != 0 ] && [ ! -s "$T/o" ] && grep -qF ZIP_SHA256 "$T/e" || fail "--zip-only took a wrong ZIP_SHA256: exit $rc"
run --zap; [ "$rc" = 2 ] || fail "an unknown option: exit $rc, not 2"

echo "fetch-ghidra-test: PASS"
