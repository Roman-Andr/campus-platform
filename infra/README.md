# Инфраструктура «Кампуса»

Серверные компоненты в Docker Compose (ТЗ, п. 4.4): API, воркер,
планировщик, PostgreSQL 18 с pgvector, Redis 7, Centrifugo, RustFS и
обратный прокси Caddy.

## Быстрый старт

Нужен Docker с Compose v2. Из корня репозитория:

```sh
cd infra && (test -f .env || cp .env.example .env) && docker compose up -d --build --wait
```

`--wait` возвращает управление, когда все сервисы готовы (healthcheck),
и завершается с ошибкой, если какой-то не поднялся, например упали
миграции.

Проверка: `curl -k https://localhost/api/v1/health` → `{"status":"ok"}`
(сертификат для `localhost` выпускает локальный центр сертификации Caddy,
отсюда `-k`). Документация API — <https://localhost/api/v1/docs>.

Rootless Docker или podman не открывают порты ниже 1024: задайте в
`.env` `CADDY_HTTP_PORT=8080` и `CADDY_HTTPS_PORT=8443` и обращайтесь к
`https://localhost:8443`. С podman Docker API включается сокетом
пользователя (`systemctl --user start podman.socket`,
`DOCKER_HOST=unix:///run/user/$UID/podman/podman.sock`); имена сервисов
в сети compose резолвятся при сетевом бэкенде netavark или с плагином
CNI `dnsname`.

Остановка — `docker compose down` (данные остаются в томах);
`docker compose down -v` удаляет и данные.

## Статические сборки веб-клиентов

CI прикладывает к запуску архив `campus-web`. Распакуйте его в
`infra/web/`, чтобы там находились `student/index.html` и
`admin/index.html`. Для другого каталога задайте `CAMPUS_WEB_ROOT`.
Caddy читает сборки из этого каталога через том только для чтения.

- `https://$CAMPUS_DOMAIN/` — Flutter с Wasm и запасной сборкой JS.
  API и WebSocket используют тот же источник и маршруты `/api/*` и
  `/connection/*`.
- `https://$CAMPUS_ADMIN_DOMAIN/` — веб-панель, локально
  <https://admin.localhost/>. Она использует `/api/*` на своём
  источнике. Для стенда добавьте запись DNS и задайте отдельное имя
  в `.env`. Cookie панели остаются на этом имени.
- `CAMPUS_WEB_ORIGIN` по умолчанию равен `https://$CAMPUS_DOMAIN`.
  Если HTTPS опубликован на другом порту, задайте полный источник
  с портом, а также `CAMPUS_REALTIME_ORIGIN` со схемой `wss` и
  `CAMPUS_STORAGE_ALLOWED_ORIGINS` для RustFS. Дополнительные
  разрешённые источники API настраиваются через
  `CAMPUS_WEB_ALLOWED_ORIGINS` и `CAMPUS_PANEL_ALLOWED_ORIGINS`.
- Caddy разрешает загрузку Wasm в CSP только для Flutter. Для
  ресурсов с хешем в имени применяется `CAMPUS_WEB_CACHE_MAX_AGE`.
  HTML, bootstrap, service worker и прочие ресурсы с постоянными
  именами требуют перепроверки кэша. `CAMPUS_HSTS_MAX_AGE` задаёт
  срок HSTS в секундах.

Студенческий клиент восстанавливает сессию через защищённую cookie.
CI проверяет вход, обновление сессии, ленту, чат и выход под CSP,
сохранение кэша Drift в Chrome и Firefox и работу без доступного
хранилища. Замеры холодной и повторной загрузки при 10 Мбит/с
публикуются в отчёте задания Infrastructure.

### Ссылки на объявления и Android App Links

