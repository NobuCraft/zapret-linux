#!/usr/bin/env bash

# =============================================================================
# CLI: загрузка зависимостей
# =============================================================================

show_download_deps_usage() {
    cat <<EOF
Использование: zapret.sh download-deps [опции]

Скачивает бинарник nfqws и репозиторий со стратегиями.

Опции:
    -d, --default               Рекомендованные версии (без вопросов)
    -z, --zapret-version VER    Версия zapret, например v72.9 или latest
    -s, --strat-version VER     Версия стратегий (хеш коммита или тег)
    -h, --help                  Эта справка

Примеры:
    zapret.sh download-deps --default
    zapret.sh download-deps -z v72.9 -s main
    zapret.sh download-deps                    # интерактивный выбор версий
EOF
}

show_dependencies_menu() {
    while true; do
        clear 2>/dev/null || true
        print_header "Управление зависимостями"

        if [[ -x "$NFQWS_PATH" ]]; then
            echo "  nfqws:     $("$NFQWS_PATH" --version 2>&1 | head -n1)"
        else
            echo "  nfqws:     ${C_RED}не установлен${C_NC}"
        fi
        if [[ -d "$REPO_DIR" ]]; then
            echo "  Стратегии: $(get_strategies | wc -l) шт."
        else
            echo "  Стратегии: ${C_RED}не загружены${C_NC}"
        fi

        echo
        echo "  1. Скачать рекомендованные версии"
        echo "  2. Скачать с выбором версий"
        echo "  3. Показать список стратегий"
        echo "  4. Проверить все стратегии (dry-run)"
        echo "  0. Назад"
        local choice
        read -r -p "Выберите действие: " choice
        case "$choice" in
            1) handle_download_deps_command --default || show_error "Не удалось загрузить зависимости"; pause_enter ;;
            2) handle_download_deps_command || show_error "Не удалось загрузить зависимости"; pause_enter ;;
            3) show_strategies; pause_enter ;;
            4) handle_strategy_command check; pause_enter ;;
            0) return 0 ;;
            *) show_error "Неверный выбор" ;;
        esac
    done
}

handle_download_deps_command() {
    local zapret_version="" strat_version=""
    local interactive=true use_defaults=false

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -z|--zapret-version) zapret_version="$2"; interactive=false; shift 2 ;;
            -s|--strat-version)  strat_version="$2"; interactive=false; shift 2 ;;
            -d|--default)        use_defaults=true; interactive=false; shift ;;
            -h|--help)           show_download_deps_usage; return 0 ;;
            *) echo "Неизвестная опция: $1"; show_download_deps_usage; return 1 ;;
        esac
    done

    if [[ "$use_defaults" == true ]]; then
        print_header "Загрузка зависимостей (рекомендованные версии)"
        zapret_version="$ZAPRET_RECOMMENDED_VERSION"
        strat_version="$MAIN_REPO_REV"
    elif [[ "$interactive" == true ]]; then
        print_header "Загрузка зависимостей"
        select_zapret_version_interactive
        zapret_version="$selected_zapret_version"
        echo
        select_strategy_version_interactive
        strat_version="$selected_strat_version"
    fi

    if [[ -n "$zapret_version" ]]; then
        echo
        download_nfqws "$zapret_version" || return 1
    else
        echo
        echo "Загрузка nfqws пропущена."
    fi

    if [[ -n "$strat_version" ]]; then
        echo
        INTERACTIVE_MODE="$interactive"
        setup_repository "$strat_version" || return 1
    else
        echo
        echo "Загрузка стратегий пропущена."
    fi

    echo
    log_ok "Зависимости готовы."
    return 0
}
