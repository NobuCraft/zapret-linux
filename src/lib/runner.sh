#!/usr/bin/env bash

# =============================================================================
# Запуск и остановка zapret (nfqws + правила файрвола)
# =============================================================================

[[ -n "${_ZL_RUNNER_LOADED:-}" ]] && return 0
_ZL_RUNNER_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"
source "$(dirname "${BASH_SOURCE[0]}")/elevate.sh"
source "$(dirname "${BASH_SOURCE[0]}")/strategy.sh"
source "$(dirname "${BASH_SOURCE[0]}")/firewall.sh"

# -----------------------------------------------------------------------------
# Состояние nfqws
# -----------------------------------------------------------------------------

nfqws_pid() {
    local pid=""

    if [[ -f "$PID_FILE" ]]; then
        pid=$(cat "$PID_FILE" 2>/dev/null)
        if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
            echo "$pid"
            return 0
        fi
    fi

    pid=$(pgrep -f "$NFQWS_PATH" 2>/dev/null | head -n1)
    [[ -z "$pid" ]] && pid=$(pgrep -x nfqws 2>/dev/null | head -n1)

    [[ -n "$pid" ]] && { echo "$pid"; return 0; }
    return 1
}

nfqws_is_running() {
    nfqws_pid >/dev/null 2>&1
}

check_nfqws_status() {
    local pid
    if pid=$(nfqws_pid); then
        echo "Демон nfqws запущен (PID $pid)."
        return 0
    fi
    echo "Демон nfqws не запущен."
    return 1
}

stop_nfqws() {
    local pid
    if [[ -f "$PID_FILE" ]]; then
        pid=$(cat "$PID_FILE" 2>/dev/null)
        if [[ -n "$pid" ]]; then
            elevate kill "$pid" 2>/dev/null
        fi
        elevate rm -f "$PID_FILE" 2>/dev/null
    fi

    elevate pkill -f "$NFQWS_PATH" 2>/dev/null
    elevate pkill -x nfqws 2>/dev/null

    # Даём процессу завершиться, при необходимости добиваем
    local i
    for i in 1 2 3 4 5; do
        nfqws_is_running || return 0
        sleep 0.2
    done

    elevate pkill -9 -f "$NFQWS_PATH" 2>/dev/null
    elevate pkill -9 -x nfqws 2>/dev/null
    return 0
}

# -----------------------------------------------------------------------------
# Запуск nfqws с разобранными аргументами стратегии
# -----------------------------------------------------------------------------
start_nfqws() {
    [[ -x "$NFQWS_PATH" ]] || {
        log_err "Бинарник nfqws не найден или не исполняемый: $NFQWS_PATH"
        log_err "Запустите: ./zapret.sh download-deps --default"
        return 1
    }

    mkdir -p "$STATE_DIR" 2>/dev/null || true

    local full_params=(
        "$NFQWS_PATH"
        --daemon
        --pidfile="$PID_FILE"
        --dpi-desync-fwmark="$NFT_MARK"
        --qnum="$NFT_QUEUE_NUM"
    )
    full_params+=("${STRAT_ARGS[@]}")

    debug_log "nfqws: ${full_params[*]}"

    # Рабочий каталог — каталог стратегий: относительные пути внутри .bat
    local prev_pwd="$PWD"
    cd "$REPO_DIR" 2>/dev/null || cd "$BASE_DIR" || true

    if ! elevate "${full_params[@]}"; then
        cd "$prev_pwd" || true
        log_err "Не удалось запустить nfqws"
        return 1
    fi
    cd "$prev_pwd" || true

    # nfqws с --daemon отдаёт управление сразу, pid-файл появляется чуть позже
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        nfqws_is_running && return 0
        sleep 0.1
    done

    log_err "nfqws запустился и сразу завершился"
    return 1
}

