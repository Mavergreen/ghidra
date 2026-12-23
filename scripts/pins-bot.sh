#!/bin/sh
# platform: host-agnostic
#   usage: sh scripts/pins-bot.sh moved <base-ref>
#          sh scripts/pins-bot.sh values
#          sh scripts/pins-bot.sh apply <KEY=VALUE>...
#          sh scripts/pins-bot.sh fill <base-ref>
#          What .github/workflows/pins-bot.yml decides and writes when it fills a Ghidra bump's pins on
#          Renovate's branch. Renovate moves TAG alone; scripts/pin-ghidra.sh finds and verifies the rest.
#          moved   exit 0, printing them, when components/ghidra/version's pin lines (TAG, ZIP,
#                  ZIP_SHA256, DIGEST, SRC_SHA256) differ from those of the commit where this branch left
#                  <base-ref>; else 1; 2 when git cannot tell (no merge base, a failed diff), never 1.
#          values  prints the filled pins as ZIP=<name> ZIP_SHA256=<sha256> DIGEST=<commit>
#                  SRC_SHA256=<sha256>; refuses a ZIP that is not a .zip name of [A-Za-z0-9._-], a DIGEST
#                  that is not 40 hex digits, or a SHA-256 that is not 64.
#          apply   writes those pins (one to four, each key once) into components/ghidra/version and
#                  nothing else; refuses another key, a repeated one or a value of the wrong shape before
#                  writing anything; prints "changed" or "unchanged".
#          fill    the pins job's whole decision: exit 0 printing nothing when no pin moved, or when
#                  pin-ghidra.sh changes nothing; else the values. A failed moved or pin-ghidra.sh exits 1
#                  having printed nothing. Progress goes to stderr: stdout is the values or nothing.
# spec: tests/pins-bot-test.sh
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
PINS="$HERE/components/ghidra/version"
KEYS="ZIP ZIP_SHA256 DIGEST SRC_SHA256"
hexn() { case "$2" in *[!0-9a-f]*|'') return 1 ;; esac; [ "${#2}" -eq "$1" ]; }
shape() {  # shape <KEY> <VALUE>: the value has its key's shape
  case "$1" in
    ZIP) case "$2" in *[!A-Za-z0-9._-]*|[.-]*) return 1 ;; *.zip) return 0 ;; *) return 1 ;; esac ;;
    DIGEST) hexn 40 "$2" ;;
    ZIP_SHA256|SRC_SHA256) hexn 64 "$2" ;;
    *) return 1 ;;
  esac
}
case "${1:-}" in
  moved)
    [ $# -eq 2 ] || { echo "usage: pins-bot.sh moved <base-ref>" >&2; exit 2; }
    base="$(git -C "$HERE" merge-base "$2" HEAD)" || { echo "pins-bot: no merge base with $2" >&2; exit 2; }
    d="$(git -C "$HERE" diff "$base" HEAD -- components/ghidra/version)" || { echo "pins-bot: git diff $base HEAD -- components/ghidra/version failed" >&2; exit 2; }
    lines="$(printf '%s\n' "$d" | grep -E '^[-+](TAG|ZIP|ZIP_SHA256|DIGEST|SRC_SHA256)=' || :)"
    [ -n "$lines" ] || exit 1
    printf '%s\n' "$lines" ;;
  values)
    [ $# -eq 1 ] || { echo "usage: pins-bot.sh values" >&2; exit 2; }
    out=""
    for k in $KEYS; do
      v="$(sed -n "s/^$k=//p" "$PINS")"
      shape "$k" "$v" || { echo "pins-bot: components/ghidra/version's $k is '$v', which is not a $k" >&2; exit 1; }
      out="$out${out:+ }$k=$v"
    done
    echo "$out" ;;
  apply)
    shift; [ $# -ge 1 ] && [ $# -le 4 ] || { echo "usage: pins-bot.sh apply <KEY=VALUE>... (one to four of $KEYS)" >&2; exit 2; }
    seen=" "
    for kv in "$@"; do
      k="${kv%%=*}"; v="${kv#*=}"
      case " $KEYS " in *" $k "*) ;; *) echo "pins-bot: '$k' is not a pin it writes ($KEYS)" >&2; exit 1 ;; esac
      case "$seen" in *" $k "*) echo "pins-bot: $k is given more than once" >&2; exit 1 ;; esac
      seen="$seen$k "
      shape "$k" "$v" || { echo "pins-bot: $k's value '$v' is not a $k" >&2; exit 1; }
      grep -q "^$k=" "$PINS" || { echo "pins-bot: components/ghidra/version has no $k line" >&2; exit 1; }
    done
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/pins-bot.XXXXXX")"
    trap 'rm -rf "$tmp"' EXIT
    cp "$PINS" "$tmp/pins"
    for kv in "$@"; do
      awk -v k="${kv%%=*}" -v v="${kv#*=}" 'index($0, k "=") == 1 { $0 = k "=" v } { print }' "$tmp/pins" > "$tmp/next"
      mv "$tmp/next" "$tmp/pins"
    done
    if cmp -s "$tmp/pins" "$PINS"; then echo unchanged; else cat "$tmp/pins" > "$PINS"; echo changed; fi ;;
  fill)
    [ $# -eq 2 ] || { echo "usage: pins-bot.sh fill <base-ref>" >&2; exit 2; }
    rc=0; sh "$HERE/scripts/pins-bot.sh" moved "$2" >&2 || rc=$?
    case "$rc" in
      0) ;;
      1) echo "pins-bot: no pin moved: nothing to do" >&2; exit 0 ;;
      *) echo "pins-bot: could not tell whether a pin moved (moved exited $rc)" >&2; exit 1 ;;
    esac
    before="$(cat "$PINS")"
    sh "$HERE/scripts/pin-ghidra.sh" >&2 || { echo "pins-bot: pin-ghidra.sh could not write the pins" >&2; exit 1; }
    [ "$(cat "$PINS")" != "$before" ] || { echo "pins-bot: every pin is current: nothing to do" >&2; exit 0; }
    sh "$HERE/scripts/pins-bot.sh" values ;;
  *) echo "usage: pins-bot.sh moved <base-ref> | values | apply <KEY=VALUE>... | fill <base-ref>" >&2; exit 2 ;;
esac
