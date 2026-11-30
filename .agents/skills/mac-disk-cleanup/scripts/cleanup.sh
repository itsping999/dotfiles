#!/usr/bin/env bash
# macOS 磁盘清理：扫描可回收空间，并按目标清理。
# 默认 dry-run；只有传入 --apply 才会真正删除。不使用 sudo，只处理 $HOME 下的路径与工具自带的清理命令。
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
SAFE_TARGETS="trash brew go-build go-tools npm yarn pip uv node-gyp docker-build docker-dangling xcode-derived simulators logs"
REVIEW_TARGETS="go-mod cargo-registry docker-images docker-volumes"

usage() {
    cat <<'USAGE'
Usage:
  cleanup.sh scan                         扫描本次实际存在的清理候选
  cleanup.sh scan --app <名称>             查找指定应用的文件和残留
  cleanup.sh clean <target>... [--apply]  清理指定目标（默认 dry-run）
  cleanup.sh clean safe [--apply]         清理本次检测到的 safe 目标
  cleanup.sh clean cache:<path> [--apply] 清空 ~/Library/Caches 下指定的相对路径
  cleanup.sh list                         列出目标说明

Risk:
  safe    预设的批量清理范围，包含废纸篓与日志
  review  可重新下载或可能含数据，需要用户逐项确认
USAGE
}

tilde() { printf '%s%s' '~' "${1#"$HOME"}"; }

have() { command -v "$1" >/dev/null 2>&1; }

human() {
    awk -v k="$1" 'BEGIN {
        split("K M G T", u, " "); i = 1; v = k + 0
        while (v >= 1024 && i < 4) { v /= 1024; i++ }
        printf (i == 1 ? "%.0f%s" : "%.1f%s"), v, u[i]
    }'
}

# 汇总多个路径的 KB 大小（不存在的路径忽略）。
size_kb() {
    local total=0 p kb
    for p in "$@"; do
        [[ -e "$p" ]] || continue
        kb=$(du -sk "$p" 2>/dev/null | awk '{print $1}') || kb=0
        total=$((total + ${kb:-0}))
    done
    echo "$total"
}

go_cache() { if have go; then go env GOCACHE; fi; }
go_modcache() { if have go; then go env GOMODCACHE; fi; }
npm_cache() { if have npm; then echo "$(npm config get cache 2>/dev/null)/_cacache"; fi; }
uv_cache() { if have uv; then uv cache dir 2>/dev/null; fi; }

