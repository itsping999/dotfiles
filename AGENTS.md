# Agent Instructions

This repository is the source of truth for personal dotfiles, package bootstrap scripts, the global agent instruction mirror, and shared skills. Keep changes scoped; inspect tracked and live copies before changing mirrored assets.

## Sync boundaries

- `bootstrap.sh` syncs the repository into `$HOME`, excluding root `.gitignore`, `.gitconfig.local.example`, `scripts/`, `.git/`, `.github/`, `.agents/skills/`, `.agents/config.toml`, `.codex/`, `.docker/`, `.orbstack/`, `dockerfiles/`, `bootstrap.sh`, `pacman.sh`, `brew.sh`, `Brewfile`, `README.md`, root `/AGENTS.md`, `LICENSE-MIT.txt`, and `.DS_Store`.
- Git uses `~/.config/git/ignore` globally. Use the repository template `.gitconfig.local.example` only to create a missing `~/.gitconfig.local`. Leave existing home copies of the ignore file and template alone.
- `.agents/AGENTS.md` is included in the main sync and mirrors `~/.agents/AGENTS.md`.
- Mirror only individual repository skills with SKILL.md. Never delete local-only skill directories. Skip symlinks, hidden system skills, codex-primary-runtime, dingtalk-* and reverse-engineer-anything. The default and `--delete-skills` prune extra files only inside managed skills.
- `.codex/config.managed.toml` is the tracked Codex config subset. `scripts/codex-config.py` merges its keys into `~/.codex/config.toml` while preserving unrelated local keys. Keep credentials, model providers, MCP servers, project trust, desktop/TUI state and hook trust local.
- `.codex/keybindings.json` is mirrored exactly to `~/.codex/keybindings.json` by `bootstrap.sh`.
- `.docker/daemon.json` is the tracked Docker engine configuration. It is applied to OrbStack with `bootstrap.sh --apply-orbstack-docker` or manually to the engine-specific path. `dockerfiles/` is repository-only and is not copied to `$HOME`.

## Source of truth

| Concern | Source |
| --- | --- |
| macOS packages | `Brewfile`; required taps stay in `brew.sh`; apps without a cask use `bootstrap.sh` |
| Arch packages | `pacman.sh` `packages` array |
| Home Repo discovery | `bash ./bootstrap.sh --home-repo-only --dry-run` |
| Commit template | `.gitmessage` enabled in `.gitconfig` |
| User development tools | `bootstrap.sh` (missing commands only) |
| Plinth | `bootstrap.sh` latest GitHub release with release checksum verification |
| macOS preferences | `bootstrap.sh --restore` |
| Dotfile sync | `bootstrap.sh` |
| Global agent instructions | `.agents/AGENTS.md` ↔ `~/.agents/AGENTS.md` |
| Shared skills | `.agents/skills/` ↔ `~/.agents/skills/` |
| Codex shared settings | `.codex/config.managed.toml` merged into `~/.codex/config.toml` |
| Codex keybindings | `.codex/keybindings.json` ↔ `~/.codex/keybindings.json` |
| Docker daemon | `.docker/daemon.json` |
| Docker images | `dockerfiles/<image>/Dockerfile` and its README |

## Commands

