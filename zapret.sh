#!/usr/bin/env bash

# =============================================================================
# zapret-linux — обход DPI-блокировок на Linux (nfqws + nftables/iptables)
#
# Адаптер стратегий Flowseal/zapret-discord-youtube под Linux
# на базе nfqws из проекта bol-van/zapret.
# =============================================================================

set -o pipefail

BASE_DIR="$(realpath "$(dirname "${BASH_SOURCE[0]}")")"
export BASE_DIR

# --- Библиотеки ---
source "$BASE_DIR/src/lib/constants.sh"
source "$BASE_DIR/src/lib/log.sh"
source "$BASE_DIR/src/lib/elevate.sh"
source "$BASE_DIR/src/lib/common.sh"
source "$BASE_DIR/src/lib/strategy.sh"
source "$BASE_DIR/src/lib/firewall.sh"
source "$BASE_DIR/src/lib/runner.sh"
source "$BASE_DIR/src/lib/download.sh"
source "$BASE_DIR/src/lib/desktop.sh"
source "$BASE_DIR/src/lib/permissions.sh"
source "$BASE_DIR/src/lib/ipswitch.sh"
source "$BASE_DIR/src/lib/doctor.sh"
source "$BASE_DIR/src/lib/autotune.sh"

# --- CLI-модули ---
source "$BASE_DIR/src/cli/menu.sh"
source "$BASE_DIR/src/cli/run.sh"
source "$BASE_DIR/src/cli/service.sh"
source "$BASE_DIR/src/cli/config.sh"
source "$BASE_DIR/src/cli/strategy.sh"
source "$BASE_DIR/src/cli/download.sh"
source "$BASE_DIR/src/cli/desktop.sh"
source "$BASE_DIR/src/cli/permissions.sh"
source "$BASE_DIR/src/cli/autotune.sh"

check_dependencies

# -----------------------------------------------------------------------------
# Разбор команды
# -----------------------------------------------------------------------------
case "${1:-}" in
    run)
        shift
        run_zapret_command "$@"
        ;;
    autotune|tune)
        shift
        handle_autotune_command "$@"
        ;;
    service)
        shift
        handle_service_command "$@"
        ;;
    config)
        shift
        handle_config_command "$@"
        ;;
    strategy|strategies)
        shift
        handle_strategy_command "$@"
        ;;
    download-deps|install-deps)
        shift
        handle_download_deps_command "$@"
        ;;
    desktop)
        shift
        handle_desktop_command "$@"
        ;;
    setup-permissions|permissions)
        shift
        handle_permissions_command "$@"
        ;;
    ipset)
        shift
        case "${1:-}" in
            status|"") echo "Режим ipset: $(get_mode_ipset)" ;;
            any|none|loaded)
                case "$1" in
                    any)    switch_to_any ;;
                    none)   switch_to_none ;;
                    loaded) switch_to_loaded ;;
                esac
                echo "Режим ipset: $(get_mode_ipset)"
                ;;
            cycle) cycle_mode_ipset ;;
            -h|--help)
                echo "Использование: zapret.sh ipset [status|any|none|loaded|cycle]"
                ;;
            *) echo "Неизвестный режим: $1"; exit 1 ;;
        esac
        ;;
    status)
        zapret_status
        ;;
    doctor)
        run_doctor
        ;;
    daemon)
        run_daemon
        ;;
    kill|stop)
        zapret_teardown
        ;;
    -h|--help|help)
        show_usage
        ;;
    -v|--version)
        echo "zapret-linux 1.0"
        [[ -x "$NFQWS_PATH" ]] && echo "nfqws: $("$NFQWS_PATH" --version 2>&1 | head -n1)"
        ;;
    "")
        run_interactive
        ;;
    *)
        echo "Неизвестная команда: $1"
        echo "Справка: $(basename "$0") --help"
        exit 1
        ;;
esac
