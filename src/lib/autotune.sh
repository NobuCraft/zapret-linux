#!/usr/bin/env bash

# =============================================================================
# Автоподбор стратегий
#
# Перебирает стратегии, применяет каждую и проверяет доступность целевых
# доменов (TLS 1.3 / QUIC / TCP / HTTP). Результаты ранжируются и сохраняются,
# лучшую стратегию можно сразу записать в conf.env и поднять сервисом.
# =============================================================================

[[ -n "${_ZL_AUTOTUNE_LOADED:-}" ]] && return 0
_ZL_AUTOTUNE_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/strategy.sh"
source "$(dirname "${BASH_SOURCE[0]}")/runner.sh"
source "$(dirname "${BASH_SOURCE[0]}")/ipswitch.sh"

# -----------------------------------------------------------------------------
# Параметры (выставляются CLI-парсером, здесь — значения по умолчанию)
# -----------------------------------------------------------------------------
AT_DOMAINS=()
AT_TESTS=(tls)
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
AT_IPSET_MODE="keep"        # keep | any | none | loaded
AT_STOP_ON_PERFECT=false
AT_OUT_TSV="$AUTOTUNE_RESULTS_TSV"
AT_OUT_TXT="$AUTOTUNE_RESULTS_TXT"
AT_OUT_JSON=""
AT_BASELINE=true

# -----------------------------------------------------------------------------
# Внутреннее состояние
# -----------------------------------------------------------------------------
_AT_RESULTS=()        # "score<TAB>ok<TAB>total<TAB>avg_ms<TAB>strategy<TAB>detail"
_AT_SKIPPED=()        # "strategy<TAB>причина"
_AT_TOTAL_CHECKS=0
_AT_HAVE_HTTP3=false
_AT_PREV_IPSET_MODE=""
_AT_BASELINE_LINE=""
_AT_INTERRUPTED=false

# -----------------------------------------------------------------------------
# Утилиты
# -----------------------------------------------------------------------------

_now_ms() {
    if [[ -n "${EPOCHREALTIME:-}" ]]; then
        local t="${EPOCHREALTIME/,/.}"
        echo $(( ${t%.*} * 1000 + 10#${t#*.} / 1000 ))
    else
        date +%s%3N
    fi
}

_at_detect_curl_features() {
    if curl --version 2>/dev/null | grep -qi 'HTTP3'; then
        _AT_HAVE_HTTP3=true
    fi
}

# Нормализует домен в URL
_at_url() {
    local d="$1" scheme="${2:-https}"
    [[ "$d" == http://* || "$d" == https://* ]] && { echo "$d"; return; }
    echo "${scheme}://${d}"
}

# -----------------------------------------------------------------------------
# Проверки. Каждая печатает "<ok|fail|skip> <ms>"
# -----------------------------------------------------------------------------

_at_check_tls() {
    local domain="$1"
    local url code start end
    url=$(_at_url "$domain" https)

    start=$(_now_ms)
    code=$(curl -s -o /dev/null -L --tlsv1.3 \
        -w '%{http_code}' \
        --connect-timeout "$AT_TIMEOUT" --max-time "$AT_TIMEOUT" \
        "$url" 2>/dev/null)
    end=$(_now_ms)

    if [[ "$code" =~ ^(2|3|4)[0-9][0-9]$ ]]; then
        echo "ok $((end - start))"
    else
        echo "fail $((end - start))"
    fi
}

_at_check_quic() {
    local domain="$1"
    local url code start end

    if [[ "$_AT_HAVE_HTTP3" != true ]]; then
        echo "skip 0"
        return
    fi

    url=$(_at_url "$domain" https)
    start=$(_now_ms)
    code=$(curl -s -o /dev/null -L --http3-only \
        -w '%{http_code}' \
        --connect-timeout "$AT_TIMEOUT" --max-time "$AT_TIMEOUT" \
        "$url" 2>/dev/null)
    end=$(_now_ms)

    if [[ "$code" =~ ^(2|3|4)[0-9][0-9]$ ]]; then
        echo "ok $((end - start))"
    else
        echo "fail $((end - start))"
    fi
}

_at_check_http() {
    local domain="$1"
    local url code start end
    url=$(_at_url "${domain#https://}" http)

    start=$(_now_ms)
    code=$(curl -s -o /dev/null -L \
        -w '%{http_code}' \
        --connect-timeout "$AT_TIMEOUT" --max-time "$AT_TIMEOUT" \
        "$url" 2>/dev/null)
    end=$(_now_ms)

    if [[ "$code" =~ ^(2|3|4)[0-9][0-9]$ ]]; then
        echo "ok $((end - start))"
    else
        echo "fail $((end - start))"
    fi
}

# Голый TCP-коннект на 443 — отделяет блокировку по IP от DPI
_at_check_tcp() {
    local domain="$1"
    local host="${domain#*://}"
    host="${host%%/*}"
    local start end

    start=$(_now_ms)
    if timeout "$AT_TIMEOUT" bash -c "exec 3<>/dev/tcp/${host}/443" 2>/dev/null; then
        end=$(_now_ms)
        exec 3<&- 2>/dev/null
        exec 3>&- 2>/dev/null
        echo "ok $((end - start))"
    else
        end=$(_now_ms)
        echo "fail $((end - start))"
    fi
}

_at_run_check() {
    local kind="$1" domain="$2"
    case "$kind" in
        tls)  _at_check_tls  "$domain" ;;
        quic) _at_check_quic "$domain" ;;
        http) _at_check_http "$domain" ;;
        tcp)  _at_check_tcp  "$domain" ;;
        *)    echo "skip 0" ;;
    esac
}

