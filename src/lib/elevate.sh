#!/usr/bin/env bash

# =============================================================================
# Повышение привилегий (sudo / doas / run0)
# =============================================================================

[[ -n "${_ZL_ELEVATE_LOADED:-}" ]] && return 0
_ZL_ELEVATE_LOADED=1

_ELEVATE_CMD=""
_ELEVATE_DETECTED=false

# Определяет доступный инструмент. Пустая строка = уже root.
_detect_elevate_cmd() {
    if [[ $EUID -eq 0 ]]; then
        echo ""
        return 0
    fi

    if command -v doas >/dev/null 2>&1 && doas -n true 2>/dev/null; then
        echo "doas"
        return 0
    fi

    if command -v sudo >/dev/null 2>&1; then
        echo "sudo"
        return 0
    fi

    if command -v run0 >/dev/null 2>&1; then
        echo "run0"
        return 0
    fi

    return 1
}

get_elevate_cmd() {
    if [[ "$_ELEVATE_DETECTED" != true ]]; then
        _ELEVATE_CMD=$(_detect_elevate_cmd) || {
            echo "Ошибка: не найден sudo, doas или run0 для повышения привилегий" >&2
            return 1
        }
        _ELEVATE_DETECTED=true
    fi
    echo "$_ELEVATE_CMD"
}

# Выполняет команду с правами root
elevate() {
    local cmd
    cmd=$(get_elevate_cmd) || return 1

    if [[ -n "$cmd" ]]; then
        "$cmd" "$@"
    else
        "$@"
    fi
}

check_elevate_available() {
    get_elevate_cmd >/dev/null 2>&1
}

is_root() {
    [[ $EUID -eq 0 ]]
}

# Заранее запрашивает пароль, чтобы он не всплыл посреди длинной операции
elevate_cache_credentials() {
    local cmd
    cmd=$(get_elevate_cmd) || return 1
    [[ "$cmd" == "sudo" ]] && sudo -v
    return 0
}

# Проверяет, работает ли elevate без пароля (нужно автоподбору)
elevate_is_passwordless() {
    local cmd
    cmd=$(get_elevate_cmd) || return 1
    [[ -z "$cmd" ]] && return 0
    case "$cmd" in
        sudo) sudo -n true 2>/dev/null ;;
        doas) doas -n true 2>/dev/null ;;
        *)    return 1 ;;
    esac
}
