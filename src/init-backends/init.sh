#!/usr/bin/env bash

# =============================================================================
# Определение системы инициализации и подключение нужного бэкенда
# =============================================================================

[[ -n "${_ZL_INIT_LOADED:-}" ]] && return 0
_ZL_INIT_LOADED=1

_INIT_BACKENDS_DIR="$(realpath "$(dirname "${BASH_SOURCE[0]}")")"

detect_init_system() {
    local comm exe exe_name

    comm=$(tr -d '\n' < /proc/1/comm 2>/dev/null)
    exe=$(readlink -f /proc/1/exe 2>/dev/null)

    [[ -z "$comm" ]] && comm=$(elevate cat /proc/1/comm 2>/dev/null | tr -d '\n')
    [[ -z "$exe" ]]  && exe=$(elevate readlink -f /proc/1/exe 2>/dev/null)

    exe_name=$(basename "$exe" 2>/dev/null)

    if [[ "$exe_name" == "systemd" ]] || [[ -d /run/systemd/system ]]; then
        echo "systemd"; return 0
    fi
    if [[ "$exe_name" == "dinit" || "$comm" == "dinit" ]]; then
        echo "dinit"; return 0
    fi
    if [[ "$exe_name" == runit* || "$comm" == runit* ]]; then
        echo "runit"; return 0
    fi
    if [[ "$exe_name" == s6-svscan* ]] || [[ -d /run/s6 ]] || [[ -d /var/run/s6 ]]; then
        echo "s6"; return 0
    fi
    if [[ -d /run/openrc ]] || [[ -f /sbin/openrc ]] || type rc-status >/dev/null 2>&1; then
        echo "openrc"; return 0
    fi
    if [[ "$exe_name" == "init" || "$comm" == "init" ]] && [[ -d /etc/init.d ]]; then
        echo "sysvinit"; return 0
    fi

    echo "unknown"
    return 1
}

INIT_SYS=$(detect_init_system) || true

_INIT_BACKEND_SCRIPT="${_INIT_BACKENDS_DIR}/${INIT_SYS}.sh"

if [[ -f "$_INIT_BACKEND_SCRIPT" ]]; then
    debug_log "Система инициализации: $INIT_SYS"
    # shellcheck disable=SC1090
    source "$_INIT_BACKEND_SCRIPT"
else
    log_err "Не поддерживаемая система инициализации: $INIT_SYS"
    log_err "Доступны: $(cd "$_INIT_BACKENDS_DIR" && ls *.sh | grep -v '^init.sh$' | sed 's/\.sh$//' | paste -sd', ' -)"
    log_err "Сервис установить нельзя, но ./zapret.sh run будет работать."

    # Заглушки, чтобы CLI не падал
    check_service_status() { echo "Статус: система инициализации не поддерживается."; return 1; }
    install_service()      { log_err "Установка сервиса недоступна в этой системе"; return 1; }
    remove_service()       { log_err "Удаление сервиса недоступно в этой системе"; return 1; }
    start_service()        { log_err "Запуск сервиса недоступен в этой системе"; return 1; }
    stop_service()         { log_err "Остановка сервиса недоступна в этой системе"; return 1; }
    restart_service()      { log_err "Перезапуск сервиса недоступен в этой системе"; return 1; }
fi

unset _INIT_BACKEND_SCRIPT
