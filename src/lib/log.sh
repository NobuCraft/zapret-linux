#!/usr/bin/env bash

# =============================================================================
# Логирование и вывод
# =============================================================================

[[ -n "${_ZL_LOG_LOADED:-}" ]] && return 0
_ZL_LOG_LOADED=1

DEBUG=${DEBUG:-false}

# Цвета отключаются, если вывод не в терминал или задан NO_COLOR
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    C_RED=$'\033[0;31m'
    C_GREEN=$'\033[0;32m'
    C_YELLOW=$'\033[0;33m'
    C_BLUE=$'\033[0;34m'
    C_CYAN=$'\033[0;36m'
    C_GRAY=$'\033[0;90m'
    C_BOLD=$'\033[1m'
    C_NC=$'\033[0m'
else
    C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""
    C_CYAN=""; C_GRAY=""; C_BOLD=""; C_NC=""
fi

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

log_ok() {
    echo "${C_GREEN}✓${C_NC} $*"
}

log_warn() {
    echo "${C_YELLOW}!${C_NC} $*" >&2
}

log_err() {
    echo "${C_RED}Ошибка:${C_NC} $*" >&2
}

debug_log() {
    [[ "$DEBUG" == "true" ]] && echo "${C_GRAY}[DEBUG] $*${C_NC}" >&2
    return 0
}

# Фатальная ошибка — завершает скрипт
handle_error() {
    log_err "$1"
    exit "${2:-1}"
}

# Ошибка в интерактивном режиме — показывает и ждёт Enter
show_error() {
    log_err "$1"
    [[ "${NONINTERACTIVE:-false}" == "true" ]] && return 0
    read -r -p "Нажмите Enter для продолжения..." _
}

pause_enter() {
    [[ "${NONINTERACTIVE:-false}" == "true" ]] && return 0
    read -r -p "${1:-Нажмите Enter для продолжения...}" _
}

# Заголовок секции
print_header() {
    echo
    echo "${C_BOLD}${C_CYAN}=== $* ===${C_NC}"
    echo
}
