#!/usr/bin/env bash

# =============================================================================
# Ярлык в меню приложений
# =============================================================================

[[ -n "${_ZL_DESKTOP_LOADED:-}" ]] && return 0
_ZL_DESKTOP_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

create_desktop_shortcut() {
    ensure_config_exists || return 1

    local script_path="$BASE_DIR/zapret.sh"

    log "Создание системного ярлыка..."

    elevate tee "$DESKTOP_FILE" >/dev/null <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=Zapret Discord YouTube
Comment=Обход блокировок и замедления YouTube/Discord
Exec=bash -c 'cd "${BASE_DIR}" && bash "${script_path}" daemon'
Icon=network-workgroup
Terminal=true
Categories=Network;System;
Keywords=zapret;youtube;discord;dpi;
EOF

    elevate chmod 644 "$DESKTOP_FILE" || { log_err "Не удалось установить права на ярлык"; return 1; }

    command -v update-desktop-database >/dev/null 2>&1 && \
        elevate update-desktop-database /usr/share/applications 2>/dev/null

    log_ok "Ярлык создан: $DESKTOP_FILE"
    echo "Он доступен всем пользователям в категории «Сеть» / «Система»."
    echo
    echo "Чтобы не спрашивался пароль: ./zapret.sh setup-permissions"
    return 0
}

remove_desktop_shortcut() {
    if [[ ! -f "$DESKTOP_FILE" ]]; then
        log_err "Ярлык не найден: $DESKTOP_FILE"
        return 1
    fi

    log "Удаление системного ярлыка..."
    elevate rm -f "$DESKTOP_FILE" || { log_err "Не удалось удалить ярлык"; return 1; }

    command -v update-desktop-database >/dev/null 2>&1 && \
        elevate update-desktop-database /usr/share/applications 2>/dev/null

    log_ok "Ярлык удалён: $DESKTOP_FILE"
    return 0
}
