#!/bin/sh
# platform: host-agnostic
#   usage: sh build/conformance.sh DIST VERSION
#          shipyard's artifact conformance on DIST, with the pinned clang22's llvm-lipo, llvm-otool and
#          llvm-nm unless LIPO, OTOOL and NM are set. A DIST without its signed feed (ghidra.xml) is
#          judged through a scratch view of it that adds shipyard's unsigned stand-in feed and notes,
#          so DIST itself never holds a stand-in.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
MAVERICKS_ROOT="$(cd "$SELF/.." && pwd)"; export MAVERICKS_ROOT
fail() { echo "conformance: $*" >&2; exit 1; }
[ $# -eq 2 ] || { echo "usage: sh build/conformance.sh DIST VERSION" >&2; exit 2; }
[ -d "$1" ] || fail "no directory $1"
dist="$(cd "$1" && pwd)"; v=$2
. "$SELF/msc.sh"
cl="$(sh "$SHIPYARD_SCRIPTS/fetch_clang22.sh" "$MAVERICKS_ROOT/components/clang22")" || fail "the pinned clang22 could not be fetched"
: "${LIPO:=$cl/bin/llvm-lipo}" "${OTOOL:=$cl/bin/llvm-otool}" "${NM:=$cl/bin/llvm-nm}"
export LIPO OTOOL NM
work="$(mktemp -d "${TMPDIR:-/tmp}/ghidra-conformance.XXXXXX")"
trap 'rm -rf "$work"' EXIT
judged=$dist
if [ ! -f "$dist/ghidra.xml" ]; then
  judged=$work/dist
  mkdir "$judged"
  for f in "$dist"/*; do
    [ -e "$f" ] || continue
    ln -s "$f" "$judged/${f##*/}"
  done
  sh "$SHIPYARD_SCRIPTS/stand-in-feeds.sh" "$judged" "$v" || fail "stand-in-feeds.sh failed"
fi
facts="$(sh "$SHIPYARD_SCRIPTS/artifact-facts.sh" "$judged" "$v" "$MAVERICKS_ROOT")" || fail "artifact-facts.sh failed"
[ -n "$facts" ] || fail "artifact-facts.sh printed nothing"
printf '%s\n' "$facts" | sh "$SHIPYARD_SCRIPTS/check-artifact-conformance.sh"
