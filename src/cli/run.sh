#!/usr/bin/env bash

# =============================================================================
# CLI: запуск zapret
# =============================================================================

show_run_usage() {
    cat <<EOF
Использование: zapret.sh run [опции]

Запускает zapret в текущем терминале (Ctrl+C — остановить и очистить правила).

Опции:
    -c, --config FILE           Загрузить параметры из файла
    -s, --strategy NAME         Стратегия (.bat)
    -i, --interface NAME        Сетевой интерфейс (по умолчанию: any)
    -fb, --firewall-backend B   Бэкенд файрвола: auto, nftables, iptables
    -gt, --gamefiltertcp        Включить GameFilter для TCP
    -gu, --gamefilterudp        Включить GameFilter для UDP
    -b, --background            Применить и выйти (не держать терминал)
    -h, --help                  Эта справка

Режимы:
    zapret.sh run                          интерактивный выбор параметров
    zapret.sh run --config conf.env        из файла конфигурации
    zapret.sh run -s general.bat -i eth0   прямые параметры
EOF
}

run_zapret_command() {
    local use_config="" use_strategy="" use_interface="any"
    local use_gf_tcp="false" use_gf_udp="false" use_backend=""
    local background=false
    local interactive=true

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -c|--config)             use_config="$2"; interactive=false; shift 2 ;;
            -s|--strategy)           use_strategy="$2"; interactive=false; shift 2 ;;
            -i|--interface)          use_interface="$2"; shift 2 ;;
            -fb|--firewall-backend)  use_backend="$2"; shift 2 ;;
            -gt|--gamefiltertcp)     use_gf_tcp="true"; shift ;;
            -gu|--gamefilterudp)     use_gf_udp="true"; shift ;;
            -b|--background)         background=true; shift ;;
            -h|--help)               show_run_usage; return 0 ;;
            *) echo "Неизвестная опция: $1"; show_run_usage; return 1 ;;
        esac
    done

    if [[ ! -d "$REPO_DIR" ]]; then
        log_err "Каталог стратегий не найден: $REPO_DIR"
        echo "Запустите: ./zapret.sh download-deps --default"
        return 1
    fi

    if [[ -n "$use_config" ]]; then
        [[ -f "$use_config" ]] || { log_err "Файл конфигурации не найден: $use_config"; return 1; }
        log "Загрузка конфигурации: $use_config"
        load_config "$use_config"
        [[ -n "$use_backend" ]] && FIREWALL_BACKEND="$use_backend"

    elif [[ -n "$use_strategy" ]]; then
        local normalized
        if normalized=$(normalize_strategy "$use_strategy"); then
            use_strategy="$normalized"
        fi
        strategy="$use_strategy"
        interface="$use_interface"
        gamefiltertcp="$use_gf_tcp"
        gamefilterudp="$use_gf_udp"
        FIREWALL_BACKEND="${use_backend:-auto}"

    elif [[ "$interactive" == true ]]; then
        print_header "Интерактивный запуск zapret"

        local interfaces=("any")
        mapfile -t -O 1 interfaces < <(list_interfaces)
        echo "Сетевые интерфейсы (рекомендуется any, либо $(default_interface)):"
        select interface in "${interfaces[@]}"; do
            [[ -n "$interface" ]] && break
            echo "Неверный выбор."
        done

        echo
        ask_yes_no "Включить GameFilter TCP?" "n" && gamefiltertcp="true" || gamefiltertcp="false"
        ask_yes_no "Включить GameFilter UDP?" "n" && gamefilterudp="true" || gamefilterudp="false"

        echo
        echo "Бэкенд файрвола:"
        local backends=() i=1 fw_choice
        echo "  $i) auto (автоопределение)"
        while IFS= read -r b; do
            i=$((i + 1))
            backends+=("$b")
            echo "  $i) $b"
        done < <(list_available_backends)
        read -r -p "Ваш выбор [1]: " fw_choice
        FIREWALL_BACKEND="auto"
        if [[ "$fw_choice" =~ ^[0-9]+$ ]] && (( fw_choice > 1 && fw_choice <= i )); then
            FIREWALL_BACKEND="${backends[$((fw_choice - 2))]}"
        fi

        echo
        select_strategy_interactive
        strategy="$selected_strategy"
    fi

    zapret_apply "$strategy" "${interface:-any}" "${gamefiltertcp:-false}" "${gamefilterudp:-false}" || return 1

    if [[ "$background" == true ]]; then
        echo
        echo "zapret работает в фоне. Остановить: ./zapret.sh kill"
        return 0
    fi

    echo
    echo "zapret запущен. Нажмите Ctrl+C для остановки..."
    trap 'echo; zapret_teardown; exit 0' INT TERM

    # Держим терминал и приглядываем за демоном
    while true; do
        sleep 2
        if ! nfqws_is_running; then
            log_err "Процесс nfqws неожиданно завершился"
            firewall_clear_all
            return 1
        fi
    done
}

# Режим демона (вызывается системным сервисом)
run_daemon() {
    check_conf_file || handle_error "Конфигурация $CONF_FILE отсутствует или неполная"
    run_zapret_command --config "$CONF_FILE"
}
