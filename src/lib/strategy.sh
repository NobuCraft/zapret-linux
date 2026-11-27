#!/usr/bin/env bash

# =============================================================================
# Работа со стратегиями: поиск, список, разбор .bat в аргументы nfqws
# =============================================================================

[[ -n "${_ZL_STRATEGY_LOADED:-}" ]] && return 0
_ZL_STRATEGY_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"

# -----------------------------------------------------------------------------
# Результат разбора (глобальные переменные)
# -----------------------------------------------------------------------------
STRAT_TCP_PORTS=""        # порты для --wf-tcp  -> правила файрвола
STRAT_UDP_PORTS=""        # порты для --wf-udp  -> правила файрвола
STRAT_ARGS=()             # аргументы профилей для nfqws
STRAT_PROFILES=0          # количество профилей (--new блоков)
STRAT_UNSUPPORTED=""      # непустая строка = стратегия не поддерживается nfqws
STRAT_WARNINGS=()         # некритичные замечания

# -----------------------------------------------------------------------------
# Поиск стратегий
# -----------------------------------------------------------------------------

# Список доступных стратегий (только имена файлов)
get_strategies() {
    {
        if [[ -d "$CUSTOM_STRATEGIES_DIR" ]]; then
            find "$CUSTOM_STRATEGIES_DIR" -maxdepth 1 -type f -name "*.bat" -printf "%f\n" 2>/dev/null
        fi
        if [[ -d "$REPO_DIR" ]]; then
            find "$REPO_DIR" -maxdepth 1 -type f \
                \( -name "general*.bat" -o -name "discord*.bat" -o -name "youtube*.bat" \) \
                -printf "%f\n" 2>/dev/null
        fi
    } | sort -u
}

show_strategies() {
    echo "Доступные стратегии:"
    echo
    get_strategies
}

# Полный путь к файлу стратегии ("" если не найдена)
get_strategy_path() {
    local strategy="$1"

    if [[ -f "$CUSTOM_STRATEGIES_DIR/$strategy" ]]; then
        echo "$CUSTOM_STRATEGIES_DIR/$strategy"
    elif [[ -f "$REPO_DIR/$strategy" ]]; then
        echo "$REPO_DIR/$strategy"
    else
        echo ""
    fi
}

# Приводит пользовательский ввод к реальному имени файла стратегии
normalize_strategy() {
    local s="$1"
    local match

    match=$(get_strategies | grep -E "^(${s}|${s}\.bat|general_${s}|general_${s}\.bat)$" | head -n1)
    [[ -n "$match" ]] && { echo "$match"; return 0; }

    match=$(get_strategies | grep -i -E "^(${s}|${s}\.bat|general_${s}|general_${s}\.bat)$" | head -n1)
    [[ -n "$match" ]] && { echo "$match"; return 0; }

    # Последняя попытка — подстрока
    match=$(get_strategies | grep -i -F -- "$s" | head -n1)
    [[ -n "$match" ]] && { echo "$match"; return 0; }

    return 1
}

