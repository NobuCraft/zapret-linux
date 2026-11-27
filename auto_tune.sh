#!/usr/bin/env bash

# Совместимость: прежний auto_tune.sh — проверка произвольных доменов.
# Спрашивает домены и QUIC, затем запускает встроенный автоподбор.

DIR="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"

if [[ $# -gt 0 ]]; then
    exec "$DIR/zapret.sh" autotune "$@"
fi

read -r -p "Введите домен(ы) через пробел: " domains
[[ -z "$domains" ]] && { echo "Домены не заданы"; exit 1; }

read -r -p "Проверять QUIC? (y/N): " quic
tests="tls"
[[ "$quic" =~ ^[YyДд]$ ]] && tests="tls,quic"

exec "$DIR/zapret.sh" autotune --domains "$domains" --tests "$tests" --ipset any
