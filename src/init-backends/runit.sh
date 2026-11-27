#!/usr/bin/env bash

SERVICE_DIR="/etc/sv/$SERVICE_NAME"
SCAN_DIR="$(ps ax -o args= 2>/dev/null | grep -m1 '[r]unsvdir' | grep -oP '\-P \K\S+')"
[[ -z "$SCAN_DIR" ]] && SCAN_DIR="/var/service"
[[ -d "$SCAN_DIR" ]] || SCAN_DIR="/etc/runit/runsvdir/default"

check_service_status() {
    if [[ ! -d "$SERVICE_DIR" ]]; then
        echo "Статус: сервис не установлен."
        return 1
    fi

    local status
    status=$(elevate sv status "$SERVICE_NAME" 2>/dev/null | awk '{print $1}')
    if [[ "$status" == "run:" ]]; then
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

    elevate mkdir -p "$SERVICE_DIR"
    elevate tee "$SERVICE_DIR/run" >/dev/null <<EOF
#!/bin/sh
exec 2>&1
cd "$home_dir"
exec /usr/bin/env bash "$script_path" daemon
EOF

    elevate tee "$SERVICE_DIR/finish" >/dev/null <<EOF
#!/bin/sh
exec /usr/bin/env bash "$script_path" kill
EOF

    elevate chmod 755 "$SERVICE_DIR/run" "$SERVICE_DIR/finish"
    elevate chown -R root:root "$SERVICE_DIR"

    [[ -L "$SCAN_DIR/$SERVICE_NAME" ]] || elevate ln -sf "$SERVICE_DIR" "$SCAN_DIR/$SERVICE_NAME"

    sleep 2
    elevate sv up "$SERVICE_NAME" 2>/dev/null

    if elevate sv status "$SERVICE_NAME" 2>/dev/null | grep -q "^run:"; then
        log_ok "Сервис установлен и запущен."
        return 0
    fi

    log_err "Сервис установлен, но не запустился"
    return 1
}

remove_service() {
    echo "Остановка и удаление сервиса..."
    elevate sv down "$SERVICE_NAME" 2>/dev/null
    sleep 1
    elevate rm -f "$SCAN_DIR/$SERVICE_NAME"
    elevate rm -rf "$SERVICE_DIR"
    log_ok "Сервис удалён."
    return 0
}

start_service() {
    echo "Запуск сервиса..."
    elevate sv up "$SERVICE_NAME"
    sleep 1
    check_service_status
    return 0
}

stop_service() {
    echo "Остановка сервиса..."
    elevate sv down "$SERVICE_NAME"
    sleep 1
    check_service_status
    return 0
}

restart_service() {
    elevate sv restart "$SERVICE_NAME"
    sleep 1
    check_service_status
    return 0
}

service_logs() {
    elevate tail -n "${1:-50}" "/var/log/$SERVICE_NAME/current" 2>/dev/null || \
        echo "Лог недоступен: /var/log/$SERVICE_NAME/current"
}