Канонический адрес объявления — `https://$CAMPUS_DOMAIN/listings/<id>`.
В Android домен для ссылки и фильтра намерений берётся из одного
`--dart-define=CAMPUS_DOMAIN=<домен>`. Передайте этот же define для
настольных сборок на другом домене. По умолчанию нативные сборки используют
`campus.romanandr.ru`, веб — домен, с которого загружен клиент. При сборке
веба для отдельного канонического домена передайте define в
`app/tool/build_web.sh`.

1. Получите SHA-256 отпечаток сертификата, которым подписан распространяемый
   APK (`apksigner verify --print-certs app-release.apk` или раздел
   App signing в Play Console при использовании Play App Signing).
2. Запишите отпечаток в `CAMPUS_ANDROID_CERT_SHA256` в `infra/.env`
   как 32 пары hex-цифр, разделённые двоеточиями. Пересоздайте сервис Caddy.
   Проверьте, что `https://$CAMPUS_DOMAIN/.well-known/assetlinks.json`
   отдаёт HTTP 200 и `Content-Type: application/json`.
3. Установите подписанный APK. На Android 12+ выполните
   `adb shell pm verify-app-links --re-verify io.github.romanandr.campus`,
   затем дождитесь `verified` в выводе
   `adb shell pm get-app-links io.github.romanandr.campus`. Откройте ссылку
   на объявление из другого приложения с остановленным и запущенным
   «Кампусом».

### Telegram Mini App

1. Создайте бота через `@BotFather` командой `/newbot`. Сохраните
   выданный токен в серверном `.env` как `CAMPUS_TELEGRAM_BOT_TOKEN`.
   Без токена вход и привязка через Telegram выключены.
2. Откройте `/mybots`, выберите бота и в настройках Mini App включите
   Main Mini App. Укажите публичный HTTPS-адрес студенческого веб-клиента
   (`https://$CAMPUS_DOMAIN/`). Для кнопки меню можно использовать
   `/setmenubutton` и тот же URL. Origin URL должен быть в
   `CAMPUS_WEB_ALLOWED_ORIGINS`.
3. Разверните веб-клиент и API и примените миграции. По умолчанию
   подписанные данные запуска действуют 24 часа
   (`CAMPUS_TELEGRAM_INIT_DATA_MAX_AGE=PT24H`).
4. Откройте Mini App в приложении Telegram, войдите по коду из письма и
   подтвердите привязку. Закройте Mini App и откройте снова. Для следующего
   входа используется подпись Telegram. Привязкой можно управлять в профиле.
   В Android и iOS проверьте встроенный сканер встречи и ввод кода.
   В настольном приложении Telegram доступен ввод кода.

Для ссылок на конкретные объявления создайте именованное приложение в
BotFather (`/newapp`) с тем же HTTPS-адресом. Во Flutter передайте
`--dart-define=CAMPUS_TELEGRAM_BOT_USERNAME=<бот без @>` и
`--dart-define=CAMPUS_TELEGRAM_APP_NAME=<короткое имя приложения>`.
В меню «Поделиться» появится действие для ссылки
`https://t.me/<бот>/<app>?startapp=listing_<id>`.

Для сессии нужен WebView приложения Telegram с поддержкой cookie
`Secure; HttpOnly; SameSite=Strict`. Браузерный Telegram Web открывает
Mini App во вложенном фрейме и не поддерживается с этой политикой cookie.

### Telegram-бот уведомлений

Переиспользуйте бота Mini App или создайте его через `@BotFather` командой
`/newbot`. Выключите добавление бота в группы в BotFather: подключение
работает в личном чате. В серверном `.env` задайте:

