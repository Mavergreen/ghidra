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
exec "$contents/Resources/ghidra/support/launch.sh" fg jdk Ghidra "$maxmem" "$vmargs" ghidra.GhidraRun "$@"
