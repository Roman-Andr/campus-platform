# Первый нагрузочный прогон Среза 1

ТЗ §5.1.4 и §9.1. Используйте выделенный стенд с пустой тестовой БД и
отдельную Linux-машину для Locust, Prometheus и Grafana. Общий ручной стенд
используется другими испытателями. CI запускает уменьшенный smoke на одном
runner и сохраняет диагностические результаты отдельно от приёмки.

## Подготовка

1. Зафиксируйте один commit/tag для стенда и генератора без локальных
   изменений. `CAMPUS_RELEASE` должен содержать полный SHA этого коммита;
   `fixtures.py` отклоняет несовпадение версии. На стенде
   используйте Compose из `infra/`, отдельный project name и новые тома.
   В приватном env-файле задайте `POSTGRES_DB=campus_test_load`,
   `CAMPUS_ENVIRONMENT=staging`, `CAMPUS_RELEASE=<commit>`,
   `CAMPUS_ACCESS_TOKEN_TTL=PT1H`, `CAMPUS_CENTRIFUGO_CONNECTION_TOKEN_TTL=PT20M`
   и `CAMPUS_CENTRIFUGO_SUBSCRIPTION_TOKEN_TTL=PT20M`. Отключите SMTP,
   внешние уведомления и Sentry. Используйте обычные роли, ACL, лимиты,
   конфигурацию пула БД и интервалы worker/scheduler.
2. Скопируйте `trial.toml` для конфигурации прогона. Она задаёт 5 000
   аккаунтов, открытый поток 90 GET/с (включая RU/EN-поиск) и 9 POST/с,
   1 500 подписанных WebSocket-соединений, 120 с прогрева, 300 с
   измерения и отдельный пик 500 участников. Пиковое событие из #108 имеет
   100 мест. Генератор использует студентов без назначенных ролей и
   передаёт все изменяющие запросы через обычный API.
3. На генераторе установите Python 3.12 и запустите
   `uv sync --project load --locked` из `infra/`. Поднимите
   [внешние Prometheus и Grafana](../monitoring/README.md) через
   SSH-туннель к метрикам стенда. На генераторе нужен лимит файловых
   дескрипторов не ниже 8192 (`ulimit -n 8192`). Синхронизируйте UTC на
   обеих машинах. API и WebSocket должны быть доступны только в частной
   сети стенда или по защищённому туннелю.

## Команды

На стенде из `infra/`. Ниже Compose читает отдельный приватный `.env`;
при явных аргументах проекта добавляйте их ко всем вызовам.

```sh
export COMPOSE_FILE=compose.yaml:compose.metrics.yaml
export COMPOSE_PROJECT_NAME=campus-load
export evidence="$PWD/load/tmp/evidence" private="$PWD/load/tmp/private"
mkdir -p "$evidence" "$private"
chmod 700 "$private"
cp load/trial.toml "$evidence/config.toml"

docker compose up -d --wait caddy worker scheduler
docker compose run --no-deps --rm -T migrate campus-sample \
  --dedicated-database generate > "$evidence/seed.json"
load/resources.sh "$evidence" &
sampling=$!
docker compose run --no-deps --rm -T --user "$(id -u):$(id -g)" \
  -v "$PWD/load:/trial:ro" -v "$evidence:/evidence" -v "$private:/private" migrate \
  python /trial/fixtures.py --dedicated-database prepare --config /evidence/config.toml \
  --commit "$(git rev-parse HEAD)" --output /evidence/prepared.json \
  --tokens /private/tokens.json
```

Подготовка добавляет цели и дедлайны, создаёт штатные сессии синтетических
студентов и оставляет 240 с на передачу файлов и открытие WebSocket.
Передайте `prepared.json` и `tokens.json` через SSH. Храните токены в
приватном каталоге с режимом файла `0600`, вне каталога отчёта.
На генераторе из `infra/` задайте `LOAD_API_URL` (origin без `/api/v1`),
`LOAD_WEBSOCKET_URL` (с `/connection/websocket`),
`LOAD_API_METRICS_URLS` (через пробел, по одному SSH-пробросу на каждый API
процесс) и `LOAD_PROMETHEUS_URL=http://127.0.0.1:9090`. Запустите сразу
после подготовки, включая в артефакты результаты даже при ненулевом коде.

```sh
uv run --project load --locked python load/run.py --dedicated-stand \
  --manifest "$evidence/prepared.json" --tokens "$private/tokens.json" --output "$evidence"
```

Передайте `burst.json` обратно на стенд. Снимите показания PostgreSQL,
даже если генератор завершился с ошибкой. На стенде выполните:

```sh
docker compose run --no-deps --rm -T --user "$(id -u):$(id -g)" \
  -v "$PWD/load:/trial:ro" -v "$evidence:/evidence" migrate \
  python /trial/fixtures.py --dedicated-database verify \
  --manifest /evidence/prepared.json --burst /evidence/burst.json \
  --output /evidence/database.json
kill "$sampling"
wait "$sampling" || test "$?" -eq 143
```

