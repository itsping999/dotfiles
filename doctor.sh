#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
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
identity() {
    local name email
    name=$(git config --global --includes --get user.name) || return 1
    email=$(git config --global --includes --get user.email) || return 1
    [[ -n "$name" && -n "$email" && "$name" != 'Your Name' && "$email" != you@example.com ]]
}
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
for file in .gitconfig .gitmessage .config/git/ignore .config/git/attributes .vimrc .vim/coc-settings.json .zshrc .agents/AGENTS.md .config/rex/init.lua; do
    check "$file" cmp -s "$file" "$HOME/$file"
done
check 'Git identity' identity
check 'Git commit template' test "$(git config --global --path --get commit.template)" = "$HOME/.gitmessage"
check 'Vim plug-in manager' test -s "$HOME/.vim/autoload/plug.vim"
echo 'Development environment'
check 'Development tools' bash scripts/dev-tools.sh --check
check 'Docker CLI' command -v docker
if [[ "$(uname -s)" == Darwin ]]; then
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1
    check 'macOS preferences' bash macos.sh --check
    check 'Rex CLI' command -v rex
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
