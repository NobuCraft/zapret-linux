#!/usr/bin/env bash

# =============================================================================
# Загрузка зависимостей: бинарник nfqws и репозиторий со стратегиями
# =============================================================================

[[ -n "${_ZL_DOWNLOAD_LOADED:-}" ]] && return 0
_ZL_DOWNLOAD_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/log.sh"
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# -----------------------------------------------------------------------------
# nfqws
# -----------------------------------------------------------------------------

detect_platform_dir() {
    local os arch platform

    os=$(uname -s)
    arch=$(uname -m)

    case "$os" in
        Linux)
            case "$arch" in
                x86_64|amd64)   platform="linux-x86_64" ;;
                i686|i386)      platform="linux-x86" ;;
                armv7*|armv6*)  platform="linux-arm" ;;
                aarch64|arm64)  platform="linux-arm64" ;;
                mips64)         platform="linux-mips64" ;;
                mips64el)       platform="linux-mips64el" ;;
                mipsel)         platform="linux-mipsel" ;;
                mips)           platform="linux-mips" ;;
                ppc*)           platform="linux-ppc" ;;
                *) handle_error "Неподдерживаемая архитектура Linux: $arch" ;;
            esac
            ;;
        Darwin)  platform="mac64" ;;
        FreeBSD) platform="freebsd-x86_64" ;;
        *)       handle_error "Неподдерживаемая ОС: $os" ;;
    esac

    echo "$platform"
}

resolve_zapret_version() {
    local version="${1:-latest}"

    [[ "$version" != "latest" ]] && { echo "$version"; return 0; }

    local tag
    tag=$(curl -fsSL "https://api.github.com/repos/${ZAPRET_REPO}/releases/latest" 2>/dev/null \
        | grep -oP '"tag_name":\s*"\K[^"]+' | head -n1)

    [[ -z "$tag" ]] && handle_error "Не удалось определить последний релиз zapret"
    echo "$tag"
}

download_zapret_release() {
    local tag="$1"
    local archive="zapret-${tag}.tar.gz"
    local url="https://github.com/${ZAPRET_REPO}/releases/download/${tag}/${archive}"
    local tmp
    tmp="$(mktemp -d)/${archive}"

    log "Скачивание zapret: $url" >&2
    curl -fL --progress-bar "$url" -o "$tmp" || handle_error "Ошибка при скачивании zapret $tag"
    echo "$tmp"
}

extract_nfqws_binary() {
    local archive="$1"
    local platform_dir="$2"
    local out_dir="$3"
    local tmpdir
    tmpdir=$(mktemp -d)

    log "Распаковка архива zapret..." >&2
    tar -xzf "$archive" -C "$tmpdir" || handle_error "Ошибка при распаковке архива"

    local bin_path
    bin_path=$(find "$tmpdir" -type f -path "*binaries/${platform_dir}/nfqws" | head -n1)

    [[ -z "$bin_path" ]] && handle_error "Бинарник nfqws не найден для платформы ${platform_dir}"

    cp "$bin_path" "${out_dir}/nfqws"
    chmod +x "${out_dir}/nfqws"

    rm -rf "$tmpdir" "$(dirname "$archive")"
    log "Бинарник сохранён: ${out_dir}/nfqws" >&2
}

download_nfqws() {
    local version="${1:-latest}"
    local out_dir="${BASE_DIR}"

    log "Загрузка nfqws (версия: $version)..." >&2

    local platform tag archive
    platform=$(detect_platform_dir)
    log "Платформа: $platform" >&2

    tag=$(resolve_zapret_version "$version")
    log "Версия релиза: $tag" >&2

    archive=$(download_zapret_release "$tag")
    extract_nfqws_binary "$archive" "$platform" "$out_dir"

    [[ -x "$out_dir/nfqws" ]] || { log_err "Бинарник nfqws не создан"; return 1; }

    local ver
    ver=$("$out_dir/nfqws" --version 2>&1 | head -n1)
    log_ok "nfqws установлен: $ver"
    return 0
}

# -----------------------------------------------------------------------------
# Репозиторий стратегий
# -----------------------------------------------------------------------------

