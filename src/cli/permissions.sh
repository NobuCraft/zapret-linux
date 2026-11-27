#!/usr/bin/env bash

# =============================================================================
# CLI: работа без пароля
# =============================================================================

show_permissions_usage() {
    cat <<EOF
Использование: zapret.sh setup-permissions [команда]

Настраивает NOPASSWD для nft, iptables, ip6tables и nfqws, чтобы
zapret (и особенно автоподбор стратегий) не спрашивал пароль.

Команды:
    (без аргументов)  Создать правила (sudoers или doas)
    status            Показать текущие настройки
    remove            Удалить настройки
EOF
}

handle_permissions_command() {
    case "${1:-}" in
        status)    show_permissions_status ;;
        remove)    remove_permissions ;;
        -h|--help) show_permissions_usage ;;
        "")        setup_permissions ;;
        *) echo "Неизвестная команда: $1"; show_permissions_usage; return 1 ;;
    esac
}
