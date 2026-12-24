#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
sandbox=$(mktemp -d)
trap 'rm -r "$sandbox"' EXIT
export HOME="$sandbox/home"
mkdir -p "$HOME"
bash bootstrap.sh --dry-run >/dev/null
[[ -z "$(ls -A "$HOME")" ]]
skills="$HOME/.agents/skills"
mkdir -p "$skills"/{rex,third-party,grill-me,.system}
for name in rex third-party .system; do
    echo keep >"$skills/$name/SKILL.md"
done
echo extra >"$skills/grill-me/extra"
bash bootstrap.sh --force --preserve-local-skills >/dev/null
[[ -f "$skills/grill-me/extra" ]]
bash bootstrap.sh --force --backup >/dev/null
[[ ! -e "$skills/grill-me/extra" ]]
for name in rex third-party .system; do
    grep -qx keep "$skills/$name/SKILL.md"
done
cmp .agents/skills/grill-me/SKILL.md "$skills/grill-me/SKILL.md"
for file in .config/rex/init.lua .gitmessage .vimrc .vim/coc-settings.json; do
    cmp "$file" "$HOME/$file"
done
[[ "$(git config --global --path --get commit.template)" == "$HOME/.gitmessage" ]]
for file in doctor.sh macos.sh scripts bootstrap.sh; do
    [[ ! -e "$HOME/$file" ]]
done
echo 'Bootstrap smoke test passed'
