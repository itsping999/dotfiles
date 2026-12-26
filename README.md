# dotfiles

Personal workstation settings for macOS and Arch Linux.

For a new machine, follow [Workstation restore](AGENTS.md#workstation-restore).

## Everyday use

Run from the repository root with rsync and Python 3.11+.

| Task | Command |
| --- | --- |
| Preview changes | `bash bootstrap.sh --dry-run` |
| Sync with backups | `bash bootstrap.sh --backup` |
| Review Home Repo candidates | `bash bootstrap.sh --home-repo-only` |
| Check the environment | `bash bootstrap.sh --check` |

Keep your Git identity in `~/.gitconfig.local` and machine-specific shell settings in `~/.zshrc.local`.

See [sync boundaries](AGENTS.md#sync-boundaries) for managed files and [workflows](AGENTS.md#workflows) for package, skill and Docker maintenance.
