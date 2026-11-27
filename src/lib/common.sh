#!/usr/bin/env bash

# =============================================================================
# Общие функции: зависимости, конфигурация, служебные помощники
# =============================================================================

[[ -n "${_ZL_COMMON_LOADED:-}" ]] && return 0
_ZL_COMMON_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"
source "$(dirname "${BASH_SOURCE[0]}")/elevate.sh"

# -----------------------------------------------------------------------------
# Зависимости
# -----------------------------------------------------------------------------

check_dependencies() {
    # nft/iptables часто живут только в sbin
    export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"

    if [[ -z "${BASH_VERSINFO[0]}" ]] || \
       (( BASH_VERSINFO[0] < 4 )) || \
       (( BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 3 )); then
        handle_error "Требуется bash >= 4.3 (текущая: ${BASH_VERSION})"
    fi

    local dep missing=()
    for dep in git grep sed awk curl find tar; do
        command -v "$dep" >/dev/null 2>&1 || missing+=("$dep")
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        handle_error "Не установлены утилиты: ${missing[*]}"
    fi

    if ! command -v nft >/dev/null 2>&1 && ! command -v iptables >/dev/null 2>&1; then
        handle_error "Не установлен nftables или iptables. Установите один из них."
    fi

    mkdir -p "$STATE_DIR" 2>/dev/null || true
}

# -----------------------------------------------------------------------------
# Конфигурация
# -----------------------------------------------------------------------------

# Проверка, что conf.env есть и содержит обязательные поля
check_conf_file() {
    local conf_file="${1:-$CONF_FILE}"

    [[ -f "$conf_file" ]] || return 1

    local field
    for field in interface gamefiltertcp gamefilterudp strategy; do
        grep -q "^${field}=[^[:space:]]" "$conf_file" || return 1
    done

    # firewall_backend опционален
    grep -q "^firewall_backend=" "$conf_file" || echo "firewall_backend=auto" >> "$conf_file"

    return 0
}

load_config() {
    local conf_file="${1:-$CONF_FILE}"

    [[ -f "$conf_file" ]] || handle_error "Файл конфигурации $conf_file не найден"

    # shellcheck disable=SC1090
    source "$conf_file"

    if [[ -z "$interface" || -z "$gamefiltertcp" || -z "$gamefilterudp" || -z "$strategy" ]]; then
        handle_error "Отсутствуют обязательные параметры в $conf_file"
    fi

    FIREWALL_BACKEND="${firewall_backend:-auto}"
}

write_config() {
    local _strategy="$1"
    local _interface="${2:-any}"
    local _gf_tcp="${3:-false}"
    local _gf_udp="${4:-false}"
    local _backend="${5:-auto}"

    cat > "$CONF_FILE" <<EOF
# Конфигурация zapret-linux
interface=$_interface
gamefiltertcp=$_gf_tcp
gamefilterudp=$_gf_udp
strategy=$_strategy
firewall_backend=$_backend
EOF
}

# Создаёт конфиг, если его нет (спрашивает пользователя)
ensure_config_exists() {
    if check_conf_file; then
        return 0
    fi

    if [[ "${NONINTERACTIVE:-false}" == "true" ]]; then
        log_err "Конфигурация отсутствует или неполная ($CONF_FILE)"
        return 1
    fi

    read -r -p "Конфигурация отсутствует или неполная. Создать сейчас? (y/n): " answer
    if [[ "$answer" =~ ^[Yy]$ ]]; then
        create_conf_file
    else
        echo "Операция отменена."
        return 1
    fi

    check_conf_file || { show_error "Конфигурация всё ещё некорректна."; return 1; }
    return 0
}

# -----------------------------------------------------------------------------
# Сетевые интерфейсы
# -----------------------------------------------------------------------------

list_interfaces() {
    local ifaces=()
    local i
    for i in /sys/class/net/*; do
        [[ -e "$i" ]] || continue
        ifaces+=("$(basename "$i")")
    done
    printf '%s\n' "${ifaces[@]}"
}

# Интерфейс маршрута по умолчанию (для подсказок)
default_interface() {
    local iface=""
    if command -v ip >/dev/null 2>&1; then
        iface=$(ip route show default 2>/dev/null | awk '/default/ {print $5; exit}')
    fi
    echo "${iface:-any}"
}

interface_exists() {
    [[ "$1" == "any" ]] && return 0
    [[ -e "/sys/class/net/$1" ]]
}

# -----------------------------------------------------------------------------
# Пользовательские списки
# -----------------------------------------------------------------------------

# Создаёт user-lists и связывает их со списками стратегий жёсткими ссылками
sync_user_lists() {
    [[ -d "$REPO_DIR/lists" ]] || return 0

    mkdir -p "$USER_LISTS_DIR"

    local f
    for f in ipset-exclude-user.txt list-general-user.txt list-exclude-user.txt; do
        [[ -f "$USER_LISTS_DIR/$f" ]] || : > "$USER_LISTS_DIR/$f"
        chmod 644 "$USER_LISTS_DIR/$f" 2>/dev/null || true
        # Жёсткая ссылка (не символическая) — nfqws может работать без прав на /home
        ln -f "$USER_LISTS_DIR/$f" "$REPO_DIR/lists/$f" 2>/dev/null || \
            cp -f "$USER_LISTS_DIR/$f" "$REPO_DIR/lists/$f" 2>/dev/null || true
    done
}

# -----------------------------------------------------------------------------
# Прочее
# -----------------------------------------------------------------------------

# Безопасное чтение ответа с дефолтом: ask_yes_no "Текст?" "y"
ask_yes_no() {
    local prompt="$1"
    local default="${2:-n}"
    local hint="[y/N]"
    [[ "$default" == "y" ]] && hint="[Y/n]"

    if [[ "${NONINTERACTIVE:-false}" == "true" ]]; then
        [[ "$default" == "y" ]]
        return $?
    fi

    local answer
    read -r -p "$prompt $hint: " answer
    answer="${answer:-$default}"
    [[ "$answer" =~ ^[YyДд1]$ ]]
}

# Человекочитаемый размер
human_size() {
    local bytes="$1"
    awk -v b="$bytes" 'BEGIN {
        split("B KB MB GB", u, " ")
        i = 1
        while (b >= 1024 && i < 4) { b /= 1024; i++ }
        printf "%.1f %s", b, u[i]
    }'
}
