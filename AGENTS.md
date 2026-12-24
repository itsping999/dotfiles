# Agent Instructions

This repository is the source of truth for personal dotfiles, package bootstrap scripts, the global agent instruction mirror, and shared skills. Keep changes scoped; inspect tracked and live copies before changing mirrored assets.

## Sync boundaries

- `bootstrap.sh` syncs the repository into `$HOME`, excluding `doctor.sh`, `macos.sh`, `scripts/`, `.git/`, `.github/`, `.agents/skills/`, `.agents/config.toml`, `.codex/`, `.docker/`, `.orbstack/`, `dockerfiles/`, `bootstrap.sh`, `pacman.sh`, `brew.sh`, `Brewfile`, `README.md`, root `/AGENTS.md`, `LICENSE-MIT.txt`, and `.DS_Store`.
- `.agents/AGENTS.md` is included in the main sync and mirrors `~/.agents/AGENTS.md`.
- Mirror only individual repository skills with SKILL.md. Never delete local-only skill directories. Skip symlinks, hidden system skills, codex-primary-runtime, dingtalk-*, reverse-engineer-anything and rex. The default and `--delete-skills` prune extra files only inside managed skills.
- `.docker/daemon.json` is the tracked Docker engine configuration. It is applied to OrbStack with `bootstrap.sh --apply-orbstack-docker` or manually to the engine-specific path. `dockerfiles/` is repository-only and is not copied to `$HOME`.

## Source of truth

| Concern | Source |
| --- | --- |
| macOS packages | `Brewfile`; required taps stay in `brew.sh` |
| Arch packages | `pacman.sh` `packages` array |
| Home Repo discovery | `scripts/home-repo.sh` via `bash ./bootstrap.sh --home-repo-only --dry-run` |
| Rex shortcuts | `.config/rex/init.lua` |
| Commit template | `.gitmessage` enabled in `.gitconfig` |
| User development tools | `scripts/dev-tools.sh` (missing commands only) |
| macOS preferences | `macos.sh` (explicit apply only) |
| Dotfile sync | `bootstrap.sh` |
| Global agent instructions | `.agents/AGENTS.md` ↔ `~/.agents/AGENTS.md` |
| Shared skills | `.agents/skills/` ↔ `~/.agents/skills/` |
| Docker daemon | `.docker/daemon.json` |
| Docker images | `dockerfiles/<image>/Dockerfile` and its README |

## Commands

| Task | Command |
| --- | --- |
| Check environment | `bash doctor.sh` (read-only), `bash scripts/test-bootstrap.sh` (temporary HOME) |
| Preview workstation settings | `bash macos.sh --dry-run`, `bash scripts/dev-tools.sh --dry-run` |
| Preview sync | `bash ./bootstrap.sh --dry-run` |
| Apply sync with backup | `bash ./bootstrap.sh --force --backup` |
| Apply OrbStack Docker config | `bash ./bootstrap.sh --force --backup --apply-orbstack-docker` |
| Check/preview Homebrew | `HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --no-upgrade --file Brewfile`; `bash ./brew.sh --dry-run` |
| Shell checks | `git ls-files -z '*.sh' \| xargs -0 -n 1 bash -n --`, `git ls-files -z '*.sh' \| xargs -0 shellcheck`, `git ls-files -z '*.sh' \| xargs -0 shfmt -d -i 4 -ci`, `zsh -n .zshrc` |
| Build cross-compile image | `docker build -t go-cross-compile-builder:latest ./dockerfiles/go-cross-compile-builder/` |
| Smoke-test image | `docker run --rm go-cross-compile-builder:latest go version` |

## Workflows

### Home Repo

- Keep global workspace conventions in `.agents/AGENTS.md`. Keep project indexes and business workflows in Home Repo.
- Only link projects after individual confirmation. Dry runs, forced syncs and noninteractive sessions must never add links. Test discovery with a temporary HOME.

### Package lists

- `brew.sh` installs REA via npm and DWS via DingTalk's installer after Homebrew setup. Keep their upgrades behind `--upgrade` and preview them with `--dry-run`.

- Keep only manually selected formulae/casks in `Brewfile`; compare direct formulae with `brew leaves` and casks with `brew list --cask`. Do not copy `brew list --formula` wholesale: it includes dependencies.
- Keep required non-core taps in `brew.sh`'s `required_taps` array. `brew.sh` synchronizes non-core taps to that list and removes unlisted taps with `brew untap --force`; it also removes formulae/casks not in `Brewfile` by default. Use `--dry-run` before applying package or Tap changes; `--no-cleanup` opts out of package removal.
- Treat `pacman.sh`'s `packages` array as the direct Arch install list.
- `brew.sh` does not update Homebrew metadata unless `--update` is passed.
- `pacman.sh` installs with `pacman`; a full `-Syu` requires `--upgrade-system`.

### Mirrored agent assets

- Edit tracked copies under `.agents/`, preview with `--dry-run`, apply with `bash ./bootstrap.sh --force`, then verify with `cmp` or an rsync checksum comparison. Use `--preserve-local-skills` to keep extra files inside managed skills.
- Keep `.agents/config.toml` local-only; it may contain machine-specific MCP configuration and is intentionally excluded from the main sync.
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
