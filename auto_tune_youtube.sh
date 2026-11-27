#!/usr/bin/env bash

# Совместимость: прежний auto_tune_youtube.sh.
# Теперь это обёртка над встроенным автоподбором.

DIR="$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
exec "$DIR/zapret.sh" autotune --preset youtube "$@"
