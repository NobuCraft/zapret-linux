#!/usr/bin/env bash

# =============================================================================
# Автотесты zapret-linux
#
# Не требуют root и не трогают сеть: проверяется синтаксис скриптов,
# разбор .bat-стратегий и работа с конфигурацией.
# Запуск: ./tests/selftest.sh
# =============================================================================

BASE_DIR="$(realpath "$(dirname "${BASH_SOURCE[0]}")/..")"
export BASE_DIR

source "$BASE_DIR/src/lib/constants.sh"
source "$BASE_DIR/src/lib/log.sh"
source "$BASE_DIR/src/lib/elevate.sh"
source "$BASE_DIR/src/lib/common.sh"
source "$BASE_DIR/src/lib/strategy.sh"
source "$BASE_DIR/src/lib/firewall.sh"

PASS=0
FAIL=0
FIXTURES=$(mktemp -d)
trap 'rm -rf "$FIXTURES"' EXIT

ok()   { echo "  ${C_GREEN}ok${C_NC}   $*"; PASS=$((PASS + 1)); }
nok()  { echo "  ${C_RED}FAIL${C_NC} $*"; FAIL=$((FAIL + 1)); }

assert_eq() {
    local expected="$1" actual="$2" msg="$3"
    if [[ "$expected" == "$actual" ]]; then
        ok "$msg"
    else
        nok "$msg"
        echo "       ожидалось: '$expected'"
        echo "       получено:  '$actual'"
    fi
}

assert_true() {
    if eval "$1"; then ok "$2"; else nok "$2 (условие: $1)"; fi
}

assert_false() {
    if eval "$1"; then nok "$2 (условие не должно выполняться: $1)"; else ok "$2"; fi
}

# -----------------------------------------------------------------------------
echo
echo "== Синтаксис скриптов =="
# -----------------------------------------------------------------------------
while IFS= read -r f; do
    if bash -n "$f" 2>/dev/null; then
        ok "$(realpath --relative-to="$BASE_DIR" "$f")"
    else
        nok "$(realpath --relative-to="$BASE_DIR" "$f")"
        bash -n "$f"
    fi
done < <(find "$BASE_DIR" -name '*.sh' -not -path '*/zapret-latest/*' | sort)

# -----------------------------------------------------------------------------
echo
echo "== Токенизатор =="
# -----------------------------------------------------------------------------
_tokenize '--a=1 --b="two words" --c'
assert_eq "3" "${#_TOKENS[@]}" "три токена"
assert_eq "--b=two words" "${_TOKENS[1]}" "кавычки снимаются, пробел внутри сохраняется"

_tokenize '  --x=1    --y=2  '
assert_eq "2" "${#_TOKENS[@]}" "лишние пробелы игнорируются"

# -----------------------------------------------------------------------------
echo
echo "== Нормализация портов =="
# -----------------------------------------------------------------------------
assert_eq "80,443" "$(_clean_ports '{80,443}')" "фигурные скобки убираются"
assert_eq "80,443" "$(_clean_ports '80,443,80')" "дубликаты убираются"
assert_eq "443,1024-65535" "$(_clean_ports '443, 1024-65535 ,abc')" "мусор отбрасывается"
assert_eq "" "$(_clean_ports '')" "пустой список"

# -----------------------------------------------------------------------------
echo
echo "== Разбор .bat =="
# -----------------------------------------------------------------------------

cat > "$FIXTURES/basic.bat" <<'EOF'
@echo off
chcp 65001 > nul
:: комментарий
cd /d "%~dp0"
call service.bat status_zapret

set "BIN=%~dp0bin\"
set "LISTS=%~dp0lists\"
cd /d %BIN%

