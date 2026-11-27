#!/usr/bin/env bash

# SERVICE_NAME приходит из lib/constants.sh
SERVICE_FILE="/etc/systemd/system/$SERVICE_NAME.service"

check_service_status() {
    if [[ ! -f "$SERVICE_FILE" ]]; then
        echo "Статус: сервис не установлен."
        return 1
    fi

    if systemctl is-active --quiet "$SERVICE_NAME"; then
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

    echo "Создание systemd-сервиса..."
    elevate tee "$SERVICE_FILE" >/dev/null <<EOF
[Unit]
Description=zapret-linux (nfqws DPI bypass)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$home_dir
User=root
ExecStart=/usr/bin/env bash $script_path daemon
ExecStop=/usr/bin/env bash $script_path kill
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

    elevate systemctl daemon-reload
    elevate systemctl enable "$SERVICE_NAME" >/dev/null 2>&1
    elevate systemctl restart "$SERVICE_NAME" || { log_err "Не удалось запустить сервис"; return 1; }

    log_ok "Сервис установлен и запущен."
    echo "Логи: journalctl -u $SERVICE_NAME -f"
    return 0
}

remove_service() {
    echo "Удаление сервиса..."
    elevate systemctl stop "$SERVICE_NAME" 2>/dev/null
    elevate systemctl disable "$SERVICE_NAME" 2>/dev/null
    elevate rm -f "$SERVICE_FILE"
    elevate systemctl daemon-reload
    log_ok "Сервис удалён."
    return 0
}

start_service() {
    echo "Запуск сервиса..."
    elevate systemctl start "$SERVICE_NAME" || return 1
    sleep 2
    check_nfqws_status
    return 0
}

stop_service() {
    echo "Остановка сервиса..."
    elevate systemctl stop "$SERVICE_NAME"
    log_ok "Сервис остановлен."
    return 0
}

restart_service() {
    echo "Перезапуск сервиса..."
    elevate systemctl restart "$SERVICE_NAME" || return 1
    sleep 2
    check_nfqws_status
    return 0
}

service_logs() {
    elevate journalctl -u "$SERVICE_NAME" -n "${1:-50}" --no-pager
}
