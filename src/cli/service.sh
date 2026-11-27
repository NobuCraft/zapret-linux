#!/usr/bin/env bash

# =============================================================================
# CLI: управление системным сервисом
# =============================================================================

_INIT_BACKEND_READY=false

_load_init_backend() {
    [[ "$_INIT_BACKEND_READY" == true ]] && return 0
    # shellcheck disable=SC1091
    source "$BASE_DIR/src/init-backends/init.sh"
    _INIT_BACKEND_READY=true
}

show_service_usage() {
    cat <<EOF
Использование: zapret.sh service <команда>

Команды:
    status      Показать статус сервиса
    install     Установить и запустить сервис (автозагрузка)
    remove      Полностью удалить сервис
    start       Запустить сервис
    stop        Остановить сервис
    restart     Перезапустить сервис
    logs [N]    Показать последние N строк лога (по умолчанию 50)
EOF
}

show_service_menu() {
    _load_init_backend

    while true; do
        clear 2>/dev/null || true
        print_header "Управление сервисом (init: ${INIT_SYS:-?})"

        local status=0
        check_service_status || status=$?
        echo

        case $status in
            1)
                echo "  1. Установить и запустить сервис"
                echo "  0. Назад"
                local choice
                read -r -p "Выберите действие: " choice
                case "$choice" in
                    1) ensure_config_exists && install_service; pause_enter ;;
                    0) return 0 ;;
                    *) show_error "Неверный выбор" ;;
                esac
                ;;
            2)
                echo "  1. Остановить сервис"
                echo "  2. Перезапустить сервис"
                echo "  3. Показать лог"
                echo "  4. Удалить сервис"
                echo "  0. Назад"
                local choice
                read -r -p "Выберите действие: " choice
                case "$choice" in
                    1) stop_service; pause_enter ;;
                    2) restart_service; pause_enter ;;
                    3) service_logs 50 2>/dev/null || echo "Логи недоступны"; pause_enter ;;
                    4) remove_service; pause_enter ;;
                    0) return 0 ;;
                    *) show_error "Неверный выбор" ;;
                esac
                ;;
            *)
                echo "  1. Запустить сервис"
                echo "  2. Показать лог"
                echo "  3. Удалить сервис"
                echo "  0. Назад"
                local choice
                read -r -p "Выберите действие: " choice
                case "$choice" in
                    1) start_service; pause_enter ;;
                    2) service_logs 50 2>/dev/null || echo "Логи недоступны"; pause_enter ;;
                    3) remove_service; pause_enter ;;
                    0) return 0 ;;
                    *) show_error "Неверный выбор" ;;
                esac
                ;;
        esac
    done
}

handle_service_command() {
    _load_init_backend

    case "${1:-}" in
        status)  check_service_status || true ;;
        install) ensure_config_exists && install_service ;;
        remove)  remove_service ;;
        start)   start_service ;;
        stop)    stop_service ;;
        restart) restart_service ;;
        logs)    service_logs "${2:-50}" 2>/dev/null || echo "Логи недоступны для ${INIT_SYS:-этой системы}" ;;
        -h|--help) show_service_usage ;;
        "")      show_service_menu ;;
        *) echo "Неизвестная команда service: $1"; show_service_usage; return 1 ;;
    esac
}
