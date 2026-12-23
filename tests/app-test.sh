#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/app-test.sh
#          build/make-app.sh and build/make-icns.sh against a stand-in tree: the bundle, its plist and
#          icon, the launcher from the built and from a moved app, the bin/ links, and the refusals.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "app-test: FAIL: $*" >&2; exit 1; }
. "$REPO/build/msc.sh"
STEVEDORE_BIN="$(sh "$SHIPYARD_SCRIPTS/fetch_stevedore.sh")" || fail "no stevedore"
T="$(mktemp -d "${TMPDIR:-/tmp}/app test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"

# spec: build/commands.list, which make-app.sh and package.sh read and app/command.sh's case repeats
COMMANDS="$(grep -v '^#' "$REPO/build/commands.list")" || fail "cannot read build/commands.list"
[ "$(echo $COMMANDS)" = "ghidraRun analyzeHeadless bsim buildGhidraJar convertStorage ghidraClean ghidraDebug jshellRun sleigh updateServerAllowList" ] \
  || fail "build/commands.list is not upstream's user launchers: $(echo $COMMANDS)"
SUPPORT_COMMANDS="$(printf '%s\n' $COMMANDS | grep -vx ghidraRun)"
script_of() { case "$1" in ghidraRun) echo ghidraRun ;; *) echo "support/$1" ;; esac; }

byte() { printf "\\$(printf '%03o' "$1")"; }
le32() { byte $(($1 % 256)); byte $(($1 / 256 % 256)); byte $(($1 / 65536 % 256)); byte $(($1 / 16777216)); }
be32() { byte $(($1 / 16777216)); byte $(($1 / 65536 % 256)); byte $(($1 / 256 % 256)); byte $(($1 % 256)); }
png() {  # png <width>: the signature and IHDR, all make-icns.sh reads
  printf '\211PNG\r\n\032\n'; be32 13; printf IHDR; be32 "$1"; be32 "$1"; printf 'data%s' "$1"
}
ico() {  # ico <out> <image-file>...
  out=$1; shift
  { printf '\000\000\001\000'; byte $#; byte 0
    off=$((6 + 16 * $#))
    for i in "$@"; do
      n=$(($(wc -c < "$i")))
      printf '\000\000\000\000\001\000\040\000'; le32 "$n"; le32 "$off"
      off=$((off + n))
    done
    cat "$@"
  } > "$out"
}
{ printf '\050\000\000\000'; printf 'not a png, a bitmap header'; } > "$T/bmp"
for w in 32 128 256 512; do png $w > "$T/png$w"; done

tree() {  # tree <dir>
  mkdir -p "$1/support"
  { printf '#!/bin/sh\necho "$0"\nfor a; do echo "[$a]"; done\nexit 0\n'
    printf '%s\n' '"${SCRIPT_DIR}"/support/launch.sh bg jdk Ghidra "${GHIDRA_GUI_MAXMEM}" "${VMARG_LIST}" ghidra.GhidraRun "$@"'
  } > "$1/ghidraRun"
  for s in launch.sh $SUPPORT_COMMANDS; do
    printf '#!/bin/sh\necho "$0"\nfor a; do echo "[$a]"; done\n' > "$1/support/$s"
    chmod 755 "$1/support/$s"
  done
  echo 'echo "JDK_JAVA_OPTIONS=${JDK_JAVA_OPTIONS-unset}"' >> "$1/support/launch.sh"
  chmod 755 "$1/ghidraRun"
  ico "$1/support/ghidra.ico" "$T/bmp" "$T/png32" "$T/png128" "$T/png256" "$T/png512"
}

( umask 077; tree "$T/staged tree" )
[ $? -eq 0 ] || fail "staging the tree failed"
( umask 077; sh "$REPO/build/make-app.sh" "$T/staged tree" "$T/root dir" 9.9-mavericks.1 ) || fail "make-app failed"
P="$T/root dir/ghidra-9.9-mavericks.1"
APP="$P/Mavericks Ghidra.app"
TREE="$APP/Contents/Resources/ghidra"
[ ! -e "$T/staged tree" ] || fail "the staged tree was not moved"
[ -f "$TREE/ghidraRun" ] || fail "no tree in the app"

closed="$(find "$P" -type d ! -perm -755)"
[ -z "$closed" ] || fail "directories not world-traversable: $closed"
x="$APP/Contents/MacOS/launcher"
case "$(ls -l "$x")" in -rwxr-xr-x*) ;; *) fail "the launcher is not mode 0755" ;; esac