| Переменная | Значение |
| --- | --- |
| `CAMPUS_TELEGRAM_BOT_TOKEN` | Секрет BotFather для API и воркера |
| `CAMPUS_TELEGRAM_BOT_USERNAME` | Имя бота без `@` |
| `CAMPUS_TELEGRAM_WEB_APP_URL` | Публичный URL студенческого веб-клиента |
| `CAMPUS_TELEGRAM_WEBHOOK_SECRET` | Отдельный секрет, например из `openssl rand -hex 32` |
| `CAMPUS_TELEGRAM_BOT_PROXY` | Необязательный исходящий HTTP(S)-прокси для Bot API |
| `CAMPUS_TELEGRAM_MAIN_MINI_APP` | `true`, если для бота настроен Main Mini App |
| `CAMPUS_TELEGRAM_APP_NAME` | Необязательное короткое имя Mini App для ссылок `startapp`. Зарегистрируйте его у того же бота |
| `CAMPUS_TELEGRAM_BOT_MODE` | `webhook` в развёртывании, `polling` в локальной разработке |
| `CAMPUS_TELEGRAM_BOT_API_URL` | Адрес Bot API. Для тестов используйте поддельный сервер |
| `CAMPUS_TELEGRAM_BOT_LINK_TTL`, `CAMPUS_TELEGRAM_BOT_LINK_TOKEN_BYTES` | Срок ссылки и длина токена, по умолчанию 10 минут и 32 байта |
| `CAMPUS_TELEGRAM_BOT_TIMEOUT`, `CAMPUS_TELEGRAM_BOT_POLL_TIMEOUT` | Таймаут запроса и ожидание обновлений при polling, в секундах |
| `CAMPUS_TELEGRAM_BOT_MESSAGES_PER_SECOND`, `CAMPUS_TELEGRAM_BOT_CHAT_INTERVAL_MS` | Общая частота и минимальный интервал для одного чата. Redis координирует процессы |
| `CAMPUS_TELEGRAM_BOT_UPDATE_RETENTION` | Срок хранения идентификаторов обработанных команд, по умолчанию 2 дня |

Примените миграции и запустите API и воркер. В настройках бота отправьте
запрос `setWebhook` к Bot API, передав такие поля:

```json
{
  "url": "https://campus.example/api/v1/telegram/webhook",
  "secret_token": "<CAMPUS_TELEGRAM_WEBHOOK_SECRET>",
  "allowed_updates": ["message"],
  "max_connections": 1
}
```

Caddy передаёт этот HTTPS-маршрут по существующему правилу `/api/*`.
API сравнивает секрет с заголовком `X-Telegram-Bot-Api-Secret-Token`.
При работе через прокси сохраните этот заголовок. Проверьте URL и очередь
доставки команд через `getWebhookInfo`.

Для локального polling используйте тестового бота или поддельный Bot API
без установленного webhook. Задайте `CAMPUS_TELEGRAM_BOT_MODE=polling`
для API и воркера и запустите один процесс:

```sh
docker compose run --rm worker python -m campus.worker.poll_telegram
```

Пользователь разрешает трансграничную передачу, получает ссылку в профиле
и открывает её в Telegram. Для первого подключения код из личного чата
подтверждается в профиле. При существующей привязке Mini App подключение
происходит по команде `/start`. Отсоединить канал можно в профиле или
командой `/stop`. Отзыв согласия сразу приостанавливает доставку. Кнопка в
уведомлении открывает объект через проверку владельца в ленте. Уведомления
без маршрута к объекту открывают ленту.

### Web Push

Для API и воркера укажите в `.env` один и тот же закрытый ключ VAPID
в `CAMPUS_WEB_PUSH_VAPID_PRIVATE_KEY` (32 байта P-256 в base64url без
паддинга) и контактный URI `mailto:` или `https:` в
`CAMPUS_WEB_PUSH_VAPID_SUBJECT`. Браузер получает открытый ключ от API.
Смена пары VAPID требует заново включить уведомления в браузерах.

Воркер отправляет запросы на HTTPS-узлы из
`CAMPUS_WEB_PUSH_ALLOWED_HOSTS`. Лимит ожидания запроса и время хранения
сообщения у push-провайдера задают `CAMPUS_WEB_PUSH_TIMEOUT` и
`CAMPUS_WEB_PUSH_TTL_SECONDS`. Для Safari на iPhone и iPad студент
добавляет сайт на экран «Домой» и включает уведомления оттуда.

