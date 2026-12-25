#!/bin/sh
# platform: host-agnostic
#   usage: sh build/make-app.sh TREE ROOT VERSION
#          Creates ROOT/ghidra-VERSION, which must not exist: "Mavericks Ghidra.app", with TREE (what
#          build/stage-tree.sh made) moved to Contents/Resources/ghidra, and bin/ links into it, one
#          for each command in build/commands.list.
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
commands="$(grep -v '^#' "$repo/build/commands.list")" || fail "cannot read build/commands.list"
for c in $commands; do
  case "$c" in ghidraRun) f=ghidraRun ;; *) f=support/$c ;; esac
  [ -f "$tree/$f" ] || fail "no $f in $tree"
done
for f in support/launch.sh support/launch.properties support/ghidra.ico; do
  [ -f "$tree/$f" ] || fail "no $f in $tree"
done
# spec: app/launcher.sh repeats these lines of upstream's and reads MAXMEM_DEFAULT=, so a release that changes them
#       must stop here.
while IFS= read -r line; do
  grep -qxF -- "$line" "$tree/ghidraRun" || fail "$tree/ghidraRun no longer launches as app/launcher.sh does: it lacks $line"
done <<'EOT'
GHIDRA_MAXMEM=${GHIDRA_MAXMEM:=${MAXMEM_DEFAULT}}
GHIDRA_GUI_MAXMEM=${GHIDRA_GUI_MAXMEM:=${GHIDRA_MAXMEM}}
VMARG_LIST="${GHIDRA_JAVA_OPTIONS} ${GHIDRA_GUI_JAVA_OPTIONS} "
"${SCRIPT_DIR}"/support/launch.sh bg jdk Ghidra "${GHIDRA_GUI_MAXMEM}" "${VMARG_LIST}" ghidra.GhidraRun "$@"
EOT
grep -q '^MAXMEM_DEFAULT=' "$tree/ghidraRun" || fail "$tree/ghidraRun has no MAXMEM_DEFAULT= line for app/launcher.sh to read"
# platform: upstream's support/launch.sh exports INSTALL_DIR as the tree's root, and LaunchSupport expands
#           ${VAR} in launch.properties from its environment and passes each VMARGS_MACOS line as one
#           argument, spaces and all (measured with jdk25 on 10.9.5, the release's launch.sh and
#           LaunchSupport.jar, the tree under a path with spaces: java's arguments held
#           "-Xdock:icon=<tree>/support/../../ghidra.icns" whole, and a java it started had no
#           APP_ICON_<its pid>, where through JDK_JAVA_OPTIONS it had the icon too). That the Dock shows
#           the icon by a path with .. in it is UNVERIFIED here; tests/smoke-gui-mavericks.sh runs it.
grep -qF 'export INSTALL_DIR="${SUPPORT_DIR}/.."' "$tree/support/launch.sh" \
  || fail "$tree/support/launch.sh no longer exports INSTALL_DIR as the tree's root, which the Dock icon line in launch.properties names"

app="$dest/$name"
made=; had_root=
[ ! -d "$root" ] || had_root=yes
undo() {  # a failed run leaves no product directory, no ROOT it created, and TREE where it was
  [ -z "$made" ] || return 0
  if [ -d "$app/Contents/Resources/ghidra" ]; then mv "$app/Contents/Resources/ghidra" "$tree"; fi
  rm -rf "$dest"
  if [ -z "$had_root" ] && [ -d "$root" ]; then rmdir "$root"; fi
}
trap undo EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/bin" "$dest/bin"
cp "$repo/app/launcher.sh" "$app/Contents/MacOS/launcher"
chmod 755 "$app/Contents/MacOS/launcher"
for c in $commands; do
  cp "$repo/app/command.sh" "$app/Contents/Resources/bin/$c"
  chmod 755 "$app/Contents/Resources/bin/$c"
done
sed "s/@VERSION@/$version/g" "$repo/app/Info.plist.in" > "$app/Contents/Info.plist"
sh "$repo/build/make-icns.sh" "$tree/support/ghidra.ico" "$app/Contents/Resources/ghidra.icns"
mv "$tree" "$app/Contents/Resources/ghidra"
# platform: the pkg installs as root, so whatever the caller's umask left closed stays closed to users.
chmod -R go+rX "$app"
for c in $commands; do
  ln -s "../$name/Contents/Resources/bin/$c" "$dest/bin/$c"
done
# spec: .superpowers/specs/2026-12-22-ghidra-design.md -- "one Dock icon, named Ghidra, with the app's icon":
#       java shows its own icon from the moment AWT starts until Ghidra sets its own, a moment later
#       (measured on 10.9), so java is given the app's icon, on its command line where the JVMs Ghidra
#       starts do not inherit it. Last, so a failed run leaves upstream's file as it was.
properties="$app/Contents/Resources/ghidra/support/launch.properties"
[ -z "$(tail -c 1 "$properties")" ] || echo >> "$properties"
echo 'VMARGS_MACOS=-Xdock:icon=${INSTALL_DIR}/../ghidra.icns' >> "$properties"
made=yes
