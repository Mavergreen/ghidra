#!/bin/sh
# platform: host-agnostic
#   usage: derive-upstream-version.sh
#          Reads TAG from components/ghidra/version (an upstream release tag: Ghidra_12.2_build,
#          Ghidra_12.2.1_build) and prints this product's upstream version (12.2, 12.2.1), writing it
#          to UPSTREAM_VERSION. A TAG of any other shape is refused, and UPSTREAM_VERSION is left as
#          it was.
# spec: INGREDIENTS.md "Declared state" -- upstream is components/ghidra/version:TAG;
#       UPSTREAM_VERSION, version.sh's input, is derived here from it
# spec: tests/derive-upstream-version-test.sh
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
tag="$(sed -n 's/^TAG=//p' "$ROOT/components/ghidra/version")"
refuse() { echo "derive-upstream-version: TAG '$tag' is not a Ghidra release tag: Ghidra_<number>[.<number>...]_build" >&2; exit 1; }
case "$tag" in Ghidra_*_build) : ;; *) refuse ;; esac
v="${tag#Ghidra_}"; v="${v%_build}"
case "$v" in ''|*[!0-9.]*|.*|*.|*..*) refuse ;; esac
printf '%s\n' "$v" > "$ROOT/UPSTREAM_VERSION"
printf '%s\n' "$v"
