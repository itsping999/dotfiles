#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
sandbox=$(mktemp -d)
trap 'rm -r "$sandbox"' EXIT
if [[ "$(uname -s)" == Darwin ]]; then
    export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
fi
export HOME="$sandbox/home"
mkdir -p "$HOME"
bash bootstrap.sh --dry-run >/dev/null
[[ -z "$(ls -A "$HOME")" ]]

codex_config="$HOME/.codex/config.toml"
codex_keybindings="$HOME/.codex/keybindings.json"
mkdir -p "$HOME/.codex"
cat >"$codex_config" <<'EOF'
model = "local-only"
approval_policy = "on-request"

[model_providers.local]
base_url = "http://127.0.0.1:9999/v1"
experimental_bearer_token = "local-secret"

[features]
apps = true
custom_flag = false

[memories]
version = "v9"
use_memories = false

[plugins."plan@openai-bundled"]
enabled = false
EOF
cat >"$codex_keybindings" <<'EOF'
[
  {
    "command": "local.only",
    "key": "Alt+L"
  }
]
EOF
cp "$codex_config" "$sandbox/codex.before"
cp "$codex_keybindings" "$sandbox/keybindings.before"
bash bootstrap.sh --dry-run >/dev/null
cmp "$sandbox/codex.before" "$codex_config"
cmp "$sandbox/keybindings.before" "$codex_keybindings"

skills="$HOME/.agents/skills"
mkdir -p "$skills"/{rex,third-party,grill-me,.system}
for name in rex third-party .system; do
    echo keep >"$skills/$name/SKILL.md"
done
echo extra >"$skills/grill-me/extra"
bash bootstrap.sh --force --preserve-local-skills >/dev/null
[[ -f "$skills/grill-me/extra" ]]
[[ ! -e "$HOME/.gitignore" && ! -e "$HOME/.gitconfig.local.example" ]]
cmp .gitconfig.local.example "$HOME/.gitconfig.local"
cmp .config/git/ignore "$HOME/.config/git/ignore"
for file in .gitignore .gitconfig.local.example; do
    echo keep >"$HOME/$file"
done
python3 - "$codex_config" <<'PY'
import sys, tomllib

with open(sys.argv[1], "rb") as handle:
    config = tomllib.load(handle)

assert config["model"] == "local-only"
assert config["approval_policy"] == "on-request"
assert config["model_providers"]["local"]["experimental_bearer_token"] == "local-secret"
assert config["features"] == {
    "apps": False,
    "auth_elicitation": False,
    "memories": True,
    "custom_flag": False,
}
assert config["memories"]["version"] == "v9"
assert config["memories"]["use_memories"] is True
assert config["plugins"]["plan@openai-bundled"]["enabled"] is True
assert config["plugins"]["unified-computer-use@openai-bundled"]["mcp_servers"]["cua_repl"]["enabled"] is True
PY
python3 scripts/codex-config.py --source .codex/config.managed.toml --target "$codex_config" --check >/dev/null
cmp .codex/keybindings.json "$codex_keybindings"
cp "$codex_config" "$sandbox/codex.after-first"
cp "$codex_keybindings" "$sandbox/keybindings.after-first"
bash bootstrap.sh --force >/dev/null
cmp "$sandbox/codex.after-first" "$codex_config"
cmp "$sandbox/keybindings.after-first" "$codex_keybindings"
printf '[]\n' >"$codex_keybindings"
bash bootstrap.sh --force --backup >/dev/null
[[ ! -e "$skills/grill-me/extra" ]]
for file in .gitignore .gitconfig.local.example; do
    grep -qx keep "$HOME/$file"
done
cmp .codex/keybindings.json "$codex_keybindings"
ls "$HOME/.codex"/keybindings.json.bak-* >/dev/null
for name in rex third-party .system; do
    grep -qx keep "$skills/$name/SKILL.md"
