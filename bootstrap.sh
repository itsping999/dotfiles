#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM=$(uname -s)
DRY_RUN=false
FORCE=false
ACTION=sync
BACKUP=false
DELETE_SKILLS=true
APPLY_ORBSTACK_DOCKER=false

PLINTH_RELEASES_URL="https://github.com/DEEIX-AI/plinth/releases"

usage() {
    cat <<'EOF'
Usage: bootstrap.sh [--restore | --check | --home-repo-only] [--force] [--dry-run] [--backup] [--preserve-local-skills] [--apply-orbstack-docker]

Sync dotfiles, shared agent skills and managed Codex config and keybindings into $HOME.

Options:
  --restore            Install packages, sync with backups, initialize tools and check
                       macOS also applies preferences and sets up missing Codex integrations
  --check              Check the workstation without applying changes
  -f, --force          Skip sync confirmation and only list project candidates
  -n, --dry-run        Show files that would be synced without changing anything
  -b, --backup         Back up overwritten files with a timestamp suffix
  --home-repo-only     Initialize ~/home-repo and review projects without syncing dotfiles
  --preserve-local-skills
                       Keep extra files even inside repository-managed skills
  --delete-skills      Mirror only repository-managed skill directories (default)
  --apply-orbstack-docker
                       Apply .docker/daemon.json to OrbStack and restart its Docker engine
  -h, --help           Show this help
EOF
}

run_step() {
    printf '%q ' "$@"
    echo
    if [[ "$DRY_RUN" == false ]]; then
        "$@"
    fi
}

