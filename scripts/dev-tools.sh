#!/usr/bin/env bash
set -euo pipefail
mode="${1:---dry-run}"
case "$mode" in
    --dry-run | --check | --install) ;;
    *)
        echo 'Usage: bash scripts/dev-tools.sh [--dry-run|--check|--install]' >&2; exit 2
        ;;
esac
export GOPATH="${GOPATH:-$HOME/.go}"
export GOBIN="${GOBIN:-$GOPATH/bin}"
export PATH="$GOBIN:$HOME/.local/bin:${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
missing=0
tool() {
    local binary="$1"
    shift
    if command -v "$binary" >/dev/null; then return 0; fi
    missing=$((missing + 1))
    printf 'Missing %s: ' "$binary"
    printf '%q ' "$@"
    printf '\n'
    if [[ "$mode" == --install ]]; then
        "$@"
        command -v "$binary" >/dev/null || {
            echo "$binary missing after installation" >&2; exit 1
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
if [[ "$mode" == --install && "$missing" != 0 ]]; then exit 1; fi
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