# Интерактивный выбор стратегии -> $selected_strategy
select_strategy_interactive() {
    local strategies_list
    mapfile -t strategies_list < <(get_strategies)

    if [[ ${#strategies_list[@]} -eq 0 ]]; then
        handle_error "Не найдены файлы стратегий (.bat). Запустите: ./zapret.sh download-deps --default"
    fi

    echo "Доступные стратегии:"
    select selected_strategy in "${strategies_list[@]}"; do
        if [[ -n "$selected_strategy" ]]; then
            log "Выбрана стратегия: $selected_strategy"
            return 0
        fi
        echo "Неверный выбор. Попробуйте ещё раз."
    done
}

# -----------------------------------------------------------------------------
# Токенизация командной строки с учётом кавычек
# Результат -> массив _TOKENS
# -----------------------------------------------------------------------------
_tokenize() {
    local line="$1"
    local ch cur="" in_quotes=0 started=0 i

    _TOKENS=()

    for ((i = 0; i < ${#line}; i++)); do
        ch="${line:i:1}"
        case "$ch" in
            '"')
                in_quotes=$((1 - in_quotes))
                started=1
                ;;
            ' '|$'\t'|$'\n')
                if [[ $in_quotes -eq 1 ]]; then
                    cur+="$ch"
                elif [[ $started -eq 1 ]]; then
                    _TOKENS+=("$cur")
                    cur=""
                    started=0
                fi
                ;;
            *)
                cur+="$ch"
                started=1
                ;;
        esac
    done

    [[ $started -eq 1 ]] && _TOKENS+=("$cur")
    return 0
}

# -----------------------------------------------------------------------------
# Опции, которые нельзя передавать nfqws
# -----------------------------------------------------------------------------

# Опции winws/WinDivert, не существующие в nfqws (молча выбрасываем)
_is_windows_only_opt() {
    case "$1" in
        --wf-tcp|--wf-udp|--wf-tcp-out|--wf-udp-out|--wf-l3|--wf-raw|--wf-save|--wf-iface|\
        --ssid-filter|--nlm-filter|--ipcache-ip-only)
            return 0 ;;
    esac
    return 1
}

# Опции, которые задаёт сам адаптер (перетирать нельзя)
_is_managed_opt() {
    case "$1" in
        --daemon|--qnum|--pidfile|--dpi-desync-fwmark|--debug|--user|--uid|--comment|--dry-run)
            return 0 ;;
    esac
    return 1
}

# Движок lua (winws2) — nfqws его не умеет
_is_lua_engine_opt() {
    case "$1" in
        --lua-init|--lua-desync|--lua-file|--template|--import|--payload|--out-range|--name|--blob)
            return 0 ;;
    esac
    return 1
}

