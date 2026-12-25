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
# spec: build/stage-tree.sh -- the five programs built from source, under Contents/Resources/ghidra
NATIVES='Ghidra/Features/Decompiler/os/mac_x86_64/decompile
Ghidra/Features/Decompiler/os/mac_x86_64/sleigh
GPL/DemanglerGnu/os/mac_x86_64/demangler_gnu_v2_24
GPL/DemanglerGnu/os/mac_x86_64/demangler_gnu_v2_41
Ghidra/Features/FileFormats/os/mac_x86_64/lzfse'
for n in $NATIVES; do
  cut -f1 "$T/list" | grep -qxF -- "$A/Contents/Resources/ghidra/$n" || fail "the payload lacks $n"
done
for p in "$A/Contents/Info.plist" \
  usr/local/mavergreen/ghidra/mavergreen.plist \
  'Library/Application Support/Mavergreen/ghidra-updater.app/Contents/Info.plist' \
  Library/LaunchAgents/dev.mavergreen.ghidra-updatecheck.plist
do
  cut -f1 "$T/list" | grep -qxF -- "$p" || fail "the payload lacks $p"
done
sh "$PR" payload "$T/x" dev.mavergreen.ghidra "$T/p" './usr/local/mavergreen/ghidra/*' || fail "cannot unpack the product tree"
for c in $COMMANDS; do
  cut -f1 "$T/list" | grep -qxF -- "usr/local/mavergreen/ghidra/bin/$c" || fail "the payload lacks bin/$c"
  awk -F'\t' -v p="usr/local/mavergreen/ghidra/bin/$c" '$1 == p { print $2 }' "$T/list" | grep -q '^120' \
    || fail "bin/$c is not a symlink"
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
R="ghidra-$V/Mavericks Ghidra.app/Contents"
grep -qxF -- "$R/Info.plist" "$T/entries" || fail "the archive lacks $R/Info.plist"
for n in $NATIVES; do
  grep -qxF -- "$R/Resources/ghidra/$n" "$T/entries" || fail "the archive lacks $n"
done
bad="$(grep -E '(^|/)mavergreen\.plist$|-updater\.app(/|$)' "$T/entries" | head -1 || true)"
[ -z "$bad" ] || fail "the archive holds a manifest or an updater: $bad"
tar -tvzf "$SA" > "$T/verbose" || fail "cannot list $SA verbosely"
for c in $COMMANDS; do
  grep -qxF -- "ghidra-$V/bin/$c" "$T/entries" || fail "the archive lacks bin/$c"
  awk -v s=" ghidra-$V/bin/$c -> ../Mavericks Ghidra.app/Contents/Resources/bin/$c" \
    '/^l/ && substr($0, length($0) - length(s) + 1) == s { found = 1 } END { exit !found }' "$T/verbose" \
    || fail "the archive's bin/$c does not link into the app relatively: $(grep -F " ghidra-$V/bin/$c" "$T/verbose")"
done

# spec: build/make-icns.sh -- the committed updater icon is that script's output on the pinned release's
#       ghidra.ico, which the archive carries
ico="$R/Resources/ghidra/support/ghidra.ico"
mkdir "$T/ico"
tar -xzf "$SA" -C "$T/ico" "$ico" || fail "the archive lacks $ico"
sh "$REPO/build/make-icns.sh" "$T/ico/$ico" "$T/updater.icns" || fail "build/make-icns.sh failed on the release's ghidra.ico"
cmp -s "$T/updater.icns" "$REPO/updater/ghidra-updater.icns" \
  || fail "updater/ghidra-updater.icns is stale: regenerate it with build/make-icns.sh from the release's support/ghidra.ico"

sh "$REPO/build/conformance.sh" "$DIST" "$V" > "$T/conf" 2>&1 || { cat "$T/conf" >&2; fail "artifact conformance refused $DIST"; }
grep '^conformance: ok' "$T/conf" || { cat "$T/conf" >&2; fail "artifact conformance printed no ok line"; }
echo "package-test: ok ($V)"
