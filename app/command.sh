#!/bin/sh
# platform: host-agnostic
#   usage: the bundle's Contents/Resources/bin/<name>, for each name in build/commands.list, reached
#          through any chain of links; the name says which of upstream's scripts to run.
# spec: tests/app-test.sh
# platform: 10.9's readlink has no -f, and upstream's scripts then read one link against the current
#           directory, so they must be run by a path that is not a link.
set -eu
unset CDPATH
self=$0
while [ -L "$self" ]; do
  dir="$(cd -P "$(dirname "$self")" && pwd -P)"
  target="$(readlink "$self")"
  case "$target" in
    /*) self=$target ;;
    *) self=$dir/$target ;;
  esac
done
tree="$(cd -P "$(dirname "$self")/../ghidra" && pwd -P)"
case "${self##*/}" in
  ghidraRun) exec "$tree/ghidraRun" "$@" ;;
  analyzeHeadless|bsim|buildGhidraJar|convertStorage|ghidraClean|ghidraDebug|jshellRun|sleigh|updateServerAllowList)
    exec "$tree/support/${self##*/}" "$@" ;;
esac
echo "${self##*/}: not a Ghidra command" >&2
exit 1