done
cmp .agents/skills/grill-me/SKILL.md "$skills/grill-me/SKILL.md"
for file in .config/rex/init.lua .gitmessage .vimrc .vim/coc-settings.json; do
    cmp "$file" "$HOME/$file"
done
[[ "$(git config --global --path --get commit.template)" == "$HOME/.gitmessage" ]]
for file in brew.sh pacman.sh scripts bootstrap.sh; do
    [[ ! -e "$HOME/$file" ]]
done
# Exercise the macOS workflow without contacting installers or changing host preferences.
export HOME="$sandbox/restore"
export GOBIN="$HOME/.local/bin"
export PATH="$GOBIN:$PATH"
mkdir -p "$GOBIN" "$HOME/home-repo/repos" "$HOME/project/.git"
echo test >"$HOME/home-repo/AGENTS.md"
printf '[user]\nname = Test\nemail = test@example.org\n' >"$HOME/.gitconfig.local"
echo original >"$HOME/.gitmessage"
cat >"$GOBIN/mock" <<'EOF'
#!/usr/bin/env bash
set -eu
name=${0##*/}
case "$name" in
    uname) echo Darwin ;;
    brew)
        if [[ "${FAIL_INSTALL:-}" == 1 && "$1" == bundle && "$2" == install ]]; then exit 7; fi
        case "$1 ${2:-}" in
            "info --installed") echo '{"formulae":[]}' ;;
            "tap " ) echo extra/tap ;;
            "bundle check" | "shellenv " | "leaves " | "list --cask") ;;
            *) echo "brew $*" >>"$HOME/actions" ;;
        esac ;;
    defaults)
        if [[ "$1" == write ]]; then
            echo "$5" >"$HOME/$3"
        elif [[ -f "$HOME/$3" ]]; then
            cat "$HOME/$3"
        else
            exit 1
        fi ;;
    vim)
        mkdir -p "$HOME/.vim/autoload"
        echo plug >"$HOME/.vim/autoload/plug.vim" ;;
    dws | rea | rex)
        echo "$name $*" >>"$HOME/actions"
        case "$name" in
            dws) skill=dingtalk-shared ;;
            rea) skill=reverse-engineer-anything ;;
            rex) skill=rex ;;
        esac
        mkdir -p "$HOME/.agents/skills/$skill"
        echo test >"$HOME/.agents/skills/$skill/SKILL.md" ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$GOBIN/mock"
for tool in uname brew defaults vim dws rea rex docker go rustc cargo node npm uv protoc deadcode gopls protoc-gen-fastpb protoc-gen-go protoc-gen-go-errors protoc-gen-go-grpc protoc-gen-validate protoc-go-inject-tag staticcheck wails wire dx chrome-devtools-mcp; do
    ln -s mock "$GOBIN/$tool"
done
bash bootstrap.sh --restore --dry-run >"$sandbox/preview"
grep -q 'Candidate' "$sandbox/preview"
[[ ! -e "$HOME/actions" && ! -e "$HOME/.codex" && ! -e "$HOME/tilesize" && ! -e "$HOME/.vim" ]]
if FAIL_INSTALL=1 bash bootstrap.sh --restore --force >/dev/null; then exit 1; fi
[[ ! -e "$HOME/.codex" && ! -e "$HOME/tilesize" ]]
bash bootstrap.sh --restore --force >"$sandbox/result"
grep -q 'Warnings: 0' "$sandbox/result"
grep -qx original "$HOME"/.gitmessage.bak-*
[[ ! -L "$HOME/home-repo/project" ]]
bash bootstrap.sh --restore --force >/dev/null
bash bootstrap.sh --check >/dev/null
[[ $(grep -c '^brew bundle install --no-upgrade' "$HOME/actions") == 2 ]]
[[ $(wc -l <"$HOME/actions") -eq 5 ]]
if bash bootstrap.sh --check --restore >/dev/null 2>&1; then exit 1; fi
echo 'Bootstrap smoke test passed'