plist() { "$STEVEDORE_BIN" plist get "$APP/Contents/Info.plist" "$1"; }
while IFS='=' read -r k v; do
  got="$(plist "$k")" || fail "Info.plist has no $k"
  [ "$got" = "$v" ] || fail "Info.plist $k is '$got', not '$v'"
done <<EOT
CFBundleExecutable=launcher
CFBundleIdentifier=dev.mavergreen.ghidra.app
CFBundleName=Mavericks Ghidra
CFBundleDisplayName=Mavericks Ghidra
CFBundleShortVersionString=9.9-mavericks.1
CFBundleVersion=9.9-mavericks.1
LSMinimumSystemVersion=10.9
CFBundleIconFile=ghidra
CFBundlePackageType=APPL
CFBundleInfoDictionaryVersion=6.0
EOT

runs_tree() {  # runs_tree <app> [<JDK_JAVA_OPTIONS it must see>]: the icon, double-quoted, by default
  if [ $# -ge 2 ]; then jdk=$2; else jdk="\"-Xdock:icon=$1/Contents/Resources/ghidra.icns\""; fi
  got="$(unset GHIDRA_MAXMEM GHIDRA_GUI_MAXMEM GHIDRA_JAVA_OPTIONS GHIDRA_GUI_JAVA_OPTIONS JDK_JAVA_OPTIONS; cd / && \
    "$1/Contents/MacOS/launcher" "a b")" || fail "the launcher in $1 failed"
  want="$1/Contents/Resources/ghidra/support/launch.sh
[fg]
[jdk]
[Ghidra]
[]
[  ]
[ghidra.GhidraRun]
[a b]
JDK_JAVA_OPTIONS=$jdk"
  [ "$got" = "$want" ] || fail "launcher ran: $got"
}
runs_tree "$APP"
got="$(cd / && GHIDRA_MAXMEM=3G GHIDRA_JAVA_OPTIONS=-Da GHIDRA_GUI_JAVA_OPTIONS=-Db "$x")"
case "$got" in *'[3G]
[-Da -Db ]'*) ;; *) fail "the GHIDRA_* variables are not passed as ghidraRun passes them: $got" ;; esac
got="$(cd / && JDK_JAVA_OPTIONS=-Dz "$x")"
case "$got" in *"
JDK_JAVA_OPTIONS=-Dz \"-Xdock:icon=$APP/Contents/Resources/ghidra.icns\"") ;;
  *) fail "the caller's JDK_JAVA_OPTIONS is not kept before the icon: $got" ;; esac
if grep -q /usr/local/mavergreen "$x"; then fail "the launcher names /usr/local/mavergreen"; fi

link() {  # link <name> <target>
  [ -L "$P/bin/$1" ] || fail "bin/$1 is not a link"
  [ "$(readlink "$P/bin/$1")" = "$2" ] || fail "bin/$1 points to $(readlink "$P/bin/$1")"
  [ -x "$P/bin/$1" ] || fail "bin/$1 does not resolve to an executable"
}
for n in $COMMANDS; do link "$n" "../Mavericks Ghidra.app/Contents/Resources/bin/$n"; done
[ "$(LC_ALL=C ls -A "$P/bin")" = "$(printf '%s\n' $COMMANDS | LC_ALL=C sort)" ] || fail "bin/ holds other than build/commands.list: $(ls -A "$P/bin" | tr '\n' ' ')"

runs_script() {  # runs_script <command> <script it must reach>: on the stock PATH, from an unrelated cwd
  got="$(cd / && env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin "$1" "a b" c 2>&1)" || fail "$1 failed: $got"
  [ "$got" = "$2
[a b]
[c]" ] || fail "$1 ran: $got"
}
chain() {  # chain <app's parent> <bin/ link>: a relative link to an absolute link to <bin/ link>
  rm -rf "$T/chain one" "$T/chain two"; mkdir "$T/chain one" "$T/chain two"
  ln -s "$2" "$T/chain one/cmd"; ln -s "../chain one/cmd" "$T/chain two/cmd"
  runs_script "$T/chain two/cmd" "$1/Mavericks Ghidra.app/Contents/Resources/ghidra/$3"
}
for n in $COMMANDS; do
  s=$(script_of "$n")
  case "$(ls -l "$APP/Contents/Resources/bin/$n")" in -rwxr-xr-x*) ;; *) fail "the $n wrapper is not mode 0755" ;; esac
  if grep -q /usr/local/mavergreen "$APP/Contents/Resources/bin/$n"; then fail "the $n wrapper names /usr/local/mavergreen"; fi
  runs_script "$P/bin/$n" "$TREE/$s"
  chain "$P" "$P/bin/$n" "$s"
