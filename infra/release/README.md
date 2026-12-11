# Проверка кандидата v0.1.0

Это автоматизируемая часть issue #41, а не протокол завершённого выпуска.
Демо на двух физических Android-устройствах и подписанный APK остаются
блокерами. HTTP-проверка ниже их не заменяет. Черновик описания выпуска
и порядок установки APK — в [release-notes.md](release-notes.md).

TODO о выборе VPS уже удалён из ТЗ отдельным PR #658 (#642), который
разделил демонстрационное и пилотное развёртывание. Числа 2 vCPU / 4 ГБ /
40 ГБ остаются требованием пилота, а не выводом из локального прогона.
Таблицы версий в ТП заменяют второй TODO; сроки поддержки поставщиков
и обновления безопасности перед пилотом проверяются отдельно.

## Изолированный локальный стенд

Нужны Linux, Python 3.11+, Docker Engine и Compose с поддержкой
`healthcheck.start_interval` (Compose 2.24.4+). Поддержан локальный
Docker-compatible Unix socket; замер проверен на rootless Podman 4.9.4
и Compose 5.1.0. Все команды выполняются из корня этого worktree.
Для Podman сначала включите пользовательский `podman.socket` и задайте:

```sh
export DOCKER_HOST="unix:///run/user/$(id -u)/podman/podman.sock"
```

Состав — основной `infra/compose.yaml` плюс `release/compose.yaml` с
Mailpit. Отдельный project `campus-release-41`, тома и случайные секреты
не затрагивают `campus-stage` или другие проекты. Не используйте здесь
реальные персональные данные. Почта перехватывается Mailpit и не уходит
в почтовую систему вуза. Внешние ИИ, Telegram, FCM и Sentry не настроены.

```sh
python3 infra/release/stand.py init
python3 infra/release/stand.py compose config --quiet
python3 infra/release/stand.py compose build api
python3 infra/release/stand.py compose up -d --no-build \
  --wait --wait-timeout 180 caddy worker scheduler mailpit
python3 infra/release/stand.py seed
python3 infra/release/stand.py seed
python3 infra/release/stand.py compose cp \
  caddy:/data/caddy/pki/authorities/local/root.crt \
  infra/release/tmp/root.crt
curl --cacert infra/release/tmp/root.crt \
  https://localhost:18411/api/v1/health
```

На измеренном хосте вместо `compose build api` использовалась эквивалентная
сборка `podman build -t localhost/campus-release-41:v0.1.0
-f backend/Dockerfile backend`. Образ включает `uv sync --locked`.
Миграции Alembic выполняются сервисом `migrate` до запуска API. `seed`
вызывает существующий `campus-seed`: города, факультеты, общежития,
домены корпоративной почты и теги навыков. Повторный вызов не добавляет
дубликатов; документы, категории и остальные справочники приходят
с миграциями. Два пользователя и объявление создаются следующим демо.

`init` создаёт `infra/release/tmp/.env` с правами 0600 и отказывается
его перезаписывать. Каталог `tmp/` игнорируется Git; не публикуйте env,
письма, логи с чувствительными данными или файлы сессий. Другие имя
проекта и порты можно задать через `init --project campus-release-...`
и `--http-port`, `--https-port`, `--mailpit-port`. Секреты из окружения,
совпадающие с ключами локального env-файла, не подменяют его настройки.

По умолчанию доступны только loopback-порты:

- HTTPS API: `https://localhost:18411`;
- HTTP: `http://localhost:18410`;
- Mailpit: `http://127.0.0.1:18412`.

Это API-стенд: каталоги веб-сборок пустые, клиентские интерфейсы здесь
не проверялись. Внутренний S3 URL `http://rustfs:9000` годится для этой
проверки без загрузок файлов; он не является адресом для телефона.
Локальный CA передаётся явно, проверка TLS не отключается.

### Старый сетевой backend Podman CNI

На измеренном хосте API получал NXDOMAIN для `postgres`: legacy CNI
ставил DNS второй сети первым, и resolver не переходил к следующему
DNS после отрицательного ответа. При таком сбое, после запуска
зависимостей, примените только локальный обход:

```sh
python3 infra/release/stand.py cni-hosts
python3 infra/release/stand.py compose up -d --no-deps \
  --wait --wait-timeout 180 api worker scheduler
python3 infra/release/stand.py seed
```

Команда сохраняет адреса зависимостей текущего project в игнорируемый
`tmp/compose.cni.json` с `extra_hosts`. Если миграция ещё не завершилась,
запустите её и Caddy без пересоздания уже работающих зависимостей:

```sh
python3 infra/release/stand.py compose up --no-deps --no-build \
  --exit-code-from migrate migrate
python3 infra/release/stand.py compose up -d --no-deps --no-build \
  --wait --wait-timeout 180 api worker scheduler caddy
python3 infra/release/stand.py seed
```

После пересоздания PostgreSQL, Redis, Mailpit, Centrifugo или RustFS
повторно создайте mappings и пересоздайте только backend-сервисы.
Полный `compose up` на Podman может снова пересоздать зависимости и
сделать записанные IP неактуальными; для этого обхода нужен `--no-deps`.
Для обычного Docker/netavark обход не нужен. Глобальные настройки
Podman и чужие сети не меняются. Сам по себе health endpoint не проверяет
подключение к БД: успешный seed и демо обязательны.

## Автоматическое HTTP-демо

Создайте новый каталог для каждого прогона и новые имена файлов сессий:

```sh
mkdir -p infra/release/tmp/repeat
python3 infra/release/demo.py \
  --output infra/release/tmp/repeat/demo.json \
  --sessions infra/release/tmp/repeat/sessions.json
```