# Прогоняет все проверки по всем доменам.
# Печатает: "<ok_count> <total_count> <avg_ms> <detail>"
_at_probe_all() {
    local ok=0 total=0 sum_ms=0 measured=0
    local detail="" domain kind r status ms i best

    for domain in "${AT_DOMAINS[@]}"; do
        for kind in "${AT_TESTS[@]}"; do
            best="fail"
            ms=0
            for ((i = 0; i < AT_REPEATS; i++)); do
                r=$(_at_run_check "$kind" "$domain")
                status="${r%% *}"
                ms="${r##* }"
                [[ "$status" == "ok" || "$status" == "skip" ]] && { best="$status"; break; }
            done

            case "$best" in
                ok)
                    ok=$((ok + 1)); total=$((total + 1))
                    sum_ms=$((sum_ms + ms)); measured=$((measured + 1))
                    detail+="${detail:+ }${domain}/${kind}:ok"
                    ;;
                fail)
                    total=$((total + 1))
                    detail+="${detail:+ }${domain}/${kind}:fail"
                    ;;
                skip)
                    detail+="${detail:+ }${domain}/${kind}:skip"
                    ;;
            esac
        done
    done

    local avg=0
    [[ $measured -gt 0 ]] && avg=$((sum_ms / measured))

    echo "$ok $total $avg $detail"
}

# -----------------------------------------------------------------------------
# Подготовка списка стратегий
# -----------------------------------------------------------------------------

