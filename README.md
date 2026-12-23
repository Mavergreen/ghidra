# Ghidra for Mavericks

**This README has not been read or edited by a human yet.** Until it has, this project cannot cut its first release.

[Ghidra](https://github.com/NationalSecurityAgency/ghidra), the software reverse-engineering suite,
packaged for Mac OS X 10.9 Mavericks: upstream's release tree, plus the Mac native programs
(decompiler, SLEIGH compiler, GNU demanglers, lzfse) that upstream does not ship, built for 10.9. It
runs on the Mavergreen JDK 25 (`jdk25`).

This is an unofficial community build, not affiliated with or endorsed by the NSA.

## Known limits

- Running GhidraServer as an installed service (its `svrInstall` wrapper) is unsupported. Its files
  are in the tree as upstream ships them.
- On 10.9 the Flat themes draw their own popup and tooltip borders. FlatLaf uses its Mac library only
  on 10.14 and later. The default theme is unaffected.
