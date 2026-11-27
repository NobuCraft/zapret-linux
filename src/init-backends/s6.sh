#!/usr/bin/env bash

SCAN_DIR="$(ps ax -o args= 2>/dev/null | grep -m1 '[s]6-svscan' | grep -oP 's6-svscan.*?\K(/\S+)$')"
[[ -z "$SCAN_DIR" ]] && SCAN_DIR="/run/service"
[[ -d "$SCAN_DIR" ]] || SCAN_DIR="/var/service"

SERVICE_DIR="$SCAN_DIR/$SERVICE_NAME"
LOG_DIR="/var/log/$SERVICE_NAME"

check_service_status() {
    if [[ ! -d "$SERVICE_DIR" ]]; then
        echo "Статус: сервис не установлен."
        return 1
    fi

    if elevate s6-svstat "$SERVICE_DIR" 2>/dev/null | grep -q "^up"; then
        echo "Статус: сервис активен."
        return 2
    fi

    echo "Статус: сервис установлен, но не активен."
    return 3
}

install_service() {
    local home_dir script_path
    home_dir="$(realpath "$BASE_DIR")"
    script_path="$home_dir/zapret.sh"

    elevate mkdir -p "$SERVICE_DIR/log" "$LOG_DIR"

    elevate tee "$SERVICE_DIR/run" >/dev/null <<EOF
#!/bin/sh
exec 2>&1
cd "$home_dir"
exec /usr/bin/env bash "$script_path" daemon
EOF

    elevate tee "$SERVICE_DIR/finish" >/dev/null <<EOF
#!/bin/sh
/usr/bin/env bash "$script_path" kill
exit 0
EOF

    elevate tee "$SERVICE_DIR/log/run" >/dev/null <<EOF
#!/bin/sh
exec s6-log n20 s1000000 "$LOG_DIR"
EOF

    elevate chmod +x "$SERVICE_DIR/run" "$SERVICE_DIR/finish" "$SERVICE_DIR/log/run"
    elevate s6-svscanctl -a "$SCAN_DIR"
    sleep 2

    log_ok "Сервис установлен ($SERVICE_DIR)."
    return 0
}

remove_service() {
    echo "Удаление сервиса..."
    elevate touch "$SERVICE_DIR/down"
    elevate s6-svc -d "$SERVICE_DIR" 2>/dev/null
    elevate s6-svc -d "$SERVICE_DIR/log" 2>/dev/null
    sleep 1
    elevate rm -rf "$SERVICE_DIR"
    elevate s6-svscanctl -an "$SCAN_DIR" 2>/dev/null
    log_ok "Сервис удалён."
    return 0
}

start_service() {
    echo "Запуск сервиса..."
    elevate rm -f "$SERVICE_DIR/down"
    elevate s6-svc -u "$SERVICE_DIR"
    sleep 1
    check_service_status
    return 0
}

stop_service() {
    echo "Остановка сервиса..."
    elevate touch "$SERVICE_DIR/down"
    elevate s6-svc -d "$SERVICE_DIR"
    sleep 1
    check_service_status
    return 0
}

restart_service() {
    elevate s6-svc -r "$SERVICE_DIR"
    sleep 1
    check_service_status
    return 0
}

service_logs() {
    elevate tail -n "${1:-50}" "$LOG_DIR/current" 2>/dev/null || echo "Лог недоступен: $LOG_DIR/current"
}