# -----------------------------------------------------------------------------
# Разбор .bat файла стратегии
#
# Аргументы:
#   $1 — путь к .bat
#   $2 — gamefilter TCP (true/false)
#   $3 — gamefilter UDP (true/false)
#
# Возвращает 0 при успехе; при неподдерживаемой стратегии — 2.
# -----------------------------------------------------------------------------
parse_strategy_file() {
    local file="$1"
    local gf_tcp="${2:-false}"
    local gf_udp="${3:-false}"

    STRAT_TCP_PORTS=""
    STRAT_UDP_PORTS=""
    STRAT_ARGS=()
    STRAT_PROFILES=0
    STRAT_UNSUPPORTED=""
    STRAT_WARNINGS=()

    [[ -f "$file" ]] || { STRAT_UNSUPPORTED="файл не найден: $file"; return 2; }

    local bin_dir="$REPO_DIR/bin/"
    local lists_dir="$REPO_DIR/lists/"
    local lua_dir="$REPO_DIR/lua/"

    # 1. Читаем файл, убираем CR, склеиваем продолжения строк (^ в конце)
    local content
    content=$(tr -d '\r' < "$file")

    # Отбрасываем всё до вызова winws — служебные строки .bat нам не нужны
    local cmdline
    cmdline=$(printf '%s\n' "$content" | awk '
        BEGIN { started = 0 }
        {
            line = $0
            if (!started) {
                # ищем строку запуска winws.exe / winws2.exe
                if (match(tolower(line), /winws2?\.exe"?/)) {
                    started = 1
                    line = substr(line, RSTART + RLENGTH)
                } else {
                    next
                }
            }
            # снимаем символ продолжения строки
            sub(/[ \t]*\^[ \t]*$/, " ", line)
            printf "%s ", line
        }
    ')

    if [[ -z "${cmdline// /}" ]]; then
        STRAT_UNSUPPORTED="не найдена команда запуска winws в файле"
        return 2
    fi

    # 2. Подстановка переменных .bat
    cmdline="${cmdline//%BIN%/$bin_dir}"
    cmdline="${cmdline//%LISTS%/$lists_dir}"
    cmdline="${cmdline//%LUA%/$lua_dir}"
    cmdline="${cmdline//%~dp0/$REPO_DIR/}"

    # GameFilter: при выключенном фильтре подставляется «пустой» порт 12,
    # как это делает Windows-версия (service.bat :game_switch_status)
    local gf_any_ports="$GAME_FILTER_OFF_PORTS"
    [[ "$gf_tcp" == "true" || "$gf_udp" == "true" ]] && gf_any_ports="$GAME_FILTER_PORTS"

    local gf_tcp_ports="$GAME_FILTER_OFF_PORTS" gf_udp_ports="$GAME_FILTER_OFF_PORTS"
    [[ "$gf_tcp" == "true" ]] && gf_tcp_ports="$GAME_FILTER_PORTS"
    [[ "$gf_udp" == "true" ]] && gf_udp_ports="$GAME_FILTER_PORTS"

    cmdline="${cmdline//%GameFilterTCP%/$gf_tcp_ports}"
    cmdline="${cmdline//%GameFilterUDP%/$gf_udp_ports}"
    cmdline="${cmdline//%GameFilter%/$gf_any_ports}"

    # Экранирование '!' в cmd (=^! -> =!)
    cmdline="${cmdline//=^!/=!}"

    # 3. Токенизация
    _tokenize "$cmdline"

    # 4. Разбор токенов
    local -a profile=()
    local -a profiles_flat=()
    local tok opt val
    local profile_valid=1
    local profile_has_content=0
    local profiles_kept=0

    _flush_profile() {
        if [[ $profile_has_content -eq 1 && $profile_valid -eq 1 ]]; then
            if [[ $profiles_kept -gt 0 ]]; then
                profiles_flat+=("--new")
            fi
            profiles_flat+=("${profile[@]}")
            profiles_kept=$((profiles_kept + 1))
        fi
        profile=()
        profile_valid=1
        profile_has_content=0
    }

    for tok in "${_TOKENS[@]}"; do
        [[ -z "$tok" ]] && continue

        # Одиночный дефис — опечатка в некоторых стратегиях
        if [[ "$tok" == "-" ]]; then
            STRAT_WARNINGS+=("отброшен мусорный токен '-'")
            continue
        fi

        if [[ "$tok" == "--new" ]]; then
            _flush_profile
            continue
        fi

        # Разбиваем на опцию и значение
        if [[ "$tok" == *"="* ]]; then
            opt="${tok%%=*}"
            val="${tok#*=}"
        else
            opt="$tok"
            val=""
        fi

        # Чиним однодефисные опечатки вида -ipset-exclude=...
        if [[ "$opt" == -[a-z]* && "$opt" != --* ]]; then
            STRAT_WARNINGS+=("исправлена опечатка в опции: $opt -> -$opt")
            opt="-$opt"
            tok="-$tok"
        fi

        if _is_lua_engine_opt "$opt"; then
            STRAT_UNSUPPORTED="стратегия использует lua-движок winws2 ($opt), nfqws его не поддерживает"
            return 2
        fi

        # --wf-* содержат порты для файрвола
        case "$opt" in
            --wf-tcp|--wf-tcp-out)
                STRAT_TCP_PORTS="$val"
                continue
                ;;
            --wf-udp|--wf-udp-out)
                STRAT_UDP_PORTS="$val"
                continue
                ;;
        esac

        if _is_windows_only_opt "$opt"; then
            debug_log "пропущена winws-опция: $opt"
            continue
        fi

        if _is_managed_opt "$opt"; then
            debug_log "пропущена опция, управляемая адаптером: $opt"
            continue
        fi

        # Фильтр портов профиля: пустой или с незаменённой переменной -> профиль мёртв
        if [[ "$opt" == "--filter-tcp" || "$opt" == "--filter-udp" ]]; then
            if [[ -z "$val" || "$val" == *%* ]]; then
                profile_valid=0
                continue
            fi
        fi

        profile+=("$tok")
        profile_has_content=1
    done

    _flush_profile
    unset -f _flush_profile

    STRAT_ARGS=("${profiles_flat[@]}")
    STRAT_PROFILES=$profiles_kept

    if [[ $profiles_kept -eq 0 ]]; then
        STRAT_UNSUPPORTED="не найдено ни одного рабочего профиля desync"
        return 2
    fi

    # 5. Порты для файрвола
    STRAT_TCP_PORTS=$(_clean_ports "$STRAT_TCP_PORTS")
    STRAT_UDP_PORTS=$(_clean_ports "$STRAT_UDP_PORTS")

    if [[ -z "$STRAT_TCP_PORTS" && -z "$STRAT_UDP_PORTS" ]]; then
        # Стратегия без --wf-* — собираем порты из фильтров профилей
        _collect_ports_from_filters
    fi

    if [[ -z "$STRAT_TCP_PORTS" && -z "$STRAT_UDP_PORTS" ]]; then
        STRAT_UNSUPPORTED="не удалось определить порты (--wf-tcp/--wf-udp отсутствуют)"
        return 2
    fi

    # 6. Проверяем, что файлы списков/паттернов существуют
    _check_referenced_files

    return 0
}

