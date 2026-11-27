#!/usr/bin/env bash

# =============================================================================
# Общие константы проекта
# =============================================================================

[[ -n "${_ZL_CONSTANTS_LOADED:-}" ]] && return 0
_ZL_CONSTANTS_LOADED=1

# BASE_DIR задаётся точкой входа (zapret.sh)
if [[ -z "$BASE_DIR" ]]; then
    BASE_DIR="$(realpath "$(dirname "${BASH_SOURCE[0]}")/../..")"
fi

# nft и iptables обычно лежат только в sbin, которого нет в PATH у пользователя
case ":$PATH:" in
    *:/usr/sbin:*) ;;
    *) PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"; export PATH ;;
esac

# -----------------------------------------------------------------------------
# Пути
# -----------------------------------------------------------------------------
CONF_FILE="$BASE_DIR/conf.env"
REPO_DIR="$BASE_DIR/zapret-latest"
CUSTOM_STRATEGIES_DIR="$BASE_DIR/custom-strategies"
USER_LISTS_DIR="$BASE_DIR/user-lists"
NFQWS_PATH="$BASE_DIR/nfqws"
STATE_DIR="$BASE_DIR/.state"
AUTOTUNE_DIR="$BASE_DIR/autotune"
PID_FILE="$STATE_DIR/nfqws.pid"
RUN_STATE_FILE="$STATE_DIR/running.env"

# -----------------------------------------------------------------------------
# Сервис
# -----------------------------------------------------------------------------
SERVICE_NAME="zapret_discord_youtube"
DESKTOP_FILE="/usr/share/applications/zapret-discord-youtube.desktop"

# -----------------------------------------------------------------------------
# Файрвол
# -----------------------------------------------------------------------------
# auto | nftables | iptables
FIREWALL_BACKEND="${FIREWALL_BACKEND:-auto}"

NFT_TABLE="inet zapretunix"
NFT_CHAIN="post"
NFT_CHAIN_PRE="pre"
NFT_QUEUE_NUM=220
NFT_MARK="0x40000000"
NFT_RULE_COMMENT="Added by zapret script"

IPT_CHAIN="zapret"
# Имя с префиксом, чтобы не затереть чужую цепочку с общим названием
IPT_CHAIN_REPLY="zapret_reply"
IPT_TABLE="mangle"

# -----------------------------------------------------------------------------
# GameFilter
# Значения совпадают с Windows-версией Flowseal: при выключенном фильтре
# подставляется «пустой» порт 12, при включённом — весь диапазон.
# -----------------------------------------------------------------------------
GAME_FILTER_PORTS="1024-65535"
GAME_FILTER_OFF_PORTS="12"

# -----------------------------------------------------------------------------
# Режимы ipset
# -----------------------------------------------------------------------------
IPSET_LOADED="Loaded (Ipset + Lists)"
IPSET_ANY="Any (Весь траффик)"
IPSET_NONE="None (Только Lists)"
IPSET_UNSUPPORTED="Текущая версия конфигураций не поддерживается"

# -----------------------------------------------------------------------------
# Источники зависимостей
# -----------------------------------------------------------------------------
# Репозиторий со стратегиями
REPO_URL="https://github.com/Flowseal/zapret-discord-youtube"
# Последний коммит, стратегии которого совместимы с nfqws (без lua/winws2)
MAIN_REPO_REV="ef19845a801e4e743f7bdfdbd58f9745c6adbd60"

# Репозиторий zapret (бинарник nfqws)
ZAPRET_REPO="bol-van/zapret"
ZAPRET_RECOMMENDED_VERSION="v72.9"

# -----------------------------------------------------------------------------
# Автоподбор стратегий
# -----------------------------------------------------------------------------
AUTOTUNE_WAIT=3           # сек. ожидания после запуска стратегии
AUTOTUNE_TIMEOUT=5        # сек. таймаут одной проверки
AUTOTUNE_REPEATS=1        # повторов каждой проверки
AUTOTUNE_RESULTS_TSV="$AUTOTUNE_DIR/results.tsv"
AUTOTUNE_RESULTS_TXT="$AUTOTUNE_DIR/results.txt"

# Пресеты целей для автоподбора
AUTOTUNE_PRESET_YOUTUBE="www.youtube.com i.ytimg.com redirector.googlevideo.com yt3.ggpht.com"
AUTOTUNE_PRESET_DISCORD="discord.com gateway.discord.gg cdn.discordapp.com media.discordapp.net"
AUTOTUNE_PRESET_COMMON="www.youtube.com discord.com"