| Task | Command |
| --- | --- |
| Check environment | `bash bootstrap.sh --check` (read-only), `bash scripts/test-bootstrap.sh` (temporary HOME) |
| Restore workstation | [Preview and apply](#workstation-restore) |
| Preview sync | `bash ./bootstrap.sh --dry-run`, `python3 scripts/codex-config.py --dry-run` |
| Apply sync with backup | `bash ./bootstrap.sh --force --backup` |
| Check Codex managed settings | `python3 scripts/codex-config.py --check` |
| Apply OrbStack Docker config | `bash ./bootstrap.sh --force --backup --apply-orbstack-docker` |
| Check/preview Homebrew | `HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --no-upgrade --file Brewfile`; `bash ./brew.sh --dry-run` |
| Shell checks | `git ls-files -z '*.sh' \| xargs -0 -n 1 bash -n --`, `git ls-files -z '*.sh' \| xargs -0 shellcheck`, `git ls-files -z '*.sh' \| xargs -0 shfmt -d -i 4 -ci`, `zsh -n .zshrc` |
| Build cross-compile image | `docker build -t go-cross-compile-builder:latest ./dockerfiles/go-cross-compile-builder/` |
| Smoke-test image | `docker run --rm go-cross-compile-builder:latest go version` |

## Workflows

### Workstation restore

Use `bootstrap.sh` as the single entry point on macOS and Arch Linux. Keep platform package logic in `brew.sh` and `pacman.sh`. For routine sync, run `bash bootstrap.sh` without `--restore`.

On a new machine, clone the repository with an accessible Git URL. Skip the clone if the checkout already exists.

```bash
git clone git@github.com:itsping999/dotfiles.git ~/home-repo/dotfiles
cd ~/home-repo/dotfiles
bash bootstrap.sh --restore --dry-run
```

Review the preview, then run `bash bootstrap.sh --restore`. If interrupted, fix the reported issue and rerun the command. System installers may require authentication.

1. Install platform packages and latest-release GitHub applications. On macOS, restore uses `brew.sh --no-cleanup` to keep unlisted packages and taps. OrbStack engine changes require `--apply-orbstack-docker`.
2. Sync dotfiles with backups, merge managed Codex settings, mirror keybindings and shared skills, then review Home Repo candidates. Use an interactive terminal to choose projects. With `--force`, bootstrap skips its prompt and only lists candidates.
3. Install missing developer tools and run Vim PlugInstall. On macOS, apply preferences and set up DWS skills and REA MCP for Codex. Each setup runs only when its shared skill marker is missing. A present marker does not verify MCP registration or hook permissions.
4. Read the final check. Warnings return exit code 1. Set Git identity in `~/.gitconfig.local`, restore `~/home-repo/AGENTS.md` and `~/home-repo/repos/` separately, sign in and review local permissions. Never commit credentials or machine trust. Run `bash bootstrap.sh --check` again and report any remaining warnings.

Test workflow changes with `bash scripts/test-bootstrap.sh`. It uses a temporary HOME and simulated installers. Remove any additional test environments after use.

### Home Repo

- Keep global workspace conventions in `.agents/AGENTS.md`. Keep project indexes and business workflows in Home Repo.
- Only link projects after individual confirmation. Dry runs, forced syncs and noninteractive sessions must never add links. Test discovery with a temporary HOME.

### Package lists

- `brew.sh` installs REA via npm and DWS via DingTalk's installer after Homebrew setup. Keep their upgrades behind `--upgrade` and preview them with `--dry-run`.

- Keep only manually selected formulae/casks in `Brewfile`; compare direct formulae with `brew leaves` and casks with `brew list --cask`. Do not copy `brew list --formula` wholesale: it includes dependencies.
- Keep required non-core taps in `brew.sh`'s `required_taps` array. `brew.sh` synchronizes non-core taps to that list and removes unlisted taps with `brew untap --force`; it also removes formulae/casks not in `Brewfile` by default. Use `--dry-run` before applying package or Tap changes; `--no-cleanup` opts out of both tap and package removal.
- Treat `pacman.sh`'s `packages` array as the direct Arch install list.
- `brew.sh` does not update Homebrew metadata unless `--update` is passed.
- `pacman.sh` installs with `pacman`; a full `-Syu` requires `--upgrade-system`.

### GitHub applications

- Apps without a Homebrew cask are installed by `bootstrap.sh --restore` from the latest stable GitHub release. `brew.sh` remains the package owner, and `Brewfile` must not keep a removed app.
- Plinth resolves `releases/latest` on every restore, selects the DMG by macOS architecture and verifies it against the release's `SHA256SUMS` asset. There is no pinned fallback version.
- The installer verifies the DMG checksum, mounted app version and code signature before installation. Existing matching or newer versions are kept, and user data outside the app bundle is preserved.
- Quit the app before updating an installed version. Test the download, mount and idempotent-skip paths with `bash scripts/test-bootstrap.sh` and a temporary app directory.

### Mirrored agent assets

- Edit tracked copies under `.agents/`, preview with `--dry-run`, apply with `bash ./bootstrap.sh --force`, then verify with `cmp` or an rsync checksum comparison. Use `--preserve-local-skills` to keep extra files inside managed skills.
- Keep `.agents/config.toml` local-only; it may contain machine-specific MCP configuration and is intentionally excluded from the main sync.
- Edit `.codex/config.managed.toml` for shared Codex settings, then preview with `bootstrap.sh --dry-run` or `python3 scripts/codex-config.py --dry-run`. The merge keeps unrelated keys from `~/.codex/config.toml`; removing a key from the managed file leaves its local value unchanged.
- Edit `.codex/keybindings.json` for shared Codex keybindings. Bootstrap mirrors the file exactly and replaces local edits unless they are applied back to the repository.
- Keep each skill self-contained: update its `SKILL.md` and referenced scripts, templates, references, notices, or licenses together.
- Keep repeatable procedures with their owning project, script, or skill, and discard temporary state and secrets.

### Docker

- Edit the relevant `Dockerfile` directly. For `go-cross-compile-builder`, `GO_VERSION` defaults to `latest`, `BASE_IMAGE` to `debian:jessie-slim` (glibc 2.19), and `IMAGE_PLATFORM` to `linux/amd64`; the Linaro toolchains require an x86_64 build platform.
- For OrbStack engine changes, use `bootstrap.sh --apply-orbstack-docker` or `orb config docker`, then restart with `orb restart docker` and verify with `docker info --format '{{json .RegistryConfig.Mirrors}}'`.

## Verification

- Run the relevant command above after changing packages, sync boundaries, mirrored assets, or Docker files.
- CI dynamically checks all tracked .sh scripts and .zshrc.
- A local syntax/build check does not prove target-device, external-service, or production behavior.

## Pitfalls

- Root `AGENTS.md` is excluded from sync; edit `.agents/AGENTS.md` for global agent instructions.
- `brew list --formula` includes dependencies; use `brew leaves` when maintaining `Brewfile`.
- Do not change the cross-compile image platform without replacing the x86_64-only Linaro toolchains.

## Maintenance

Update this file when the sync boundary, package workflow, skill-sync model, Docker workflow, or verification commands change.
