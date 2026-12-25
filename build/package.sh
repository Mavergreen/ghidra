#!/bin/sh
# platform: host-agnostic
#   usage: sh build/package.sh DIST
#          Writes into DIST the standalone archive ghidra-<v>-macos-x86_64.tar.gz first, then the pkg
#          ghidra-<v>.pkg derived from it (with the Sparkle updater), and build-info-ghidra.txt; all three
#          land in DIST only once build/conformance.sh has passed them. <v> is $GHIDRA_VERSION, else the repo's
#          VERSION file, else build/version.sh auto's. The tree is staged from the pinned release zip and the
#          natives in $GHIDRA_NATIVES (then the source is not fetched), else in natives build/build-natives.sh
#          compiles from the pinned source.
#          Work goes under ${MAVERICKS_BUILD_ROOT:-${TMPDIR:-/tmp}/mm-build} and is removed.
#          Without git history here, export SOURCE_DATE_EPOCH (else it is the commit time of whatever
#          repository the current directory is in, or the run fails) and GHIDRA_VERSION or write VERSION
#          (else version.sh, seeing no tags, picks the N).
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
TOP="$(cd "$SELF/.." && pwd)"
MAVERICKS_ROOT=$TOP; export MAVERICKS_ROOT
fail() { echo "package: $*" >&2; exit 1; }
[ $# -eq 1 ] || { echo "usage: sh build/package.sh DIST" >&2; exit 2; }
umask 022
# spec: .superpowers/specs/2026-12-22-ghidra-design.md -- "Requires jdk25 (...; the floor is the release
#       this product is first accepted with)"
REQUIRES='jdk25>=25.0.5.1-mavericks.23'
mkdir -p "$1"
DIST="$(cd "$1" && pwd)"
. "$SELF/msc.sh"
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(sh "$SHIPYARD_SCRIPTS/source-date-epoch.sh")}" || fail "no SOURCE_DATE_EPOCH"
export SOURCE_DATE_EPOCH

if [ -n "${GHIDRA_VERSION:-}" ]; then
  V=$GHIDRA_VERSION
elif [ -s "$TOP/VERSION" ]; then
  V="$(tr -d '[:space:]' < "$TOP/VERSION")"
else
  out="$(sh "$SELF/version.sh" auto)" || fail "build/version.sh failed"
  V="$(printf '%s\n' "$out" | sed -n 's/^FULL=//p')"
fi
case "$V" in *-mavericks.[1-9]*) ;; *) fail "'$V' is not <upstream>-mavericks.N" ;; esac
SA_NAME="ghidra-$V-macos-x86_64.tar.gz"
PKG="$DIST/ghidra-$V.pkg"
for f in "$DIST/$SA_NAME" "$PKG" "$DIST/build-info-ghidra.txt"; do
  [ ! -e "$f" ] || fail "$f already exists"
done

