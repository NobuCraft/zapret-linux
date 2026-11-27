#!/usr/bin/env bash

# =============================================================================
# CLI: работа со стратегиями
# =============================================================================

show_strategy_usage() {
    cat <<EOF
Использование: zapret.sh strategy <команда> [аргументы]

Команды:
    list                 Список доступных стратегий
    show <СТРАТЕГИЯ>     Показать, во что разворачивается стратегия
    check [СТРАТЕГИЯ]    Проверить стратегию (или все) через nfqws --dry-run
    ports <СТРАТЕГИЯ>    Показать порты, которые будут перехватываться

Примеры:
    zapret.sh strategy list
    zapret.sh strategy show general.bat
    zapret.sh strategy check
EOF
}

_strategy_show() {
    local name="$1"
    local gf_tcp="${2:-false}" gf_udp="${3:-false}"

    local path
    path=$(get_strategy_path "$name")
    [[ -z "$path" ]] && { log_err "Стратегия не найдена: $name"; return 1; }

    if ! parse_strategy_file "$path" "$gf_tcp" "$gf_udp"; then
        log_err "$STRAT_UNSUPPORTED"
        return 1
    fi

    print_header "Стратегия: $name"
    echo "Файл:        $path"
    echo "Профилей:    $STRAT_PROFILES"
    echo "TCP порты:   ${STRAT_TCP_PORTS:-—}"
    echo "UDP порты:   ${STRAT_UDP_PORTS:-—}"
    echo "GameFilter:  tcp=$gf_tcp udp=$gf_udp"

    if [[ ${#STRAT_WARNINGS[@]} -gt 0 ]]; then
        echo
        echo "Замечания:"
        printf '  • %s\n' "${STRAT_WARNINGS[@]}"
    fi

    echo
    echo "Команда запуска nfqws:"
    echo
    local out="  $NFQWS_PATH --daemon --pidfile=$PID_FILE \\"
    echo "$out"
    echo "    --dpi-desync-fwmark=$NFT_MARK --qnum=$NFT_QUEUE_NUM \\"

    local arg
    for arg in "${STRAT_ARGS[@]}"; do
        if [[ "$arg" == "--new" ]]; then
            echo "    --new \\"
        else
            echo "      $arg \\"
        fi
    done | sed '$ s/ \\$//'

    echo
    if [[ -x "$NFQWS_PATH" ]]; then
        if strategy_dry_run; then
            log_ok "nfqws --dry-run: параметры корректны"
        else
            log_err "nfqws --dry-run отклонил параметры:"
            echo "$STRAT_DRYRUN_OUTPUT" | sed 's/^/  /'
            return 1
        fi
    fi
    return 0
}

_strategy_check_all() {
    local gf_tcp="${1:-false}" gf_udp="${2:-false}"
    local names=() name rc
    local ok=0 skipped=0 failed=0

    mapfile -t names < <(get_strategies)
    [[ ${#names[@]} -eq 0 ]] && { log_err "Стратегии не найдены"; return 1; }

    print_header "Проверка стратегий (nfqws --dry-run)"

    for name in "${names[@]}"; do
        printf '  %-46s ' "${name:0:46}"
        strategy_validate "$name" "$gf_tcp" "$gf_udp"
        rc=$?
        case $rc in
            0) echo "${C_GREEN}OK${C_NC}  (профилей: $STRAT_PROFILES, tcp: ${STRAT_TCP_PORTS:-—}, udp: ${STRAT_UDP_PORTS:-—})"
               ok=$((ok + 1)) ;;
            2) echo "${C_YELLOW}SKIP${C_NC}  $STRAT_UNSUPPORTED"
               skipped=$((skipped + 1)) ;;
            *) echo "${C_RED}FAIL${C_NC}"
               echo "$STRAT_DRYRUN_OUTPUT" | tail -n2 | sed 's/^/        /'
               failed=$((failed + 1)) ;;
        esac
    done

    echo
    echo "Итого: ${C_GREEN}$ok OK${C_NC}, ${C_YELLOW}$skipped пропущено${C_NC}, ${C_RED}$failed с ошибкой${C_NC}"
    [[ $failed -gt 0 ]] && return 1
    return 0
}

handle_strategy_command() {
    local cmd="${1:-}"
    shift || true

    local gf_tcp=false gf_udp=false positional=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -gt|--gamefiltertcp) gf_tcp=true; shift ;;
            -gu|--gamefilterudp) gf_udp=true; shift ;;
            *) positional+=("$1"); shift ;;
        esac
    done

    case "$cmd" in
        list) show_strategies ;;
        show)
            [[ ${#positional[@]} -eq 0 ]] && { log_err "Укажите стратегию"; return 1; }
            local n
            n=$(normalize_strategy "${positional[0]}") || n="${positional[0]}"
            _strategy_show "$n" "$gf_tcp" "$gf_udp"
            ;;
        check)
            if [[ ${#positional[@]} -eq 0 ]]; then
                _strategy_check_all "$gf_tcp" "$gf_udp"
            else
                local n
                n=$(normalize_strategy "${positional[0]}") || n="${positional[0]}"
                strategy_validate "$n" "$gf_tcp" "$gf_udp"
                local rc=$?
                case $rc in
                    0) log_ok "$n: параметры корректны (профилей: $STRAT_PROFILES)" ;;
                    2) log_err "$n: $STRAT_UNSUPPORTED"; return 1 ;;
                    *) log_err "$n: nfqws отклонил параметры"; echo "$STRAT_DRYRUN_OUTPUT"; return 1 ;;
                esac
            fi
            ;;
        ports)
            [[ ${#positional[@]} -eq 0 ]] && { log_err "Укажите стратегию"; return 1; }
            local n path
            n=$(normalize_strategy "${positional[0]}") || n="${positional[0]}"
            path=$(get_strategy_path "$n")
            [[ -z "$path" ]] && { log_err "Стратегия не найдена: $n"; return 1; }
            parse_strategy_file "$path" "$gf_tcp" "$gf_udp" || { log_err "$STRAT_UNSUPPORTED"; return 1; }
            echo "TCP: ${STRAT_TCP_PORTS:-—}"
            echo "UDP: ${STRAT_UDP_PORTS:-—}"
            ;;
        -h|--help|"") show_strategy_usage ;;
        *) echo "Неизвестная команда strategy: $cmd"; show_strategy_usage; return 1 ;;
    esac
}