## Сервисы

| Сервис       | Назначение                                     | Готовность                 |
|--------------|------------------------------------------------|----------------------------|
| `caddy`      | HTTPS и WSS, перенаправление с HTTP            | admin API `:2019`          |
| `api`        | API (`campus-api`), образ из `backend/`        | `GET /api/v1/health`       |
| `migrate`    | `alembic upgrade head` при каждом запуске      | завершился с кодом 0       |
| `worker`     | Воркер (`campus-worker`): outbox, задачи       | процесс запущен            |
| `scheduler`  | Планировщик (`campus-scheduler`): сроки        | процесс запущен            |
| `postgres`   | PostgreSQL 18 + pgvector                       | `pg_isready`               |
| `redis`      | Кэш, лимиты, брокер задач; AOF, пароль         | `redis-cli ping`           |
| `centrifugo` | Сервер реального времени                       | `GET /health`              |
| `rustfs`     | S3-совместимое хранилище                       | `GET /health/ready`        |
| `mailpit`    | Перехват почты — только в разработке           | `mailpit readyz`           |

Порядок запуска: `postgres` готов → `migrate` применяет миграции →
`api` стартует после миграций и готовности Redis, Centrifugo и RustFS →
`caddy` — после готовности `api`; `worker` — после миграций и готовности
Redis, `scheduler` — после готовности Redis. Упавшие миграции оставляют
API и воркер незапущенными. Воркер и планировщик переподключаются к Redis
при кратковременной недоступности; планировщиков может быть несколько —
сроки захватываются с `FOR UPDATE SKIP LOCKED`.

Начальные данные (справочники вуза) загружаются вручную после первого
запуска, повторная загрузка безопасна:
`docker compose run --rm migrate campus-seed`.

Затем создайте первого администратора (почта из разрешённого домена):

```sh
docker compose run --rm migrate python -m campus.admin create-first-admin \
  --email admin@hse.ru --first-name Иван --last-name Иванов
```