# -----------------------------------------------------------------------------
# Полный цикл применения стратегии
#
# zapret_apply <strategy> <interface> <gf_tcp> <gf_udp>
# -----------------------------------------------------------------------------
zapret_apply() {
    local strategy_name="$1"
    local iface="${2:-any}"
    local gf_tcp="${3:-false}"
    local gf_udp="${4:-false}"

    local strategy_path
    strategy_path=$(get_strategy_path "$strategy_name")
    [[ -n "$strategy_path" ]] || { log_err "Стратегия не найдена: $strategy_name"; return 1; }

    if ! parse_strategy_file "$strategy_path" "$gf_tcp" "$gf_udp"; then
        log_err "Стратегия $strategy_name не поддерживается: $STRAT_UNSUPPORTED"
        return 1
    fi

    local w
    for w in "${STRAT_WARNINGS[@]}"; do
        log_warn "$strategy_name: $w"
    done

    # Предварительная проверка аргументов самим nfqws
    if [[ -x "$NFQWS_PATH" ]] && ! strategy_dry_run; then
        log_err "nfqws отклонил параметры стратегии $strategy_name:"
        echo "$STRAT_DRYRUN_OUTPUT" >&2
        return 1
    fi

    # Останавливаем предыдущий экземпляр и снимаем правила любого бэкенда
    stop_nfqws
    firewall_clear_all

    local backend
    backend=$(current_backend_name)
    log "Настройка файрвола ($backend): TCP=${STRAT_TCP_PORTS:-—} UDP=${STRAT_UDP_PORTS:-—} iface=$iface"

    if ! firewall_setup "$STRAT_TCP_PORTS" "$STRAT_UDP_PORTS" "$iface"; then
        # Настройка могла оборваться на полпути — убираем недоделанное
        firewall_clear_all
        return 1
    fi

    log "Запуск nfqws (профилей: $STRAT_PROFILES)..."
    if ! start_nfqws; then
        firewall_clear_all
        return 1
    fi

    mkdir -p "$STATE_DIR" 2>/dev/null || true
    cat > "$RUN_STATE_FILE" <<EOF
strategy=$strategy_name
interface=$iface
gamefiltertcp=$gf_tcp
gamefilterudp=$gf_udp
backend=$backend
tcp_ports=$STRAT_TCP_PORTS
udp_ports=$STRAT_UDP_PORTS
started=$(date '+%Y-%m-%d %H:%M:%S')
EOF

    log_ok "Стратегия $strategy_name применена"
    return 0
}

# Останавливает nfqws и снимает правила
zapret_teardown() {
    local quiet="${1:-false}"

    [[ "$quiet" == "true" ]] || log "Остановка nfqws..."
    stop_nfqws

    [[ "$quiet" == "true" ]] || log "Очистка правил файрвола..."
    firewall_clear_all

    rm -f "$RUN_STATE_FILE" 2>/dev/null
    [[ "$quiet" == "true" ]] || log_ok "Очистка завершена"
    return 0
}

# Совместимость с именами из прежней версии
stop_zapret() { zapret_teardown "$@"; }

# -----------------------------------------------------------------------------
# Статус
# -----------------------------------------------------------------------------
zapret_status() {
    print_header "Состояние zapret"

    local pid
    if pid=$(nfqws_pid); then
        echo "nfqws:     ${C_GREEN}запущен${C_NC} (PID $pid)"
    else
        echo "nfqws:     ${C_RED}не запущен${C_NC}"
    fi

    if [[ -f "$RUN_STATE_FILE" ]]; then
        echo
        echo "Активная конфигурация:"
        sed 's/^/  /' "$RUN_STATE_FILE"
    fi

    echo
    echo "Правила файрвола:"
    firewall_status_all 2>/dev/null | sed 's/^/  /'

    echo
    if [[ -f "$CONF_FILE" ]]; then
        echo "conf.env:"
        grep -v '^#' "$CONF_FILE" | grep -v '^$' | sed 's/^/  /'
    else
        echo "conf.env: отсутствует"
    fi
}
