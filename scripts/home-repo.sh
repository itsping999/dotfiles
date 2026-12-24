#!/usr/bin/env bash
# Called by bootstrap.sh with its dry-run and force flags.
set -euo pipefail
dry_run="${1:-true}"
force="${2:-false}"
workspace="$HOME/home-repo"

if [[ ! -d "$workspace" ]]; then
    if [[ "$dry_run" == true ]]; then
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
    if [[ "$dry_run" == true || "$force" == true || ! -t 0 ]]; then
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
if [[ "$dry_run" == true || "$force" == true || ! -t 0 ]]; then
    echo 'Preview only. To choose projects, run bash ./bootstrap.sh --home-repo-only in a terminal.'
fi
discover_projects "$HOME" 1
