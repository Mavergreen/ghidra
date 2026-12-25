#!/usr/bin/awk -f
# platform: host-agnostic
#   usage: awk -f build/gradle-natives.awk <source root>/{Ghidra,GPL}/.../<file>.gradle
#          prints that file's build/natives.list records, as its Clang toolchain branch has them.
# spec: .superpowers/plans/2026-12-22-ghidra.md "Task 3: Native source lists and the drift guard"

function uncomment(s,    out, c, two, q) {
  out = ""; q = ""
  while (s != "") {
    c = substr(s, 1, 1); two = substr(s, 1, 2)
    if (incomment) {
      if (two == "*/") { incomment = 0; s = substr(s, 3) } else s = substr(s, 2)
      continue
    }
    if (q == "") {
      if (two == "//") break
      if (two == "/*") { incomment = 1; s = substr(s, 3); continue }
      if (c == "\"" || c == "'") q = c
    } else if (c == q) q = ""
    out = out c
    s = substr(s, 2)
  }
  return out
}

function strings(s,    n) {
  n = 0
  while (match(s, /"[^"]*"|'[^']*'/)) {
    str[++n] = substr(s, RSTART + 1, RLENGTH - 2)
    s = substr(s, RSTART + RLENGTH)
  }
  return n
}

# spec: task-3-review.md "Important": whatever is not wholly parsed here must reach the diff, never be dropped
function literals(s, keyword,    list) {
  if (!match(s, "^[ \t]*" keyword)) return 0
  s = substr(s, RLENGTH + 1)
  sub(/[ \t]+$/, "", s)
  if (s ~ /^[ \t]*\(.*\)$/) { sub(/^[ \t]*\(/, "", s); sub(/\)$/, "", s) }
  else if (s !~ /^[ \t]/) return 0
  list = "^[ \t]*" LIT "([ \t]*,[ \t]*" LIT ")*[ \t]*$"
  return s ~ list ? strings(s) : 0
}

function unparsed(s) {
  sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s)
  print "?", module "/" base, FNR, s
}

function within(kind,    i) {
  for (i = depth; i > 0; i--) if (type[i] == kind) return 1
  return 0
}

function enclosing(kind,    i) {
  for (i = depth; i > 0; i--) if (type[i] == kind) return name[i]
  return ""
}

