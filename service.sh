#!/usr/bin/env bash

# Совместимость со старым именем из zapret-discord-youtube-linux.
# Все команды работают так же, как у ./zapret.sh

exec "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/zapret.sh" "$@"
