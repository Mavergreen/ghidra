#!/bin/sh
# platform: host-agnostic
#   usage: the bundle's CFBundleExecutable, Contents/MacOS/launcher
# spec: tests/app-test.sh
# spec: build/make-app.sh -- upstream's ghidraRun passes these arguments with bg, which leaves java running and exits; fg
#       keeps this process for as long as Ghidra runs.
# spec: finding a JDK is left to Ghidra's own support/launch.sh.
set -eu
contents="$(cd "$(dirname "$0")/.." && pwd)"
maxmem=${GHIDRA_GUI_MAXMEM:-${GHIDRA_MAXMEM:-}}
vmargs="${GHIDRA_JAVA_OPTIONS:-} ${GHIDRA_GUI_JAVA_OPTIONS:-} "
# spec: .superpowers/specs/2026-12-22-ghidra-design.md -- "one Dock icon, named Ghidra, with the app's
#       icon": launch.sh names it with -Xdock:name=Ghidra, and java shows its own icon from the moment
#       AWT starts until Ghidra sets its own, a moment later (measured on 10.9). launch.sh splits the
#       caller's VM arguments at spaces, and the bundle's path always holds one, so -Xdock:icon goes
#       through java's JDK_JAVA_OPTIONS, which reads quotes but no escapes (measured with jdk25: a path
#       with a backslash or a single quote works inside double quotes, one with a double quote inside
#       single quotes, and none holds both).
icon="$contents/Resources/ghidra.icns"
case "$icon" in
  *'"'*"'"*|*"'"*'"'*) q= ;;
  *'"'*) q="'" ;;
  *) q='"' ;;
esac
if [ -n "$q" ]; then
  JDK_JAVA_OPTIONS="${JDK_JAVA_OPTIONS:+$JDK_JAVA_OPTIONS }$q-Xdock:icon=$icon$q"
  export JDK_JAVA_OPTIONS
fi
exec "$contents/Resources/ghidra/support/launch.sh" fg jdk Ghidra "$maxmem" "$vmargs" ghidra.GhidraRun "$@"
