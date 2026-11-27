#!/usr/bin/env bash

# =============================================================================
# CLI: ярлык в меню приложений
# =============================================================================

show_desktop_usage() {
    cat <<EOF
Использование: zapret.sh desktop <команда>

Команды:
    install     Создать ярлык в меню приложений
    remove      Удалить ярлык из меню приложений

После установки ярлык появится в категории «Сеть» / «Система» и будет
запускать zapret с параметрами из conf.env.
EOF
}

show_desktop_menu() {
    clear 2>/dev/null || true
    print_header "Ярлык в меню приложений"

    if [[ -f "$DESKTOP_FILE" ]]; then
        echo "  Текущее состояние: установлен ($DESKTOP_FILE)"
    else
        echo "  Текущее состояние: не установлен"
    fi

    echo
    echo "  1. Создать ярлык"
    echo "  2. Удалить ярлык"
    echo "  0. Назад"
    local choice
    read -r -p "Выберите действие: " choice
    case "$choice" in
        1) create_desktop_shortcut || show_error "Не удалось создать ярлык"; pause_enter ;;
        2) remove_desktop_shortcut || show_error "Не удалось удалить ярлык"; pause_enter ;;
        0) return 0 ;;
        *) show_error "Неверный выбор" ;;
    esac
}

handle_desktop_command() {
    case "${1:-}" in
        install) create_desktop_shortcut ;;
        remove)  remove_desktop_shortcut ;;
        -h|--help|"") show_desktop_usage ;;
        *) echo "Неизвестная команда desktop: $1"; show_desktop_usage; return 1 ;;
    esac
}
