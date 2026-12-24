#!/usr/bin/env bash
set -euo pipefail
mode="${1:---dry-run}"
case "$mode" in
    --dry-run | --apply | --check) ;;
    *)
        echo "Usage: bash macos.sh [--dry-run|--check|--apply]" >&2; exit 2
        ;;
esac
[[ "$(uname -s)" == Darwin ]] || {
    echo "macOS only" >&2; exit 2
}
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
