# dotfiles

Lean personal dotfiles for macOS and Arch Linux.

## Quick Start

~~~bash
git clone git@github.com:itsping999/dotfiles.git ~/home-repo/dotfiles
cd ~/home-repo/dotfiles
bash ./bootstrap.sh
~~~

Use --force to skip confirmation:

~~~bash
bash ./bootstrap.sh --force
~~~

Preview changes without writing files:

~~~bash
bash ./bootstrap.sh --dry-run
~~~

Back up overwritten files:

~~~bash
bash ./bootstrap.sh --force --backup
~~~

Apply the tracked Docker engine configuration to OrbStack:

~~~bash
bash ./bootstrap.sh --force --backup --apply-orbstack-docker
~~~

## Home Repo

Start agents in `~/home-repo/`. Keep global preferences and reusable skills in dotfiles,
workspace routing and project indexes in `~/home-repo/AGENTS.md` and `repos/`,
and build and test instructions in each project. A new workspace can start empty.
Bootstrap creates the directory and leaves existing instructions and indexes intact.

To review projects separately from dotfile and skill sync, run these from the dotfiles checkout.

~~~bash
bash ./bootstrap.sh --home-repo-only --dry-run
bash ./bootstrap.sh --home-repo-only
~~~

Normal setup also looks up to four directories below `$HOME` for Git checkouts,
`AGENTS.md` or project manifests such as `go.mod`, `package.json` and `pyproject.toml`.
Discovery stops at the first matching directory on each branch. It skips Home Repo,
hidden directories, symbolic links, Downloads, archives and common dependency,
media and build directories. Projects outside that scope need manual review.

Each candidate shows the marker and proposed link. Answer `y` to link it at
`~/home-repo/<directory-name>` or press Enter to skip. No project is moved or cloned.
Existing links to the same project are skipped and name conflicts are reported.
Remove a link with `unlink ~/home-repo/<directory-name>` after checking it is a link.
Skipped directories can appear on later runs. With `--force` or noninteractive input,
project discovery only lists candidates. `--dry-run` also skips directory creation.

## Package Install

macOS:

~~~bash
bash ./brew.sh
~~~

