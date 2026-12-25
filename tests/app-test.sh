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
    printf '%s\n' 'MAXMEM_DEFAULT=' \
      'GHIDRA_MAXMEM=${GHIDRA_MAXMEM:=${MAXMEM_DEFAULT}}' \
      'GHIDRA_GUI_MAXMEM=${GHIDRA_GUI_MAXMEM:=${GHIDRA_MAXMEM}}' \
      'VMARG_LIST="${GHIDRA_JAVA_OPTIONS} ${GHIDRA_GUI_JAVA_OPTIONS} "'
    printf '%s\n' '"${SCRIPT_DIR}"/support/launch.sh bg jdk Ghidra "${GHIDRA_GUI_MAXMEM}" "${VMARG_LIST}" ghidra.GhidraRun "$@"'
  } > "$1/ghidraRun"
  for s in launch.sh $SUPPORT_COMMANDS; do
    printf '#!/bin/sh\necho "$0"\nfor a; do echo "[$a]"; done\n' > "$1/support/$s"
    chmod 755 "$1/support/$s"
  done
  echo '	export INSTALL_DIR="${SUPPORT_DIR}/.."' >> "$1/support/launch.sh"
  printf 'VMARGS=-Da\nVMARGS_MACOS=-Db' > "$1/support/launch.properties"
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
closed="$(find "$P" -type f ! -perm -444)"
[ -z "$closed" ] || fail "files not world-readable: $closed"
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
CFBundleIconFile=ghidra.icns
CFBundlePackageType=APPL
CFBundleInfoDictionaryVersion=6.0
EOT

runs_tree() {  # runs_tree <app>: the launcher sets no JDK_JAVA_OPTIONS, which every JVM Ghidra starts would inherit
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
JDK_JAVA_OPTIONS=unset"
  [ "$got" = "$want" ] || fail "launcher ran: $got"
}
runs_tree "$APP"
got="$(cd / && GHIDRA_MAXMEM=3G GHIDRA_JAVA_OPTIONS=-Da GHIDRA_GUI_JAVA_OPTIONS=-Db "$x")"
case "$got" in *'[3G]
[-Da -Db ]'*) ;; *) fail "the GHIDRA_* variables are not passed as ghidraRun passes them: $got" ;; esac
got="$(cd / && JDK_JAVA_OPTIONS=-Dz "$x")"
case "$got" in *"
JDK_JAVA_OPTIONS=-Dz") ;;
  *) fail "the caller's JDK_JAVA_OPTIONS is not passed on unchanged: $got" ;; esac
# spec: build/make-app.sh -- the app's icon reaches java as a launch.properties VM argument, after upstream's
printf 'VMARGS=-Da\nVMARGS_MACOS=-Db\nVMARGS_MACOS=-Xdock:icon=${INSTALL_DIR}/../ghidra.icns\n' > "$T/want.properties"
cmp -s "$TREE/support/launch.properties" "$T/want.properties" \
  || fail "launch.properties is not upstream's plus the icon line: $(cat "$TREE/support/launch.properties")"
# spec: app/launcher.sh -- ghidraRun's MAXMEM_DEFAULT is the user's to edit, and the environment overrides it
cp "$TREE/ghidraRun" "$T/ghidraRun.orig"
maxmem_is() {  # maxmem_is <want> [<VAR=value>...]
  want=$1; shift
  got="$(unset MAXMEM_DEFAULT GHIDRA_MAXMEM GHIDRA_GUI_MAXMEM; cd / && env "$@" "$x")" || fail "the launcher failed"
  case "$got" in *"
[Ghidra]
[$want]
"*) ;; *) fail "with MAXMEM_DEFAULT edited and '$*', the heap is not '$want': $got" ;; esac
}
for v in 5G '"5G"' "'5G'" '5G  # five'; do
  sed "s/^MAXMEM_DEFAULT=$/MAXMEM_DEFAULT=$(printf %s "$v")/" "$T/ghidraRun.orig" > "$TREE/ghidraRun"
  maxmem_is 5G
done
edited() {  # edited <want> <sed script for upstream's MAXMEM_DEFAULT= line>
  sed "$2" "$T/ghidraRun.orig" > "$TREE/ghidraRun"
  maxmem_is "$1"
}
edited 4G 's/^MAXMEM_DEFAULT=$/  MAXMEM_DEFAULT=4G/'
edited 4G 's/^MAXMEM_DEFAULT=$/MAXMEM_DEFAULT=4G;/'
edited '4 G' "s/^MAXMEM_DEFAULT=\$/MAXMEM_DEFAULT='4 G'/"
edited '' '/^MAXMEM_DEFAULT=$/d'
edited '' 's/^MAXMEM_DEFAULT=$/# MAXMEM_DEFAULT=9G/'
edited 4G "s/^MAXMEM_DEFAULT=\$/$(printf 'MAXMEM_DEFAULT=4G\\\n%s' '# MAXMEM_DEFAULT=9G')/"
# spec: app/launcher.sh -- a MAXMEM_DEFAULT= line that fails to evaluate leaves the default empty
edited '' 's/^MAXMEM_DEFAULT=$/MAXMEM_DEFAULT=4G; exit 3/'
maxmem_is 3G GHIDRA_MAXMEM=3G
maxmem_is 2G GHIDRA_MAXMEM=3G GHIDRA_GUI_MAXMEM=2G
cp "$T/ghidraRun.orig" "$TREE/ghidraRun"