function open_block(head,    w) {
  if ((head ~ /cppCompiler|cCompiler|linker/ && !within("other")) || (head ~ DOTTED && !within("sources"))) unparsed(head)
  depth++; type[depth] = ""; name[depth] = ""
  w = head; gsub(/[ \t]/, "", w)
  if (head ~ /\(NativeExecutableSpec\)/) {
    sub(/\(.*/, "", w); type[depth] = "component"; name[depth] = w
    program[++programs] = w
  } else if (w == "sources") type[depth] = "sources"
  else if (w == "cpp" || w == "c") { type[depth] = "lang"; name[depth] = w }
  else if (w == "source") type[depth] = "source"
  else if (w == "exportedHeaders") type[depth] = "headers"
  else if (w == "all") type[depth] = "all"
  else if (w ~ /^(else)?if\(version\.equals\([A-Za-z0-9_]+\)\)$/) {
    sub(/.*version\.equals\(/, "", w); sub(/\).*/, "", w); type[depth] = "version"; name[depth] = var[w]
  } else if (w ~ /^(else)?if\((b\.)?toolChaininClang\)$/) type[depth] = "clang"
  else if (w ~ /^(else)?if\((b\.)?toolChainin(Gcc|VisualCpp)\)$/) type[depth] = "other"
  # platform: not our platform; upstream's FreeBSD-only defines never apply to a Mac build
  else if (w ~ /^if\(b\.targetPlatform\.operatingSystem\.name=="freebsd"\)$/) type[depth] = "other"
}

function close_block() {
  if (type[depth] == "source") {
    if (!listed) record(curdir, enclosing("lang") == "c" ? "*.c" : "*.cc")
    listed = 0; curdir = ""
  }
  depth--
}

function record(dir, file) {
  print enclosing("component"), enclosing("lang"), dir, file
  has[enclosing("component"), enclosing("lang")] = 1
}

function source_dir(s,    v, n) {
  sub(/^[ \t]*srcDir/, "", s); sub(/[ \t]+$/, "", s)
  if (s ~ /^[ \t]*\(.*\)$/) { sub(/^[ \t]*\(/, "", s); sub(/\)$/, "", s) }
  else if (s !~ /^[ \t]/) return ""
  sub(/^[ \t]+/, "", s)
  v = ""
  if (match(s, /^[A-Za-z_][A-Za-z0-9_]*/)) {
    n = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
    if (!(n in var)) return ""
    v = var[n]
    if (s ~ /^[ \t]*$/) return v
    if (!sub(/^[ \t]*\+[ \t]*/, "", s)) return ""
  }
  if (s !~ ("^" LIT "$")) return ""
  strings(s)
  return v str[1]
}

function statement(s,    n, i, v, lang, flag, who, skipped) {
  if (s ~ /^[ \t]*$/) return
  if (s ~ /^[ \t]*def[ \t]+[A-Za-z0-9_]+[ \t]*=[ \t]*"[^"]*"[ \t]*$/ && !within("sources")) {
    v = s; sub(/^[ \t]*def[ \t]+/, "", v); sub(/[ \t]*=.*/, "", v)
    strings(s); var[v] = str[1]
    return
  }
  if (within("sources") || within("source") || within("headers")) {
    if ((type[depth] == "source" || type[depth] == "headers") && s ~ /^[ \t]*srcDir[^A-Za-z0-9_]/) {
      v = source_dir(s)
      if (v == "") unparsed(s)
      else if (type[depth] == "source") curdir = module "/" v
      else print enclosing("component"), "include", module "/" v
      return
    }
    if (type[depth] == "source") {
      skipped = s ~ /^[ \t]*exclude/
      n = literals(s, skipped ? "exclude" : "include")
      if (n) {
        for (i = 1; i <= n; i++) record(curdir, (skipped ? "!" : "") str[i])
        listed = 1
        return
      }
    }
    unparsed(s)
    return
  }
  # spec: tests/natives-drift-test.sh: a dotted path adds sources with no sources{} block around it
  if (s ~ DOTTED) { unparsed(s); return }
  if (s !~ /cppCompiler|cCompiler|linker/ || within("other")) return
  lang = s ~ /cppCompiler/ ? "cpp" : "c"
  if (type[depth] == "clang" || type[depth] == "all") {
    if (n = literals(s, "(b\\.)?(cppCompiler|cCompiler)\\.define")) {
      if (n <= 2) flag = "-D" str[1] (n == 2 ? "=" str[2] : "")
    } else if (n = literals(s, "(b\\.)?(cppCompiler|cCompiler)\\.args"))
      for (i = 1; i <= n; i++) flag = flag (i > 1 ? " " : "") str[i]
  }
  if (flag == "") { unparsed(s); return }
  who = enclosing("version")
  if (who == "") who = enclosing("component")
  if (who == "") every[lang] = every[lang] " " flag
  else own[who, lang] = own[who, lang] " " flag
}

BEGIN {
  LIT = "(\"[^\"$]*\"|'[^']*')"
  DOTTED = "(^|[^A-Za-z0-9_])(sources?|exportedHeaders)[ \t]*[.[]"
}

FNR == 1 {
  module = base = FILENAME
  sub(/.*\//, "", base)
  sub(/\/[^\/]*$/, "", module)
  while ((i = index(module, "/Ghidra/")) || (i = index(module, "/GPL/"))) module = substr(module, i + 1)
}

{
  line = uncomment($0)
  seg = ""
  while (line != "") {
    if (match(line, /"[^"]*"|'[^']*'/) && RSTART == 1) {
      seg = seg substr(line, 1, RLENGTH); line = substr(line, RLENGTH + 1); continue
    }
    c = substr(line, 1, 1); line = substr(line, 2)
    if (c == "{") {
      open_block(seg ~ /^[ \t]*$/ ? prev : seg); seg = ""; prev = ""
    } else if (c == "}" || c == ";") {
      statement(seg); seg = ""; prev = ""
      if (c == "}") close_block()
    } else seg = seg c
  }
  statement(seg)
  if (seg !~ /^[ \t]*$/) prev = seg
}

END {
  for (p = 1; p <= programs; p++) {
    for (l = 1; l <= 2; l++) {
      lang = l == 1 ? "cpp" : "c"
      flags = every[lang] own[program[p], lang]
      if (has[program[p], lang] && flags != "") print program[p] " flags " lang flags
    }
  }
}
