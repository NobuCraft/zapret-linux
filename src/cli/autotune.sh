#!/usr/bin/env bash

# =============================================================================
# CLI: автоподбор стратегий
# =============================================================================

show_autotune_usage() {
    cat <<EOF
Использование: zapret.sh autotune [опции]

Перебирает стратегии, применяет каждую и проверяет доступность заданных
сайтов. В конце выводит рейтинг и предлагает записать лучшую в conf.env.

Цели проверки:
    -p, --preset NAME       youtube | discord | common | all
    -d, --domains "A B C"   Произвольные домены через пробел
    -t, --tests LIST        Проверки через запятую: tls,quic,http,tcp
                            (по умолчанию tls; quic требует curl с HTTP/3)

Отбор стратегий:
    -f, --filter GLOB       Брать только подходящие под шаблон (напр. 'general*')
    -x, --exclude GLOB      Исключить подходящие под шаблон
    -l, --limit N           Проверить не более N стратегий
        --shuffle           Перемешать порядок
        --resume            Пропустить уже проверенные (из прошлого отчёта)
        --first-match       Остановиться на первой полностью рабочей

Параметры запуска:
    -i, --interface NAME    Сетевой интерфейс (по умолчанию any)
    -gt, --gamefiltertcp    Включить GameFilter TCP
    -gu, --gamefilterudp    Включить GameFilter UDP
        --ipset MODE        Режим ipset на время теста: keep|any|none|loaded
        --wait SEC          Пауза после применения стратегии (по умолчанию $AUTOTUNE_WAIT)
        --timeout SEC       Таймаут одной проверки (по умолчанию $AUTOTUNE_TIMEOUT)
        --repeats N         Повторов проверки перед вердиктом «не работает»
        --no-baseline       Не проверять доступность без zapret

Результат:
        --apply             Сразу записать лучшую стратегию в conf.env
        --install-service   Вместе с --apply установить системный сервис
        --json FILE         Дополнительно сохранить результаты в JSON
    -y, --yes               Без интерактивных вопросов

Прочее:
        --validate-only     Только проверить корректность стратегий
                            (nfqws --dry-run, не требует root и не трогает сеть)
    -h, --help              Эта справка

Примеры:
    zapret.sh autotune                                  мастер в диалоге
    zapret.sh autotune -p youtube -y --apply
    zapret.sh autotune -d "rutracker.org 2ip.ru" --ipset any -t tls,tcp
    zapret.sh autotune -f 'general*' --first-match --apply
    zapret.sh autotune --validate-only
EOF
}

