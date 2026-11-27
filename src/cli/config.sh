#!/usr/bin/env bash

# =============================================================================
# CLI: управление конфигурацией
# =============================================================================

RESTART_SERVICE=true

# Интерактивное создание/редактирование conf.env
create_conf_file() {
    local is_editing=false
    if [[ -f "$CONF_FILE" ]]; then
        echo "Изменение конфигурации..."
        is_editing=true
    else
        echo "Конфигурация отсутствует. Создаём новую."
    fi

    local interfaces=("any")
    mapfile -t -O 1 interfaces < <(list_interfaces)
    [[ ${#interfaces[@]} -eq 0 ]] && { show_error "Не найдены сетевые интерфейсы"; return 1; }

    echo
    echo "Сетевые интерфейсы (рекомендуется any, маршрут по умолчанию: $(default_interface)):"
    local chosen_interface
    select chosen_interface in "${interfaces[@]}"; do
        [[ -n "$chosen_interface" ]] && break
        echo "Неверный выбор."
    done

    echo
    local gf_tcp gf_udp
    ask_yes_no "Включить GameFilter TCP?" "n" && gf_tcp="true" || gf_tcp="false"
    ask_yes_no "Включить GameFilter UDP?" "n" && gf_udp="true" || gf_udp="false"

    echo
    select_strategy_interactive
    local strategy_choice="$selected_strategy"

    echo
    echo "Бэкенд файрвола:"
    local backends=() i=1 fw_choice b
    echo "  $i) auto (автоопределение)"
    while IFS= read -r b; do
        i=$((i + 1))
        backends+=("$b")
        echo "  $i) $b"
    done < <(list_available_backends)
    read -r -p "Ваш выбор [1]: " fw_choice
    local fw_backend="auto"
    if [[ "$fw_choice" =~ ^[0-9]+$ ]] && (( fw_choice > 1 && fw_choice <= i )); then
        fw_backend="${backends[$((fw_choice - 2))]}"
    fi

    write_config "$strategy_choice" "$chosen_interface" "$gf_tcp" "$gf_udp" "$fw_backend"

    if [[ "$is_editing" == true ]]; then
        log_ok "Конфигурация обновлена."
        local svc_status=0
        if declare -F check_service_status >/dev/null; then
            check_service_status >/dev/null 2>&1 || svc_status=$?
            if [[ $svc_status -eq 2 ]] && ask_yes_no "Сервис активен. Перезапустить?" "y"; then
                restart_service
            fi
        fi
    else
        log_ok "Конфигурация записана в $CONF_FILE"
    fi

    echo
    show_config
    return 0
}

show_config() {
    if [[ -f "$CONF_FILE" ]]; then
        echo "Текущая конфигурация ($CONF_FILE):"
        echo
        grep -v '^$' "$CONF_FILE" | sed 's/^/  /'
        echo
    else
        echo "Файл конфигурации отсутствует: $CONF_FILE"
    fi
}

update_config() {
    local _strategy="$1"
    local _interface="${2:-any}"
    local _gf_tcp="$3"
    local _gf_udp="$4"
    local _backend="${5:-auto}"

    local normalized
    if ! normalized=$(normalize_strategy "$_strategy"); then
        log_err "Несуществующая стратегия: $_strategy"
        show_strategies
        return 1
    fi

    if ! interface_exists "$_interface"; then
        log_err "Несуществующий интерфейс: $_interface"
        echo "Доступные: any $(list_interfaces | paste -sd' ' -)"
        return 1
    fi

    write_config "$normalized" "$_interface" "$_gf_tcp" "$_gf_udp" "$_backend"
    log_ok "Конфигурация обновлена."
    show_config

    if [[ "$RESTART_SERVICE" == true ]] && declare -F restart_service >/dev/null; then
        local svc_status=0
        check_service_status >/dev/null 2>&1 || svc_status=$?
        [[ $svc_status -eq 2 || $svc_status -eq 3 ]] && restart_service
    fi
    return 0
}

show_config_usage() {
    cat <<EOF
Использование: zapret.sh config <команда> [опции]

Команды:
    show                         Показать текущую конфигурацию
    edit                         Интерактивное редактирование
    set <СТРАТЕГИЯ> [ИНТЕРФЕЙС]  Задать конфигурацию напрямую

Опции для set:
    -gt, --gamefiltertcp         Включить GameFilter TCP
    -gu, --gamefilterudp         Включить GameFilter UDP
    -fb, --firewall-backend B    Бэкенд: auto, nftables, iptables
    -n,  --norestart             Не перезапускать сервис

Примеры:
    zapret.sh config show
    zapret.sh config set general.bat
    zapret.sh config set general.bat eth0 -gt -gu
    zapret.sh config set general_alt.bat -fb iptables -n
EOF
}

handle_config_command() {
    case "${1:-}" in
        show) show_config ;;
        edit) create_conf_file ;;
        set)
            shift
            local gf_tcp=false gf_udp=false restart_svc=true
            local strategy_arg="" iface="any" fw_backend="auto"

            while [[ $# -gt 0 ]]; do
                case "$1" in
                    -gt|--gamefiltertcp)    gf_tcp=true; shift ;;
                    -gu|--gamefilterudp)    gf_udp=true; shift ;;
                    -fb|--firewall-backend) fw_backend="$2"; shift 2 ;;
                    -n|--norestart)         restart_svc=false; shift ;;
                    -*) echo "Неизвестная опция: $1"; show_config_usage; return 1 ;;
                    *)
                        if [[ -z "$strategy_arg" ]]; then
                            strategy_arg="$1"
                        elif [[ "$iface" == "any" ]]; then
                            iface="$1"
                        else
                            echo "Слишком много аргументов"; show_config_usage; return 1
                        fi
                        shift
                        ;;
                esac
            done

            [[ -z "$strategy_arg" ]] && { log_err "Не указана стратегия"; show_config_usage; return 1; }

            RESTART_SERVICE=$restart_svc
            update_config "$strategy_arg" "$iface" "$gf_tcp" "$gf_udp" "$fw_backend"
            ;;
        -h|--help|"") show_config_usage ;;
        *) echo "Неизвестная команда config: $1"; show_config_usage; return 1 ;;
    esac
}