- Auto-installs Homebrew if missing.
- Installs missing formulae and casks defined in Brewfile.
- Synchronizes non-core Homebrew taps to `brew.sh`'s `required_taps` list and removes unlisted taps with their tap-owned packages.
- Removes formulae and casks not declared in Brewfile by default; use --no-cleanup to keep them.
- Homebrew dependencies are preserved automatically; Brewfile should contain direct packages, not every entry from `brew list --formula`.
- Use --upgrade to upgrade packages that are already installed.
- Use --update when Homebrew metadata should be updated first.
- Use --dry-run to preview package actions.
- After Homebrew setup, the script installs missing REA (npm global package `rea-agents`) and DWS ([DingTalk installer](https://open.dingtalk.com/dingtalk-dev/wiki)). Use `bash ./brew.sh --upgrade` to update both alongside Homebrew packages. Preview with `bash ./brew.sh --upgrade --dry-run`.
- Skill sync preserves the top-level `dingtalk-*` and `reverse-engineer-anything` directories managed outside the dotfiles mirror.

Arch Linux:

~~~bash
bash ./pacman.sh
~~~

- Installs packages with pacman; yay is not required.
- Use --dry-run to print the command without changing the system.
- Use --upgrade-system to opt into a full pacman -Syu.

## Restore and check the environment

Run these commands from the checkout after installing the platform packages.
Each restore step is independent. Review the preview before applying it.

| Task | Preview | Apply |
| --- | --- | --- |
| Shell, Git, Vim, Rex and shared skills | `bash bootstrap.sh --dry-run` | `bash bootstrap.sh --force --backup` |
| Developer tools | `bash scripts/dev-tools.sh --dry-run` | `bash scripts/dev-tools.sh --install` |
| macOS preferences | `bash macos.sh --dry-run` | `bash macos.sh --apply` |

Run `bash doctor.sh` after setup. It compares managed files with the checkout,
checks the Git identity and template, Vim-Plug, CLI availability, platform packages,
Home Repo and shared skills. It reports differences without applying fixes and
exits with status 1 on warnings. Homebrew leaves can include unused dependencies.
Review `brew autoremove --dry-run` before treating a leaf as a direct install.
A CLI check only verifies that an executable is present.

### Developer tools

`Brewfile` and `pacman.sh` provide Go, Rust/Cargo, Node/npm, Python, uv and protoc.
`scripts/dev-tools.sh` lists Go tools and protobuf generators, Dioxus CLI and
Chrome DevTools MCP. Versions apply to missing tools only. Existing binaries
are left alone. Use `--check` to report missing commands. Keep Python project
dependencies in their project environments. No global uv tools were selected.
Open a new Zsh session to pick up the Go, Cargo and user binary paths.

### macOS preferences

The optional script shows file extensions and Finder's path bar, selects list
view, sets Dock icons to 68 points and enables key repeat by disabling the
press-and-hold accent menu. It uses PNG for screenshots, leaving an unset
format alone. It does not restart apps. Reopen affected apps or sign in again
if necessary. Run `bash macos.sh --check` to detect drift.

### Shared skills

Bootstrap mirrors each directory containing `SKILL.md` under `.agents/skills/`
individually. Local-only skill directories survive sync. Rex, DingTalk, REA,
system skills and symlinked skill directories are skipped. Removing a skill
from this repository leaves its installed copy in place. Inside a managed skill,
extra files are deleted by default. Use `--preserve-local-skills` to keep them.
Keep workspace skills in Home Repo and project skills in their own repositories.

## Config Files

- .zshrc: shell config
- .vimrc and .vim/coc-settings.json: Vim-Plug bootstrap and CoC settings, including SchemaStore trust
- .config/rex/init.lua: Ctrl+B then R reloads Rex, Ctrl+B twice forwards Ctrl+B to the pane
- .gitmessage: commented English Conventional Commits template for editor-based commits
- .gitconfig: Git defaults and URL rewrites
- .gitconfig.local.example: private Git identity template
- .config/git/ignore: global Git ignore rules
- .docker/daemon.json: Docker engine mirrors, BuildKit, log rotation, and address pools
- .agents/skills: tracked shared agent skills
- .agents/AGENTS.md: tracked global agent instructions
- scripts/: tracked utility scripts, including performance monitoring, Tangdou downloading, and Navicat reset
- Brewfile: macOS Homebrew package manifest
- bootstrap.sh: syncs dotfiles into the home directory
- brew.sh: macOS package bootstrap
- pacman.sh: Arch package bootstrap

## Notes

- bootstrap.sh excludes doctor.sh, macos.sh, package manifests/scripts, the scripts directory, the root AGENTS.md, README, Git metadata, CI metadata, tracked skills, .agents/config.toml, Docker engine configuration, and .DS_Store; .agents/AGENTS.md remains included and syncs to ~/.agents/AGENTS.md. Machine-specific agent configuration stays local.
- bootstrap.sh --apply-orbstack-docker copies .docker/daemon.json to ~/.orbstack/config/docker.json and restarts OrbStack's Docker engine. It is opt-in because restarting the engine can interrupt running containers.
- Shell path/fpath entries are de-duplicated by zsh.
- .zshrc preserves machine-specific additions through ~/.zshrc.local.
- The current machine's .bashrc and .zprofile remain local because they contain private or application-managed settings; only safe guards are maintained there.
- Bootstrap creates `~/.gitconfig.local` if missing. Uncomment `name` and `email` and set both to your own values before your first commit.
- If Vim-Plug is not installed, install it and restore plugins with:

  ~~~bash
  curl -fLo ~/.vim/autoload/plug.vim --create-dirs \
      https://raw.githubusercontent.com/junegunn/vim-plug/master/plug.vim
  vim +PlugInstall +qall
  ~~~

## OrbStack Docker Configuration

OrbStack does not use ~/.docker/daemon.json as its Docker engine configuration. The supported configuration file is ~/.orbstack/config/docker.json.

Interactive editing:

~~~bash
orb config docker
~~~

Applying this repository's configuration:

~~~bash
bash ./bootstrap.sh --force --backup --apply-orbstack-docker
~~~

Manual application:

~~~bash
mkdir -p ~/.orbstack/config
rsync -avh --backup --suffix=".bak-$(date +%Y%m%d%H%M%S)" \
    .docker/daemon.json ~/.orbstack/config/docker.json
orb restart docker
~~~

Verify the active engine rather than only the file:

~~~bash
docker context show
docker info --format 'mirrors={{json .RegistryConfig.Mirrors}} logging={{.LoggingDriver}}'
~~~

Do not expose the Docker engine over TCP without TLS and client authentication. Review registry mirrors and address pools for the current network before applying them.

## CI

Shell scripts are checked in GitHub Actions with:

- shellcheck
- shfmt -d
- bash -n on each tracked *.sh file
- zsh -n .zshrc