При rootless Podman контейнерный UID `0:0` соответствует UID оператора;
в командах `fixtures.py` используйте `--user 0:0` вместо UID хоста.
Не расширяйте права приватного каталога и файла токенов для обхода ошибки
доступа. Пробные данные и секреты другого Compose-проекта не используются.

Соберите в одном `evidence` результаты с обеих машин. В `topology.json`
укажите псевдонимы хостов в `stand` и `generator`, CPU/RAM, размещение
контейнеров, версии образов, конфигурацию пула/реплик и тип сети в
`configuration`. Добавьте ссылки на отдельные GitHub issues в
`defect_issues` для измеренных нарушений. Сохраните исходные артефакты,
`report.json`, commit и точную команду воспроизведения. Удалите временные
токены с обеих машин. Новый прогон требует новой пустой синтетической БД.

```sh
uv run --project load --locked python load/report.py "$evidence"
```

`run.py`, `fixtures.py verify` и `report.py` возвращают ненулевой код при
нарушении порогов или отсутствии обязательных измерений. Не скрывайте его
через `|| true`: при автоматизации сохраните коды, выполните все этапы и
завершите сценарий с ошибкой, если любой из них не прошёл. Отсутствующий
стенд — не успешная приёмка: вызов `report.py` для каталога без результатов
сохраняет `passed=false`, `acceptance_met=false` и `not measured`.
Укажите причину и непрогнанные критерии в сопроводительном отчёте.

`invocation.json` сохраняет SHA, ближайший tag/ref, состояние checkout,
точную команду, Python и версии библиотек; рядом копируются `config.toml`
и `uv.lock`. `report.json` содержит SHA-256 обязательных артефактов и
пересчитывает серверный p95, объёмы запросов, доставки, burst и сроки из
исходных данных. Не добавляйте в каталог `.env`, токены, полный
`docker compose config`/`inspect` или логи с заголовками авторизации.

## Проверка инструментария

Из корня репозитория:

```sh
uv run --project infra/load --locked pytest -c infra/load/pyproject.toml infra/load/tests -q
bash -n infra/load/resources.sh
```

CI `Load smoke` выполняет эти тесты и `smoke.toml`: 64 аккаунта,
5 GET/с, 2 POST/с, 8 соединений и 8 разных burst-участников. Архив
`load-smoke-evidence` содержит исходные измерения и `report.json` даже при
ошибке. Smoke никогда не устанавливает `acceptance_met=true` и не
подтверждает цели `trial.toml` на отдельных машинах.

## Измерения

- Клиентские отсчёты Locust и задержки планирования сохраняются в
  `samples.jsonl`. Для серверного p95 используются разности счётчиков
  histogram на API после прогрева и после завершения измеряемых запросов.
  Порог проверяется по границе bucket 150/300/800 мс, с сопоставлением
  числа запросов, отдельно для каждого сценария. RU и EN проверяют
  найденный документ на обеих локализациях. Для p95 клиентского пути
  используется отдельное фактическое измерение.
- Публикация засчитывается по уникальному `client_id` на подписке
  собеседника. Отсчёт от отправки POST до получения push на той же машине
  включает сеть. Просроченные и пропущенные доставки видны в отчёте.
- В пике старт 500 логических попыток разрешает один барьер после
  прогрева соединений. Измеряется время каждой выдачи ответа от барьера,
  включая сеть. Допустимый разброс начала отправки — 250 мс. Половина
  участников запрашивает очередь при заполнении. Повтор всех попыток
  использует исходный ключ и тело, затем БД сверяет результаты, строки
  участия, очередь и счётчик вместимости.
- Дедлайны создаются на протяжении измерительного окна, с запасом
  последней минуты для обработки. `database.json` проверяет разность
  `processed_at - due_at` и состояние объявления. `prometheus.json`
  хранит времена ожидания, размер очередей и доступность процессов.
  `containers.jsonl` и `postgres.jsonl` содержат CPU, память, ввод-вывод и
  DB-статистику стенда. В Grafana откройте те же ряды через Explore.
- На подготовке, прогреве и в основном окне Locust использует общий пул
  HTTP-соединений. Заголовки авторизации и cookie остаются у каждого
  студента свои. Перед пиком генератор закрывает пул и прогревает отдельное
  соединение для каждого участника. Лимит файловых дескрипторов по-прежнему
  нужен для одновременных WebSocket-подключений.
- Задержка планирования измеряется до начала выполнения операции, включая
  ожидание запуска в пуле. `report.py` сверяет максимум в `generator.json`
  с отсчётами в `samples.jsonl`. При превышении 250 мс проверьте загрузку
  одного ядра процессом генератора и доступную память в тот же момент.
- При запуске worker регистрирует нулевые счётчики результатов всех
  известных задач Taskiq. Первое выполнение может произойти в середине окна.
  Ряды `task_executions` должны покрывать все отметки времени ряда `up`
  соответствующего worker. Пропущенные точки приводят к ошибке.
