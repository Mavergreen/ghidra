#!/bin/sh
# platform: host-agnostic
#   usage: sh build/make-app.sh TREE ROOT VERSION
#          Creates ROOT/ghidra-VERSION, which must not exist: "Mavericks Ghidra.app", with TREE (what
#          build/stage-tree.sh made) moved to Contents/Resources/ghidra, and bin/ links into it.
# spec: tests/app-test.sh
set -eu
umask 022
fail() { echo "make-app: $*" >&2; exit 1; }
[ $# -eq 3 ] || { echo "usage: sh build/make-app.sh TREE ROOT VERSION" >&2; exit 2; }
tree=$1; root=$2; version=$3
repo="$(cd "$(dirname "$0")/.." && pwd)"
dest="$root/ghidra-$version"
name='Mavericks Ghidra.app'

case "$version" in ''|*[!A-Za-z0-9._+-]*) fail "'$version' is not a version" ;; esac
[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail "$dest already exists"
for f in ghidraRun support/launch.sh support/analyzeHeadless support/ghidra.ico; do
  [ -f "$tree/$f" ] || fail "no $f in $tree"
done
# spec: app/launcher.sh repeats this line of upstream's, so a release that changes it must stop here.
run='"${SCRIPT_DIR}"/support/launch.sh bg jdk Ghidra "${GHIDRA_GUI_MAXMEM}" "${VMARG_LIST}" ghidra.GhidraRun "$@"'
grep -qxF -- "$run" "$tree/ghidraRun" || fail "$tree/ghidraRun no longer launches as app/launcher.sh does"

app="$dest/$name"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/bin" "$dest/bin"
cp "$repo/app/launcher.sh" "$app/Contents/MacOS/launcher"
chmod 755 "$app/Contents/MacOS/launcher"
for c in ghidraRun analyzeHeadless; do
  cp "$repo/app/command.sh" "$app/Contents/Resources/bin/$c"
  chmod 755 "$app/Contents/Resources/bin/$c"
done
sed "s/@VERSION@/$version/g" "$repo/app/Info.plist.in" > "$app/Contents/Info.plist"
sh "$repo/build/make-icns.sh" "$tree/support/ghidra.ico" "$app/Contents/Resources/ghidra.icns"
mv "$tree" "$app/Contents/Resources/ghidra"
# platform: the pkg installs as root, so whatever the caller's umask left closed stays closed to users.
chmod -R go+rX "$app"
ln -s "../$name/Contents/Resources/bin/ghidraRun" "$dest/bin/ghidraRun"
ln -s "../$name/Contents/Resources/bin/analyzeHeadless" "$dest/bin/analyzeHeadless"