done

icns="$APP/Contents/Resources/ghidra.icns"
hex() { od -An -v -tx1 "$1" | tr -d ' \n'; }
[ "$(dd if="$icns" bs=4 count=1 2>/dev/null)" = icns ] || fail "ghidra.icns does not begin with icns"
chunk() { { printf '%s' "$1"; be32 $(($(wc -c < "$2") + 8)); cat "$2"; }; }
{ chunk ic07 "$T/png128"; chunk ic08 "$T/png256"; chunk ic09 "$T/png512"; } > "$T/chunks"
{ printf icns; be32 $(($(wc -c < "$T/chunks") + 8)); cat "$T/chunks"; } > "$T/want.icns"
[ "$(hex "$icns")" = "$(hex "$T/want.icns")" ] || fail "ghidra.icns is not the 128, 256 and 512px PNGs"

mkdir "$T/Applications dir"
mv "$APP" "$T/Applications dir/"
runs_tree "$T/Applications dir/Mavericks Ghidra.app"
# spec: build/package.sh -- the pkg repoints bin/ links to absolute paths into the moved app.
for n in $COMMANDS; do
  s=$(script_of "$n")
  ln -sfn "$T/Applications dir/Mavericks Ghidra.app/Contents/Resources/bin/$n" "$P/bin/$n"
  runs_script "$P/bin/$n" "$T/Applications dir/Mavericks Ghidra.app/Contents/Resources/ghidra/$s"
  chain "$T/Applications dir" "$P/bin/$n" "$s"
done
# spec: app/launcher.sh -- JDK_JAVA_OPTIONS quotes the icon's path in whichever quote it lacks, and gives up
#       on a path that holds both
q="$T/a \"quoted\" dir"
mkdir "$q"
mv "$T/Applications dir/Mavericks Ghidra.app" "$q/"
runs_tree "$q/Mavericks Ghidra.app" "'-Xdock:icon=$q/Mavericks Ghidra.app/Contents/Resources/ghidra.icns'"
b="$T/both ' and \" dir"
mkdir "$b"
mv "$q/Mavericks Ghidra.app" "$b/"
runs_tree "$b/Mavericks Ghidra.app" unset

ico "$T/small.ico" "$T/bmp" "$T/png32"
if sh "$REPO/build/make-icns.sh" "$T/small.ico" "$T/small.icns" 2> "$T/e"; then fail "an .ico without a 128px PNG was accepted"; fi
grep -q '32px PNG' "$T/e" || fail "the refusal does not say what the .ico holds: $(cat "$T/e")"
[ ! -e "$T/small.icns" ] || fail "refused, yet an .icns was written"
ico "$T/cut.ico" "$T/png256"
head -c 30 "$T/cut.ico" > "$T/short.ico"
if sh "$REPO/build/make-icns.sh" "$T/short.ico" "$T/short.icns" 2> "$T/e"; then fail "a truncated .ico was accepted"; fi

tree "$T/drift"
printf '#!/bin/sh\n"${SCRIPT_DIR}"/support/launch.sh bg jdk Ghidra "" "" ghidra.Other\n' > "$T/drift/ghidraRun"
if sh "$REPO/build/make-app.sh" "$T/drift" "$T/drift root" 1 2> "$T/e"; then fail "a changed ghidraRun was accepted"; fi
grep -q ghidraRun "$T/e" || fail "drift: $(cat "$T/e")"
[ -d "$T/drift" ] && [ ! -e "$T/drift root" ] || fail "drift: refused, yet something moved"

tree "$T/again"
if sh "$REPO/build/make-app.sh" "$T/again" "$T/root dir" 9.9-mavericks.1 2> "$T/e"; then fail "an existing product directory was accepted"; fi
grep -q 'already exists' "$T/e" || fail "existing: $(cat "$T/e")"
[ -d "$T/again" ] || fail "existing: the tree was moved"

echo "app-test: PASS"
