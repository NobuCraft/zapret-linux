#!/usr/bin/env bash

# =============================================================================
# Переключение режима ipset (какой трафик вообще попадает под стратегию)
#
#   Loaded — список IP из ipset-all.txt + hostlist'ы
#   Any    — ipset пуст => стратегия применяется ко всему трафику на портах
#   None   — в ipset заглушка => работают только hostlist'ы
# =============================================================================

[[ -n "${_ZL_IPSWITCH_LOADED:-}" ]] && return 0
_ZL_IPSWITCH_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"

_ipset_file()  { echo "$REPO_DIR/lists/ipset-all.txt"; }
_ipset_backup() { echo "$REPO_DIR/lists/ipset-all.txt.backup"; }

# Текущий режим
get_mode_ipset() {
    local ipset backup
    ipset=$(_ipset_file)

    if [[ ! -d "$REPO_DIR/lists" ]]; then
        echo "$IPSET_UNSUPPORTED"
        return 0
    fi

    [[ -f "$ipset" ]] || : > "$ipset"

    if grep -q "203.0.113.113/32" "$ipset" 2>/dev/null; then
        echo "$IPSET_NONE"
    elif [[ ! -s "$ipset" ]]; then
        echo "$IPSET_ANY"
    else
        echo "$IPSET_LOADED"
    fi
}

switch_to_none() {
    local ipset backup
    ipset=$(_ipset_file); backup=$(_ipset_backup)

    [[ -d "$REPO_DIR/lists" ]] || { log_err "$IPSET_UNSUPPORTED"; return 1; }

    # Бэкапим только непустой боевой список
    if [[ -s "$ipset" ]] && ! grep -q "203.0.113.113/32" "$ipset"; then
        cp -f "$ipset" "$backup"
    fi
    echo "203.0.113.113/32" > "$ipset"
    return 0
}

switch_to_any() {
    local ipset backup
    ipset=$(_ipset_file); backup=$(_ipset_backup)

    [[ -d "$REPO_DIR/lists" ]] || { log_err "$IPSET_UNSUPPORTED"; return 1; }

    if [[ -s "$ipset" ]] && ! grep -q "203.0.113.113/32" "$ipset"; then
        cp -f "$ipset" "$backup"
    fi
    : > "$ipset"
    return 0
}

switch_to_loaded() {
    local ipset backup
    ipset=$(_ipset_file); backup=$(_ipset_backup)

    [[ -d "$REPO_DIR/lists" ]] || { log_err "$IPSET_UNSUPPORTED"; return 1; }

    if [[ -f "$backup" ]]; then
        cp -f "$backup" "$ipset"
        return 0
    fi

    log_err "Бэкап ipset не найден. Переустановите стратегии: ./zapret.sh download-deps --default"
    return 1
}

# Установить конкретный режим по его названию
set_mode_ipset() {
    local mode="$1"
    case "$mode" in
        "$IPSET_NONE")   switch_to_none ;;
        "$IPSET_ANY")    switch_to_any ;;
        "$IPSET_LOADED") switch_to_loaded ;;
        *) log_err "Неизвестный режим ipset: $mode"; return 1 ;;
    esac
}

# Циклическое переключение Loaded -> Any -> None -> Loaded
cycle_mode_ipset() {
    local mode
    mode=$(get_mode_ipset)

    case "$mode" in
        "$IPSET_UNSUPPORTED")
            show_error "$IPSET_UNSUPPORTED. Смените версию стратегий на более новую."
            return 1
            ;;
        "$IPSET_LOADED") switch_to_any ;;
        "$IPSET_ANY")    switch_to_none ;;
        *)               switch_to_loaded ;;
    esac

    echo "Выбранный режим — $(get_mode_ipset)"
    return 0
}