# Убирает мусор из списка портов и дубликаты
_clean_ports() {
    local raw="$1"
    [[ -z "$raw" ]] && { echo ""; return 0; }

    raw="${raw//\{/}"
    raw="${raw//\}/}"

    local -a out=()
    local part
    local IFS=','
    for part in $raw; do
        part="${part// /}"
        [[ -z "$part" ]] && continue
        [[ "$part" =~ ^[0-9]+(-[0-9]+)?$ ]] || continue
        out+=("$part")
    done

    local joined
    joined=$(printf '%s\n' "${out[@]}" | awk '!seen[$0]++' | paste -sd, -)
    echo "$joined"
}

# Фолбэк: собрать порты из --filter-tcp/--filter-udp профилей
_collect_ports_from_filters() {
    local tok opt val
    local tcp="" udp=""

    for tok in "${STRAT_ARGS[@]}"; do
        [[ "$tok" == *"="* ]] || continue
        opt="${tok%%=*}"
        val="${tok#*=}"
        case "$opt" in
            --filter-tcp) tcp+="${tcp:+,}$val" ;;
            --filter-udp) udp+="${udp:+,}$val" ;;
        esac
    done

    STRAT_TCP_PORTS=$(_clean_ports "$tcp")
    STRAT_UDP_PORTS=$(_clean_ports "$udp")
}

# Предупреждает об отсутствующих файлах, на которые ссылается стратегия
_check_referenced_files() {
    local tok opt val path
    for tok in "${STRAT_ARGS[@]}"; do
        [[ "$tok" == *"="* ]] || continue
        opt="${tok%%=*}"
        val="${tok#*=}"

        case "$opt" in
            --hostlist|--hostlist-exclude|--ipset|--ipset-exclude|--hostlist-auto)
                path="$val"
                ;;
            --dpi-desync-fake-*|--dpi-desync-split-seqovl-pattern|\
            --dpi-desync-fakedsplit-pattern|--dpi-desync-udplen-pattern)
                # формат: [+ofs]@<filename> | <filename> | 0xHEX
                [[ "$val" == 0x* || "$val" == "!"* ]] && continue
                path="${val#+*@}"
                path="${path#@}"
                ;;
            *)
                continue
                ;;
        esac

        [[ -z "$path" || "$path" != /* ]] && continue
        if [[ ! -e "$path" ]]; then
            STRAT_WARNINGS+=("отсутствует файл: $path")
        fi
    done
}

# -----------------------------------------------------------------------------
# Проверка разобранной стратегии средствами самого nfqws (--dry-run).
# Не требует root и не трогает сеть.
# Возвращает 0/1, текст ошибки кладёт в STRAT_DRYRUN_OUTPUT.
# -----------------------------------------------------------------------------
STRAT_DRYRUN_OUTPUT=""

strategy_dry_run() {
    STRAT_DRYRUN_OUTPUT=""

    if [[ ! -x "$NFQWS_PATH" ]]; then
        STRAT_DRYRUN_OUTPUT="бинарник nfqws не найден: $NFQWS_PATH"
        return 1
    fi

    local out rc
    out=$("$NFQWS_PATH" --dry-run --qnum="$NFT_QUEUE_NUM" \
            --dpi-desync-fwmark="$NFT_MARK" "${STRAT_ARGS[@]}" 2>&1)
    rc=$?

    STRAT_DRYRUN_OUTPUT="$out"
    return $rc
}

# Разбор + проверка одной стратегии по имени. Удобно для CLI/автоподбора.
strategy_validate() {
    local name="$1"
    local gf_tcp="${2:-false}"
    local gf_udp="${3:-false}"

    local path
    path=$(get_strategy_path "$name")
    if [[ -z "$path" ]]; then
        STRAT_UNSUPPORTED="стратегия не найдена: $name"
        return 2
    fi

    parse_strategy_file "$path" "$gf_tcp" "$gf_udp" || return 2
    strategy_dry_run || return 1
    return 0
}
