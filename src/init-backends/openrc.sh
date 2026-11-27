#!/usr/bin/env bash

SERVICE_FILE="/etc/init.d/$SERVICE_NAME"
LOG_FILE="/var/log/$SERVICE_NAME.log"

check_service_status() {
    if [[ ! -f "$SERVICE_FILE" ]]; then
        echo "Статус: сервис не установлен."
        return 1
    fi

    if rc-service "$SERVICE_NAME" status >/dev/null 2>&1; then
        echo "Статус: сервис установлен и активен."
        return 2
    fi

    echo "Статус: сервис установлен, но не активен."
    return 3
}

_create_logrotate_conf() {
    elevate mkdir -p /etc/logrotate.d
    elevate tee "/etc/logrotate.d/$SERVICE_NAME" >/dev/null <<EOF
$LOG_FILE {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 0640 root root
    copytruncate
}
EOF
    elevate chmod 0644 "/etc/logrotate.d/$SERVICE_NAME"
}

install_service() {
    local home_dir script_path
    home_dir="$(realpath "$BASE_DIR")"
    script_path="$home_dir/zapret.sh"

    echo "Создание openrc-сервиса..."
    elevate tee "$SERVICE_FILE" >/dev/null <<EOF
#!/sbin/openrc-run
# /etc/init.d/$SERVICE_NAME

description="zapret-linux (nfqws DPI bypass)"

: "\${HOMEDIR:=$home_dir}"
: "\${SERVICE_SCRIPT:=\$HOMEDIR/zapret.sh}"

command="/bin/bash"
command_args="\$SERVICE_SCRIPT daemon"
command_background="yes"
pidfile="/run/$SERVICE_NAME.pid"
directory="\$HOMEDIR"
kill_mode="mixed"
extra_commands="logs"

LOG_FILE="$LOG_FILE"
output_log="$LOG_FILE"
error_log="$LOG_FILE"

depend() {
    need net
    after firewall
}

start_pre() {
    touch "\$LOG_FILE" 2>/dev/null || ewarn "Не удалось создать лог-файл: \$LOG_FILE"
    return 0
}

post_stop() {
    einfo "Очистка правил файрвола..."
    "\$SERVICE_SCRIPT" kill
}

logs() {
    [ -f "\$LOG_FILE" ] || { eerror "Файл лога \$LOG_FILE не найден."; return 1; }
    tail -n 30 "\$LOG_FILE"
}
EOF

    _create_logrotate_conf
    elevate chmod +x "$SERVICE_FILE"
    elevate rc-update add "$SERVICE_NAME" default
    elevate rc-service "$SERVICE_NAME" restart || { log_err "Не удалось запустить сервис"; return 1; }

    log_ok "Сервис установлен и запущен."
    return 0
}

remove_service() {
    echo "Удаление сервиса..."
    elevate rc-service "$SERVICE_NAME" stop 2>/dev/null
    elevate rc-update del "$SERVICE_NAME" default 2>/dev/null
    elevate rm -f "$SERVICE_FILE"
    log_ok "Сервис удалён."
    return 0
}

start_service() {
    echo "Запуск сервиса..."
    elevate rc-service "$SERVICE_NAME" restart || return 1
    sleep 2
    check_nfqws_status
    return 0
}

stop_service() {
    echo "Остановка сервиса..."
    elevate rc-service "$SERVICE_NAME" stop
    log_ok "Сервис остановлен."
    return 0
}

restart_service() {
    stop_service
    sleep 1
    start_service
}

service_logs() {
    elevate rc-service "$SERVICE_NAME" logs 2>/dev/null || elevate tail -n "${1:-50}" "$LOG_FILE"
}
