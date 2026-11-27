#!/usr/bin/env bash

# =============================================================================
# Бэкенд файрвола: iptables + ip6tables
# =============================================================================

[[ -n "${_ZL_IPTABLES_BACKEND_LOADED:-}" ]] && return 0
_ZL_IPTABLES_BACKEND_LOADED=1

backend_check() {
    command -v iptables >/dev/null 2>&1 || return 1
}

# iptables понимает диапазоны как 1024:65535, nftables — как 1024-65535
_ipt_ports() {
    local p="${1//\{/}"
    p="${p//\}/}"
    echo "${p//-/:}"
}

# ip6tables может отсутствовать — тогда работаем только по IPv4
_ipt_commands() {
    local cmds=(iptables)
    command -v ip6tables >/dev/null 2>&1 && cmds+=(ip6tables)
    printf '%s\n' "${cmds[@]}"
}

# Модуль xt_connbytes есть не везде (контейнеры, урезанные ядра).
# Без него правило не создастся, поэтому проверяем его боевым добавлением.
_IPT_CONNBYTES=""

_ipt_has_connbytes() {
    [[ -n "$_IPT_CONNBYTES" ]] && { [[ "$_IPT_CONNBYTES" == "yes" ]]; return; }

    local probe="zapret_probe"
    local rc=0

    elevate iptables -t "$IPT_TABLE" -N "$probe" 2>/dev/null
    elevate iptables -t "$IPT_TABLE" -A "$probe" -p tcp \
        -m connbytes --connbytes-dir=original --connbytes-mode=packets --connbytes 1:6 \
        -j ACCEPT 2>/dev/null || rc=1
    elevate iptables -t "$IPT_TABLE" -F "$probe" 2>/dev/null
    elevate iptables -t "$IPT_TABLE" -X "$probe" 2>/dev/null

    if [[ $rc -eq 0 ]]; then
        _IPT_CONNBYTES="yes"
        return 0
    fi

    _IPT_CONNBYTES="no"
    log_warn "Модуль xt_connbytes недоступен: в очередь пойдут все пакеты на этих портах"
    log_warn "(работать будет, но нагрузка на CPU выше; на nftables этой проблемы нет)"
    return 1
}

backend_setup() {
    local tcp_ports="${1:-}"
    local udp_ports="${2:-}"
    local interface="${3:-}"
    local queue_num="${4:-$NFT_QUEUE_NUM}"
    local mark="${5:-$NFT_MARK}"
    local reply_chain="${6:-$IPT_CHAIN_REPLY}"

    local oif_clause=""
    local iif_clause=""
    if [[ -n "$interface" && "$interface" != "any" ]]; then
        oif_clause="-o $interface"
        iif_clause="-i $interface"
    fi

    local ipt_tcp ipt_udp
    ipt_tcp=$(_ipt_ports "$tcp_ports")
    ipt_udp=$(_ipt_ports "$udp_ports")

    backend_clear "$reply_chain"

    local -a cb_orig=() cb_reply=()
    if _ipt_has_connbytes; then
        cb_orig=(-m connbytes --connbytes-dir=original --connbytes-mode=packets --connbytes 1:6)
        cb_reply=(-m connbytes --connbytes-dir=reply --connbytes-mode=packets --connbytes 1:3)
    fi

    local cmd
    while read -r cmd; do
        elevate "$cmd" -t "$IPT_TABLE" -N "$IPT_CHAIN" || return 1
        elevate "$cmd" -t "$IPT_TABLE" -A POSTROUTING -j "$IPT_CHAIN" || return 1

        if [[ -n "$ipt_tcp" ]]; then
            # shellcheck disable=SC2086
            elevate "$cmd" -t "$IPT_TABLE" -A "$IPT_CHAIN" $oif_clause \
                -p tcp -m multiport --dports "$ipt_tcp" \
                "${cb_orig[@]}" \
                -m mark ! --mark "$mark" \
                -j NFQUEUE --queue-num "$queue_num" --queue-bypass || return 1
        fi

        if [[ -n "$ipt_udp" ]]; then
            # shellcheck disable=SC2086
            elevate "$cmd" -t "$IPT_TABLE" -A "$IPT_CHAIN" $oif_clause \
                -p udp -m multiport --dports "$ipt_udp" \
                "${cb_orig[@]}" \
                -m mark ! --mark "$mark" \
                -j NFQUEUE --queue-num "$queue_num" --queue-bypass || return 1
        fi

        if [[ -n "$ipt_tcp" ]]; then
            elevate "$cmd" -t "$IPT_TABLE" -N "$reply_chain" || return 1
            elevate "$cmd" -t "$IPT_TABLE" -A PREROUTING -j "$reply_chain" || return 1

            # shellcheck disable=SC2086
            elevate "$cmd" -t "$IPT_TABLE" -A "$reply_chain" $iif_clause \
                -p tcp -m multiport --sports "$ipt_tcp" \
                "${cb_reply[@]}" \
                -m mark ! --mark "$mark" \
                -j NFQUEUE --queue-num "$queue_num" --queue-bypass || return 1
        fi
    done < <(_ipt_commands)

    return 0
}

backend_clear() {
    local reply_chain="${1:-$IPT_CHAIN_REPLY}"
    local cmd

    while read -r cmd; do
        elevate "$cmd" -t "$IPT_TABLE" -D POSTROUTING -j "$IPT_CHAIN" 2>/dev/null
        elevate "$cmd" -t "$IPT_TABLE" -F "$IPT_CHAIN" 2>/dev/null
        elevate "$cmd" -t "$IPT_TABLE" -X "$IPT_CHAIN" 2>/dev/null
        elevate "$cmd" -t "$IPT_TABLE" -D PREROUTING -j "$reply_chain" 2>/dev/null
        elevate "$cmd" -t "$IPT_TABLE" -F "$reply_chain" 2>/dev/null
        elevate "$cmd" -t "$IPT_TABLE" -X "$reply_chain" 2>/dev/null
    done < <(_ipt_commands)

    return 0
}

backend_status() {
    local found=1
    local cmd

    while read -r cmd; do
        if elevate "$cmd" -t "$IPT_TABLE" -L "$IPT_CHAIN" -n >/dev/null 2>&1; then
            echo "--- $cmd -t $IPT_TABLE -L $IPT_CHAIN ---"
            elevate "$cmd" -t "$IPT_TABLE" -L "$IPT_CHAIN" -n -v
            found=0
        fi
    done < <(_ipt_commands)

    [[ $found -ne 0 ]] && echo "Правила iptables не установлены (цепочка $IPT_CHAIN отсутствует)."
    return $found
}
