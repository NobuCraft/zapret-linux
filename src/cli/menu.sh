#!/usr/bin/env bash

# =============================================================================
# CLI: главное меню и справка
# =============================================================================

show_usage() {
    cat <<EOF
zapret-linux — обход DPI-блокировок (YouTube, Discord и др.) на Linux

Использование: zapret.sh <команда> [опции]

Основные команды:
    run                Запустить zapret в текущем терминале
    autotune           Подобрать рабочую стратегию автоматически
    status             Показать текущее состояние
    stop | kill        Остановить nfqws и снять правила файрвола
    doctor             Диагностика окружения

Настройка:
    download-deps      Скачать/обновить nfqws и стратегии
    config             Управление conf.env
    strategy           Список, просмотр и проверка стратегий
    service            Системный сервис (автозапуск)
    desktop            Ярлык в меню приложений
    setup-permissions  Работа без пароля (sudoers/doas)
    ipset              Режим ipset (какой трафик обрабатывается)

Служебные:
    daemon             Запуск из системного сервиса

Без аргументов открывается интерактивное меню.

Справка по команде: zapret.sh <команда> --help

Примеры:
    ./zapret.sh download-deps --default
    ./zapret.sh autotune -p youtube --apply -y
    ./zapret.sh run -s general.bat -i any
    ./zapret.sh service install
EOF
}

_menu_banner() {
    echo "${C_CYAN}"
    echo "░▒▓████████▓▒░░▒▓██████▓▒░░▒▓███████▓▒░░▒▓███████▓▒░░▒▓████████▓▒░▒▓████████▓▒░ "
    echo "       ░▒▓█▓▒░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░         ░▒▓█▓▒░     "
    echo "     ░▒▓██▓▒░░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░         ░▒▓█▓▒░     "
    echo "   ░▒▓██▓▒░  ░▒▓████████▓▒░▒▓███████▓▒░░▒▓███████▓▒░░▒▓██████▓▒░    ░▒▓█▓▒░     "
    echo " ░▒▓██▓▒░    ░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░      ░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░         ░▒▓█▓▒░     "
    echo "░▒▓█▓▒░      ░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░      ░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░         ░▒▓█▓▒░     "
    echo "░▒▓████████▓▒░▒▓█▓▒░░▒▓█▓▒░▒▓█▓▒░      ░▒▓█▓▒░░▒▓█▓▒░▒▓████████▓▒░  ░▒▓█▓▒░     "
    echo "${C_NC}"
}

_menu_state_line() {
    local parts=()

    if nfqws_is_running 2>/dev/null; then
        parts+=("nfqws: ${C_GREEN}запущен${C_NC}")
    else
        parts+=("nfqws: ${C_RED}остановлен${C_NC}")
    fi

    if [[ -f "$CONF_FILE" ]]; then
        local s
        s=$(grep -m1 '^strategy=' "$CONF_FILE" | cut -d= -f2)
        parts+=("стратегия: ${s:-—}")
    else
        parts+=("conf.env: ${C_YELLOW}нет${C_NC}")
    fi

    if [[ ! -x "$NFQWS_PATH" || ! -d "$REPO_DIR" ]]; then
        parts+=("${C_RED}зависимости не установлены${C_NC}")
    fi

    # Склеиваем вручную: ${arr[*]} берёт из IFS только первый символ
    local out="" p
    for p in "${parts[@]}"; do
        out+="${out:+  |  }$p"
    done
    echo "  $out"
}

show_menu() {
    clear 2>/dev/null || echo
    _menu_banner
    echo "=============================================================================="
    _menu_state_line
    echo "=============================================================================="
    echo "  1) Запустить (без установки сервиса)"
    echo "  2) Подобрать стратегию автоматически"
    echo "  3) Управление сервисом (автозапуск)"
    echo "  4) Изменить конфигурацию"
    echo "  5) Управление зависимостями"
    echo "  6) Ярлык в меню приложений"
    echo "  7) Настроить работу без пароля"
    echo "  8) Сменить режим ipset [текущий — $(get_mode_ipset)]"
    echo "  9) Диагностика (doctor)"
    echo " 10) Показать состояние"
    echo " 11) Остановить zapret"
    echo "  0) Выход"
    echo "=============================================================================="
    echo

    local choice
    read -r -p "Выберите действие: " choice
    case "$choice" in
        1)  run_zapret_command || show_error "Не удалось запустить zapret" ;;
        2)  handle_autotune_command || true; pause_enter ;;
        3)  show_service_menu ;;
        4)  create_conf_file || show_error "Не удалось сохранить конфигурацию"; pause_enter ;;
        5)  show_dependencies_menu ;;
        6)  show_desktop_menu ;;
        7)  setup_permissions || show_error "Не удалось настроить разрешения"; pause_enter ;;
        8)  cycle_mode_ipset; pause_enter ;;
        9)  run_doctor || true; pause_enter ;;
        10) zapret_status; pause_enter ;;
        11) zapret_teardown; pause_enter ;;
        0)  exit 0 ;;
        *)  show_error "Неверный выбор" ;;
    esac
}

run_interactive() {
    while true; do
        show_menu
    done
}
