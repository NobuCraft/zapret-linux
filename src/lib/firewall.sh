#!/usr/bin/env bash

# =============================================================================
# Загрузчик бэкендов файрвола
#
# Добавление нового бэкенда:
#   1. Создать src/firewall-backends/NN-<name>.sh
#   2. Определить backend_check / backend_setup / backend_clear / backend_status
#   3. Автоопределение подхватит его само (порядок — по имени файла)
# =============================================================================

[[ -n "${_ZL_FIREWALL_LOADED:-}" ]] && return 0
_ZL_FIREWALL_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"
source "$(dirname "${BASH_SOURCE[0]}")/elevate.sh"

_BACKENDS_DIR="$(realpath "$(dirname "${BASH_SOURCE[0]}")/../firewall-backends")"
_LOADED_BACKEND=""

# "00-nftables" -> "nftables"
_canonical_name() {
    local base="$1"
    if [[ "$base" =~ ^[0-9][0-9]-(.*) ]]; then
        echo "${BASH_REMATCH[1]}"
    else
        echo "$base"
    fi
}

_find_backend_file() {
    local name="$1" f base clean
    for f in "$_BACKENDS_DIR"/*.sh; do
        [[ -f "$f" ]] || continue
        base=$(basename "$f" .sh)
        clean=$(_canonical_name "$base")
        if [[ "$clean" == "$name" ]]; then
            echo "$f"
            return 0
        fi
    done
    return 1
}

list_available_backends() {
    local f base
    for f in "$_BACKENDS_DIR"/*.sh; do
        [[ -f "$f" ]] || continue
        base=$(basename "$f" .sh)
        _canonical_name "$base"
    done
}

# Список бэкендов, реально доступных в системе
list_working_backends() {
    local f name
    for f in "$_BACKENDS_DIR"/*.sh; do
        [[ -f "$f" ]] || continue
        name=$(_canonical_name "$(basename "$f" .sh)")
        if ( source "$f" >/dev/null 2>&1; backend_check >/dev/null 2>&1 ); then
            echo "$name"
        fi
    done
}

detect_firewall_backend() {
    local backend="${FIREWALL_BACKEND:-auto}"

    if [[ "$backend" != "auto" ]]; then
        _find_backend_file "$backend" >/dev/null || \
            handle_error "Бэкенд '$backend' не найден в $_BACKENDS_DIR"
        echo "$backend"
        return 0
    fi

    local name
    name=$(list_working_backends | head -n1)
    [[ -n "$name" ]] || handle_error "Не найден ни один доступный бэкенд файрвола (нужен nft или iptables)"

    echo "$name"
}

load_firewall_backend() {
    [[ -n "$_LOADED_BACKEND" ]] && return 0

    local backend module
    backend=$(detect_firewall_backend) || return 1
    module=$(_find_backend_file "$backend") || handle_error "Модуль бэкенда не найден: $backend"

    # shellcheck disable=SC1090
    source "$module"

    backend_check || handle_error "Бэкенд $backend недоступен (не установлены нужные утилиты)"

    _LOADED_BACKEND="$backend"
    debug_log "Загружен бэкенд файрвола: $backend"
    return 0
}

current_backend_name() {
    echo "${_LOADED_BACKEND:-$(detect_firewall_backend 2>/dev/null)}"
}

firewall_setup() {
    load_firewall_backend || return 1
    backend_setup "$@" || { log_err "Ошибка при настройке $_LOADED_BACKEND"; return 1; }
    debug_log "Настройка $_LOADED_BACKEND завершена (TCP: ${1:-—}, UDP: ${2:-—})"
    return 0
}

firewall_clear() {
    load_firewall_backend || return 1
    backend_clear
    return 0
}

# Снимает правила всех доступных бэкендов.
# Нужно, когда прошлый запуск использовал другой бэкенд (или оборвался на полпути).
firewall_clear_all() {
    local f
    for f in "$_BACKENDS_DIR"/*.sh; do
        [[ -f "$f" ]] || continue
        (
            # shellcheck disable=SC1090
            source "$f" >/dev/null 2>&1 || exit 0
            backend_check >/dev/null 2>&1 || exit 0
            backend_clear >/dev/null 2>&1
        )
    done
    return 0
}

firewall_status() {
    load_firewall_backend || return 1
    backend_status
}

# Показывает правила всех бэкендов, где они есть
firewall_status_all() {
    local f name found=1 out
    for f in "$_BACKENDS_DIR"/*.sh; do
        [[ -f "$f" ]] || continue
        name=$(_canonical_name "$(basename "$f" .sh)")
        out=$(
            # shellcheck disable=SC1090
            source "$f" >/dev/null 2>&1 || exit 1
            backend_check >/dev/null 2>&1 || exit 1
            backend_status 2>/dev/null
        ) || continue
        echo "[$name]"
        echo "$out"
        found=0
    done

    [[ $found -ne 0 ]] && echo "Правила zapret не установлены."
    return $found
}
