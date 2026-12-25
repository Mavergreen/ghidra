# platform: host-agnostic
#   usage: . scripts/pin-shape.sh; pin_shape KEY VALUE
#          The one shape each pin components/ghidra/version holds may have, for scripts/pin-ghidra.sh
#          (before it writes one from the network) and scripts/pins-bot.sh (before it hands one on or
#          writes it). pin_shape returns 0 when VALUE has KEY's shape, else 1, as it does for any other KEY:
#            ZIP                     a .zip name of [A-Za-z0-9._-], not starting with . or -
#            DIGEST                  40 lowercase hex digits
#            ZIP_SHA256, SRC_SHA256  64 lowercase hex digits
# platform: components/ghidra/version is read with `.`, so a name from the network is held to characters
#           a shell takes literally.
# spec: tests/pins-bot-test.sh and tests/pin-ghidra-test.sh
pin_shape_hex() { case "$2" in *[!0-9a-f]*|'') return 1 ;; esac; [ "${#2}" -eq "$1" ]; }
pin_shape() {
  case "$1" in
    ZIP) case "$2" in *[!A-Za-z0-9._-]*|[.-]*) return 1 ;; *.zip) return 0 ;; *) return 1 ;; esac ;;
    DIGEST) pin_shape_hex 40 "$2" ;;
    ZIP_SHA256|SRC_SHA256) pin_shape_hex 64 "$2" ;;
    *) return 1 ;;
  esac
}