start "zapret: %~n0" /min "%BIN%winws.exe" --wf-tcp=80,443,%GameFilterTCP% --wf-udp=443,%GameFilterUDP% ^
--filter-tcp=80,443 --hostlist="%LISTS%list-general.txt" --dpi-desync=fake --dpi-desync-repeats=6 --new ^
--filter-udp=443 --dpi-desync=fake --dpi-desync-repeats=2 --new ^
--filter-tcp=%GameFilterTCP% --dpi-desync=multisplit
EOF

parse_strategy_file "$FIXTURES/basic.bat" false false
assert_eq "80,443,12" "$STRAT_TCP_PORTS"  "порты TCP при выключенном GameFilter"
assert_eq "443,12"    "$STRAT_UDP_PORTS"  "порты UDP при выключенном GameFilter"
assert_eq "3"         "$STRAT_PROFILES"   "количество профилей"
assert_true '[[ " ${STRAT_ARGS[*]} " == *" --filter-tcp=12 "* ]]' "профиль GameFilter остаётся на порту-заглушке"
assert_false '[[ " ${STRAT_ARGS[*]} " == *"--wf-tcp"* ]]' "--wf-tcp не уходит в nfqws"
assert_true '[[ " ${STRAT_ARGS[*]} " == *"/lists/list-general.txt"* ]]' "%LISTS% раскрыт в абсолютный путь"

parse_strategy_file "$FIXTURES/basic.bat" true true
assert_eq "80,443,1024-65535" "$STRAT_TCP_PORTS" "порты TCP при включённом GameFilter"
assert_eq "443,1024-65535"    "$STRAT_UDP_PORTS" "порты UDP при включённом GameFilter"

parse_strategy_file "$FIXTURES/basic.bat" true false
assert_eq "80,443,1024-65535" "$STRAT_TCP_PORTS" "GameFilter только TCP: порты TCP"
assert_eq "443,12"            "$STRAT_UDP_PORTS" "GameFilter только TCP: порты UDP"

# --- мусорные токены и опечатки ---
cat > "$FIXTURES/typos.bat" <<'EOF'
start "zapret" /min "%BIN%winws.exe" --wf-tcp=443 --wf-udp=443 ^
--filter-tcp=443 - -ipset-exclude="%LISTS%ipset-exclude.txt" --dpi-desync=fake
EOF

parse_strategy_file "$FIXTURES/typos.bat" false false
assert_false '[[ " ${STRAT_ARGS[*]} " == *" - "* ]]' "одиночный дефис отброшен"
assert_true  '[[ " ${STRAT_ARGS[*]} " == *" --ipset-exclude="* ]]' "однодефисная опечатка исправлена"
assert_true  '[[ ${#STRAT_WARNINGS[@]} -ge 2 ]]' "выданы предупреждения о правках"

# --- winws2 / lua ---
cat > "$FIXTURES/lua.bat" <<'EOF'
start "zapret" /min "%BIN%winws2.exe" --wf-tcp-out=443 --wf-udp-out=443 ^
--lua-init=@"%LUA%blobs.lua" ^
--filter-tcp=443 --lua-desync=fake:blob=tls_google
EOF

parse_strategy_file "$FIXTURES/lua.bat" false false
assert_eq "2" "$?" "lua-стратегия отвергнута" 2>/dev/null
assert_true '[[ -n "$STRAT_UNSUPPORTED" ]]' "указана причина несовместимости"
assert_true '[[ "$STRAT_UNSUPPORTED" == *lua* ]]' "в причине упомянут lua"

# --- Windows-специфичные опции выбрасываются ---
cat > "$FIXTURES/winonly.bat" <<'EOF'
start "zapret" /min "%BIN%winws.exe" --wf-l3=ipv4,ipv6 --wf-tcp=443 --wf-udp=443 --ssid-filter=home ^
--debug=1 --daemon --qnum=999 --filter-tcp=443 --dpi-desync=fake
EOF