Существующий аккаунт используется без изменения имени и профиля.
Если администратор уже есть, команда завершается с кодом 1 без изменений.
Подробности прав и локального запуска — в [backend/README.md](../backend/README.md#первый-администратор).

Маршруты Caddy:

- `https://$CAMPUS_DOMAIN/api/*` → API;
- `https://$CAMPUS_DOMAIN/connection/*` → клиентские транспорты
  Centrifugo (серверный API Centrifugo наружу не открыт);
- `https://$CAMPUS_STORAGE_DOMAIN` → RustFS (S3 для подписанных ссылок:
  подпись включает хост, поэтому у хранилища свой домен).

Сети: `data` (PostgreSQL, Redis) доступна только процессам сервера,
`edge` — сервисам за Caddy. Тома: `postgres-data`, `redis-data`,
`rustfs-data`, `caddy-data` (сертификаты), `caddy-config`.

### Адрес клиента за Caddy

Лимит входа по IP считается по адресу клиента, а API видит соединения
только от Caddy. Caddy не доверяет входящему `X-Forwarded-For` (в
`Caddyfile` нет `trusted_proxies`) и передаёт в нём адрес клиента.
API берёт адрес из заголовка, только если соединение пришло от
доверенного прокси `CAMPUS_TRUSTED_PROXIES` (`backend/README.md`). В
compose по умолчанию это частные сети `10.0.0.0/8`, `172.16.0.0/12`,
`192.168.0.0/16`, `fc00::/7`: из них Docker и podman выделяют адреса
сетей compose, а порт API наружу не открыт. Поэтому два клиента за Caddy
получают разные лимиты, а поддельный `X-Forwarded-For` клиента
заменяется Caddy.

Если перед Caddy стоит ещё один прокси или балансировщик, его адрес
добавляется в `CAMPUS_TRUSTED_PROXIES`, а в `Caddyfile` — в
`trusted_proxies` глобальной опции `servers`; иначе все клиенты получат
адрес балансировщика и общий лимит.

## Разработка и стенд

Для ручного тестирования используем локальный стенд с публичным входом
через небольшую VPS и обратный SSH-туннель:
[схема и управление стендом](staging.md).

`compose.yaml` — общий для разработки и стенда. В разработке
`docker compose` в `infra/` автоматически добавляет
`compose.override.yaml`:

- Mailpit: SMTP `mailpit:1025` внутри сети (воркер отправляет туда письма
  по настройкам из `.env.example`), веб-интерфейс <http://127.0.0.1:8025>;
- порты на `127.0.0.1` для инструментов на хосте: PostgreSQL `5432`,
  Redis `6379`, Centrifugo `8001`, RustFS `9000` (консоль `9001`).
  Номера меняются переменными `DEV_*_PORT` в `.env`.

На стенде в `.env` задаются `COMPOSE_FILE=compose.yaml` (без
override), `CAMPUS_ENVIRONMENT=production`, домены, новые секреты и
настоящий SMTP-сервер (`CAMPUS_SMTP_*`, `CAMPUS_MAIL_FROM`).
Порты наружу открывает только Caddy (80, 443 TCP и UDP).

## Конфигурация и секреты

Все параметры и секреты — в `infra/.env` (в репозиторий не попадает),
шаблон с пояснениями — `.env.example`. Секреты подставляются в compose
через `${VAR:?}`: без `.env` или с пустым секретом запуск
останавливается с ошибкой. Значения в `.env.example` годятся только для
разработки; на сервере каждый секрет генерируется заново, например
`openssl rand -hex 32`.

Переменные `CAMPUS_*` передаются процессам сервера (полный список —
`backend/.env.example`); адрес БД `CAMPUS_DATABASE_URL` собирается из
`POSTGRES_*`, адрес брокера задач `CAMPUS_REDIS_URL` — из
`REDIS_PASSWORD`.

Centrifugo получает `CENTRIFUGO_TOKEN_HMAC_SECRET` (им же подписывает
токены API; не короче 32 байт) и `CENTRIFUGO_HTTP_API_KEY`. История
включена для личных каналов `user#<id>` и namespace `chat`:
`CENTRIFUGO_HISTORY_SIZE` публикаций на канал и `CENTRIFUGO_HISTORY_TTL`
хранения; клиенты догоняют пропущенное через
`POST /api/v1/realtime/recover`, а если позиция уже удалена — получают
`409 realtime_history_lost` и перезагружают состояние через API.
Серверный API Centrifugo (порт 8000) доступен только внутри сети
`edge`; Caddy проксирует клиентские транспорты `/connection/*`.

Сокет действует до срока выданного токена подключения
(`CAMPUS_CENTRIFUGO_CONNECTION_TOKEN_TTL`, по умолчанию 5 минут). По
истечении срока Flutter переподключается, а connect proxy заново проверяет
сессию устройства и блокировку. Серверное продление Centrifugo отключено,
чтобы сбой связи с API не продлевал открытый сокет.

## Образ сервера

`backend/Dockerfile` — многоэтапная сборка на uv: зависимости ставятся
строго по `uv.lock` без dev-группы, в итоговом образе — Python, окружение
и исходники, процесс работает от непривилегированного пользователя
`campus` (UID 10001). Один образ для API, миграций, воркера и планировщика;
процесс задаёт команда. Тег образа —
`CAMPUS_BACKEND_IMAGE` (по умолчанию `campus-backend:local`, собирается
из `backend/`).

Метрики процессов и пример внешнего испытательного Prometheus/Grafana:
[monitoring/README.md](monitoring/README.md).

Резервное копирование объектов RustFS и пробное восстановление описаны
в [инструкции по резервному копированию файлов](file-backup/README.md).
