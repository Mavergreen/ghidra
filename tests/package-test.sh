#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/package-test.sh [DIST]
#          DIST (else $GHIDRA_DIST) is what build/package.sh wrote; without either the test skips (77).
#          The pkg's identity, floor, base component, requires and payload; the standalone archive's
#          shape; and shipyard's artifact conformance on the whole dist (build/conformance.sh).
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "package-test: FAIL: $*" >&2; exit 1; }
DIST="${1:-${GHIDRA_DIST:-}}"
[ -n "$DIST" ] || { echo "package-test: SKIP: no DIST (pass it, or set GHIDRA_DIST to build/package.sh's output)" >&2; exit 77; }
[ -d "$DIST" ] || fail "no directory $DIST"
. "$REPO/build/msc.sh"
PR="$SHIPYARD_SCRIPTS/pkg_read.sh"
COMMANDS="$(grep -v '^#' "$REPO/build/commands.list")" || fail "cannot read build/commands.list"
T="$(mktemp -d "${TMPDIR:-/tmp}/package test.XXXXXX")"
trap 'rm -rf "$T"' EXIT

set -- "$DIST"/ghidra-*-macos-x86_64.tar.gz
[ $# -eq 1 ] && [ -f "$1" ] || fail "$DIST holds not exactly one ghidra-<version>-macos-x86_64.tar.gz"
SA=$1
V="${SA##*/ghidra-}"; V="${V%-macos-x86_64.tar.gz}"
printf '%s\n' "$V" | grep -Eq '^[0-9]+(\.[0-9]+)*-mavericks\.[1-9][0-9]*$' || fail "the archive's version $V is not <upstream>-mavericks.N"
PKG="$DIST/ghidra-$V.pkg"
[ -f "$PKG" ] || fail "no $PKG beside the archive"
[ -f "$DIST/build-info-ghidra.txt" ] || fail "no build-info-ghidra.txt"
grep -qx "version=$V" "$DIST/build-info-ghidra.txt" || fail "build-info-ghidra.txt does not record version=$V"

sh "$PR" expand "$PKG" "$T/x" || fail "pkg_read.sh cannot expand $PKG"
sh "$PR" facts "$T/x" > "$T/facts" || fail "pkg_read.sh facts failed"
grep -qx 'distribution os-version-min 10.9.5' "$T/facts" || fail "the install floor is not 10.9.5: $(cat "$T/facts")"
grep -qx "distribution pkg-ref dev.mavergreen.ghidra $V" "$T/facts" || fail "no dev.mavergreen.ghidra $V component"
grep -qx 'distribution host-architectures x86_64' "$T/facts" || fail "the host architecture is not x86_64 alone"
grep -q '^distribution pkg-ref dev.mavergreen.base ' "$T/facts" || fail "no dev.mavergreen.base component"
outline="$(sed -n 's/.*<line choice="\([^"]*\)".*/\1/p' "$T/x/Distribution" | grep -vx default | tr '\n' ' ')"
[ "$outline" = "dev.mavergreen.base dev.mavergreen.ghidra " ] \
  || fail "the choices-outline is not the base component, then dev.mavergreen.ghidra: $outline"

sh "$PR" list "$T/x" dev.mavergreen.ghidra | sed 's|^\./||' > "$T/list" || fail "pkg_read.sh list failed"
A='Applications/Mavericks Ghidra.app'
for p in "$A/Contents/Info.plist" \
  "$A/Contents/Resources/ghidra/Ghidra/Features/Decompiler/os/mac_x86_64/decompile" \
  "$A/Contents/Resources/ghidra/Ghidra/Features/Decompiler/os/mac_x86_64/sleigh" \
  usr/local/mavergreen/ghidra/mavergreen.plist \
  'Library/Application Support/Mavergreen/ghidra-updater.app/Contents/Info.plist' \
  Library/LaunchAgents/dev.mavergreen.ghidra-updatecheck.plist
do
  cut -f1 "$T/list" | grep -qxF -- "$p" || fail "the payload lacks $p"
done
awk -F'\t' '$1 == "usr/local/mavergreen/ghidra/bin/analyzeHeadless" { print $2 }' "$T/list" | grep -q '^120' \
  || fail "bin/analyzeHeadless is not a symlink"
sh "$PR" payload "$T/x" dev.mavergreen.ghidra "$T/p" './usr/local/mavergreen/ghidra/*' || fail "cannot unpack the product tree"
for c in $COMMANDS; do
  cut -f1 "$T/list" | grep -qxF -- "usr/local/mavergreen/ghidra/bin/$c" || fail "the payload lacks bin/$c"
  want="/$A/Contents/Resources/bin/$c"
  got="$(readlink "$T/p/usr/local/mavergreen/ghidra/bin/$c")"
  [ "$got" = "$want" ] || fail "bin/$c links to '$got', not '$want'"
  cut -f1 "$T/list" | grep -qxF -- "$A/Contents/Resources/bin/$c" || fail "the payload lacks the app's bin/$c"
done
req="$(sh "$PR" plist "$T/x" requires:0)" || fail "cannot read the manifest's requires:0"
[ "$req" = 'jdk25>=25.0.5.1-mavericks.23' ] || fail "the manifest requires '$req', not jdk25 at its floor 25.0.5.1-mavericks.23"
if sh "$PR" plist "$T/x" requires:1 > /dev/null 2>&1; then fail "the manifest requires more than jdk25"; fi
[ "$(sh "$PR" plist "$T/x" identifier product version | tr '\n' ' ')" = "dev.mavergreen.ghidra ghidra $V " ] \
  || fail "the manifest's identifier, product and version are not dev.mavergreen.ghidra ghidra $V"

tar -tzf "$SA" > "$T/entries" || fail "cannot list $SA"
bad="$(grep -v "^ghidra-$V/" "$T/entries" | head -1 || true)"
[ -z "$bad" ] || fail "the archive holds $bad outside ghidra-$V/"
for p in "ghidra-$V/Mavericks Ghidra.app/Contents/Info.plist" "ghidra-$V/bin/analyzeHeadless" \
  "ghidra-$V/Mavericks Ghidra.app/Contents/Resources/ghidra/Ghidra/Features/Decompiler/os/mac_x86_64/decompile"
do
  grep -qxF -- "$p" "$T/entries" || fail "the archive lacks $p"
done
bad="$(grep -E '(^|/)mavergreen\.plist$|-updater\.app(/|$)' "$T/entries" | head -1 || true)"
[ -z "$bad" ] || fail "the archive holds a manifest or an updater: $bad"
for c in $COMMANDS; do
  grep -qxF -- "ghidra-$V/bin/$c" "$T/entries" || fail "the archive lacks bin/$c"
done
tar -tvzf "$SA" "ghidra-$V/bin/analyzeHeadless" > "$T/link" || fail "cannot read the archive's bin/analyzeHeadless"
grep -qF -- "-> ../Mavericks Ghidra.app/Contents/Resources/bin/analyzeHeadless" "$T/link" \
  || fail "the archive's bin/analyzeHeadless does not link into the app relatively: $(cat "$T/link")"

sh "$REPO/build/conformance.sh" "$DIST" "$V" > "$T/conf" 2>&1 || { cat "$T/conf" >&2; fail "artifact conformance refused $DIST"; }
grep '^conformance: ok' "$T/conf" || { cat "$T/conf" >&2; fail "artifact conformance printed no ok line"; }
echo "package-test: ok ($V)"
