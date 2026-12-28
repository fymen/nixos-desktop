set positional-arguments

# 列出可用命令
default:
    @just --list

# 立即切换并设为下次启动配置
switch: (_local "switch")

# 仅设为下次启动配置
boot: (_local "boot")

# 临时切换，不修改下次启动配置
test: (_local "test")

# 仅构建当前主机，不激活
build: (_local "build")

# 使用公开示例离线检查
check:
    nix flake check --offline --no-update-lock-file -L

# 使用本机私参离线检查
check-local: (_local "check-local")

_local action:
    #!/usr/bin/env bash
    set -eu
    repo="$HOME/projects/personal/secrets"
    prefix=$(git -C "$repo" rev-parse --show-prefix)
    if [[ -n "$prefix" ]]; then
        echo "私参目录必须是独立的 Git 工作树根目录" >&2
        exit 1
    fi
    rev=$(git -C "$repo" rev-parse --verify 'HEAD^{commit}')
    site="git+file://$repo?rev=$rev"
    flags=(--no-write-lock-file --override-input site "$site")
    if [[ $1 == check-local ]]; then
        exec nix flake check --offline "${flags[@]}" -L
    fi
    host=$(uname -n)
    case "$1" in
        switch|boot|test) flags+=(--sudo) ;;
        build) ;;
        *) exit 2 ;;
    esac
    exec nixos-rebuild "$1" --flake ".#$host" "${flags[@]}"