setup_repository() {
    local version="${1:-$MAIN_REPO_REV}"

    if [[ -d "$REPO_DIR" ]]; then
        if [[ "${INTERACTIVE_MODE:-false}" == "true" ]]; then
            log "Обнаружен существующий каталог стратегий."
            if ! ask_yes_no "Удалить его и скачать заново?" "n"; then
                log "Используется существующая версия."
                return 0
            fi
        fi

        # Сохраняем пользовательские списки
        if [[ -d "$REPO_DIR/lists" && -d "$USER_LISTS_DIR" ]]; then
            log "Сохранение пользовательских списков..."
            local f
            for f in "$USER_LISTS_DIR"/*; do
                [[ -f "$f" ]] || continue
                local base
                base=$(basename "$f")
                [[ -f "$REPO_DIR/lists/$base" ]] && cp -f "$REPO_DIR/lists/$base" "$f"
            done
        fi

        log "Удаление существующего каталога стратегий..."
        rm -rf "$REPO_DIR"
    fi

    log "Клонирование репозитория стратегий (версия: $version)..."

    if [[ "$version" =~ ^[0-9a-f]{40}$ ]]; then
        git clone --quiet "$REPO_URL" "$REPO_DIR" || handle_error "Ошибка при клонировании репозитория"
        git -C "$REPO_DIR" checkout --quiet "$version" || \
            handle_error "Коммит '$version' не найден"
    else
        git clone --quiet --branch "$version" --depth 1 "$REPO_URL" "$REPO_DIR" || \
            handle_error "Версия '$version' не найдена"
    fi

    rm -rf "$REPO_DIR/.git"

    normalize_bat_names "$REPO_DIR"
    sync_user_lists

    local count
    count=$(get_strategies | wc -l)
    log_ok "Стратегии загружены: $count шт."

    # Предупреждаем, если версия стратегий рассчитана на winws2/lua
    if ls "$REPO_DIR"/lua/*.lua >/dev/null 2>&1; then
        log_warn "Эта версия стратегий использует lua-движок winws2 — nfqws её не поддерживает."
        log_warn "Используйте рекомендованную версию: ./zapret.sh download-deps --default"
    fi

    return 0
}

# -----------------------------------------------------------------------------
# Приведение имён .bat к безопасному виду (пробелы, скобки, кириллица)
# -----------------------------------------------------------------------------

transliterate() {
    echo "$1" | sed -e 's/а/a/g' -e 's/б/b/g' -e 's/в/v/g' -e 's/г/g/g' \
        -e 's/д/d/g' -e 's/е/e/g' -e 's/ё/yo/g' -e 's/ж/zh/g' \
        -e 's/з/z/g' -e 's/и/i/g' -e 's/й/y/g' -e 's/к/k/g' \
        -e 's/л/l/g' -e 's/м/m/g' -e 's/н/n/g' -e 's/о/o/g' \
        -e 's/п/p/g' -e 's/р/r/g' -e 's/с/s/g' -e 's/т/t/g' \
        -e 's/у/u/g' -e 's/ф/f/g' -e 's/х/h/g' -e 's/ц/ts/g' \
        -e 's/ч/ch/g' -e 's/ш/sh/g' -e 's/щ/sch/g' -e 's/ъ//g' \
        -e 's/ы/y/g' -e 's/ь//g' -e 's/э/e/g' -e 's/ю/yu/g' \
        -e 's/я/ya/g' \
        -e 's/А/A/g' -e 's/Б/B/g' -e 's/В/V/g' -e 's/Г/G/g' \
        -e 's/Д/D/g' -e 's/Е/E/g' -e 's/Ё/Yo/g' -e 's/Ж/Zh/g' \
        -e 's/З/Z/g' -e 's/И/I/g' -e 's/Й/Y/g' -e 's/К/K/g' \
        -e 's/Л/L/g' -e 's/М/M/g' -e 's/Н/N/g' -e 's/О/O/g' \
        -e 's/П/P/g' -e 's/Р/R/g' -e 's/С/S/g' -e 's/Т/T/g' \
        -e 's/У/U/g' -e 's/Ф/F/g' -e 's/Х/H/g' -e 's/Ц/Ts/g' \
        -e 's/Ч/Ch/g' -e 's/Ш/Sh/g' -e 's/Щ/Sch/g' -e 's/Ъ//g' \
        -e 's/Ы/Y/g' -e 's/Ь//g' -e 's/Э/E/g' -e 's/Ю/Yu/g' \
        -e 's/Я/Ya/g'
}

normalize_bat_names() {
    local target_dir="${1:-$REPO_DIR}"
    local file dir old_name new_name

    [[ -d "$target_dir" ]] || return 0

    while IFS= read -r file; do
        dir=$(dirname "$file")
        old_name=$(basename "$file")

        new_name=$(transliterate "$old_name")
        new_name=$(echo "$new_name" | tr '[:upper:]' '[:lower:]')
        new_name=$(echo "$new_name" | sed -e 's/[[:space:]()]\+/_/g' -e 's/__\+/_/g' -e 's/_\+\.bat/.bat/g')

        [[ "$old_name" == "$new_name" ]] && continue

        if [[ -f "$dir/$new_name" ]]; then
            log_warn "Не переименован '$old_name' -> '$new_name': файл уже существует"
        else
            mv "$dir/$old_name" "$dir/$new_name"
            debug_log "Переименовано: '$old_name' -> '$new_name'"
        fi
    done < <(find "$target_dir" -maxdepth 1 -type f -name "*.bat")
}

# -----------------------------------------------------------------------------
# Список версий
# -----------------------------------------------------------------------------

get_git_tags() {
    local repo_url="$1"
    git ls-remote --tags --sort=-v:refname "$repo_url" 2>/dev/null \
        | grep -v '\^{}' \
        | awk '{print $2}' \
        | sed 's|refs/tags/||'
}

# -----------------------------------------------------------------------------
# Интерактивный выбор версий
# -----------------------------------------------------------------------------

select_zapret_version_interactive() {
    echo "Выберите версию zapret (nfqws):"
    echo
    echo "  1) $ZAPRET_RECOMMENDED_VERSION (рекомендованная, протестированная)"
    echo "  2) latest (последний релиз)"
    echo "  3) Ввести версию вручную"
    echo "  4) Выбрать из списка доступных"
    echo "  5) Пропустить загрузку"
    echo

    local choice
    read -r -p "Ваш выбор [1-5]: " choice

    case "$choice" in
        1|"") selected_zapret_version="$ZAPRET_RECOMMENDED_VERSION" ;;
        2)    selected_zapret_version="latest" ;;
        3)
            read -r -p "Введите тег версии: " selected_zapret_version
            [[ -z "$selected_zapret_version" ]] && { show_error "Версия не может быть пустой"; select_zapret_version_interactive; }
            ;;
        4)
            echo "Загрузка списка версий..."
            local tags tag_array=() final=() tag
            tags=$(get_git_tags "https://github.com/${ZAPRET_REPO}")
            [[ -z "$tags" ]] && { show_error "Теги не найдены"; selected_zapret_version="$ZAPRET_RECOMMENDED_VERSION"; return 0; }

            mapfile -t tag_array <<< "$tags"
            final+=("$ZAPRET_RECOMMENDED_VERSION (рекомендованная)")
            for tag in "${tag_array[@]}"; do
                [[ "$tag" != "$ZAPRET_RECOMMENDED_VERSION" ]] && final+=("$tag")
            done

            echo
            select tag in "${final[@]}"; do
                [[ -n "$tag" ]] && { selected_zapret_version="${tag% (рекомендованная)}"; break; }
                echo "Неверный выбор."
            done
            ;;
        5) selected_zapret_version="" ;;
        *) show_error "Такого варианта нет"; select_zapret_version_interactive ;;
    esac
}

select_strategy_version_interactive() {
    echo "Выберите версию стратегий:"
    echo
    echo "  1) ${MAIN_REPO_REV:0:12}... (рекомендованная, совместима с nfqws)"
    echo "  2) Ввести хеш коммита / тег вручную"
    echo "  3) Выбрать из доступных тегов"
    echo "  4) Пропустить загрузку"
    echo

    local choice
    read -r -p "Ваш выбор [1-4]: " choice

    case "$choice" in
        1|"") selected_strat_version="$MAIN_REPO_REV" ;;
        2)
            read -r -p "Введите хеш коммита или тег: " selected_strat_version
            [[ -z "$selected_strat_version" ]] && { show_error "Версия не может быть пустой"; select_strategy_version_interactive; }
            ;;
        3)
            echo "Загрузка списка тегов..."
            local tags tag_array=() tag
            tags=$(get_git_tags "$REPO_URL")
            [[ -z "$tags" ]] && { show_error "Теги не найдены"; selected_strat_version="$MAIN_REPO_REV"; return 0; }

            mapfile -t tag_array <<< "$tags"
            echo
            select tag in "${tag_array[@]}"; do
                [[ -n "$tag" ]] && { selected_strat_version="$tag"; break; }
                echo "Неверный выбор."
            done
            ;;
        4) selected_strat_version="" ;;
        *) show_error "Такого варианта нет"; select_strategy_version_interactive ;;
    esac
}
