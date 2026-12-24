# Ghidra for Mavericks

[Ghidra](https://github.com/NationalSecurityAgency/ghidra) for Mac OS X 10.9 Mavericks.

## Known limitations

- Running GhidraServer as an installed service (its `svrInstall` wrapper) is unsupported. Its files
  are in the tree as upstream ships them.
- On 10.9 the Flat themes draw their own popup and tooltip borders. FlatLaf uses its Mac library only
  on 10.14 and later. The default theme is unaffected.