Файлы результатов и сессий не перезаписываются. Сессии создаются с
правами 0600 и содержат короткоживущие access tokens. Замер запускайте
сразу после демо: стандартный срок access token — 15 минут. При истечении
сессии создайте новый прогон, а не ослабляйте проверки авторизации.

Проверяемая последовательность:

1. HTTPS health и обязательные актуальные документы.
2. Два новых синтетических студента получают коды обычным API входа;
   worker отправляет письма в Mailpit. OTP не читается из БД.
3. Принимаются только обязательные документы, заполняются оба профиля
   (Москва, факультет информатики, 2-й курс, без общежития).
4. Автор публикует тестовое «отдам» с видимостью для города.
5. Второй пользователь видит его в ленте и создаёт бронь `pending`.
6. Повтор запроса с тем же `Idempotency-Key` возвращает ту же бронь.
7. Попытка гостя принять бронь получает Problem Details с HTTP 403.
8. Автор принимает бронь, обе стороны видят одну бронь `accepted`,
   у объявления статус `busy`, указан срок резервирования.

Изменяющие запросы передают `Idempotency-Key`. Каждый запуск оставляет
новые синтетические аккаунты и объявление в отдельной тестовой БД.
Не запускайте этот скрипт против общего или рабочего сервера.

## CPU и память: методика

```sh
python3 infra/release/resources.py \
  --output infra/release/tmp/repeat/resources \
  --sessions infra/release/tmp/repeat/sessions.json
```

Параметры по умолчанию: 30 секунд стабилизации после демо, 120 секунд
простоя, затем 120 секунд небольшой нагрузки. Два HTTP-читателя,
по одному запросу каждые 0,5 секунды на каждого: номинально 4 GET/с,
480 запросов. По очереди читаются лента, карточка и `/api/v1/me`,
через Caddy с проверкой сертификата. Ошибка HTTP прерывает прогон,
успешная сводка не создаётся. Под высокой задержкой генератор не
гарантирует open-loop интенсивность; это не capacity-тест.

С интервалом 5 секунд, включая начальный и конечный отсчёты каждой
фазы, Docker-compatible Engine API `/containers/<id>/stats?stream=false`
собирает все девять сервисов: API, worker, scheduler, PostgreSQL, Redis,
Centrifugo, RustFS, Caddy, Mailpit. Одноразовый `migrate` исключён.
Контейнеры выбираются по метке project, а не глобальным списком имён.

- `raw.jsonl` — исходные накопительные CPU-счётчики в наносекундах,
  RAM/swap и ответ движка по памяти в байтах, timestamp движка,
  монотонное время получения ответа,
  номер цикла, число CPU, лимит памяти и процессы. 25 отсчётов на сервис
  и фазу, всего 450 строк при стандартных длительностях.
- CPU за интервал: `100 × Δcpu_total_ns / Δmonotonic_ns`. 100 % — один
  логический CPU, а не весь 16-поточный хост. Среднее взвешено временем
  интервалов; максимум — наибольший измеренный интервал, не мгновенный
  пик. Нулевой `precpu_stats` Podman не используется, lifetime CPU из
  CLI `stats --no-stream` не выдаётся за текущую загрузку.
- Память — локальные cgroup v2 `memory.current` (RAM, включая кэш)
  и `memory.swap.current` (отдельно swap), не RSS. Ответ движка
  `memory_stats.usage` сохраняется для сравнения, но в сводку RAM
  не подставляется: Docker-compatible реализации считают его по-разному.
  RAM, swap и их сумма приводятся отдельно. MiB = байты / 2²⁰.
  Суммарная память — сумма сервисов одного цикла; опрос параллельный,
  но не строго одновременный. Суммирование cgroup-счётчиков не равно
  полной памяти хоста. Для этого замера необходимы локальные `/proc`
  и `/sys/fs/cgroup` того же хоста, где работает движок.
- `metadata.json` — commit серверного снимка, SHA-256 исходников,
  image IDs/digests, версии движка/Compose, CPU/RAM хоста и его нагрузка,
  лимиты и состояние контейнеров до/после. Перед прогоном Python-исходники,
  `uv.lock` и `pyproject.toml` в API-образе сравниваются с worktree по SHA-256;
  API, worker и scheduler должны использовать один image ID. Полный
  env/inspect с секретами намеренно не сохраняется. Рестарт, OOM или
  сброс счётчиков делают прогон неуспешным.
- `load.json` — все HTTP-отсчёты без токенов; `summary.json` — агрегаты
  CPU/RAM и HTTP. HTTP p50/p95 — nearest-rank по сохранённым задержкам.
  Повторное агрегирование можно выполнить функцией `summarize` из
  `resources.py` над строками `raw.jsonl`.

Измерение локальное: shared WSL2-хост, генератор и сборщик работают на
нём же. Остальные процессы и контейнеры не останавливались. Нет CPU/RAM
лимита в 2 vCPU/4 ГБ; ОС, контейнерный движок, page cache вне учёта,
GlitchTip, резервное копирование, веб-интерфейсы и граничный VPS не
измерены. Пустая тестовая БД с несколькими аккаунтами не представляет
пилот на 5000 пользователей. Числа не доказывают приёмочные 90 read +
9 write/с, 1500 соединений, cold-start, длительные пики или запас диска.

## Проверки скриптов

```sh
python3 -m unittest discover -s infra/release -p 'test_*.py' -v
ruff check infra/release
ruff format --check infra/release
```

Unit-тесты проверяют изоляцию project, права файлов, отказ от
перезаписи секретов, маршруты чтения и расчёт ресурсов. Они не заменяют
описанный выше реальный прогон.

## Остановка

```sh
python3 infra/release/stand.py compose down
```

Данные остаются в project-scoped томах. Удаление томов — отдельное
разрушительное действие; инструкция не выполняет его автоматически.
Общий `campus-stage` не останавливается.
