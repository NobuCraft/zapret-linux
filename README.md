<div align="center">

# 🎧 zapret-linux 📺

### Обход DPI-блокировок и замедления YouTube / Discord на Linux

Адаптер стратегий [Flowseal](https://github.com/Flowseal/zapret-discord-youtube)
поверх `nfqws` из [bol-van/zapret](https://github.com/bol-van/zapret),
с автоматическим подбором рабочей стратегии.

Основано на [Sergeydigl3/zapret-discord-youtube-linux](https://github.com/Sergeydigl3/zapret-discord-youtube-linux)

</div>

---

## Быстрый старт

```bash
cd zapret-linux

./zapret.sh download-deps --default     # скачать nfqws и стратегии
./zapret.sh setup-permissions           # (рекомендуется) работа без пароля
./zapret.sh autotune                    # подобрать рабочую стратегию
./zapret.sh service install             # поставить в автозапуск
```

Без аргументов открывается интерактивное меню:

```bash
./zapret.sh
```

---

## Что внутри

| Компонент | Назначение |
|---|---|
| `zapret.sh` | единая точка входа: все команды и интерактивное меню |
| `src/lib/` | библиотеки: разбор стратегий, файрвол, загрузка, автоподбор, диагностика |
| `src/firewall-backends/` | nftables и iptables (автовыбор) |
| `src/init-backends/` | systemd, OpenRC, runit, s6, dinit, sysvinit |
| `custom-strategies/` | дополнительные стратегии, которых нет в основном репозитории |
| `zapret-latest/` | скачанные стратегии Flowseal (создаётся `download-deps`) |
| `user-lists/` | ваши собственные списки доменов и IP |
| `tests/selftest.sh` | автотесты (не требуют root и сети) |

**Требования:** Linux с `nftables` **или** `iptables`, bash ≥ 4.3, `git`, `curl`, `tar`.
Архитектура определяется автоматически (x86_64, ARM, MIPS, PPC и др.).

---

## Как это работает

1. Стратегия Flowseal — это `.bat` для Windows-утилиты `winws.exe`.
   Адаптер разбирает его и превращает в аргументы `nfqws`.
2. Из `--wf-tcp` / `--wf-udp` берутся порты — для них создаются правила
   nftables/iptables, заворачивающие первые пакеты соединений в NFQUEUE.
3. `nfqws` читает очередь и применяет технику обхода DPI (fake, multisplit и т.д.).

```
трафик → nftables/iptables (NFQUEUE 220) → nfqws → изменённые пакеты → сеть
```

---

## Автоподбор стратегий

Главная причина, по которой «не работает» — неподходящая стратегия: у разных
провайдеров разное DPI-оборудование. Команда `autotune` перебирает стратегии,
применяет каждую по-настоящему и проверяет, открываются ли нужные сайты.

```bash
./zapret.sh autotune                    # мастер в диалоге
./zapret.sh autotune -p youtube --apply -y
./zapret.sh autotune -d "rutracker.org 2ip.ru" --ipset any -t tls,tcp
./zapret.sh autotune -f 'general*' --first-match --apply
./zapret.sh autotune --validate-only    # только проверить корректность, без сети и root
```

Что делает:

1. меряет доступность целей **без** zapret (чтобы было с чем сравнивать);
2. для каждой стратегии: применяет → ждёт → проверяет домены → снимает;
3. строит рейтинг (сначала число пройденных проверок, потом задержка);
4. сохраняет отчёт в `autotune/results.txt`, `results.tsv` и, по желанию, JSON;
5. предлагает записать лучшую в `conf.env` и поднять сервисом.

<details>
<summary>Все опции autotune</summary>

**Цели**

| Опция | Описание |
|---|---|
| `-p, --preset` | `youtube` \| `discord` \| `common` \| `all` |
| `-d, --domains "A B C"` | произвольные домены |
| `-t, --tests tls,quic,http,tcp` | какие проверки гонять (по умолчанию `tls`) |

Проверки: `tls` — HTTPS по TLS 1.3, `quic` — HTTP/3 (нужен curl с HTTP/3),
`http` — обычный HTTP на 80 порту, `tcp` — голый коннект на 443
(отличает блокировку по IP от DPI).

**Отбор стратегий**

| Опция | Описание |
|---|---|
| `-f, --filter GLOB` | только подходящие под шаблон, напр. `'general_alt*'` |
| `-x, --exclude GLOB` | исключить подходящие |
| `-l, --limit N` | не более N стратегий |
| `--shuffle` | случайный порядок |
| `--resume` | пропустить проверенные в прошлый раз |
| `--first-match` | остановиться на первой полностью рабочей |

**Параметры запуска**

| Опция | Описание |
|---|---|
| `-i, --interface` | сетевой интерфейс (по умолчанию `any`) |
| `-gt`, `-gu` | GameFilter TCP / UDP |
| `--ipset keep\|any\|none\|loaded` | режим ipset на время теста |
| `--wait SEC` | пауза после применения стратегии (по умолчанию 3) |
| `--timeout SEC` | таймаут одной проверки (по умолчанию 5) |
| `--repeats N` | повторов перед вердиктом «не работает» |
| `--no-baseline` | не мерить доступность без zapret |

**Результат**

| Опция | Описание |
|---|---|
| `--apply` | записать лучшую стратегию в `conf.env` |
| `--install-service` | плюс установить системный сервис |
| `--json FILE` | сохранить результаты в JSON |
| `-y, --yes` | без вопросов |
| `--validate-only` | только проверка через `nfqws --dry-run` |

</details>

> **Важно про `--ipset`.** Стратегии по умолчанию применяются только к доменам из
> списков `lists/`. Если проверяете сайт, которого там нет, добавьте `--ipset any` —
> иначе все стратегии честно покажут «не работает».

> Перед подбором отключите VPN, другие обходилки и перезапустите браузер:
> они искажают результат.

---

## Команды

### Запуск

```bash
./zapret.sh run                          # интерактивный выбор параметров
./zapret.sh run --config conf.env        # из файла конфигурации
./zapret.sh run -s general.bat -i any    # напрямую
./zapret.sh run -s general.bat -gt -gu   # с GameFilter
./zapret.sh run -s general.bat -b        # применить и выйти (фон)

./zapret.sh status                       # что сейчас работает
./zapret.sh stop                         # остановить и снять правила
```

### Стратегии

```bash
./zapret.sh strategy list                # список
./zapret.sh strategy show general.bat    # во что разворачивается .bat
./zapret.sh strategy ports general.bat   # какие порты будут перехвачены
./zapret.sh strategy check               # проверить все через nfqws --dry-run
```

### Конфигурация

```bash
./zapret.sh config show
./zapret.sh config edit                           # интерактивно
./zapret.sh config set general.bat
./zapret.sh config set general.bat eth0 -gt -gu
./zapret.sh config set general_alt.bat -fb iptables -n   # -n: не перезапускать сервис
```

`conf.env`:

```bash
interface=any            # any или имя интерфейса
gamefiltertcp=false      # расширить порты до 1024-65535 (TCP)
gamefilterudp=false      # то же для UDP
strategy=general.bat
firewall_backend=auto    # auto | nftables | iptables
```

### Зависимости

```bash
./zapret.sh download-deps --default              # рекомендованные версии
./zapret.sh download-deps                        # выбрать версии вручную
./zapret.sh download-deps -z v72.9 -s main       # конкретные версии
```

### Системный сервис (автозапуск)

```bash
./zapret.sh service install
./zapret.sh service status
./zapret.sh service start | stop | restart
./zapret.sh service logs 100
./zapret.sh service remove
```

Система инициализации определяется сама. Поддерживаются systemd, OpenRC, runit,
s6, dinit и sysvinit.

<details>
<summary>Просмотр логов вручную</summary>

| Init | Статус | Логи |
|---|---|---|
| systemd | `systemctl status zapret_discord_youtube` | `journalctl -u zapret_discord_youtube -f` |
| OpenRC | `rc-service zapret_discord_youtube status` | `rc-service zapret_discord_youtube logs` |
| runit | `sv status zapret_discord_youtube` | `tail -f /var/log/zapret_discord_youtube/current` |
| s6 | `s6-svstat /run/service/zapret_discord_youtube` | `tail -f /var/log/zapret_discord_youtube/current` |
| dinit | `dinitctl status zapret_discord_youtube` | `dinitctl log zapret_discord_youtube` |
| sysvinit | `/etc/init.d/zapret_discord_youtube status` | `tail -f /var/log/zapret_discord_youtube.log` |

</details>

### Прочее

```bash
./zapret.sh doctor                # диагностика окружения
./zapret.sh desktop install       # ярлык в меню приложений
./zapret.sh setup-permissions     # NOPASSWD для nft/iptables/nfqws
./zapret.sh ipset any             # режим ipset: any | none | loaded | cycle
./tests/selftest.sh               # автотесты
```

---

## Режимы ipset

Определяют, к какому трафику вообще применяется стратегия:

| Режим | Поведение |
|---|---|
| **Loaded** | IP из `ipset-all.txt` + домены из hostlist'ов |
| **None** | только домены из hostlist'ов (значение по умолчанию у Flowseal) |
| **Any** | весь трафик на портах стратегии — максимальное покрытие и нагрузка |

---

## Свои списки доменов

Файлы в `user-lists/` подхватываются стратегиями автоматически (жёсткие ссылки
в `zapret-latest/lists/`) и переживают обновление стратегий:

- `list-general-user.txt` — домены, которые нужно разблокировать;
- `list-exclude-user.txt` — домены-исключения;
- `ipset-exclude-user.txt` — IP-исключения.

По одной записи на строку. После правки: `./zapret.sh service restart`.

---

## Решение проблем

Сначала — `./zapret.sh doctor`, он проверяет права, модули ядра, бинарник,
конфликты и конфигурацию.

**Ничего не разблокировалось**
Дело почти всегда в стратегии. Запустите `./zapret.sh autotune`. Если и он
ничего не нашёл — попробуйте `--ipset any`, `--gt --gu`, `--wait 5`
и другую версию стратегий (`./zapret.sh download-deps`).

**Постоянно спрашивает пароль**
`./zapret.sh setup-permissions` — создаст правило NOPASSWD для `nft`,
`iptables`, `ip6tables` и `nfqws`.

**`стратегия использует lua-движок winws2`**
Свежие стратегии Flowseal рассчитаны на `winws2.exe` с движком на Lua,
которого в `nfqws` нет. Вернитесь к совместимой версии:
`./zapret.sh download-deps --default`.

**`Модуль xt_connbytes недоступен`**
Бэкенд iptables продолжит работать, но в очередь пойдут все пакеты на этих
портах (выше нагрузка на CPU). Лучше поставить `nftables`.

**`nfqws: unknown option` / `nfqws отклонил параметры`**
Несовместимость версии nfqws и версии стратегий. Проверьте всё разом:
`./zapret.sh strategy check`.

**После сбоя остались правила файрвола**
`./zapret.sh kill` — снимает правила обоих бэкендов, даже если zapret
падал на полпути.

---

## Отличия от исходного адаптера

Проект собран на базе `Sergeydigl3/zapret-discord-youtube-linux`; сохранены все
команды и режимы (включая `service.sh`, `auto_tune.sh`, `auto_tune_youtube.sh` —
они остались как обёртки). Что добавлено и переделано:

- **Автоподбор переписан** и встроен в CLI: пресеты и произвольные домены,
  проверки TLS/QUIC/HTTP/TCP, рейтинг с задержками, отчёты TXT/TSV/JSON,
  `--resume`, `--filter`, `--first-match`, применение результата в один шаг.
- **Разбор `.bat` переписан** на нормальный токенизатор: кавычки, переносы
  строк, `%BIN%`/`%LISTS%`/`%LUA%`, отбрасывание опций winws, которых нет в
  nfqws, удаление мёртвых профилей, исправление опечаток в стратегиях.
  Прежняя версия разбирала файл регулярными выражениями и часть профилей теряла.
- **Проверка до запуска** — `nfqws --dry-run` на разобранных аргументах, так что
  ошибка видна сразу и с понятным текстом.
- **Несовместимые стратегии распознаются** (winws2/Lua) вместо непонятного падения.
- **Корректная остановка**: `kill` снимает правила всех бэкендов, а не только
  автоопределённого; nfqws останавливается по pid-файлу, а не `pkill` по имени.
- **iptables-бэкенд** работает без `xt_connbytes` (с предупреждением) и больше
  не создаёт цепочку с общим именем `reply`.
- **Добавлен sysvinit**, а неизвестная система инициализации больше не роняет
  скрипт — просто отключается установка сервиса.
- **Новые команды**: `status`, `doctor`, `strategy show/check/ports`,
  `ipset`, `service logs`.
- **Автотесты** `tests/selftest.sh` (72 проверки) — запускаются без root и сети.

---

## Благодарности

- [bol-van/zapret](https://github.com/bol-van/zapret) — движок `nfqws`
- [Flowseal/zapret-discord-youtube](https://github.com/Flowseal/zapret-discord-youtube) — стратегии
- [Sergeydigl3/zapret-discord-youtube-linux](https://github.com/Sergeydigl3/zapret-discord-youtube-linux) — исходный Linux-адаптер

> Это адаптер. Он не гарантирует, что конкретная стратегия разблокирует
> конкретный сайт у конкретного провайдера — для этого и нужен `autotune`.