parse_strategy_file "$FIXTURES/winonly.bat" false false
assert_false '[[ " ${STRAT_ARGS[*]} " == *"--wf-l3"*    ]]' "--wf-l3 отброшен"
assert_false '[[ " ${STRAT_ARGS[*]} " == *"--ssid-filter"* ]]' "--ssid-filter отброшен"
assert_false '[[ " ${STRAT_ARGS[*]} " == *"--qnum"*     ]]' "--qnum не берётся из стратегии"
assert_false '[[ " ${STRAT_ARGS[*]} " == *"--daemon"*   ]]' "--daemon не берётся из стратегии"

# --- отсутствие команды winws ---
cat > "$FIXTURES/empty.bat" <<'EOF'
@echo off
echo nothing here
EOF

parse_strategy_file "$FIXTURES/empty.bat" false false
assert_eq "2" "$?" "файл без winws отвергнут" 2>/dev/null
assert_true '[[ -n "$STRAT_UNSUPPORTED" ]]' "указана причина для файла без winws"

# -----------------------------------------------------------------------------
echo
echo "== Реальные стратегии =="
# -----------------------------------------------------------------------------
if [[ -d "$REPO_DIR" ]]; then
    total=0; good=0
    while IFS= read -r name; do
        total=$((total + 1))
        path=$(get_strategy_path "$name")
        if parse_strategy_file "$path" false false; then
            good=$((good + 1))
        else
            echo "       $name: $STRAT_UNSUPPORTED"
        fi
    done < <(get_strategies)
    assert_eq "$total" "$good" "разобраны все стратегии ($good/$total)"

    if [[ -x "$NFQWS_PATH" ]]; then
        bad=0
        while IFS= read -r name; do
            strategy_validate "$name" false false || bad=$((bad + 1))
        done < <(get_strategies)
        assert_eq "0" "$bad" "nfqws --dry-run принял все стратегии"
    else
        echo "  ${C_YELLOW}skip${C_NC} nfqws не установлен — dry-run пропущен"
    fi
else
    echo "  ${C_YELLOW}skip${C_NC} стратегии не загружены (./zapret.sh download-deps --default)"
fi

# -----------------------------------------------------------------------------
echo
echo "== Конфигурация =="
# -----------------------------------------------------------------------------
SAVED_CONF=""
[[ -f "$CONF_FILE" ]] && { SAVED_CONF=$(mktemp); cp "$CONF_FILE" "$SAVED_CONF"; }

CONF_FILE="$FIXTURES/conf.env"
write_config "general.bat" "eth0" "true" "false" "nftables"
assert_true 'check_conf_file "$CONF_FILE"' "записанный конфиг проходит проверку"

( load_config "$CONF_FILE"
  [[ "$strategy" == "general.bat" && "$interface" == "eth0" && \
     "$gamefiltertcp" == "true" && "$gamefilterudp" == "false" ]] ) \
    && ok "конфиг читается обратно без потерь" \
    || nok "конфиг читается обратно без потерь"

: > "$FIXTURES/broken.env"
assert_false 'check_conf_file "$FIXTURES/broken.env"' "пустой конфиг отвергается"

CONF_FILE="$BASE_DIR/conf.env"
[[ -n "$SAVED_CONF" ]] && { cp "$SAVED_CONF" "$CONF_FILE"; rm -f "$SAVED_CONF"; }

# -----------------------------------------------------------------------------
echo
echo "== Бэкенды файрвола =="
# -----------------------------------------------------------------------------
backends=$(list_available_backends | paste -sd, -)
assert_eq "nftables,iptables" "$backends" "бэкенды находятся в правильном порядке"
assert_true '[[ -n "$(list_working_backends)" ]]' "доступен хотя бы один бэкенд"

# -----------------------------------------------------------------------------
echo
echo "=============================================="
echo "Пройдено: ${C_GREEN}${PASS}${C_NC}   Провалено: ${C_RED}${FAIL}${C_NC}"
echo "=============================================="

[[ $FAIL -gt 0 ]] && exit 1
exit 0