_at_build_strategy_list() {
    local all=() s

    if [[ ${#AT_STRATEGIES[@]} -gt 0 ]]; then
        all=("${AT_STRATEGIES[@]}")
    else
        mapfile -t all < <(get_strategies)
    fi

    local filtered=()
    for s in "${all[@]}"; do
        [[ -z "$s" ]] && continue
        if [[ -n "$AT_FILTER" ]]; then
            # shellcheck disable=SC2053
            [[ "$s" == $AT_FILTER ]] || continue
        fi
        if [[ -n "$AT_EXCLUDE" ]]; then
            # shellcheck disable=SC2053
            [[ "$s" == $AT_EXCLUDE ]] && continue
        fi
        filtered+=("$s")
    done

    if [[ "$AT_RESUME" == true && -f "$AT_OUT_TSV" ]]; then
        local tested=() kept=()
        mapfile -t tested < <(awk -F'\t' 'NR>1 {print $5}' "$AT_OUT_TSV" 2>/dev/null)
        for s in "${filtered[@]}"; do
            printf '%s\n' "${tested[@]}" | grep -qxF "$s" && continue
            kept+=("$s")
        done
        filtered=("${kept[@]}")
    fi

    if [[ "$AT_SHUFFLE" == true ]]; then
        mapfile -t filtered < <(printf '%s\n' "${filtered[@]}" | shuf)
    fi

    if [[ "$AT_LIMIT" -gt 0 && ${#filtered[@]} -gt $AT_LIMIT ]]; then
        filtered=("${filtered[@]:0:AT_LIMIT}")
    fi

    AT_STRATEGIES=("${filtered[@]}")
}

# -----------------------------------------------------------------------------
# Режим ipset на время теста
# -----------------------------------------------------------------------------

_at_ipset_prepare() {
    [[ "$AT_IPSET_MODE" == "keep" ]] && return 0
    [[ -d "$REPO_DIR/lists" ]] || return 0

    _AT_PREV_IPSET_MODE=$(get_mode_ipset)

    case "$AT_IPSET_MODE" in
        any)    switch_to_any ;;
        none)   switch_to_none ;;
        loaded) switch_to_loaded ;;
    esac

    log "Режим ipset на время теста: $(get_mode_ipset)"
}

_at_ipset_restore() {
    [[ -z "$_AT_PREV_IPSET_MODE" ]] && return 0
    [[ "$_AT_PREV_IPSET_MODE" == "$IPSET_UNSUPPORTED" ]] && return 0

    set_mode_ipset "$_AT_PREV_IPSET_MODE" >/dev/null 2>&1
    log "Режим ipset восстановлен: $(get_mode_ipset)"
    _AT_PREV_IPSET_MODE=""
}

# -----------------------------------------------------------------------------
# Вывод результатов
# -----------------------------------------------------------------------------

_at_sorted_results() {
    printf '%s\n' "${_AT_RESULTS[@]}" | sort -t$'\t' -k1,1nr -k4,4n
}

# Печатает таблицу в stdout — перенаправление делает вызывающая сторона
_at_print_table() {
    local score ok total avg name detail idx=0

    # Заголовок собран вручную: printf выравнивает по байтам, а кириллица
    # занимает по два байта на символ
    echo "────┬──────────────────────────────────────────────┬───────┬──────────"
    echo " №  │ Стратегия                                    │ Тесты │ Задержка"
    echo "────┼──────────────────────────────────────────────┼───────┼──────────"

    while IFS=$'\t' read -r score ok total avg name detail; do
        [[ -z "$name" ]] && continue
        idx=$((idx + 1))
        printf " %-2s │ %-44s │ %-5s │ %s\n" \
            "$idx" "${name:0:44}" "${ok}/${total}" "${avg} ms"
    done < <(_at_sorted_results)

    echo "────┴──────────────────────────────────────────────┴───────┴──────────"
}

_at_write_results() {
    mkdir -p "$(dirname "$AT_OUT_TSV")" 2>/dev/null

    {
        printf 'score\tok\ttotal\tavg_ms\tstrategy\tdetail\n'
        _at_sorted_results
    } > "$AT_OUT_TSV"

    {
        echo "Автоподбор стратегий zapret — $(date '+%Y-%m-%d %H:%M:%S')"
        echo
        echo "Цели:        ${AT_DOMAINS[*]}"
        echo "Проверки:    ${AT_TESTS[*]}"
        echo "Интерфейс:   $AT_INTERFACE"
        echo "GameFilter:  tcp=$AT_GF_TCP udp=$AT_GF_UDP"
        echo "Режим ipset: ${AT_IPSET_MODE}"
        [[ -n "$_AT_BASELINE_LINE" ]] && echo "Без zapret:  $_AT_BASELINE_LINE"
        echo "Проверено:   ${#_AT_RESULTS[@]} стратегий, пропущено: ${#_AT_SKIPPED[@]}"
        echo
        _at_print_table
        echo
        echo "Подробности:"
        local score ok total avg name detail
        while IFS=$'\t' read -r score ok total avg name detail; do
            [[ -z "$name" ]] && continue
            echo "  $name  [$ok/$total, ${avg}ms]"
            echo "      $detail"
        done < <(_at_sorted_results)

        if [[ ${#_AT_SKIPPED[@]} -gt 0 ]]; then
            echo
            echo "Пропущенные стратегии:"
            local s
            for s in "${_AT_SKIPPED[@]}"; do
                echo "  ${s//$'\t'/ — }"
            done
        fi
    } > "$AT_OUT_TXT"

    if [[ -n "$AT_OUT_JSON" ]]; then
        _at_write_json > "$AT_OUT_JSON"
    fi
}

_at_json_escape() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    printf '%s' "$s"
}

_at_write_json() {
    local score ok total avg name detail first=1

    echo "{"
    printf '  "date": "%s",\n' "$(date -Iseconds)"
    printf '  "domains": ['
    local i
    for i in "${!AT_DOMAINS[@]}"; do
        [[ $i -gt 0 ]] && printf ', '
        printf '"%s"' "$(_at_json_escape "${AT_DOMAINS[$i]}")"
    done
    printf '],\n'
    printf '  "tests": ['
    for i in "${!AT_TESTS[@]}"; do
        [[ $i -gt 0 ]] && printf ', '
        printf '"%s"' "${AT_TESTS[$i]}"
    done
    printf '],\n'
    printf '  "results": [\n'

    while IFS=$'\t' read -r score ok total avg name detail; do
        [[ -z "$name" ]] && continue
        [[ $first -eq 0 ]] && printf ',\n'
        first=0
        printf '    {"strategy": "%s", "ok": %s, "total": %s, "avg_ms": %s, "detail": "%s"}' \
            "$(_at_json_escape "$name")" "$ok" "$total" "$avg" "$(_at_json_escape "$detail")"
    done < <(_at_sorted_results)

    printf '\n  ]\n}\n'
}

# Имя лучшей стратегии ("" если ни одна не сработала)
_at_best_strategy() {
    local score ok total avg name detail
    IFS=$'\t' read -r score ok total avg name detail < <(_at_sorted_results | head -n1)
    [[ -n "$name" && "$ok" -gt 0 ]] && echo "$name"
}

# Стратегия по номеру из таблицы
_at_strategy_by_index() {
    local want="$1"
    _at_sorted_results | awk -F'\t' -v n="$want" 'NR==n {print $5}'
}

# -----------------------------------------------------------------------------
# Режим только проверки (без root и без трафика)
# -----------------------------------------------------------------------------
autotune_validate_only() {
    _at_build_strategy_list

    print_header "Проверка стратегий (nfqws --dry-run)"

    local total=${#AT_STRATEGIES[@]}
    local idx=0 ok_count=0 fail_count=0
    local s rc

    [[ $total -eq 0 ]] && { log_err "Стратегии не найдены"; return 1; }

    for s in "${AT_STRATEGIES[@]}"; do
        idx=$((idx + 1))
        printf '  [%2d/%d] %-46s ' "$idx" "$total" "${s:0:46}"

        strategy_validate "$s" "$AT_GF_TCP" "$AT_GF_UDP"
        rc=$?

        if [[ $rc -eq 0 ]]; then
            echo "${C_GREEN}OK${C_NC} (профилей: $STRAT_PROFILES, tcp: ${STRAT_TCP_PORTS:-—}, udp: ${STRAT_UDP_PORTS:-—})"
            ok_count=$((ok_count + 1))
        elif [[ $rc -eq 2 ]]; then
            echo "${C_YELLOW}SKIP${C_NC} — $STRAT_UNSUPPORTED"
            _AT_SKIPPED+=("$s"$'\t'"$STRAT_UNSUPPORTED")
            fail_count=$((fail_count + 1))
        else
            echo "${C_RED}FAIL${C_NC}"
            echo "         $(echo "$STRAT_DRYRUN_OUTPUT" | tail -n2 | tr '\n' ' ')"
            _AT_SKIPPED+=("$s"$'\t'"nfqws отклонил параметры")
            fail_count=$((fail_count + 1))
        fi
    done

    echo
    echo "Корректных стратегий: ${C_GREEN}${ok_count}${C_NC}, проблемных: ${C_RED}${fail_count}${C_NC}"
    [[ $fail_count -gt 0 ]] && return 1
    return 0
}

# -----------------------------------------------------------------------------
# Основной цикл подбора
# -----------------------------------------------------------------------------
autotune_run() {
    _at_detect_curl_features

    if [[ ${#AT_DOMAINS[@]} -eq 0 ]]; then
        log_err "Не заданы домены для проверки"
        return 1
    fi

    # quic без поддержки в curl — бессмысленная проверка
    local t tests_kept=()
    for t in "${AT_TESTS[@]}"; do
        if [[ "$t" == "quic" && "$_AT_HAVE_HTTP3" != true ]]; then
            log_warn "curl собран без HTTP/3 — проверка QUIC пропускается"
            continue
        fi
        tests_kept+=("$t")
    done
    AT_TESTS=("${tests_kept[@]}")
    [[ ${#AT_TESTS[@]} -eq 0 ]] && { log_err "Не осталось ни одной проверки"; return 1; }

    _at_build_strategy_list
    local total=${#AT_STRATEGIES[@]}
    [[ $total -eq 0 ]] && { log_err "Нет стратегий для проверки"; return 1; }

    _AT_TOTAL_CHECKS=$(( ${#AT_DOMAINS[@]} * ${#AT_TESTS[@]} ))

    print_header "Автоподбор стратегий"
    echo "  Цели:        ${AT_DOMAINS[*]}"
    echo "  Проверки:    ${AT_TESTS[*]}"
    echo "  Стратегий:   $total"
    echo "  Интерфейс:   $AT_INTERFACE"
    echo "  GameFilter:  tcp=$AT_GF_TCP udp=$AT_GF_UDP"
    echo "  Режим ipset: $AT_IPSET_MODE"
    local est=$(( total * (AT_WAIT + _AT_TOTAL_CHECKS * 2) ))
    echo "  Оценка времени: ~$((est / 60)) мин $((est % 60)) сек (худший случай дольше)"
    echo

    if ! elevate_is_passwordless; then
        log_warn "Повышение прав требует пароль — он может запрашиваться во время перебора."
        log_warn "Рекомендуется: ./zapret.sh setup-permissions"
        elevate_cache_credentials || true
    fi

    # Чистим окружение и готовим ipset
    zapret_teardown true
    _at_ipset_prepare

    # Корректное завершение по Ctrl+C
    trap '_AT_INTERRUPTED=true' INT

    # --- Базовая проверка без zapret ---
    if [[ "$AT_BASELINE" == true ]]; then
        echo -n "  Проверка без zapret... "
        local base ok total_c avg detail
        base=$(_at_probe_all)
        read -r ok total_c avg detail <<< "$base"
        _AT_BASELINE_LINE="$ok/$total_c доступно (${avg} ms)"
        echo "$ok/$total_c доступно"

        if [[ "$ok" -eq "$total_c" ]]; then
            echo
            log_ok "Все цели уже доступны без zapret."
            if [[ "${AT_YES:-false}" != true ]]; then
                if ! ask_yes_no "Всё равно продолжить подбор?" "n"; then
                    _at_ipset_restore
                    trap - INT
                    return 0
                fi
            fi
        fi
        echo
    fi

    # --- Перебор ---
    local idx=0 s rc probe ok total_c avg detail score
    for s in "${AT_STRATEGIES[@]}"; do
        [[ "$_AT_INTERRUPTED" == true ]] && { echo; log_warn "Прервано пользователем"; break; }

        idx=$((idx + 1))
        printf '  [%2d/%d] %-42s ' "$idx" "$total" "${s:0:42}"

        # Применяем стратегию, подавляя её обычный вывод
        if ! zapret_apply "$s" "$AT_INTERFACE" "$AT_GF_TCP" "$AT_GF_UDP" >/dev/null 2>"$STATE_DIR/autotune.err"; then
            local reason
            reason=$(tail -n1 "$STATE_DIR/autotune.err" 2>/dev/null)
            [[ -z "$reason" ]] && reason="не удалось применить"
            echo "${C_YELLOW}SKIP${C_NC} — ${reason:0:60}"
            _AT_SKIPPED+=("$s"$'\t'"$reason")
            zapret_teardown true
            continue
        fi

        sleep "$AT_WAIT"

        probe=$(_at_probe_all)
        read -r ok total_c avg detail <<< "$probe"

        # Очки: пройденные проверки важнее, задержка — тай-брейк
        score=$(( ok * 1000 - avg / 10 ))
        _AT_RESULTS+=("$score"$'\t'"$ok"$'\t'"$total_c"$'\t'"$avg"$'\t'"$s"$'\t'"$detail")

        if [[ "$ok" -eq "$total_c" && "$total_c" -gt 0 ]]; then
            echo "${C_GREEN}${ok}/${total_c}${C_NC}  ${avg} ms"
        elif [[ "$ok" -gt 0 ]]; then
            echo "${C_YELLOW}${ok}/${total_c}${C_NC}  ${avg} ms"
        else
            echo "${C_RED}${ok}/${total_c}${C_NC}"
        fi

        zapret_teardown true

        if [[ "$AT_STOP_ON_PERFECT" == true && "$ok" -eq "$total_c" && "$total_c" -gt 0 ]]; then
            log_ok "Найдена полностью рабочая стратегия, останавливаюсь"
            break
        fi
    done

    trap - INT

    _at_ipset_restore
    zapret_teardown true

    # --- Результаты ---
    echo
    print_header "Результаты"

    if [[ ${#_AT_RESULTS[@]} -eq 0 ]]; then
        log_err "Ни одна стратегия не была протестирована"
        [[ ${#_AT_SKIPPED[@]} -gt 0 ]] && printf '  %s\n' "${_AT_SKIPPED[@]//$'\t'/ — }"
        return 1
    fi

    _at_print_table
    _at_write_results

    echo
    echo "Отчёт: $AT_OUT_TXT"
    echo "Данные: $AT_OUT_TSV"
    [[ -n "$AT_OUT_JSON" ]] && echo "JSON:  $AT_OUT_JSON"

    if [[ ${#_AT_SKIPPED[@]} -gt 0 ]]; then
        echo
        echo "Пропущено стратегий: ${#_AT_SKIPPED[@]} (подробности в отчёте)"
    fi

    local best
    best=$(_at_best_strategy)

    if [[ -z "$best" ]]; then
        echo
        log_err "Ни одна стратегия не прошла проверки."
        echo "Что можно попробовать:"
        echo "  • другой режим ipset:      --ipset any"
        echo "  • включить GameFilter:     --gt --gu"
        echo "  • увеличить паузу:         --wait 5"
        echo "  • другую версию стратегий: ./zapret.sh download-deps"
        return 1
    fi

    echo
    log_ok "Лучшая стратегия: ${C_BOLD}${best}${C_NC}"

    # --- Применение ---
    if [[ "$AT_APPLY" == true ]]; then
        _at_apply_strategy "$best"
        return 0
    fi

    [[ "${AT_YES:-false}" == true ]] && return 0
    [[ "${NONINTERACTIVE:-false}" == true ]] && return 0

    _at_post_menu
    return 0
}

_at_apply_strategy() {
    local name="$1"
    local backend="${firewall_backend:-auto}"

    write_config "$name" "$AT_INTERFACE" "$AT_GF_TCP" "$AT_GF_UDP" "$backend"
    log_ok "Записано в $CONF_FILE: strategy=$name"

    if [[ "$AT_INSTALL_SERVICE" == true ]]; then
        if declare -F install_service >/dev/null; then
            install_service
        else
            log_warn "Модуль сервиса не загружен, установите вручную: ./zapret.sh service install"
        fi
    fi
}

_at_post_menu() {
    while true; do
        echo
        echo "Что дальше?"
        echo "  <номер>  — применить стратегию из таблицы (записать в conf.env)"
        echo "  r<номер> — запустить стратегию прямо сейчас (в этом терминале)"
        echo "  s        — применить лучшую и установить системный сервис"
        echo "  Enter    — выход"
        echo

        local input
        read -r -p "> " input

        case "$input" in
            "")
                return 0
                ;;
            s|S)
                local best
                best=$(_at_best_strategy)
                AT_INSTALL_SERVICE=true
                _at_apply_strategy "$best"
                return 0
                ;;
            r[0-9]*|R[0-9]*)
                local num="${input:1}"
                local name
                name=$(_at_strategy_by_index "$num")
                [[ -z "$name" ]] && { log_err "Нет стратегии под номером $num"; continue; }
                echo "Запуск $name..."
                zapret_apply "$name" "$AT_INTERFACE" "$AT_GF_TCP" "$AT_GF_UDP" || return 1
                echo
                echo "zapret запущен. Ctrl+C — остановить и выйти."
                trap 'zapret_teardown; exit 0' INT TERM
                while nfqws_is_running; do sleep 2; done
                return 0
                ;;
            [0-9]*)
                local name
                name=$(_at_strategy_by_index "$input")
                [[ -z "$name" ]] && { log_err "Нет стратегии под номером $input"; continue; }
                _at_apply_strategy "$name"
                return 0
                ;;
            *)
                log_err "Непонятный ввод"
                ;;
        esac
    done
}