# spec: app/launcher.sh -- a CDPATH must not send the launcher's cd elsewhere or make it print
got="$(cd "$P" && CDPATH=. "Mavericks Ghidra.app/Contents/MacOS/launcher")" || fail "the launcher failed under CDPATH"
case "$got" in "$TREE/support/launch.sh
"*) ;; *) fail "under CDPATH the launcher ran: $got" ;; esac

# spec: app/launcher.sh -- LaunchServices' -psn_ argument is not one of Ghidra's
got="$(cd / && "$x" -psn_0_12345 "a b" -psn_1_2 c)" || fail "the launcher failed with -psn_ arguments"
case "$got" in *"[ghidra.GhidraRun]
[a b]
[c]
JDK_JAVA_OPTIONS"*) ;; *) fail "-psn_ arguments reached GhidraRun: $got" ;; esac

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
# spec: app/launcher.sh -- the launcher runs from a path that holds either quote, or both
q="$T/a \"quoted\" dir"
mkdir "$q"
mv "$T/Applications dir/Mavericks Ghidra.app" "$q/"
runs_tree "$q/Mavericks Ghidra.app"
b="$T/both ' and \" dir"
mkdir "$b"
mv "$q/Mavericks Ghidra.app" "$b/"
runs_tree "$b/Mavericks Ghidra.app"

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

# spec: build/make-app.sh -- upstream's lines that app/launcher.sh repeats or reads
for line in MAXMEM_DEFAULT= GHIDRA_MAXMEM= GHIDRA_GUI_MAXMEM= VMARG_LIST=; do
  tree "$T/drift $line"
  sed "s/^$line/x$line/" "$T/drift $line/ghidraRun" > "$T/changed"
  cp "$T/changed" "$T/drift $line/ghidraRun"
  if sh "$REPO/build/make-app.sh" "$T/drift $line" "$T/drift root" 1 2> "$T/e"; then fail "a ghidraRun without $line was accepted"; fi
  grep -q ghidraRun "$T/e" || fail "drift $line: $(cat "$T/e")"
  [ -d "$T/drift $line" ] && [ ! -e "$T/drift root" ] || fail "drift $line: refused, yet something moved"
done

# spec: build/make-app.sh -- the icon line names ${INSTALL_DIR}, which upstream's launch.sh exports
tree "$T/no install dir"
grep -v INSTALL_DIR "$T/no install dir/support/launch.sh" > "$T/changed"
cp "$T/changed" "$T/no install dir/support/launch.sh"
if sh "$REPO/build/make-app.sh" "$T/no install dir" "$T/drift root" 1 2> "$T/e"; then fail "a launch.sh without INSTALL_DIR was accepted"; fi
grep -q INSTALL_DIR "$T/e" || fail "no INSTALL_DIR: $(cat "$T/e")"
tree "$T/no properties"
rm "$T/no properties/support/launch.properties"
if sh "$REPO/build/make-app.sh" "$T/no properties" "$T/drift root" 1 2> "$T/e"; then fail "a tree without launch.properties was accepted"; fi
grep -q launch.properties "$T/e" || fail "no launch.properties: $(cat "$T/e")"
[ ! -e "$T/drift root" ] || fail "no launch.properties: refused, yet something was made"

left_nothing() {  # left_nothing <what>: a failed make-app leaves the staged tree and no product directory
  [ ! -e "$T/partial root" ] || fail "$1: the ROOT that make-app created was left"
  [ ! -e "$T/partial root/ghidra-1" ] && [ ! -L "$T/partial root/ghidra-1" ] || fail "$1: a partial product directory was left"
  [ -f "$T/partial/ghidraRun" ] || fail "$1: the staged tree is gone"
  printf 'VMARGS=-Da\nVMARGS_MACOS=-Db' > "$T/upstream.properties"
  cmp -s "$T/partial/support/launch.properties" "$T/upstream.properties" \
    || fail "$1: launch.properties was changed: $(cat "$T/partial/support/launch.properties")"
}
tree "$T/partial"
cp "$T/small.ico" "$T/partial/support/ghidra.ico"
if sh "$REPO/build/make-app.sh" "$T/partial" "$T/partial root" 1 2> "$T/e"; then fail "a bad icon was accepted"; fi
left_nothing "bad icon"
ico "$T/partial/support/ghidra.ico" "$T/png128"
mkdir "$T/no ln"; printf '#!/bin/sh\nexit 1\n' > "$T/no ln/ln"; chmod 755 "$T/no ln/ln"
if PATH="$T/no ln:$PATH" sh "$REPO/build/make-app.sh" "$T/partial" "$T/partial root" 1 2> "$T/e"; then fail "a failing ln went unnoticed"; fi
left_nothing "failing ln"
mkdir "$T/partial root"
if PATH="$T/no ln:$PATH" sh "$REPO/build/make-app.sh" "$T/partial" "$T/partial root" 1 2> "$T/e"; then fail "a failing ln went unnoticed"; fi
[ -d "$T/partial root" ] && [ -z "$(ls -A "$T/partial root")" ] || fail "a ROOT that existed before was not left as it was"

echo "app-test: PASS"
