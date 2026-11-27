#!/usr/bin/env bash

# =============================================================================
# Настройка работы без пароля (sudoers / doas)
# =============================================================================

[[ -n "${_ZL_PERMISSIONS_LOADED:-}" ]] && return 0
_ZL_PERMISSIONS_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"
source "$(dirname "${BASH_SOURCE[0]}")/elevate.sh"

SUDOERS_FILE="/etc/sudoers.d/zapret"
DOAS_CONF="/etc/doas.conf"

get_cmd_path() {
    command -v "$1" 2>/dev/null || echo "/usr/sbin/$1"
}

generate_sudoers_content() {
    local user="$1"
    local nfqws_path="${2:-$NFQWS_PATH}"
    local nft_path iptables_path ip6tables_path pkill_path kill_path

    nft_path=$(get_cmd_path nft)
    iptables_path=$(get_cmd_path iptables)
    ip6tables_path=$(get_cmd_path ip6tables)
    pkill_path=$(get_cmd_path pkill)
    kill_path=$(get_cmd_path kill)

    cat <<EOF
# zapret-linux — NOPASSWD для $user
# Файл: $SUDOERS_FILE

$user ALL=(root) NOPASSWD: $nft_path *
$user ALL=(root) NOPASSWD: $iptables_path *
$user ALL=(root) NOPASSWD: $ip6tables_path *
$user ALL=(root) NOPASSWD: $nfqws_path *
$user ALL=(root) NOPASSWD: $pkill_path -f $nfqws_path
$user ALL=(root) NOPASSWD: $pkill_path -9 -f $nfqws_path
$user ALL=(root) NOPASSWD: $pkill_path -x nfqws
$user ALL=(root) NOPASSWD: $pkill_path -9 -x nfqws
EOF
}

setup_sudoers() {
    local user="${1:-$USER}"

    echo "Настройка sudoers для $user..."

    [[ -d /etc/sudoers.d ]] || { log_err "/etc/sudoers.d не существует"; return 1; }

    local content tmp
    content=$(generate_sudoers_content "$user" "$NFQWS_PATH")

    echo
    echo "Будет создан $SUDOERS_FILE:"
    echo "─────────────────────────────────────────"
    echo "$content"
    echo "─────────────────────────────────────────"
    echo

    if ! ask_yes_no "Создать?" "y"; then
        echo "Отменено"
        return 0
    fi

    tmp=$(mktemp)
    echo "$content" > "$tmp"

    # Сначала проверяем синтаксис, только потом ставим файл на место
    if command -v visudo >/dev/null 2>&1; then
        if ! visudo -c -f "$tmp" >/dev/null 2>&1; then
            rm -f "$tmp"
            log_err "Ошибка синтаксиса sudoers, файл не создан"
            return 1
        fi
    fi

    elevate install -m 0440 -o root -g root "$tmp" "$SUDOERS_FILE" || {
        rm -f "$tmp"
        log_err "Не удалось записать $SUDOERS_FILE"
        return 1
    }
    rm -f "$tmp"

    log_ok "Готово: $SUDOERS_FILE"
    return 0
}

generate_doas_rules() {
    local user="$1"
    local nfqws_path="${2:-$NFQWS_PATH}"
    local nft_path iptables_path ip6tables_path

    nft_path=$(get_cmd_path nft)
    iptables_path=$(get_cmd_path iptables)
    ip6tables_path=$(get_cmd_path ip6tables)

    cat <<EOF
# zapret-linux — nopass для $user
permit nopass $user as root cmd $nft_path
permit nopass $user as root cmd $iptables_path
permit nopass $user as root cmd $ip6tables_path
permit nopass $user as root cmd $nfqws_path
permit nopass $user as root cmd pkill
EOF
}

setup_doas() {
    local user="${1:-$USER}"

    echo "Настройка doas для $user..."

    local rules
    rules=$(generate_doas_rules "$user" "$NFQWS_PATH")

    echo
    echo "Будут добавлены в $DOAS_CONF:"
    echo "─────────────────────────────────────────"
    echo "$rules"
    echo "─────────────────────────────────────────"
    echo

    if ! ask_yes_no "Добавить?" "y"; then
        echo "Отменено"
        return 0
    fi

    if [[ -f "$DOAS_CONF" ]] && grep -q "# zapret-linux" "$DOAS_CONF"; then
        if ask_yes_no "Правила уже есть. Заменить?" "y"; then
            elevate sed -i '/# zapret-linux/,/^$/d' "$DOAS_CONF"
        else
            echo "Отменено"
            return 0
        fi
    fi

    { echo; echo "$rules"; } | elevate tee -a "$DOAS_CONF" >/dev/null || {
        log_err "Не удалось записать в $DOAS_CONF"
        return 1
    }

    log_ok "Правила добавлены в $DOAS_CONF"
    return 0
}

setup_permissions() {
    local user="${1:-$USER}"
    local system

    system=$(get_elevate_cmd) || { log_err "Не найден sudo или doas"; return 1; }

    echo "Настройка NOPASSWD для $user..."
    echo

    case "$system" in
        doas) setup_doas "$user" ;;
        *)    setup_sudoers "$user" ;;
    esac
}

remove_permissions() {
    local removed=false

    if [[ -f "$SUDOERS_FILE" ]]; then
        elevate rm -f "$SUDOERS_FILE"
        echo "Удалён $SUDOERS_FILE"
        removed=true
    fi

    if [[ -f "$DOAS_CONF" ]] && grep -q "# zapret-linux" "$DOAS_CONF"; then
        elevate sed -i '/# zapret-linux/,/^$/d' "$DOAS_CONF"
        echo "Удалены правила из $DOAS_CONF"
        removed=true
    fi

    $removed || echo "Настройки не найдены"
    return 0
}

show_permissions_status() {
    local system
    system=$(get_elevate_cmd 2>/dev/null) || system="none"
    [[ -z "$system" ]] && system="root (повышение не требуется)"

    echo "Механизм повышения прав: $system"
    echo

    if [[ -f "$SUDOERS_FILE" ]]; then
        echo "sudoers: $SUDOERS_FILE"
        echo "─────────────────────────────────────────"
        cat "$SUDOERS_FILE" 2>/dev/null || elevate cat "$SUDOERS_FILE"
        echo "─────────────────────────────────────────"
    else
        echo "sudoers: не настроен"
    fi

    echo

    if [[ -f "$DOAS_CONF" ]] && grep -q "# zapret-linux" "$DOAS_CONF"; then
        echo "doas: настроен"
        echo "─────────────────────────────────────────"
        grep -A6 "# zapret-linux" "$DOAS_CONF"
        echo "─────────────────────────────────────────"
    else
        echo "doas: не настроен"
    fi

    echo
    if elevate_is_passwordless; then
        log_ok "Повышение прав работает без пароля"
    else
        log_warn "Пароль всё ещё запрашивается (для автоподбора стратегий это неудобно)"
    fi
}