build_root="${MAVERICKS_BUILD_ROOT:-${TMPDIR:-/tmp}/mm-build}"
mkdir -p "$build_root"
work="$(mktemp -d "$build_root/ghidra-package.XXXXXX")" || fail "no scratch directory in $build_root"
pub=; renaming=; published=
cleanup() {  # all three artifacts land in DIST, or none
  if [ -n "$renaming" ] && [ -z "$published" ]; then
    rm -f "$DIST/$SA_NAME" "$PKG" "$DIST/build-info-ghidra.txt"
  fi
  [ -z "$pub" ] || rm -rf "$pub"
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
SA=$work/out/$SA_NAME
mkdir "$work/out"

. "$TOP/components/ghidra/version"
natives="${GHIDRA_NATIVES:-}"
sh "$SELF/fetch-ghidra.sh" ${natives:+--zip-only} "$work/fetch" > "$work/fetched" || fail "build/fetch-ghidra.sh failed"
zip="$(sed -n 's/^zip=//p' "$work/fetched")"
if [ -z "$natives" ]; then
  src="$(sed -n 's/^src=//p' "$work/fetched")"
  natives=$work/natives
  sh "$SELF/build-natives.sh" "$src" "$natives" >&2 || fail "build/build-natives.sh failed"
fi
sh "$SELF/stage-tree.sh" "$zip" "$natives" "$work/tree" || fail "build/stage-tree.sh failed"

app='Mavericks Ghidra.app'
sh "$SELF/make-app.sh" "$work/tree" "$work/made" "$V" || fail "build/make-app.sh failed"
root=$work/root
mkdir -p "$root/Applications" "$root/usr/local/mavergreen/ghidra/bin"
mv "$work/made/ghidra-$V/$app" "$root/Applications/$app"
commands="$(grep -v '^#' "$TOP/build/commands.list")" || fail "cannot read build/commands.list"
for c in $commands; do
  ln -s "/Applications/$app/Contents/Resources/bin/$c" "$root/usr/local/mavergreen/ghidra/bin/$c"
done
sh "$SHIPYARD_SCRIPTS/stage_standalone.sh" "$root" ghidra "$V" x86_64 "$SA" >&2 || fail "stage_standalone.sh failed"

updater="$(sh "$SHIPYARD_SCRIPTS/build_updater.sh" --product ghidra --display-name "Mavericks Ghidra" \
  --confirm-title "Mavericks Ghidra updated" --confirm-body "The next Ghidra you start is the new version." \
  --pubkey "$TOP/updater/ed25519_key.pub" --version "$V" --clang22-pin "$TOP/components/clang22" \
  --arch x86_64 --icon "$TOP/updater/ghidra-updater.icns" --out-dir "$work/updater")" \
  || fail "build_updater.sh failed"

staged=$work/staged
sh "$SHIPYARD_SCRIPTS/stage_pkg_from_archive.sh" --repo "$TOP" --requires "$REQUIRES" \
  "$SA" "$TOP/packaging/ghidra.standalone-bundled" "$staged" >&2 || fail "stage_pkg_from_archive.sh failed"
sh "$SHIPYARD_SCRIPTS/stage_product.sh" --stage "$staged" --product ghidra --name "Ghidra" --version "$V" \
  --requires "$REQUIRES" --updater-app "$updater" --scripts-out "$work/scripts" >&2 || fail "stage_product.sh failed"
sh "$SHIPYARD_SCRIPTS/build_component_pkg.sh" --root "$staged" --identifier dev.mavergreen.ghidra --version "$V" \
  --install-location / --scripts "$work/scripts" --out "$work/ghidra-component.pkg" >&2 || fail "build_component_pkg.sh failed"
sh "$SHIPYARD_SCRIPTS/set_install_floor.sh" --identifier dev.mavergreen.ghidra --title "Ghidra for Mavericks" \
  --component "$work/ghidra-component.pkg" --out "$work/ghidra.pkg" --require-scripts --host-arch x86_64 \
  --min-os 10.9.5 >&2 || fail "set_install_floor.sh failed"

clang22="$(tr -d '[:space:]' < "$TOP/components/clang22/version")"
recaulk="$(tr -d '[:space:]' < "$TOP/components/recaulk/version")"
sh "$SHIPYARD_SCRIPTS/build-info.sh" "$work/build-info-ghidra.txt" variant=ghidra arch=x86_64 \
  prefix=/usr/local/mavergreen/ghidra identifier=dev.mavergreen.ghidra version="$V" pkg="ghidra-$V.pkg" \
  ghidra-tag="$TAG" ghidra-zip-sha256="$ZIP_SHA256" ghidra-digest="$DIGEST" ghidra-src-sha256="$SRC_SHA256" \
  clang22="$clang22" recaulk="$recaulk" || fail "build-info.sh failed"
mv "$work/ghidra.pkg" "$work/out/ghidra-$V.pkg"
mv "$work/build-info-ghidra.txt" "$work/out/build-info-ghidra.txt"
sh "$SELF/conformance.sh" "$work/out" "$V" || fail "artifact conformance refused the build; DIST is untouched"
# platform: mv across filesystems copies, so it can stop partway; a rename within one filesystem does not.
pub="$(mktemp -d "$DIST/.package.XXXXXX")" || fail "no scratch directory in $DIST"
mv "$SA" "$work/out/ghidra-$V.pkg" "$work/out/build-info-ghidra.txt" "$pub/"
renaming=yes
mv "$pub/$SA_NAME" "$DIST/$SA_NAME"
mv "$pub/ghidra-$V.pkg" "$PKG"
mv "$pub/build-info-ghidra.txt" "$DIST/build-info-ghidra.txt"
published=yes
