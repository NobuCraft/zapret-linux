#!/usr/bin/env bash

# Классический SysV init: /etc/init.d + update-rc.d / chkconfig
SERVICE_FILE="/etc/init.d/$SERVICE_NAME"
SVC_PID_FILE="/run/$SERVICE_NAME.pid"
LOG_FILE="/var/log/$SERVICE_NAME.log"

check_service_status() {
    if [[ ! -f "$SERVICE_FILE" ]]; then
        echo "Статус: сервис не установлен."
        return 1
    fi

    local pid
    pid=$(cat "$SVC_PID_FILE" 2>/dev/null)
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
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

    echo "Создание sysvinit-сервиса..."
    elevate tee "$SERVICE_FILE" >/dev/null <<EOF
#!/bin/sh
### BEGIN INIT INFO
# Provides:          $SERVICE_NAME
# Required-Start:    \$network \$remote_fs
# Required-Stop:     \$network \$remote_fs
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 6
# Short-Description: zapret-linux (nfqws DPI bypass)
### END INIT INFO

HOMEDIR="$home_dir"
SCRIPT="$script_path"
PIDFILE="$SVC_PID_FILE"
LOGFILE="$LOG_FILE"

case "\$1" in
    start)
        echo "Starting $SERVICE_NAME"
        cd "\$HOMEDIR" || exit 1
        start-stop-daemon --start --quiet --background --make-pidfile --pidfile "\$PIDFILE" \\
            --exec /bin/bash -- "\$SCRIPT" daemon >>"\$LOGFILE" 2>&1 || {
                nohup /bin/bash "\$SCRIPT" daemon >>"\$LOGFILE" 2>&1 &
                echo \$! > "\$PIDFILE"
            }
        ;;
    stop)
        echo "Stopping $SERVICE_NAME"
        if [ -f "\$PIDFILE" ]; then
            kill "\$(cat "\$PIDFILE")" 2>/dev/null
            rm -f "\$PIDFILE"
        fi
        /bin/bash "\$SCRIPT" kill
        ;;
    restart)
        \$0 stop
        sleep 1
        \$0 start
        ;;
    status)
        if [ -f "\$PIDFILE" ] && kill -0 "\$(cat "\$PIDFILE")" 2>/dev/null; then
            echo "$SERVICE_NAME running"
            exit 0
        fi
        echo "$SERVICE_NAME stopped"
        exit 3
        ;;
    *)
        echo "Usage: \$0 {start|stop|restart|status}"
        exit 1
        ;;
esac
exit 0
EOF

    elevate chmod +x "$SERVICE_FILE"

    if command -v update-rc.d >/dev/null 2>&1; then
        elevate update-rc.d "$SERVICE_NAME" defaults >/dev/null
    elif command -v chkconfig >/dev/null 2>&1; then
        elevate chkconfig --add "$SERVICE_NAME"
        elevate chkconfig "$SERVICE_NAME" on
    else
        log_warn "Не найден update-rc.d / chkconfig — автозапуск нужно включить вручную"
    fi

    elevate "$SERVICE_FILE" start || { log_err "Не удалось запустить сервис"; return 1; }
    log_ok "Сервис установлен и запущен."
    return 0
}

remove_service() {
    echo "Удаление сервиса..."
    elevate "$SERVICE_FILE" stop 2>/dev/null

    if command -v update-rc.d >/dev/null 2>&1; then
        elevate update-rc.d -f "$SERVICE_NAME" remove >/dev/null
    elif command -v chkconfig >/dev/null 2>&1; then
        elevate chkconfig --del "$SERVICE_NAME"
    fi

    elevate rm -f "$SERVICE_FILE"
    log_ok "Сервис удалён."
    return 0
}

start_service() {
    echo "Запуск сервиса..."
    elevate "$SERVICE_FILE" start || return 1
    sleep 2
    check_nfqws_status
    return 0
}

stop_service() {
    echo "Остановка сервиса..."
    elevate "$SERVICE_FILE" stop
    log_ok "Сервис остановлен."
    return 0
}

restart_service() {
    stop_service
    sleep 1
    start_service
}

service_logs() {
    elevate tail -n "${1:-50}" "$LOG_FILE" 2>/dev/null || echo "Лог недоступен: $LOG_FILE"
}
