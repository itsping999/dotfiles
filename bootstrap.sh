#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY_RUN=false
FORCE=false
HOME_REPO_ONLY=false
BACKUP=false
DELETE_SKILLS=true
APPLY_ORBSTACK_DOCKER=false

usage() {
    cat <<'EOF'
Usage: bootstrap.sh [--home-repo-only] [--force] [--dry-run] [--backup] [--preserve-local-skills] [--apply-orbstack-docker]

Sync dotfiles and shared agent skills into $HOME.

Options:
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

init_home_repo() {
    bash "$SCRIPT_DIR/scripts/home-repo.sh" "$DRY_RUN" "$FORCE"
}

do_it() {
    local -a rsync_args=(
        --exclude ".git/"
        --exclude ".github/"
        --exclude ".agents/skills/"
        --exclude ".agents/config.toml"
        --exclude ".codex/"
        --exclude ".docker/"
        --exclude ".orbstack/"
        --exclude "dockerfiles/"
        --exclude "/scripts/"
        --exclude "/doctor.sh"
        --exclude "/macos.sh"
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
                codex-primary-runtime | dingtalk-* | reverse-engineer-anything | rex) continue ;;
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
    if [[ "$DRY_RUN" == true ]]; then
        echo "dry run complete; no files changed"
    else
        echo "dotfiles synced to $HOME"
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
        --home-repo-only)
            HOME_REPO_ONLY=true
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

if [[ "$HOME_REPO_ONLY" == true ]]; then
    init_home_repo
elif [[ "$FORCE" == true || "$DRY_RUN" == true ]]; then
    do_it
else
    read -r -p "This may overwrite existing files in your home directory. Are you sure? (y/n) " -n 1
    echo ""
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        do_it
    fi
fi

unset -f do_it