version_at_least() {
    local current="$1"
    local required="$2"
    local current_part required_part

    for _ in 1 2 3; do
        current_part="${current%%.*}"
        required_part="${required%%.*}"
        if [[ "$current" == *.* ]]; then
            current="${current#*.}"
        else
            current="0"
        fi
        if [[ "$required" == *.* ]]; then
            required="${required#*.}"
        else
            required="0"
        fi
        current_part="${current_part%%[!0-9]*}"
        required_part="${required_part%%[!0-9]*}"
        current_part="${current_part:-0}"
        required_part="${required_part:-0}"
        if ((10#$current_part > 10#$required_part)); then
            return 0
        fi
        if ((10#$current_part < 10#$required_part)); then
            return 1
        fi
    done
    return 0
}

init_home_repo() (
    workspace="$HOME/home-repo"

    if [[ ! -d "$workspace" ]]; then
        if [[ "$DRY_RUN" == true ]]; then
            printf 'Would create %q\n' "$workspace"
        else
            mkdir -p "$workspace"
        fi
    fi

    review_project() {
        local path="$1" marker="$2" target="$workspace/${1##*/}" answer
        if [[ -e "$target" || -L "$target" ]]; then
            if [[ ! "$target" -ef "$path" ]]; then
                printf 'Skipped %q (destination exists: %q)\n' "$path" "$target"
            fi
            return 0
        fi
        printf 'Candidate (%s): %q -> %q\n' "$marker" "$target" "$path"
        if [[ "$DRY_RUN" == true || "$FORCE" == true || ! -t 0 ]]; then
            return 0
        fi
        if read -r -p 'Add this symbolic link? [y/N] ' answer; then
            case "$answer" in
                y | Y | yes | YES)
                    if [[ ! -e "$target" && ! -L "$target" ]]; then
                        ln -s "$path" "$target"
                        printf 'Added %q\n' "$target"
                    fi
                    ;;
            esac
        fi
    }

    discover_projects() {
        local parent="$1" depth="$2" path marker
        for path in "$parent"/*; do
            [[ -d "$path" && ! -L "$path" && -r "$path" && -x "$path" ]] || continue
            [[ "$path" != "$workspace" && ! "$path" -ef "$workspace" ]] || continue
            case "${path##*/}" in
                Library | Applications | Downloads | Pictures | Music | Movies | Public | Trash | node_modules | vendor | target | build | dist | __pycache__ | venv | pkg | archive) continue ;;
            esac
            for marker in .git AGENTS.md go.work go.mod Cargo.toml pyproject.toml package.json pom.xml build.gradle build.gradle.kts CMakeLists.txt; do
                if [[ -f "$path/$marker" || ("$marker" == .git && -d "$path/.git") ]]; then
                    review_project "$path" "$marker"
                    continue 2
                fi
            done
            if ((depth < 4)); then
                discover_projects "$path" "$((depth + 1))"
            fi
        done
    }

    echo 'Home Repo project discovery'
    if [[ "$DRY_RUN" == true || "$FORCE" == true || ! -t 0 ]]; then
        echo 'Preview only. To choose projects, run bash ./bootstrap.sh --home-repo-only in a terminal.'
    fi
    discover_projects "$HOME" 1
)

dev_tools() (
    mode="$1"
    missing=0
    tool() {
        local binary="$1"
        shift
        if command -v "$binary" >/dev/null; then return 0; fi
        missing=$((missing + 1))
        printf 'Missing %s: ' "$binary"
        printf '%q ' "$@"
        printf '\n'
        if [[ "$mode" == --apply ]]; then
            "$@"
            command -v "$binary" >/dev/null || {
                echo "$binary missing after installation" >&2
                exit 1
            }
        fi
    }

    # Base runtimes and uv come from Brewfile or pacman.sh.
    for base in go rustc cargo node npm python3 uv protoc; do
        if ! command -v "$base" >/dev/null; then
            echo "Missing $base. Run the platform package installer first." >&2
            missing=$((missing + 1))
        fi
    done
    if [[ "$mode" == --apply && "$missing" != 0 ]]; then exit 1; fi
    tool deadcode go install golang.org/x/tools/cmd/deadcode@v0.54.0
    tool gopls go install golang.org/x/tools/gopls@v0.25.0
    tool protoc-gen-fastpb go install github.com/cloudwego/fastpb/protoc-gen-fastpb@v0.0.6
    tool protoc-gen-go go install google.golang.org/protobuf/cmd/protoc-gen-go@v1.36.12
    tool protoc-gen-go-errors go install github.com/go-kratos/kratos/cmd/protoc-gen-go-errors/v2@v2.0.0-20260404020628-f149714c1d54
    tool protoc-gen-go-grpc go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@v1.6.2
    tool protoc-gen-validate go install github.com/envoyproxy/protoc-gen-validate@v1.3.3
    tool protoc-go-inject-tag go install github.com/favadi/protoc-go-inject-tag@v1.4.0
    tool staticcheck go install honnef.co/go/tools/cmd/staticcheck@v0.8.2
    tool wails go install github.com/wailsapp/wails/v2/cmd/wails@v2.17.2
    tool wire go install github.com/google/wire/cmd/wire@v0.7.0
    tool dx cargo install --locked dioxus-cli --version 0.7.10
    tool chrome-devtools-mcp npm install --global chrome-devtools-mcp@0.20.3
    # No global Python tools selected. Use uv tool install for future entries.
    echo "Missing tools at start: $missing"
    if [[ "$mode" == --check && "$missing" != 0 ]]; then exit 1; fi
)

mac_preferences() (
    mode="$1"
    changes=0
    preference() {
        local domain="$1" key="$2" type="$3" value="$4" current
        current=$(defaults read "$domain" "$key" 2>/dev/null || echo unset)
        [[ "$current" != "$value" ]] || return 0
        # An unset screenshot format uses the system PNG default.
        [[ "$key" != type || "$current" != unset ]] || return 0
        printf '%s %s: %s -> %s\n' "$domain" "$key" "$current" "$value"
        changes=$((changes + 1))
        if [[ "$mode" == --apply ]]; then
            defaults write "$domain" "$key" "-$type" "$value"
            [[ "$(defaults read "$domain" "$key")" == "$value" ]]
        fi
    }
    preference -g AppleShowAllExtensions bool 1
    preference -g ApplePressAndHoldEnabled bool 0
    preference com.apple.finder ShowPathbar bool 1
    preference com.apple.finder FXPreferredViewStyle string Nlsv
    preference com.apple.dock tilesize int 68
    preference com.apple.screencapture type string png
    echo "macOS preference differences: $changes"
    if [[ "$mode" == --check && "$changes" != 0 ]]; then exit 1; fi
)

# Use the same skill markers for setup and verification.
agent_integrations() (
    mode="$1"
    missing=0
    integration() {
        local skill="$1"
        shift
        if [[ "$mode" == --check ]] && ! command -v "$1" >/dev/null; then
            echo "Missing CLI: $1"
            missing=1
        fi
        [[ ! -s "$HOME/.agents/skills/$skill/SKILL.md" ]] || return 0
        if [[ "$mode" == --check ]]; then
            echo "Missing skill: $skill"
            missing=1
        else
            run_step "$@"
        fi
    }
    integration dingtalk-shared dws skill setup --mode multi --target codex --yes
    integration reverse-engineer-anything rea setup --client codex --yes
    ((missing == 0))
)

doctor() (
    cd "$SCRIPT_DIR" || exit 1
    warnings=0
    warn() {
        echo "[WARN] $1"
        warnings=$((warnings + 1))
    }
    check() {
        local label="$1"
        shift
        if "$@"; then echo "[OK] $label"; else warn "$label"; fi
    }
    # shellcheck disable=SC2329 # Called by check
    identity() {
        local name email
        name=$(git config --global --includes --get user.name) || return 1
        email=$(git config --global --includes --get user.email) || return 1
        [[ -n "$name" && -n "$email" && "$name" != 'Your Name' && "$email" != you@example.com ]]
    }
    # shellcheck disable=SC2329 # Called by check
    brew_inventory() {
        python3 - <<'PY'
import json, re, subprocess
from pathlib import Path

def brew(*args):
    return subprocess.check_output(["brew", *args], text=True)

entries = Path("Brewfile").read_text()
names = set(re.findall(r'^brew "([^"]+)"', entries, re.M))
casks = set(re.findall(r'^cask "([^"]+)"', entries, re.M))
leaves = set(brew("leaves").splitlines())
for formula in json.loads(brew("info", "--installed", "--json=v2"))["formulae"]:
    if names.intersection([formula["name"], formula["full_name"], *formula["aliases"]]):
        leaves.difference_update([formula["name"], formula["full_name"]])
extra = set(brew("list", "--cask").splitlines()) - casks
for label, items in [("Unlisted leaves", leaves), ("Unlisted casks", extra)]:
    if items:
        print(label, ", ".join(sorted(items)))
raise SystemExit(int(bool(leaves or extra)))
PY
    }
    echo 'Configuration'
    for file in .gitconfig .gitmessage .config/git/ignore .config/git/attributes .vimrc .vim/coc-settings.json .zshrc .agents/AGENTS.md; do
        check "$file" cmp -s "$file" "$HOME/$file"
    done
    check 'Git identity' identity
    check 'Git commit template' test "$(git config --global --path --get commit.template)" = "$HOME/.gitmessage"
    check 'Vim plug-in manager' test -s "$HOME/.vim/autoload/plug.vim"
    check 'Codex managed config' test -s .codex/config.managed.toml
    check 'Codex config' python3 scripts/codex-config.py --check
    check 'Codex managed keybindings' test -s .codex/keybindings.json
    check 'Codex keybindings' cmp -s .codex/keybindings.json "$HOME/.codex/keybindings.json"
    echo 'Development environment'
    check 'Development tools' dev_tools --check
    check 'Docker CLI' command -v docker
    if [[ $PLATFORM == Darwin ]]; then
        export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1
        check 'macOS preferences' mac_preferences --check
        check 'Plinth installed' plinth_is_installed
        check 'Agent CLIs and shared skills' agent_integrations --check
        if command -v brew >/dev/null; then
            check 'Homebrew dependencies' brew bundle check --no-upgrade --file Brewfile --verbose
            check 'Homebrew inventory' brew_inventory
        else
            warn 'Homebrew missing'
        fi
    elif [[ -f /etc/arch-release ]]; then
        check 'Arch packages' bash pacman.sh --check
    fi
    echo 'Home Repo'
    check 'Workspace' test -d "$HOME/home-repo"
    check 'Instructions' test -s "$HOME/home-repo/AGENTS.md"
    check 'Project indexes' test -d "$HOME/home-repo/repos"
    for skill in .agents/skills/*; do
        [[ -f "$skill/SKILL.md" ]] || continue
        check "$skill" diff -qr -x __pycache__ -x '*.pyc' -x .DS_Store "$skill" "$HOME/$skill"
    done
    echo "Warnings: $warnings"
    ((warnings == 0))
)

sync_codex_config() {
    local source="$SCRIPT_DIR/.codex/config.managed.toml"
    local target="$HOME/.codex/config.toml"
    local -a args=(--source "$source" --target "$target")
    [[ "$DRY_RUN" == true ]] && args+=(--dry-run)
    [[ "$BACKUP" == true ]] && args+=(--backup)
    python3 "$SCRIPT_DIR/scripts/codex-config.py" "${args[@]}"
}

sync_codex_keybindings() {
    local source="$SCRIPT_DIR/.codex/keybindings.json"
    local target="$HOME/.codex/keybindings.json"
    [[ -f "$source" ]] || return 0
    if [[ "$DRY_RUN" == true && ! -d "$(dirname "$target")" ]]; then
        echo "would create $target"
        return 0
    fi
    local -a args=(-avh --no-perms --checksum)
    [[ "$DRY_RUN" == true ]] && args+=(--dry-run)
    [[ "$BACKUP" == true ]] && args+=(--backup --suffix=".bak-$(date +%Y%m%d%H%M%S)")
    if [[ "$DRY_RUN" == false ]]; then
        mkdir -p "$(dirname "$target")"
    fi
    rsync "${args[@]}" "$source" "$target"
}

sync_dotfiles() {
    local -a rsync_args=(
        --exclude ".git/"
        --exclude "/.gitignore"
        --exclude "/.gitconfig.local.example"
        --exclude ".github/"
        --exclude ".agents/skills/"
        --exclude ".agents/config.toml"
        --exclude ".codex/"
        --exclude ".docker/"
        --exclude ".orbstack/"
        --exclude "dockerfiles/"
        --exclude "/scripts/"
        --exclude "bootstrap.sh"
        --exclude "pacman.sh"
        --exclude "brew.sh"
        --exclude "Brewfile"
        --exclude "README.md"
        --exclude "/AGENTS.md"
        --exclude "LICENSE-MIT.txt"
        --exclude ".DS_Store"
        -avh
        --no-perms
    )

    if [[ "$DRY_RUN" == true ]]; then
        rsync_args+=(--dry-run)
    fi

    if [[ "$BACKUP" == true ]]; then
        rsync_args+=(--backup --suffix=".bak-$(date +%Y%m%d%H%M%S)")
    fi

    rsync "${rsync_args[@]}" "$SCRIPT_DIR"/ "$HOME"/

    local gitconfig_local="$HOME/.gitconfig.local"
    local gitconfig_example="$SCRIPT_DIR/.gitconfig.local.example"
    if [[ ! -f "$gitconfig_local" && -f "$gitconfig_example" ]]; then
        if [[ "$DRY_RUN" == true ]]; then
            echo "would create $gitconfig_local from template"
        else
            cp "$gitconfig_example" "$gitconfig_local"
            echo "created $gitconfig_local from template; edit it to set your git identity"
        fi
    fi

    # Restrict --delete to the contents of each managed skill.
    local skills_src="$SCRIPT_DIR/.agents/skills/"
    local skills_dst="$HOME/.agents/skills/"
    local -a skills_rsync_args=(
        -avh
        --no-perms
        --no-owner
        --no-group
        --exclude ".DS_Store"
        --exclude "__pycache__/"
        --exclude "*.pyc"
        --exclude ".system/"
        --exclude "codex-primary-runtime/"
    )
    [[ "$DELETE_SKILLS" == true ]] && skills_rsync_args+=(--delete)
    [[ "$DRY_RUN" == true ]] && skills_rsync_args+=(--dry-run)
    local skills_backup_dir
    skills_backup_dir="$HOME/.agents/skills-backups/$(date +%Y%m%d%H%M%S)"
    local skill name
    if [[ -L "${skills_dst%/}" ]]; then
        echo "Skipping symlinked skills directory" >&2
    else
        for skill in "$skills_src"*/; do
            [[ -f "${skill}SKILL.md" && ! -L "${skill%/}" ]] || continue
            name="$(basename "$skill")"
            case "$name" in
                codex-primary-runtime | dingtalk-* | reverse-engineer-anything) continue ;;
            esac
            if [[ -L "$skills_dst$name" ]]; then
                echo "Skipping symlinked skill: $name" >&2
                continue
            fi
            if [[ "$DRY_RUN" == false ]]; then
                mkdir -p "$skills_dst$name"
            elif [[ ! -d "$skills_dst" ]]; then
                echo "would install skill $name"
                continue
            fi
            local -a args=("${skills_rsync_args[@]}")
            if [[ "$BACKUP" == true ]]; then
                args+=(--backup --backup-dir="$skills_backup_dir/$name")
            fi
            rsync "${args[@]}" "$skill" "$skills_dst$name/"
        done
    fi

    sync_codex_config
    sync_codex_keybindings

    if [[ "$APPLY_ORBSTACK_DOCKER" == true ]]; then
        local orbstack_docker_dst="$HOME/.orbstack/config/docker.json"
        if [[ "$DRY_RUN" == true ]]; then
            echo "would sync $SCRIPT_DIR/.docker/daemon.json -> $orbstack_docker_dst"
            echo "would run: orb restart docker"
        else
            if ! command -v orb >/dev/null 2>&1; then
                echo "orb is required for --apply-orbstack-docker" >&2
                exit 1
            fi

            mkdir -p "$(dirname "$orbstack_docker_dst")"
            if [[ "$BACKUP" == true ]]; then
                rsync -avh --no-perms --backup --suffix=".bak-$(date +%Y%m%d%H%M%S)" \
                    "$SCRIPT_DIR/.docker/daemon.json" "$orbstack_docker_dst"
            else
                rsync -avh --no-perms \
                    "$SCRIPT_DIR/.docker/daemon.json" "$orbstack_docker_dst"
            fi
            orb restart docker
        fi
    fi

    init_home_repo
}