# Мастер в диалоговом режиме
_autotune_wizard() {
    print_header "Автоподбор стратегий"

    echo "Что проверяем?"
    echo "  1) YouTube        ($AUTOTUNE_PRESET_YOUTUBE)"
    echo "  2) Discord        ($AUTOTUNE_PRESET_DISCORD)"
    echo "  3) YouTube + Discord"
    echo "  4) Свои домены"
    echo

    local choice
    read -r -p "Ваш выбор [1]: " choice
    case "${choice:-1}" in
        1) read -r -a AT_DOMAINS <<< "$AUTOTUNE_PRESET_YOUTUBE" ;;
        2) read -r -a AT_DOMAINS <<< "$AUTOTUNE_PRESET_DISCORD" ;;
        3) read -r -a AT_DOMAINS <<< "$AUTOTUNE_PRESET_YOUTUBE $AUTOTUNE_PRESET_DISCORD" ;;
        4)
            local input
            read -r -p "Домены через пробел: " input
            read -r -a AT_DOMAINS <<< "$input"
            [[ ${#AT_DOMAINS[@]} -eq 0 ]] && { log_err "Домены не заданы"; return 1; }
            # Произвольные домены редко есть в списках стратегий — подсказываем ipset any
            if ask_yes_no "Отключить ipset на время теста (нужно для доменов вне списков)?" "y"; then
                AT_IPSET_MODE="any"
            fi
            ;;
        *) log_err "Неверный выбор"; return 1 ;;
    esac

    echo
    AT_TESTS=(tls)
    if ask_yes_no "Проверять QUIC (HTTP/3)?" "n"; then
        AT_TESTS+=(quic)
    fi

    echo
    if ask_yes_no "Включить GameFilter (для игр, расширяет диапазон портов)?" "n"; then
        AT_GF_TCP="true"
        AT_GF_UDP="true"
    fi

    echo
    local total
    total=$(get_strategies | wc -l)
    echo "Будет проверено стратегий: $total"
    if ! ask_yes_no "Начать?" "y"; then
        return 1
    fi

    return 0
}

handle_autotune_command() {
    # Значения по умолчанию на каждый вызов
    AT_DOMAINS=()
    AT_TESTS=()
    AT_STRATEGIES=()
    AT_INTERFACE="any"
    AT_GF_TCP="false"
    AT_GF_UDP="false"
    AT_WAIT="$AUTOTUNE_WAIT"
    AT_TIMEOUT="$AUTOTUNE_TIMEOUT"
    AT_REPEATS="$AUTOTUNE_REPEATS"
    AT_LIMIT=0
    AT_FILTER=""
    AT_EXCLUDE=""
    AT_SHUFFLE=false
    AT_RESUME=false
    AT_APPLY=false
    AT_INSTALL_SERVICE=false
    AT_VALIDATE_ONLY=false
    AT_IPSET_MODE="keep"
    AT_STOP_ON_PERFECT=false
    AT_BASELINE=true
    AT_OUT_JSON=""
    AT_YES=false

    local preset="" domains_raw="" tests_raw="" had_args=false

    while [[ $# -gt 0 ]]; do
        had_args=true
        case "$1" in
            -p|--preset)          preset="$2"; shift 2 ;;
            -d|--domains)         domains_raw="$2"; shift 2 ;;
            -t|--tests)           tests_raw="$2"; shift 2 ;;
            -f|--filter)          AT_FILTER="$2"; shift 2 ;;
            -x|--exclude)         AT_EXCLUDE="$2"; shift 2 ;;
            -l|--limit)           AT_LIMIT="$2"; shift 2 ;;
            -i|--interface)       AT_INTERFACE="$2"; shift 2 ;;
            -gt|--gamefiltertcp)  AT_GF_TCP="true"; shift ;;
            -gu|--gamefilterudp)  AT_GF_UDP="true"; shift ;;
            --ipset)              AT_IPSET_MODE="$2"; shift 2 ;;
            --wait)               AT_WAIT="$2"; shift 2 ;;
            --timeout)            AT_TIMEOUT="$2"; shift 2 ;;
            --repeats)            AT_REPEATS="$2"; shift 2 ;;
            --shuffle)            AT_SHUFFLE=true; shift ;;
            --resume)             AT_RESUME=true; shift ;;
            --first-match)        AT_STOP_ON_PERFECT=true; shift ;;
            --no-baseline)        AT_BASELINE=false; shift ;;
            --apply)              AT_APPLY=true; shift ;;
            --install-service)    AT_INSTALL_SERVICE=true; AT_APPLY=true; shift ;;
            --json)               AT_OUT_JSON="$2"; shift 2 ;;
            --validate-only)      AT_VALIDATE_ONLY=true; shift ;;
            -y|--yes)             AT_YES=true; shift ;;
            -h|--help)            show_autotune_usage; return 0 ;;
            *) echo "Неизвестная опция: $1"; show_autotune_usage; return 1 ;;
        esac
    done

    if [[ ! -d "$REPO_DIR" ]]; then
        log_err "Каталог стратегий не найден. Запустите: ./zapret.sh download-deps --default"
        return 1
    fi

    # Режим только проверки — ни root, ни сеть не нужны
    if [[ "$AT_VALIDATE_ONLY" == true ]]; then
        autotune_validate_only
        return $?
    fi

    case "$preset" in
        youtube) read -r -a AT_DOMAINS <<< "$AUTOTUNE_PRESET_YOUTUBE" ;;
        discord) read -r -a AT_DOMAINS <<< "$AUTOTUNE_PRESET_DISCORD" ;;
        common)  read -r -a AT_DOMAINS <<< "$AUTOTUNE_PRESET_COMMON" ;;
        all)     read -r -a AT_DOMAINS <<< "$AUTOTUNE_PRESET_YOUTUBE $AUTOTUNE_PRESET_DISCORD" ;;
        "")      ;;
        *) log_err "Неизвестный пресет: $preset (youtube|discord|common|all)"; return 1 ;;
    esac

    if [[ -n "$domains_raw" ]]; then
        read -r -a AT_DOMAINS <<< "$domains_raw"
    fi

    if [[ -n "$tests_raw" ]]; then
        IFS=',' read -r -a AT_TESTS <<< "$tests_raw"
        local t
        for t in "${AT_TESTS[@]}"; do
            case "$t" in
                tls|quic|http|tcp) ;;
                *) log_err "Неизвестная проверка: $t (tls|quic|http|tcp)"; return 1 ;;
            esac
        done
    fi

    case "$AT_IPSET_MODE" in
        keep|any|none|loaded) ;;
        *) log_err "Неизвестный режим ipset: $AT_IPSET_MODE (keep|any|none|loaded)"; return 1 ;;
    esac

    # Без аргументов — мастер
    if [[ "$had_args" == false ]]; then
        _autotune_wizard || return 1
    fi

    [[ ${#AT_DOMAINS[@]} -eq 0 ]] && read -r -a AT_DOMAINS <<< "$AUTOTUNE_PRESET_COMMON"
    [[ ${#AT_TESTS[@]} -eq 0 ]] && AT_TESTS=(tls)

    # Для установки сервиса нужен init-бэкенд
    [[ "$AT_INSTALL_SERVICE" == true ]] && _load_init_backend

    autotune_run
}
