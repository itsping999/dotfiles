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

## Config Files

- .zshrc: shell config
- .vimrc: Vim config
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

- bootstrap.sh excludes package manifests/scripts, the scripts directory, the root AGENTS.md, README, Git metadata, CI metadata, tracked skills, .agents/config.toml, Docker engine configuration, and .DS_Store; .agents/AGENTS.md remains included and syncs to ~/.agents/AGENTS.md. Machine-specific agent configuration stays local.
- bootstrap.sh --apply-orbstack-docker copies .docker/daemon.json to ~/.orbstack/config/docker.json and restarts OrbStack's Docker engine. It is opt-in because restarting the engine can interrupt running containers.
- bootstrap.sh mirrors .agents/skills by deleting local-only files, while preserving system skill directories such as .system/; use --preserve-local-skills to opt out.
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