plinth_is_installed() {
    local app_path="${MACOS_APP_DIR:-/Applications}/plinth.app"
    local version

    [[ -f "$app_path/Contents/Info.plist" ]] || return 1
    version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_path/Contents/Info.plist" 2>/dev/null) || return 1
    [[ -n "$version" ]]
}

install_github_apps() (
    local architecture asset_arch app_dir app_path installed_version
    local release_location release_tag latest_version asset_name url
    local actual_sha256 expected_sha256 dmg mount_dir workdir
    local staging_parent staged backup

    echo 'GitHub applications'
    architecture=$(uname -m)
    case "$architecture" in
        arm64)
            asset_arch=arm64
            ;;
        x86_64)
            asset_arch=x64
            ;;
        *)
            echo "Unsupported macOS architecture for Plinth: $architecture" >&2
            return 1
            ;;
    esac

    release_location=$(curl -fsSI "$PLINTH_RELEASES_URL/latest" | tr -d '\r' | awk 'tolower($1) == "location:" {print $2; exit}')
    case "$release_location" in
        */releases/tag/*)
            release_tag="${release_location##*/}"
            ;;
        *)
            echo "Could not resolve the latest Plinth release from $PLINTH_RELEASES_URL/latest" >&2
            return 1
            ;;
    esac
    latest_version="${release_tag#v}"
    if [[ ! "$latest_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
        echo "Unexpected Plinth release version: $release_tag" >&2
        return 1
    fi

    app_dir="${MACOS_APP_DIR:-/Applications}"
    app_path="$app_dir/plinth.app"
    installed_version=""
    if [[ -f "$app_path/Contents/Info.plist" ]]; then
        installed_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_path/Contents/Info.plist" 2>/dev/null || true)
        if [[ -n "$installed_version" ]] && version_at_least "$installed_version" "$latest_version"; then
            echo "Plinth $installed_version is already installed at $app_path"
            return 0
        fi
        if pgrep -f "$app_path/Contents/MacOS/plinth" >/dev/null; then
            echo "Quit Plinth before updating it at $app_path." >&2
            return 1
        fi
    fi

    asset_name="Plinth-${latest_version}-macos-${asset_arch}.dmg"
    url="$PLINTH_RELEASES_URL/download/${release_tag}/${asset_name}"
    if [[ "$DRY_RUN" == true ]]; then
        echo "Would download Plinth $latest_version from $url and install it at $app_path"
        return 0
    fi

    workdir=$(mktemp -d "${TMPDIR:-/tmp}/plinth-install.XXXXXX")
    mount_dir="$workdir/mount"
    dmg="$workdir/$asset_name"
    expected_sha256=""
    staging_parent=""
    staged=""
    backup=""
    mkdir -p "$mount_dir"

    # shellcheck disable=SC2329 # Invoked by the EXIT trap
    cleanup_plinth_install() {
        if [[ -n "${mounted_path:-}" ]]; then
            hdiutil detach "$mounted_path" >/dev/null 2>&1 || true
        fi
        if [[ -n "$backup" && -e "$backup" && ! -e "$app_path" ]]; then
            if ! mv "$backup" "$app_path"; then
                echo "Failed to restore the previous Plinth app; backup kept at $backup" >&2
                return 1
            fi
        fi
        [[ -n "$staging_parent" && -d "$staging_parent" ]] && rm -rf "$staging_parent"
        [[ -n "$workdir" && -d "$workdir" ]] && rm -rf "$workdir"
    }
    trap cleanup_plinth_install EXIT
    mounted_path=""

    curl -fsSL --retry 3 -o "$workdir/SHA256SUMS" "$PLINTH_RELEASES_URL/download/${release_tag}/SHA256SUMS"
    expected_sha256=$(awk -v asset="$asset_name" '{name = $2; sub(/^\*/, "", name); if (name == asset) {print tolower($1); exit}}' "$workdir/SHA256SUMS")
    if [[ ! "$expected_sha256" =~ ^[0-9a-f]{64}$ ]]; then
        echo "Could not find a SHA-256 checksum for $asset_name in release $release_tag" >&2
        return 1
    fi

    curl -fsSL --retry 3 -o "$dmg" "$url"
    actual_sha256=$(shasum -a 256 "$dmg" | awk '{print $1}')
    if [[ "$actual_sha256" != "$expected_sha256" ]]; then
        echo "Plinth checksum mismatch: expected $expected_sha256, got $actual_sha256" >&2
        return 1
    fi

    mounted_path="$mount_dir"
    if ! hdiutil attach -nobrowse -readonly -mountpoint "$mount_dir" "$dmg" >/dev/null 2>"$workdir/hdiutil.err"; then
        cat "$workdir/hdiutil.err" >&2
        return 1
    fi
    if [[ ! -d "$mount_dir/plinth.app" ]]; then
        echo "The mounted Plinth image does not contain plinth.app" >&2
        return 1
    fi

    mounted_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$mount_dir/plinth.app/Contents/Info.plist")
    if [[ "$mounted_version" != "$latest_version" ]]; then
        echo "Plinth image version mismatch: expected $latest_version, got $mounted_version" >&2
        return 1
    fi
    codesign --verify --deep --strict "$mount_dir/plinth.app"

    mkdir -p "$app_dir"
    staging_parent=$(mktemp -d "$app_dir/.plinth-install.XXXXXX")
    staged="$staging_parent/plinth.app"
    backup="$staging_parent/plinth.app.previous"
    ditto "$mount_dir/plinth.app" "$staged"
    if [[ -e "$app_path" ]]; then
        mv "$app_path" "$backup"
    fi
    mv "$staged" "$app_path"
    echo "Installed Plinth $latest_version at $app_path"
)

install_packages() {
    local -a installer
    echo 'Platform packages'
    if [[ $PLATFORM == Darwin ]]; then
        installer=(bash "$SCRIPT_DIR/brew.sh" --no-cleanup)
    elif [[ -f /etc/arch-release ]]; then
        installer=(bash "$SCRIPT_DIR/pacman.sh")
    else
        echo 'Full restore requires macOS or Arch Linux.' >&2
        exit 2
    fi
    [[ "$DRY_RUN" == true ]] && installer+=(--dry-run)
    "${installer[@]}"
    hash -r
    if [[ $PLATFORM == Darwin ]]; then
        install_github_apps
    fi
}

restore_workstation() {
    local mode=--apply
    [[ "$DRY_RUN" == true ]] && mode=--dry-run
    install_packages

    echo 'Dotfiles and Home Repo'
    BACKUP=true
    if ! command -v rsync >/dev/null || ! python3 -c 'import tomllib' 2>/dev/null; then
        if [[ "$DRY_RUN" == false ]]; then
            echo 'Sync requires rsync and Python 3.11+.' >&2
            exit 1
        fi
        echo 'Would sync dotfiles with backups after installing rsync and Python 3.11+'
        init_home_repo
    else
        sync_dotfiles
    fi

    echo 'Developer tools'
    dev_tools "$mode"
    run_step vim -Nu "$HOME/.vimrc" -i NONE -n -es '+PlugInstall --sync' '+qa!'
    if [[ $PLATFORM == Darwin ]]; then
        echo 'macOS preferences'
        mac_preferences "$mode"
        echo 'Missing agent skills and Codex integrations'
        agent_integrations "$mode"
    fi
    echo 'Review Git identity, Home Repo indexes, account logins and machine credentials.'
    if [[ "$DRY_RUN" == false ]]; then
        doctor
    fi
}

while (($#)); do
    case "$1" in
        -f | --force)
            FORCE=true
            ;;
        -n | --dry-run)
            DRY_RUN=true
            ;;
        -b | --backup)
            BACKUP=true
            ;;
        --home-repo-only | --restore | --check)
            if [[ "$ACTION" != sync ]]; then
                echo "Choose one action only" >&2
                exit 2
            fi
            ACTION="${1#--}"
            ;;
        --preserve-local-skills)
            DELETE_SKILLS=false
            ;;
        --delete-skills)
            DELETE_SKILLS=true
            ;;
        --apply-orbstack-docker)
            APPLY_ORBSTACK_DOCKER=true
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
    shift
done

export GOPATH="${GOPATH:-$HOME/.go}"
export GOBIN="${GOBIN:-$GOPATH/bin}"
if [[ $PLATFORM == Darwin ]]; then
    export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
fi
export PATH="$GOBIN:$HOME/.local/bin:${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"

case "$ACTION" in
    check)
        doctor
        exit 0
        ;;
    home-repo-only)
        init_home_repo
        exit 0
        ;;
esac
if [[ "$FORCE" == false && "$DRY_RUN" == false ]]; then
    if [[ "$ACTION" == restore ]]; then
        echo 'Install packages and tools, sync with backups and apply platform settings (including macOS Codex integrations).'
    fi
    read -r -p "This may overwrite files in $HOME. Continue? [y/N] " answer
    [[ "$answer" =~ ^([yY]|yes|YES)$ ]] || exit 0
fi
if [[ "$ACTION" == restore ]]; then
    restore_workstation
else
    sync_dotfiles
fi
if [[ "$DRY_RUN" == true ]]; then
    echo 'Dry run complete'
else
    echo "$ACTION complete"
fi
