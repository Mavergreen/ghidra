#!/bin/sh
# platform: host-agnostic
#   usage: sh build/fetch-ghidra.sh [--zip-only] OUTDIR
#          Fetches the upstream pinned in components/ghidra/version and prints two lines:
#            zip=<the release zip, verified against ZIP_SHA256>
#            src=<OUTDIR/src, a fresh extraction of DIGEST's tarball, verified against SRC_SHA256>
#          --zip-only fetches and prints the zip alone (build/package.sh, given natives, needs no source).
#          Both downloads are cached in ${MAVERICKS_SOURCE_CACHE:-$HOME/Library/Caches/mavericks-sources}.
#          Fails on an empty pin, a hash mismatch, or a zip whose application.version is not TAG's.
#          GHIDRA_RELEASES_URL replaces $REPO/releases/download and MAVERICKS_CODELOAD replaces
#          https://codeload.github.com (the tests serve file:// trees).
# spec: tests/fetch-ghidra-test.sh
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
usage() { echo "usage: sh build/fetch-ghidra.sh [--zip-only] OUTDIR" >&2; exit 2; }
SRC=yes
case "$#:${1:-}" in
  2:--zip-only) SRC=no; shift ;;
  1:-*) usage ;;
  1:*) ;;
  *) usage ;;
esac
MAVERICKS_ROOT="$(cd "$SELF/.." && pwd)"; export MAVERICKS_ROOT
fail() { echo "fetch-ghidra: $*" >&2; exit 1; }
REPO=; TAG=; ZIP=; ZIP_SHA256=; DIGEST=; SRC_SHA256=
. "$MAVERICKS_ROOT/components/ghidra/version"
for k in REPO TAG ZIP ZIP_SHA256 DIGEST SRC_SHA256; do
  eval "val=\$$k"
  [ -n "$val" ] || fail "$k is empty in components/ghidra/version"
done
. "$SELF/msc.sh"
. "$SHIPYARD/mavericks_fetch.sh"
want="$(sh "$SELF/derive-upstream-version.sh")"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
cache="${MAVERICKS_SOURCE_CACHE:-$HOME/Library/Caches/mavericks-sources}"
url="${GHIDRA_RELEASES_URL:-$REPO/releases/download}/$TAG/$ZIP"
shipyard_fetch_verified "$url" "$ZIP_SHA256" "$cache" "$ZIP" ||
  fail "could not fetch $url and verify it against ZIP_SHA256${shipyard_fetch_why:+: $shipyard_fetch_why}"
props="$(unzip -p "$cache/$ZIP" 'ghidra_*_PUBLIC/Ghidra/application.properties')" ||
  fail "no ghidra_*_PUBLIC/Ghidra/application.properties in $ZIP"
got="$(printf '%s\n' "$props" | tr -d '\r' | sed -n 's/^application\.version=//p')"
[ "$got" = "$want" ] || fail "$ZIP has application.version '$got', but TAG $TAG is version '$want'"
[ "$SRC" = yes ] || { printf 'zip=%s\n' "$cache/$ZIP"; exit 0; }
sh "$SHIPYARD/fetch_pinned_source.sh" "$REPO" "$DIGEST" "$SRC_SHA256" "$out/src" ||
  fail "could not fetch the source of DIGEST $DIGEST and verify it against SRC_SHA256"
printf 'zip=%s\nsrc=%s\n' "$cache/$ZIP" "$out/src"
