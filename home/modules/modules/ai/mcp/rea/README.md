# REA

- Do not run `rea setup`: it edits agent configs that Nix owns.
- The server is not sandboxed. It runs with the agent's permissions, Ghidra
  parses the target with them, and some tools execute or attach to programs.
  Analyze hostile samples in a disposable VM or OpenShell sandbox
  ([SECURITY.md](https://github.com/morluto/rea/blob/main/SECURITY.md)).
- Upstream's `reverse-engineer-anything` skill is not installed: SkillSpector
  cannot parse three of its files and blocks the build.
- nixpkgs `rea` is used over the upstream flake, which exists only on the
  unreleased default branch. Its `doctor` calls NixOS an unsupported host;
  Ghidra analysis works regardless, so check `rea doctor --provider ghidra`.