cache_path() {
    local path="$1"
    case "$path" in "" | /* | */ | *$'\n'* | *$'\r'*) return 1 ;; esac
    case "/$path/" in */../* | */./* | *//*) return 1 ;; esac
    printf '%s\n' "$HOME/Library/Caches/$path"
}

unavailable_simulator_kb() {
    local id total=0
    while IFS= read -r id; do
        total=$((total + $(size_kb "$HOME/Library/Developer/CoreSimulator/Devices/$id")))
    done < <(xcrun simctl list devices unavailable 2>/dev/null | awk -F '[()]' '
        { for (i = 2; i <= NF; i += 2) if (length($i) == 36 && $i ~ /^[[:xdigit:]-]+$/) print $i }')
    echo "$total"
}

target_desc() {
    case "$1" in
        trash) echo "废纸篓 ~/.Trash" ;;
        brew) echo "Homebrew 下载缓存与旧版本 (brew cleanup --prune=all -s)" ;;
        go-build) echo "Go 编译缓存 (go clean -cache)" ;;
        go-tools) echo "gopls/staticcheck/goimports 分析缓存" ;;
        npm) echo "npm 下载缓存 (npm cache clean --force)" ;;
        yarn) echo "Yarn 全局缓存" ;;
        pip) echo "pip 下载缓存" ;;
        uv) echo "uv 未被引用的缓存 (uv cache prune)" ;;
        node-gyp) echo "node-gyp 头文件缓存" ;;
        docker-build) echo "Docker 构建缓存 (docker builder prune -f)" ;;
        docker-dangling) echo "Docker 悬空镜像 (docker image prune -f)" ;;
        xcode-derived) echo "Xcode DerivedData" ;;
        simulators) echo "不可用的 iOS 模拟器 (xcrun simctl delete unavailable)" ;;
        logs) echo "用户日志与崩溃报告 ~/Library/Logs" ;;
        go-mod) echo "Go 模块缓存 (go clean -modcache)，需重新下载依赖" ;;
        cargo-registry) echo "Cargo 已下载的 crate 与源码，需重新下载" ;;
        docker-images) echo "所有未被容器使用的 Docker 镜像 (docker image prune -a -f)，需重新拉取" ;;
        docker-volumes) echo "未被容器使用的 Docker 卷 (docker volume prune -a -f)，可能含数据库等数据" ;;
        cache:*) cache_path "${1#cache:}" ;;
        *) return 1 ;;
    esac
}

target_risk() {
    case " $SAFE_TARGETS " in *" $1 "*)
        echo safe
        return
        ;;
    esac
    case "$1" in cache:*)
        echo review
        return
        ;;
    esac
    echo review
}

docker_reclaim_kb() {
    # $1: docker system df 的 TYPE 列（Images / Local Volumes / Build Cache）
    have docker || {
        echo 0
        return
    }
    docker system df --format '{{.Type}}\t{{.Reclaimable}}' 2>/dev/null | awk -F'\t' -v t="$1" '
        $1 == t {
            split($2, a, " "); v = a[1]; n = v + 0; unit = v; gsub(/[0-9.]/, "", unit)
            m = (unit == "kB" ? 1 : unit == "MB" ? 1000 : unit == "GB" ? 1000000 : unit == "TB" ? 1000000000 : 0)
            printf "%d", n * m * 1000 / 1024
        }' || echo 0
}

docker_dangling_kb() {
    have docker || {
        echo 0
        return
    }
    docker image ls -f dangling=true --format '{{.Size}}' 2>/dev/null | awk '
        { v = $1; n = v + 0; unit = v; gsub(/[0-9.]/, "", unit)
          m = (unit == "kB" ? 1 : unit == "MB" ? 1000 : unit == "GB" ? 1000000 : 0); t += n * m }
        END { printf "%d", t * 1000 / 1024 }' || echo 0
}

target_size_kb() {
    case "$1" in
        trash) size_kb "$HOME/.Trash" ;;
        brew) if have brew; then size_kb "$(brew --cache)"; else echo 0; fi ;;
        go-build) size_kb "$(go_cache)" ;;
        go-tools) size_kb "$HOME/Library/Caches/gopls" "$HOME/Library/Caches/staticcheck" "$HOME/Library/Caches/goimports" ;;
        npm) size_kb "$(npm_cache)" ;;
        yarn) size_kb "$HOME/Library/Caches/Yarn" ;;
        pip) size_kb "$HOME/Library/Caches/pip" ;;
        uv) size_kb "$(uv_cache)" ;;
        node-gyp) size_kb "$HOME/Library/Caches/node-gyp" ;;
        docker-build) docker_reclaim_kb "Build Cache" ;;
        docker-dangling) docker_dangling_kb ;;
        docker-images) docker_reclaim_kb "Images" ;;
        docker-volumes) docker_reclaim_kb "Local Volumes" ;;
        xcode-derived) size_kb "$HOME/Library/Developer/Xcode/DerivedData" ;;
        simulators) unavailable_simulator_kb ;;
        logs) size_kb "$HOME/Library/Logs" ;;
        go-mod) size_kb "$(go_modcache)" ;;
        cargo-registry) size_kb "$HOME/.cargo/registry/cache" "$HOME/.cargo/registry/src" ;;
        cache:*) size_kb "$(cache_path "${1#cache:}")" ;;
    esac
}

# 只允许清空 $HOME 下、非 $HOME 本身的目录内容。
empty_dir() {
    local dir="$1"
    [[ -n "$dir" ]] || return 1
    case "$dir" in
        "$HOME" | "$HOME/" | "$HOME/Library" | "$HOME/Library/Caches") echo "refuse: $dir" >&2 && return 1 ;;
        "$HOME"/*) ;;
        *) echo "refuse (outside \$HOME): $dir" >&2 && return 1 ;;
    esac
    [[ -e "$dir" || -L "$dir" ]] || return 0
    if [[ ! -d "$dir" || "$(cd -P -- "$dir" && pwd -P)" != "$dir" ||
    "$(stat -f '%d' "$dir")" != "$(stat -f '%d' "$HOME")" ]]; then
        echo "refuse (unexpected path): $dir" >&2
        return 1
    fi
    run find "$dir" -xdev -mindepth 1 -depth -delete
}

run() {
    if [[ "$APPLY" == true ]]; then
        "$@" || {
            echo "warn: command failed: $*" >&2
            return 1
        }
    else
        printf 'would run:'
        printf ' %q' "$@"
        printf '\n'
    fi
}

require() {
    have "$1" || {
        echo "skip: $1 not installed"
        return 1
    }
}

clean_target() {
    case "$1" in
        trash) empty_dir "$HOME/.Trash" ;;
        brew) require brew && run brew cleanup --prune=all -s ;;
        go-build) require go && run go clean -cache ;;
        go-tools) for d in gopls staticcheck goimports; do empty_dir "$HOME/Library/Caches/$d" || return 1; done ;;
        npm) require npm && run npm cache clean --force ;;
        yarn) if have yarn; then run yarn cache clean; else empty_dir "$HOME/Library/Caches/Yarn"; fi ;;
        pip) if have pip3; then run pip3 cache purge; else empty_dir "$HOME/Library/Caches/pip"; fi ;;
        uv) require uv && run uv cache prune ;;
        node-gyp) empty_dir "$HOME/Library/Caches/node-gyp" ;;
        docker-build) require docker && run docker builder prune -f ;;
        docker-dangling) require docker && run docker image prune -f ;;
        docker-images) require docker && run docker image prune -a -f ;;
        docker-volumes) require docker && run docker volume prune -a -f ;;
        xcode-derived) empty_dir "$HOME/Library/Developer/Xcode/DerivedData" ;;
        simulators) require xcrun && run xcrun simctl delete unavailable ;;
        logs) empty_dir "$HOME/Library/Logs" ;;
        go-mod) require go && run go clean -modcache ;;
        cargo-registry)
            empty_dir "$HOME/.cargo/registry/cache" || return 1
            empty_dir "$HOME/.cargo/registry/src"
            ;;
        cache:*) empty_dir "$(cache_path "${1#cache:}")" ;;
    esac
}

free_space() { df -h "$HOME" | awk 'NR == 2 {print $4 " free of " $2}'; }

print_row() { printf '%-16s %-7s %9s  %s\n' "$1" "$2" "$3" "$4"; }

cmd_scan() {
    if (($#)); then
        python3 "$SCRIPT_DIR/discover.py" "$@"
        return
    fi

    local t kb
    echo "Disk: $(free_space)"
    echo
    print_row TARGET RISK SIZE DESCRIPTION
    for t in $SAFE_TARGETS $REVIEW_TARGETS; do
        kb=$(target_size_kb "$t")
        ((kb > 0)) && print_row "$t" "$(target_risk "$t")" "$(human "$kb")" "$(target_desc "$t")"
    done
    echo
    python3 "$SCRIPT_DIR/discover.py"

    echo
    echo "== 只读报告：\$HOME 下大于 1 GiB 的文件（最多 5 层，排除 Library 与缓存）"
    find "$HOME" -xdev -maxdepth 5 \( -path "$HOME/Library" -o -path "$HOME/.Trash" -o -path "$HOME/go/pkg" \
        -o -path "$HOME/.cargo" -o -path "$HOME/.npm" -o -path "$HOME/.cache" -o -path "$HOME/.orbstack" \) -prune \
        -o -type f -size +1G -print 2>/dev/null | head -20 |
        while IFS= read -r f; do printf '%9s  %s\n' "$(human "$(size_kb "$f")")" "$(tilde "$f")"; done || true
}

cmd_list() {
    local t
    for t in $SAFE_TARGETS $REVIEW_TARGETS; do
        print_row "$t" "$(target_risk "$t")" "" "$(target_desc "$t")"
    done
    print_row "cache:<path>" review "" "清空 ~/Library/Caches 下指定的相对路径"
}

cmd_clean() {
    local -a targets=()
    local t batch=false result=0
    while (($#)); do
        case "$1" in
            --apply) APPLY=true ;;
            safe)
                batch=true
                for t in $SAFE_TARGETS; do
                    if (($(target_size_kb "$t") > 0)); then
                        targets+=("$t")
                    fi
                done
                ;;
            *)
                target_desc "$1" >/dev/null || {
                    echo "unknown target: $1" >&2
                    exit 1
                }
                targets+=("$1")
                ;;
        esac
        shift
    done
    ((${#targets[@]})) || {
        if [[ "$batch" == true ]]; then
            echo "未检测到可批量清理的目标"
            return 0
        fi
        usage >&2
        exit 1
    }

    echo "Before: $(free_space)"
    [[ "$APPLY" == true ]] || echo "(dry-run，加 --apply 才会执行)"
    for t in "${targets[@]}"; do
        echo "== $t [$(target_risk "$t")] $(human "$(target_size_kb "$t")") — $(target_desc "$t")"
        clean_target "$t" || result=1
    done
    [[ "$APPLY" == true ]] && echo "After:  $(free_space)"
    return "$result"
}

APPLY=false
case "${1:-}" in
    scan)
        shift
        cmd_scan "$@"
        ;;
    list) cmd_list ;;
    clean)
        shift
        cmd_clean "$@"
        ;;
    -h | --help | "") usage ;;
    *)
        usage >&2
        exit 1
        ;;
esac
