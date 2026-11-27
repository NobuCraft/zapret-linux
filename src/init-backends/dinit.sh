#!/usr/bin/env bash

SERVICE_FILE="/etc/dinit.d/$SERVICE_NAME"

check_service_status() {
    if [[ ! -f "$SERVICE_FILE" ]]; then
        echo "Статус: сервис не установлен."
        return 1
    fi

    if elevate dinitctl is-started "$SERVICE_NAME" >/dev/null 2>&1; then
        echo "Статус: сервис установлен и активен."
        return 2
    fi

    echo "Статус: сервис установлен, но не активен."
    return 3
}

install_service() {
    local home_dir script_path
    home_dir="$(realpath "$BASE_DIR")"
    script_path="$home_dir/zapret.sh"

    echo "Создание dinit-сервиса..."
    elevate mkdir -p /etc/dinit.d
    elevate tee "$SERVICE_FILE" >/dev/null <<EOF
type = process
command = /usr/bin/env bash "$script_path" daemon
stop-command = /usr/bin/env bash "$script_path" kill
working-dir = $home_dir
waits-for = network.target

restart = on-failure
restart-delay = 1
restart-limit-count = 5
EOF

    elevate dinitctl enable "$SERVICE_NAME" || { log_err "Не удалось включить сервис"; return 1; }
    log_ok "Сервис установлен и запущен."
    return 0
}

remove_service() {
    echo "Удаление сервиса..."
    elevate dinitctl stop "$SERVICE_NAME" 2>/dev/null
    elevate dinitctl disable "$SERVICE_NAME" 2>/dev/null
    elevate dinitctl unload "$SERVICE_NAME" 2>/dev/null
    sleep 1
    elevate rm -f "$SERVICE_FILE"
    log_ok "Сервис удалён."
    return 0
}

start_service() {
    echo "Запуск сервиса..."
    elevate dinitctl start "$SERVICE_NAME" || return 1
    sleep 1
    check_nfqws_status
    return 0
}

stop_service() {
    echo "Остановка сервиса..."
    elevate dinitctl stop "$SERVICE_NAME"
    log_ok "Сервис остановлен."
    return 0
}

restart_service() {
    elevate dinitctl restart "$SERVICE_NAME" || return 1
    sleep 1
    check_nfqws_status
    return 0
}

service_logs() {
    elevate dinitctl log "$SERVICE_NAME" 2>/dev/null || echo "Лог недоступен"
}
