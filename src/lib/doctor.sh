#!/usr/bin/env bash

# =============================================================================
# Диагностика окружения: что мешает zapret работать
# =============================================================================

[[ -n "${_ZL_DOCTOR_LOADED:-}" ]] && return 0
_ZL_DOCTOR_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"
source "$(dirname "${BASH_SOURCE[0]}")/elevate.sh"
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/firewall.sh"
source "$(dirname "${BASH_SOURCE[0]}")/strategy.sh"
source "$(dirname "${BASH_SOURCE[0]}")/ipswitch.sh"
source "$(dirname "${BASH_SOURCE[0]}")/runner.sh"

_DOCTOR_FAILS=0
_DOCTOR_WARNS=0

_chk_ok()   { echo "  ${C_GREEN}[ OK ]${C_NC} $*"; }
_chk_warn() { echo "  ${C_YELLOW}[WARN]${C_NC} $*"; _DOCTOR_WARNS=$((_DOCTOR_WARNS + 1)); }
_chk_fail() { echo "  ${C_RED}[FAIL]${C_NC} $*"; _DOCTOR_FAILS=$((_DOCTOR_FAILS + 1)); }

run_doctor() {
    _DOCTOR_FAILS=0
    _DOCTOR_WARNS=0

    print_header "Диагностика zapret-linux"

    # --- Система ---
    echo "Система:"
    _chk_ok "$(uname -srm)"
    if [[ -r /etc/os-release ]]; then
        _chk_ok "$(grep -m1 '^PRETTY_NAME=' /etc/os-release | cut -d'"' -f2)"
    fi
    _chk_ok "bash ${BASH_VERSION}"

    # --- Права ---
    echo
    echo "Права:"
    if is_root; then
        _chk_ok "Запущено от root"
    elif elevate_is_passwordless; then
        _chk_ok "Повышение прав ($(get_elevate_cmd)) работает без пароля"
    elif check_elevate_available; then
        _chk_warn "Повышение прав ($(get_elevate_cmd)) требует пароль — автоподбор будет его спрашивать"
        echo "         Исправить: ./zapret.sh setup-permissions"
    else
        _chk_fail "Не найден sudo/doas и скрипт запущен не от root"
    fi

    # --- Утилиты ---
    echo
    echo "Утилиты:"
    local t
    for t in git curl awk sed grep find tar; do
        if command -v "$t" >/dev/null 2>&1; then
            _chk_ok "$t"
        else
            _chk_fail "$t не установлен"
        fi
    done

    # --- Файрвол ---
    echo
    echo "Файрвол:"
    local backends
    backends=$(list_working_backends | paste -sd', ' -)
    if [[ -n "$backends" ]]; then
        _chk_ok "Доступные бэкенды: $backends"
        _chk_ok "Будет использован: $(FIREWALL_BACKEND=auto detect_firewall_backend 2>/dev/null)"
    else
        _chk_fail "Нет ни nft, ни iptables"
    fi

    if command -v nft >/dev/null 2>&1; then
        if elevate nft list tables >/dev/null 2>&1; then
            _chk_ok "nft выполняется с правами root"
        else
            _chk_fail "nft не может прочитать таблицы (нет прав или не работает в этом окружении)"
        fi
    fi

    # --- Ядро ---
    echo
    echo "Ядро:"
    if [[ -e /proc/net/netfilter/nfnetlink_queue ]]; then
        _chk_ok "NFQUEUE доступна (/proc/net/netfilter/nfnetlink_queue)"
    elif elevate modprobe nfnetlink_queue 2>/dev/null; then
        _chk_ok "Модуль nfnetlink_queue загружен"
    else
        _chk_warn "Не удалось подтвердить поддержку NFQUEUE. Если zapret не работает — проверьте модуль nfnetlink_queue"
    fi

    if [[ -e /proc/sys/net/netfilter/nf_conntrack_max ]]; then
        _chk_ok "conntrack активен"
    else
        _chk_warn "conntrack не обнаружен — правила 'ct original packets 1-6' могут не сработать"
    fi

    if [[ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null)" == "1" ]]; then
        _chk_warn "IPv6 отключён в системе"
    else
        _chk_ok "IPv6 включён"
    fi

    # --- Зависимости проекта ---
    echo
    echo "Зависимости проекта:"
    if [[ -x "$NFQWS_PATH" ]]; then
        local ver
        ver=$("$NFQWS_PATH" --version 2>&1 | head -n1)
        _chk_ok "nfqws: $ver"
        if ! "$NFQWS_PATH" --dry-run --qnum=1 --dpi-desync=fake >/dev/null 2>&1; then
            _chk_fail "nfqws не запускается (возможно, бинарник для другой архитектуры)"
        fi
    else
        _chk_fail "Бинарник nfqws отсутствует: $NFQWS_PATH  ->  ./zapret.sh download-deps --default"
    fi

    if [[ -d "$REPO_DIR" ]]; then
        local count
        count=$(get_strategies | wc -l)
        _chk_ok "Стратегий найдено: $count"
        if ls "$REPO_DIR"/lua/*.lua >/dev/null 2>&1; then
            _chk_fail "Версия стратегий рассчитана на winws2/lua — nfqws её не поддерживает"
            echo "         Исправить: ./zapret.sh download-deps --default"
        fi
    else
        _chk_fail "Каталог стратегий отсутствует: $REPO_DIR  ->  ./zapret.sh download-deps --default"
    fi

    if [[ -d "$REPO_DIR/lists" ]]; then
        _chk_ok "Режим ipset: $(get_mode_ipset 2>/dev/null)"
    fi

    # --- Конфигурация ---
    echo
    echo "Конфигурация:"
    if check_conf_file; then
        _chk_ok "conf.env корректен"
        ( # в подоболочке, чтобы не затирать переменные вызывающего
          source "$CONF_FILE"
          echo "         strategy=$strategy interface=$interface gamefiltertcp=$gamefiltertcp gamefilterudp=$gamefilterudp"
        )
    else
        _chk_warn "conf.env отсутствует или неполный -> ./zapret.sh config edit"
    fi

    # --- Конфликты ---
    echo
    echo "Возможные конфликты:"
    local conflicts=0
    local p
    for p in winws tpws goodbyedpi byedpi ciadpi sing-box xray v2ray; do
        if pgrep -x "$p" >/dev/null 2>&1; then
            _chk_warn "Запущен $p — может мешать проверке стратегий"
            conflicts=1
        fi
    done
    if elevate nft list ruleset 2>/dev/null | grep -q "queue.*to 200\b"; then
        _chk_warn "Найдены чужие правила NFQUEUE (возможно, установлен системный zapret)"
        conflicts=1
    fi
    [[ $conflicts -eq 0 ]] && _chk_ok "Конфликтующих процессов не обнаружено"

    # --- Текущее состояние ---
    echo
    echo "Текущее состояние:"
    if nfqws_is_running 2>/dev/null; then
        _chk_ok "nfqws запущен (PID $(nfqws_pid))"
    else
        _chk_ok "nfqws не запущен"
    fi

    # --- Итог ---
    echo
    if [[ $_DOCTOR_FAILS -gt 0 ]]; then
        echo "${C_RED}Критичных проблем: $_DOCTOR_FAILS${C_NC}, предупреждений: $_DOCTOR_WARNS"
        return 1
    elif [[ $_DOCTOR_WARNS -gt 0 ]]; then
        echo "${C_YELLOW}Критичных проблем нет, предупреждений: $_DOCTOR_WARNS${C_NC}"
        return 0
    fi

    echo "${C_GREEN}Всё в порядке.${C_NC}"
    return 0
}
