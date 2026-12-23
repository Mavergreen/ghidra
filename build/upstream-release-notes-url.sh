#!/bin/sh
# platform: host-agnostic
#   usage: upstream-release-notes-url.sh <upstream-version>
#          Upstream's What's New for one version; shipyard's upstream-notes.sh links it.
# spec: tests/upstream-release-notes-url-test.sh
set -eu
printf 'https://github.com/NationalSecurityAgency/ghidra/blob/Ghidra_%s_build/Ghidra/Configurations/Public_Release/src/global/docs/WhatsNew.md\n' \
  "${1:?usage: upstream-release-notes-url.sh <upstream-version>}"
