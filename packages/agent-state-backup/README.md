# agent-state-backup

Snapshots AI agent history, shell history, multiplexer layouts, browser
profiles and the nix-config repository to an encrypted restic repository.

```sh
nix run '.#agent-state-backup'
```

It works with agents and Firefox running. Close them first for a final backup
before a cutover, so that nothing changes after it is copied.

- What is copied: [`paths.txt`](paths.txt), minus [`excludes.txt`](excludes.txt)
  and symlinks into the Nix store. Credential files are included, so keep the
  repository encrypted.
- Git worktrees are not copied. The repository is, with its branches.
- Defaults: the repository is `agent-state` under `/home/admin/backups` on
  falcon, and the password is the Passage entry
  `hosts/v/backups/bookmarks/restic`. Override them with `RESTIC_REPOSITORY`
  and `RESTIC_PASSWORD_COMMAND`.
- Exit status 3 means the snapshot was taken but some files, listed on stderr,
  could not be copied.
- A staging copy is made under `~/.cache` and removed afterwards; it needs as
  much free space as the state itself.

## Restore

Restore before starting any agent or Firefox. A `-wal` file left over from a
newer database would be applied to the restored one.

```sh
export RESTIC_REPOSITORY=sftp:admin@10.0.0.50:/home/admin/backups/agent-state
export RESTIC_PASSWORD_COMMAND='passage hosts/v/backups/bookmarks/restic'
nix shell nixpkgs#restic -c restic restore latest --target "$HOME"
```
