#import "@preview/fletcher:0.5.8" as fletcher: diagram, node, edge
#import "refs.typ": lit

#let c-client = rgb("#dbeafe")
#let c-server = rgb("#dcfce7")
#let c-data = rgb("#fef3c7")
#let c-ext = rgb("#f3f4f6")
#let c-ai = rgb("#ede9fe")
#let c-state = rgb("#f8fafc")
#let dashed = (dash: "dashed", thickness: 0.6pt)

// Common settings of the diagrams in Appendix 1: 8 pt is the minimum size.
#let scheme(body) = {
  set text(size: 8pt)
  show raw: set text(size: 8pt)
  set par(justify: false, leading: 0.45em)
  body
}
#let note(body) = align(left, {
  set text(size: 8pt)
  show raw: set text(size: 8pt)
  body
})

// Database schema: a table box. Rows are (tag, text) pairs; text is a
// string, so column names with underscores are not parsed as markup.
#let er(name, rows, plan: false, w: 56mm) = block(width: w, {
  set align(left)
  set block(spacing: 0pt)
  block(
    width: 100%,
    fill: if plan { white } else { c-data },
    inset: (x: 3pt, y: 2.5pt),
    stroke: (bottom: if plan { dashed } else { 0.6pt }),
    if plan or name.contains(" ") { strong(name) } else { strong(raw(name)) },
  )
  if rows.len() > 0 {
    block(inset: (x: 3pt, y: 2.5pt), grid(
      columns: (auto, 1fr),
      column-gutter: 3pt,
      row-gutter: 2.5pt,
      ..rows.map(((tag, body)) => (strong(tag), body)).flatten(),
    ))
  }
})
#let tbl(pos, name, rows, id, plan: false, w: 56mm) = node(
  pos,
  er(name, rows, plan: plan, w: w),
  name: id,
  shape: rect,
  inset: 0pt,
  corner-radius: 0pt,
  stroke: if plan { dashed } else { 0.6pt },
)
#let pk(s) = ("PK", s)
#let fk(col, target) = ("FK", col + " → " + target)
#let uq(s) = ("UQ", s)
#let pu(s, cond) = ("UQ*", s + " при " + cond)
#let ck(s) = ("CK", s)
#let at(s) = ("", s)
#let fkrel(a, b, ..args) = edge(a, b, "-|>", stroke: 0.5pt, ..args)
#let er-legend = note[
  Обозначения: PK -- первичный ключ; FK -- внешний ключ (→ таблица, на которую он ссылается); UQ -- уникальное ограничение; UQ\* -- частичный уникальный индекс с условием после «при»; CK -- проверочное ограничение. Сплошная рамка -- реализованная таблица (настоящее имя), пунктирная -- запланированная сущность. Линии со стрелкой -- внешние ключи между таблицами рисунка; ссылки на `identity_user` и на таблицы других рисунков указаны только в строке FK. У всех таблиц без иного PK первичный ключ -- `id` (UUIDv7).
]

#let er-legend-short = note[
  Обозначения -- как на #ref(<fig-db-users>, supplement: [рис.]): сплошная рамка -- реализованная таблица, пунктирная -- запланированная сущность; UQ\* -- частичный уникальный индекс с условием после «при».
]

// State diagrams.
#let st(pos, body, id, final: false, fill: c-state) = node(
  pos, body, name: id, corner-radius: 4pt, stroke: 0.6pt, fill: fill,
  extrude: if final { (0, 2) } else { (0,) },
)
#let start(pos, id) = node(pos, none, name: id, shape: circle, radius: 3pt, fill: black, stroke: none)
#let tr(a, b, ..args) = edge(a, b, "-|>", ..args)
#let st-legend = note[
  Обозначения: чёрный круг -- начальное состояние; двойная рамка -- конечное состояние; подпись стрелки -- событие или действие и кто его выполняет; переходы, не показанные на схеме, сервер отклоняет.
]

// Sequence diagrams: lifelines at x = 0, 1, 2; messages are horizontal.
#let msg(y, a, b, body, dash: false) = edge(
  (a, y), (b, y), if dash { "--|>" } else { "-|>" }, body,
  label-side: if a < b { left } else { right }, label-sep: 1pt,
)
#let act(y, x, body, fill: c-state) = node((x, y), body, fill: fill, stroke: 0.5pt, inset: 3pt, width: 52mm)
#let lifelines(y1) = (0, 1, 2).map(x => edge((x, 0), (x, y1), stroke: (dash: "dashed", thickness: 0.4pt, paint: gray)))
#let actors = (
  node((0, 0), [*Показывающий*\ (клиент, ключ устройства)], fill: c-client, stroke: 0.6pt, width: 52mm),
  node((1, 0), [*Сканирующий*\ (клиент, авторизован)], fill: c-client, stroke: 0.6pt, width: 52mm),
  node((2, 0), [*Сервер*\ (API, PostgreSQL)], fill: c-server, stroke: 0.6pt, width: 52mm),
)
// A node spanning grid columns a..b of 29 mm (pitch 33 mm). The label is
// placed, so it does not widen the columns; h is the height of the row.
#let wide(a, b, y, h, body, id, ..args) = (
  node((a, y), box(width: 29mm, height: h), stroke: none, fill: none, inset: 0pt, name: label(str(id) + "-l")),
  node((b, y), box(width: 29mm, height: h), stroke: none, fill: none, inset: 0pt, name: label(str(id) + "-r")),
  node(
    enclose: (label(str(id) + "-l"), label(str(id) + "-r")),
    place(center + horizon, block(width: (b - a) * 33mm + 26mm, align(center, body))),
    name: id, snap: false, inset: 1.5mm, ..args,
  ),
)
#let seq(rows, body) = diagram(spacing: (5mm, 4.5mm), edge-stroke: 0.6pt, node-inset: 4pt, ..actors, ..lifelines(rows), ..body)

= ПРИЛОЖЕНИЕ 1. АРХИТЕКТУРА СИСТЕМЫ

#h(2em) Приложение содержит схемы архитектуры: компонентную (#ref(<fig-components>, supplement: [рис.])), развёртывания (#ref(<fig-deployment>, supplement: [рис.])) и последовательность подтверждения встречи по QR-коду (#ref(<fig-qr-sequence>, supplement: [рис.]) и #ref(<fig-qr-mutual>, supplement: [рис.])); схему базы данных по группам (#ref(<fig-db-users>, supplement: [рис.])--#ref(<fig-db-content>, supplement: [рис.])); диаграммы состояний (#ref(<fig-st-interaction>, supplement: [рис.])--#ref(<fig-st-publication>, supplement: [рис.])). Названия состояний совпадают с п. 5.1.1; числовые значения сроков -- значения по умолчанию из Приложения 4.

// ---------------------------------------------------------------- components
#figure(
  kind: image,
  caption: [Компонентная схема системы],
  scheme({
    diagram(
      spacing: (4mm, 9mm),
      node-stroke: 0.6pt,
      node-corner-radius: 3pt,
      node-inset: 4pt,
      edge-stroke: 0.6pt,

      node((0, 0), [Android-приложение], fill: c-client, width: 29mm, name: <android>),
      node((1, 0), [Веб-версия], fill: c-client, width: 29mm, name: <web>),
      node((2, 0), [Десктоп\ (Windows, macOS, Linux)], fill: c-client, width: 29mm, name: <desktop>),
      node((3, 0), [Telegram Mini App\ (веб-версия в Telegram)], fill: c-client, width: 29mm, name: <mini>),
      node(enclose: (<android>, <web>, <desktop>, <mini>), stroke: dashed, fill: none, inset: 3pt, snap: false, name: <flutter>),
      node((4, 0), [Веб-панель\ (react-admin)], fill: c-client, width: 29mm, name: <admin>),

      ..wide(0, 4, 1, 4mm, [*Caddy* -- обратный прокси и TLS: HTTPS `/api` → API, WSS `/connection` → Centrifugo, домен хранилища → RustFS (подписанные ссылки)], <proxy>, fill: c-server),
      edge(<flutter>, <proxy>, "-|>", [HTTPS, WSS], label-side: left),
      edge(<admin>, <proxy>, "-|>", [HTTPS], label-side: left),

      ..wide(0, 1, 2, 24mm, [*API* (FastAPI, REST + OpenAPI)\ модули: аутентификация и пользователи, структура вуза, объявления и взаимодействия, QR и репутация, баллы, ресурсы, чат, публикации, модерация, уведомления, ИИ, администрирование; в одной транзакции -- состояние, журнал событий и outbox], <api>, fill: c-server),
      ..wide(2, 3, 2, 24mm, [*Centrifugo*\ личный канал пользователя (уведомления, смена статусов) и канал чата (сообщения, прочтения, «печатает…», присутствие); токены подписки выдаёт API], <rt>, fill: c-server),
      edge(<proxy>, <api>, "-|>", [`/api`], label-side: right),
      edge(<proxy>, <rt>, "-|>", [`/connection`], label-side: left),
      edge(<api>, <rt>, "-|>", [публикация], label-side: left),

      node((0, 3), [*Планировщик*\ сроки из таблицы `deadline`, раз в минуту], fill: c-server, width: 29mm, name: <sched>),
      ..wide(1, 2, 3, 10mm, [*Воркер* (Taskiq)\ читает outbox: уведомления, бейджи, рейтинг, индексация; задачи ИИ и обработки фото], <worker>, fill: c-server),
      node((3, 3), [*ИИ-шлюз* (модуль API)\ псевдонимизация, квоты, вызов функций API в правах пользователя], fill: c-ai, width: 29mm, name: <ai>),
      edge(<api>, <ai>, "<|-|>"),
      edge(<worker>, <rt>, "-|>"),

      node((0, 4), [*PostgreSQL* + pgvector\ данные, outbox, журнал, сроки, FTS, эмбеддинги], fill: c-data, width: 29mm, name: <pg>),
      ..wide(1, 2, 4, 3mm, [*Redis* -- кэш, отозванные токены, лимиты, брокер задач], <redis>, fill: c-data),
      node((3, 4), [*RustFS* (S3)\ фото, документы справочника], fill: c-data, width: 29mm, name: <s3>),
      edge(<api>, <pg>, "-|>", bend: -20deg),
      edge(<sched>, <pg>, "<|-|>"),
      edge(<worker>, <pg>, "<|-|>", [outbox], label-side: right),
      edge(<worker>, <redis>, "<|-|>"),
      edge(<api>, <s3>, "-|>", bend: 40deg),

      node((4, 3), [*Внешние сервисы*\ почта, FCM, Telegram Bot API, провайдер языковой модели], fill: c-ext, width: 29mm, name: <ext>),
      edge(<ai>, <ext>, "-|>"),
      edge(<worker>, <ext>, "-|>", bend: 28deg),
    )
  }) + v(1mm) + note[
    Пунктирная рамка -- клиент студента на единой кодовой базе Flutter; Telegram Mini App -- веб-версия, открытая из Telegram-бота. Путь события: API в одной транзакции меняет состояние, пишет событие в журнал и запись в outbox → воркер читает outbox → уведомление (push через FCM, Telegram-бот, почта) и событие реального времени в канал Centrifugo. Обновления Telegram-бота API получает через прокси. Размещение контейнеров -- на #ref(<fig-deployment>, supplement: [рис.]).
  ],
) <fig-components>

// ---------------------------------------------------------------- deployment
#figure(
  kind: image,
  caption: [Схема развёртывания],
  scheme({
    diagram(
      spacing: (4mm, 7mm),
      node-stroke: 0.6pt,
      node-corner-radius: 2pt,
      node-inset: 4pt,
      edge-stroke: 0.6pt,

      node((0, 0), [*Клиенты*\ Android, веб и Mini App, десктоп, веб-панель], fill: c-client, width: 29mm, name: <users>),
      node((2, 0), [*Внешняя проверка доступности*, раз в минуту], fill: c-ext, width: 29mm, name: <uptime>),
      node((3, 0), [*GitHub Actions*\ сборка образов, развёртывание по тегу], fill: c-ext, width: 29mm, name: <ci>),

      ..wide(0, 3, 1, 7mm, [*caddy* -- порты наружу: 443/TCP (HTTPS, WSS), 443/UDP (HTTP/3), 80/TCP (только перенаправление на HTTPS); TLS-сертификаты ACME. Сеть `edge`], <caddy>, fill: c-server),
      edge(<users>, <caddy>, "-|>", [HTTPS, WSS :443], label-side: right),
      edge(<uptime>, <caddy>, "-|>"),
      edge(<ci>, <caddy>, "..|>"),

      node((0, 2), [*api* :8000\ FastAPI], fill: c-server, width: 29mm, name: <api>),
      node((0, 3), [*worker*\ Taskiq], fill: c-server, width: 29mm, name: <worker>),
      node((0, 4), [*scheduler*\ сроки, раз в минуту], fill: c-server, width: 29mm, name: <sched>),
      node((0, 5), [*migrate*\ Alembic, однократно при развёртывании], fill: c-server, width: 29mm, name: <migrate>),
      node(enclose: (<api>, <worker>, <sched>, <migrate>), stroke: (dash: "dotted", thickness: 0.6pt), fill: none, inset: 3pt, snap: false, name: <procs>),

      node((1, 2), [*centrifugo* :8000\ WebSocket и запасные транспорты. Сеть `edge`], fill: c-server, width: 29mm, name: <rt>),
      node((2, 2), [*rustfs* :9000\ S3 API, том `rustfs-data`. Сеть `edge`], fill: c-data, width: 29mm, name: <s3>),
      node((3, 2), [*glitchtip*\ сбор ошибок; общие `postgres` и `redis`], fill: c-server, width: 29mm, name: <gt>),
      edge(<caddy>, <api>, "-|>", [`/api/*`], label-side: right),
      edge(<caddy>, <rt>, "-|>", [`/connection/*`], label-side: left),
      edge(<caddy>, <s3>, "-|>"),
      edge(<caddy>, <gt>, "-|>"),
      edge(<api>, <rt>, "-|>"),
      edge(<api>, <s3>, "-|>", bend: -28deg, [S3 API], label-side: right, label-pos: 0.7),

      ..wide(1, 2, 4, 10mm, [*postgres* :5432 -- PostgreSQL 18 + pgvector, том `postgres-data`; WAL-G: непрерывная архивация WAL и ежедневная полная копия. Сеть `data`], <pg>, fill: c-data),
      node((3, 4), [*redis* :6379\ том `redis-data`. Сеть `data`], fill: c-data, width: 29mm, name: <redis>),
      edge(<procs>, <pg>, "-|>", [SQL], label-side: left),
      edge(<procs>, <redis>, "-|>", bend: -35deg, [брокер, кэш], label-side: right, label-pos: 0.75),

      node(enclose: (<caddy>, <procs>, <rt>, <s3>, <gt>, <pg>, <redis>), stroke: dashed, fill: none, inset: 6pt, snap: false, name: <vps>),

      node((4, 3), [*Внешние сервисы*\ почта (SMTP), FCM, Telegram Bot API, провайдер языковой модели], fill: c-ext, width: 29mm, name: <ext>),
      node((4, 5), [*Внешнее хранилище копий* (S3), шифрование], fill: c-ext, width: 29mm, name: <backup>),
      edge(<procs>, <ext>, "-|>", bend: 12deg, [HTTPS, SMTP с TLS], label-side: left, label-pos: 0.6),
      edge(<pg>, <backup>, "-|>", [WAL-G], label-side: right),
      edge(<s3>, <backup>, "-|>", bend: 30deg, [ежедневная\ синхронизация], label-side: left, label-pos: 0.35),
    )
  }) + v(1mm) + note[
    Пунктирная рамка -- VPS в РФ (пилотная и промышленная эксплуатация; демонстрационный стенд -- на рисунке «Схема демонстрационного стенда»), все контейнеры под управлением Docker Compose; наружу открыт только `caddy`. Точечная рамка -- процессы сервера из одного образа, подключённые к обеим внутренним сетям: `edge` (сервисы за прокси) и `data` (базы данных, недоступны из `edge`); `glitchtip` подключён к обеим сетям. Внутренние порты наружу не публикуются. Prometheus и Grafana разворачиваются только на стенде испытаний.
  ],
) <fig-deployment>

// ---------------------------------------------------------------- demo stand
#figure(
  kind: image,
  caption: [Схема демонстрационного стенда],
  scheme({
    diagram(
      spacing: (14mm, 9mm),
      node-stroke: 0.6pt,
      node-corner-radius: 2pt,
      node-inset: 4pt,
      edge-stroke: 0.6pt,

      node((0, 0), [*Клиенты*\ Android, веб и Mini App, десктоп, веб-панель], fill: c-client, width: 44mm, name: <d-users>),
      node((0, 1), [*Граничный узел* (VPS)\ nginx: TLS, перенаправление HTTP на HTTPS, автоматическое продление сертификатов], fill: c-ext, width: 44mm, name: <d-edge>),
      node((0, 2), [*Хост стенда* (компьютер разработчика)\ входящих портов нет; сервисы -- пользовательские юниты systemd], fill: c-server, width: 44mm, name: <d-host>),
      node((1, 2), [*Docker Compose*: caddy, api, worker, scheduler, centrifugo, postgres, redis, rustfs -- состав и сети как на рисунке «Схема развёртывания»; только тестовые данные], fill: c-server, width: 50mm, name: <d-compose>),
      edge(<d-users>, <d-edge>, "-|>", [HTTPS, WSS :443], label-side: left),
      edge(<d-edge>, <d-host>, "<|-|>", [обратный SSH-туннель,\ открыт хостом стенда], label-side: left),
      edge(<d-host>, <d-compose>, "-|>"),
    )
  }) + v(1mm) + note[
    Туннель открывает хост стенда исходящим SSH-соединением; туннельный пользователь граничного узла может только переадресовывать разрешённые порты. Развёртывание -- по тегу версии: хост стенда сам забирает новый тег из репозитория (схема «pull»). Пилотная и промышленная эксплуатация -- по рисунку «Схема развёртывания» на VPS в РФ.
  ],
) <fig-demo-stand>

// ---------------------------------------------------------------- QR sequence
#figure(
  kind: image,
  caption: [Последовательность подтверждения встречи по QR-коду: онлайн-код и офлайн-код],
  scheme({
    note[*а) Онлайн-код: сеть есть у обоих*]
    seq(6.5, (
      act(1, 0, [Выбирает действие (завершение, выдача или возврат «одолжу»); формирует код: взаимодействие, действие, одноразовое число, время по часам сервера; подпись ключом устройства; код обновляется каждые 30 с]),
      msg(2, 0, 1, [показ QR-кода, сканирование камерой], dash: true),
      act(3, 1, [Видит действие и подтверждает его кнопкой]),
      msg(4, 1, 2, [код + `Idempotency-Key`]),
      act(5, 2, [Блокировка строки объявления; проверка подписи, одноразового числа, окна $-10 "с" <= Delta <= 30 "с"$, «не свой код», соответствия действия этапу; переход, журнал, outbox]),
      msg(6, 2, 1, [итог: «завершено» или этап «выдано»]),
      msg(6.5, 2, 0, [то же событие через Centrifugo], dash: true),
    ))
    v(2mm)
    note[*б) Офлайн-код: сети нет у показывающего или у сканирующего*]
    seq(6.5, (
      act(1, 0, [Без сети: офлайн-код, подписанный ключом устройства (взаимодействие, действие, одноразовое число, время по часам устройства); действует 24 ч]),
      msg(2, 0, 1, [показ офлайн-кода], dash: true),
      act(3, 1, [Без сети сохраняет код в очередь отправки: «будет отправлено при появлении связи». Онлайн-код без сети не сохраняется -- просит показать офлайн-код или поменяться ролями]),
      msg(4, 1, 2, [при появлении связи: код + ID с устройства]),
      act(5, 2, [Подпись, одноразовое число; время кода не старше 24 ч, не раньше перехода в «принято» и не позже получения]),
      msg(6, 2, 1, [итог; повтор после завершения -- «уже подтверждено», код снимается с очереди]),
    ))
  }) + v(1mm) + note[
    Показывать код может любой участник, второй сканирует; состояния «инициатор» на сервере нет. Подпись показывающего -- его согласие, авторизованный запрос сканирующего -- согласие второго участника; свой код отсканировать нельзя. Код формируется на устройстве и при формировании на сервере не регистрируется; 6-значный код выдаёт сервер, новый запрос аннулирует прежний. Возврат «одолжу», пришедший раньше выдачи, завершает взаимодействие с пометкой «выдача подтверждена возвратом». Отметка на мероприятии и в поездке -- только при сети у сканирующего.
  ],
) <fig-qr-sequence>

#figure(
  kind: image,
  caption: [Последовательность подтверждения встречи по QR-коду: одновременное взаимное сканирование],
  scheme({
    note[*в) Одновременное взаимное сканирование: оба показали свои коды и отсканировали код собеседника*]
    seq(6.5, (
      act(1, 0, [Код A: своё одноразовое число]),
      act(1, 1, [Код B: своё одноразовое число]),
      msg(2, 0, 1, [код A], dash: true),
      msg(2.8, 1, 0, [код B], dash: true),
      msg(3.6, 1, 2, [запрос 1: код A]),
      msg(4.4, 0, 2, [запрос 2: код B]),
      act(5, 2, [Запросы выполняются по очереди под блокировкой строки объявления]),
      msg(6, 2, 1, [запрос 1: «завершено», событие в журнале]),
      msg(6.5, 2, 0, [запрос 2: «уже подтверждено», без второго события]),
    ))
  }) + v(1mm) + note[
    Конфликта при одновременном формировании нет: у каждого кода своё одноразовое число. Блокировка строки объявления защищает все переходы взаимодействия, поэтому второй запрос видит уже завершённое взаимодействие; повтор того же одноразового числа отклоняется.
  ],
) <fig-qr-mutual>


// ---------------------------------------------------------------- database
#let erd(body) = scheme(diagram(spacing: (5mm, 4mm), edge-stroke: 0.5pt, ..body))

#figure(
  kind: image,
  caption: [Схема базы данных: пользователи, структура вуза, роли, устройства, подтверждение принадлежности],
  erd((
    tbl((0, 0), "university_city", (pk("id"), uq("code"), at("time_zone")), <city>),
    tbl((0, 1), "university_dormitory", (pk("id"), fk("city_id", "university_city"), uq("(city_id, code)"), uq("(city_id, id)")), <dorm>),
    tbl((0, 2), "university_faculty", (pk("id"), fk("city_id", "university_city"), uq("(city_id, code)"), uq("(city_id, id)")), <fac>),
    tbl((0, 3), "university_email_domain", (pk("id"), uq("domain"), at("account_type")), <domain>),
    tbl((0, 4), "Принадлежность к области", (at("пользователь, вид (общежитие / факультет), значение, состояние, срок действия"), uq("(пользователь, вид)")), <aff>, plan: true),
    tbl((0, 5), "Журнал подтверждений принадлежности", (at("принадлежность, кто, когда, канал, причина, вид документа без номера"),), <afflog>, plan: true),
    tbl((0, 6), "Официальный список", (at("область, хэши адресов с секретной солью, дата загрузки"),), <list>, plan: true),

    tbl((1, 0), "identity_user", (pk("id"), uq("email"), fk("city_id", "university_city"), fk("(city_id, dormitory_id)", "university_dormitory"), fk("(city_id, faculty_id)", "university_faculty"), at("account_type, course, message_policy")), <user>),
    tbl((1, 1), "identity_role_assignment", (pk("id"), fk("user_id", "identity_user"), fk("dormitory_id", "university_dormitory"), fk("faculty_id", "university_faculty"), uq("(user_id, role, dormitory_id, faculty_id), NULL не различаются"), ck("староста – ровно одна область; модератор и администратор – без области")), <role>),
    tbl((1, 2), "identity_skill_tag", (pk("id"), uq("code")), <tag>),
    tbl((1, 3), "identity_user_skill", (pk("(user_id, kind, tag_id)"), fk("user_id", "identity_user"), fk("tag_id", "identity_skill_tag")), <uskill>),
    tbl((1, 4), "identity_name_change", (pk("id"), fk("user_id", "identity_user")), <namech>),
    tbl((1, 5), "identity_block", (pk("(blocker_id, blocked_id)"), fk("blocker_id, blocked_id", "identity_user"), ck("blocker_id ≠ blocked_id")), <block>),
    tbl((1, 6), "Хэш почты удалённого аккаунта", (at("хэш адреса, дата удаления"),), <delhash>, plan: true),

    tbl((2, 0), "identity_user_email", (pk("id"), fk("user_id", "identity_user"), uq("email"), pu("user_id", "kind = 'backup'")), <uemail>),
    tbl((2, 1), "identity_sign_in_code", (pk("id"), fk("user_id", "identity_user"), uq("(email, purpose, user_id), NULL не различаются")), <code>),
    tbl((2, 2), "identity_session", (pk("id"), fk("user_id", "identity_user")), <session>),
    tbl((2, 3), "identity_refresh_token", (pk("id"), fk("session_id", "identity_session"), uq("token_hash")), <refresh>),
    tbl((2, 4), "reputation_device_key", (pk("id"), fk("user_id", "identity_user"), fk("session_id", "identity_session"), uq("public_key"), pu("session_id", "revoked_at IS NULL")), <devkey>),
    tbl((2, 5), "identity_document_version", (pk("id"), uq("(kind, version)")), <docver>),
    tbl((2, 6), "identity_consent_decision", (pk("id"), fk("user_id", "identity_user"), fk("document_id", "identity_document_version")), <consent>),
    tbl((2, 7), "Второй фактор и резервные коды", (at("пользователь, секрет, хэши кодов"),), <tfa>, plan: true),

    fkrel(<dorm>, <city>), fkrel(<fac>, <city>, bend: 45deg),
    fkrel(<user>, <dorm>), fkrel(<user>, <fac>), fkrel(<role>, <dorm>), fkrel(<role>, <fac>),
    fkrel(<user>, <city>),
    fkrel(<uskill>, <tag>),
    fkrel(<refresh>, <session>), fkrel(<devkey>, <session>, bend: -45deg),
    fkrel(<consent>, <docver>),
    fkrel(<afflog>, <aff>),
  )) + v(1mm) + er-legend,
) <fig-db-users>

#figure(
  kind: image,
  caption: [Схема базы данных: объявления, взаимодействия, встречи, очередь, оплаты],
  erd((
    tbl((0, 0), "listing_category", (pk("id"), uq("code")), <cat>),
    tbl((2, 0), "listing_item", (pk("listing_id"), fk("listing_id", "listing"), at("mode: giveaway / exchange / loan; loan_days"), ck("loan_days только у loan")), <item>),
    tbl((0, 1), "listing_skill", (pk("listing_id"), fk("listing_id", "listing"), at("direction: teach / learn")), <skill>),
    tbl((0, 2), "Таблицы типов «помощь», «поездка», «находка»", (at("объявление (PK, FK → listing), поля типа"),), <ptypes>, plan: true),
    tbl((0, 3), "listing_favorite", (pk("(user_id, listing_id)"), fk("user_id", "identity_user"), fk("listing_id", "listing")), <fav>),
    tbl((1, 4), "Сохранённый поиск", (at("пользователь, фильтры, время последней рассылки"),), <saved>, plan: true),
    tbl((0, 4), "file", (pk("id"), uq("key"), fk("owner_id", "identity_user"), fk("listing_id", "listing"), fk("profile_user_id (UQ)", "identity_user"), fk("chat_id", "chat"), ck("не более одного владельца: объявление, профиль или чат")), <file>),

    tbl((1, 0), "listing", (pk("id"), fk("author_id", "identity_user"), fk("city_id", "university_city"), fk("faculty_id", "university_faculty"), fk("dormitory_id, author_dormitory_id", "university_dormitory"), fk("category_id", "listing_category"), at("kind, status, visibility, audience, version, expires_at; поля мероприятия (event_*) и закупки (purchase_*)"), ck("status, область видимости, поля мероприятия и закупки по kind; event_registered ≤ event_capacity; purchase_taken_units ≤ purchase_max_units")), <listing>),
    tbl((1, 1), "listing_interaction", (pk("id"), fk("listing_id", "listing"), fk("participant_id, conditions_changed_by_id", "identity_user"), at("status, stage, slot, executor, units, completion_method, return_due_at"), pu("(listing_id, slot)", "status IN ('pending', 'accepted')"), pu("listing_id", "status = 'accepted' AND executor"), ck("отмена и завершение заполняются целиком")), <inter>),
    tbl((1, 2), "listing_event", (pk("id"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), fk("waitlist_id", "listing_waitlist"), fk("actor_id", "identity_user"), at("журнал событий только на добавление")), <levent>),
    tbl((1, 3), "listing_waitlist", (pk("id"), fk("listing_id", "listing"), fk("participant_id", "identity_user"), fk("interaction_id", "listing_interaction"), at("status, offer_slot, offer_expires_at, units, offer_units"), pu("(listing_id, participant_id)", "status IN ('waiting', 'offered')"), pu("(listing_id, offer_slot)", "status = 'offered'")), <wait>),

    tbl((2, 1), "listing_meeting", (pk("id"), fk("interaction_id (UQ)", "listing_interaction"), fk("scheduled_by_id, proposed_by_id", "identity_user"), at("status: proposed / scheduled; время, место, version")), <meet>),
    tbl((2, 2), "listing_lesson_option", (pk("id"), fk("interaction_id", "listing_interaction"), fk("proposed_by_id", "identity_user"), uq("(interaction_id, position)"), pu("interaction_id", "status = 'selected'")), <lesson>),
    tbl((2, 3), "listing_no_meeting_confirmation", (pk("id"), fk("interaction_id", "listing_interaction"), fk("participant_id", "identity_user"), uq("(interaction_id, participant_id)")), <nomeet>),
    tbl((2, 4), "listing_payment_claim", (pk("id"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), fk("participant_id, responded_by_id", "identity_user"), at("status: claimed / disputed / confirmed / rejected"), pu("interaction_id", "status IN ('claimed', 'disputed')"), pu("interaction_id", "status = 'confirmed'")), <pay>),

    fkrel(<listing>, <cat>), fkrel(<item>, <listing>), fkrel(<skill>, <listing>), fkrel(<ptypes>, <listing>),
    fkrel(<fav>, <listing>), fkrel(<file>, <listing>, bend: 25deg),
    fkrel(<inter>, <listing>), fkrel(<levent>, <inter>), fkrel(<levent>, <wait>), fkrel(<wait>, <inter>, bend: -40deg),
    fkrel(<meet>, <inter>), fkrel(<lesson>, <inter>), fkrel(<nomeet>, <inter>, bend: 20deg), fkrel(<pay>, <inter>), fkrel(<pay>, <listing>, bend: -30deg),
  )) + v(1mm) + er-legend-short,
) <fig-db-listings>

#figure(
  kind: image,
  caption: [Схема базы данных: подтверждения по QR, неявки, отзывы, баллы, ресурсы],
  erd((
    tbl((0, 0), "reputation_qr_scan", (pk("id"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), fk("device_key_id", "reputation_device_key"), fk("presenter_id, scanner_id", "identity_user"), at("mode: online / offline; result; issued_at"), uq("nonce"), uq("confirmation_id"), ck("presenter_id ≠ scanner_id")), <scan>),
    tbl((0, 1), "reputation_confirmation_code", (pk("id"), fk("listing_id", "listing"), fk("interaction_id (UQ)", "listing_interaction"), fk("presenter_id", "identity_user"), at("6-значный код: code_hash, expires_at, attempts")), <code6>),
    tbl((0, 2), "reputation_attendance", (pk("id"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), fk("participant_id, marked_by_id, removed_by_id", "identity_user"), at("method: self / scan"), uq("(listing_id, participant_id)")), <attend>),

    tbl((1, 0), "reputation_no_show", (pk("id"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), fk("reporter_id, subject_id, removed_by_id", "identity_user"), at("kind: personal / event_auto / event_vote; status: counted / disputed / removed"), pu("(interaction_id, subject_id)", "interaction_id IS NOT NULL"), pu("(listing_id, subject_id)", "interaction_id IS NULL")), <noshow>),
    tbl((1, 1), "reputation_event_no_show_vote", (pk("id"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), fk("voter_id", "identity_user"), uq("(listing_id, voter_id)")), <vote>),
    tbl((1, 2), "reputation_profile_aggregate", (pk("id"), fk("user_id (UQ)", "identity_user"), at("рейтинг, завершённые, неявки, отмены, счётчики тегов"), ck("счётчики не отрицательны")), <agg>),
    tbl((1, 3), "Бейдж пользователя", (at("пользователь, бейдж, время выдачи"), uq("(пользователь, бейдж)")), <badge>, plan: true),

    tbl((2, 0), "reputation_review", (pk("id"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), fk("author_id, subject_id, hidden_by_id", "identity_user"), at("kind, rating, text, published_at"), pu("(interaction_id, author_id)", "kind <> 'purchase'"), pu("(listing_id, author_id, subject_id)", "kind = 'purchase'"), ck("rating от 1 до 5; author_id ≠ subject_id")), <review>),
    tbl((2, 1), "reputation_review_reply", (pk("id"), fk("review_id (UQ)", "reputation_review"), fk("author_id", "identity_user")), <reply>),
    tbl((2, 2), "reputation_review_tag", (pk("(review_id, tag)"), fk("review_id", "reputation_review")), <rtag>),
    tbl((2, 3), "Счёт баллов", (at("пользователь (UQ), баланс, резерв, версия"), ck("доступный баланс не ниже −3")), <acc>, plan: true),
    tbl((2, 4), "Операция журнала баллов", (at("счёт, вид (резерв, перевод, снятие, стартовый баланс, компенсация), сумма, взаимодействие или бронь"),), <op>, plan: true),
    tbl((0, 3), "Ресурс", (at("область, часы работы, шаг слота, лимит на человека"),), <res>, plan: true),
    tbl((0, 4), "Бронь слота", (at("ресурс, пользователь, начало и конец слота, статус"), ("UQ*", "(ресурс, начало слота) для активных броней")), <book>, plan: true),
    tbl((1, 4), "Очередь на слот", (at("бронь или слот, пользователь; по правилам очереди объявления"),), <slotq>, plan: true),

    fkrel(<reply>, <review>), fkrel(<rtag>, <review>, bend: -40deg),
    fkrel(<vote>, <noshow>),
    fkrel(<op>, <acc>), fkrel(<book>, <res>), fkrel(<slotq>, <book>),
  )) + v(1mm) + er-legend-short,
) <fig-db-reputation>

#figure(
  kind: image,
  caption: [Схема базы данных: чат, уведомления, реальное время],
  erd((
    tbl((0, 0), "chat", (pk("id"), fk("user_low_id, user_high_id", "identity_user"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), at("kind: personal / event / purchase; last_sequence"), pu("(user_low_id, user_high_id)", "listing_id IS NULL AND interaction_id IS NULL"), pu("(listing_id, user_low_id, user_high_id)", "listing_id IS NOT NULL AND interaction_id IS NULL"), pu("interaction_id", "interaction_id IS NOT NULL"), pu("listing_id", "kind IN ('event', 'purchase')")), <chat>),
    tbl((0, 1), "chat_member", (pk("(chat_id, user_id)"), fk("chat_id", "chat"), fk("user_id", "identity_user"), at("отметка прочтения")), <member>),
    tbl((0, 2), "chat_message_dedup", (pk("(chat_id, client_id)"), fk("chat_id", "chat"), fk("sender_id", "identity_user"), uq("(chat_id, sequence)"), at("ID сообщения, сгенерированный клиентом")), <dedup>),

    tbl((1, 0), "chat_message", (pk("(id, created_at)"), fk("chat_id", "chat"), fk("sender_id", "identity_user"), at("секции по месяцам; client_id, sequence, text, reply_to_id, version, deleted_at"), ck("sequence > 0; текст не пуст")), <msg>),
    tbl((1, 1), "chat_message_archive", (pk("(id, created_at)"), fk("chat_id", "chat"), fk("sender_id", "identity_user"), at("секции по годам; представление chat_message_history объединяет активные и архивные сообщения")), <archive>),
    tbl((1, 2), "chat_message_version", (pk("id"), fk("chat_id", "chat"), uq("(message_id, version)"), at("kind: edit / delete; purge_at")), <version>),
    tbl((1, 3), "chat_message_snapshot", (pk("id"), uq("(complaint_id, message_id)"), at("копия сообщения для жалобы")), <snap>),
    tbl((1, 4), "chat_message_snapshot_photo", (pk("id"), fk("snapshot_id", "chat_message_snapshot"), uq("(snapshot_id, file_id)")), <snapphoto>),

    tbl((2, 0), "notification", (pk("id"), fk("recipient_id", "identity_user"), uq("(event_id, recipient_id)"), uq("(recipient_id, sequence)")), <notif>),
    tbl((2, 1), "notification_inbox", (pk("user_id"), fk("user_id", "identity_user"), at("sequence, read_sequence")), <inbox>),
    tbl((2, 2), "notification_settings", (pk("user_id"), fk("user_id", "identity_user"), at("тихие часы, отключённые типы, version")), <nset>),
    tbl((2, 3), "notification_muted_chat", (pk("(user_id, chat_id)"), fk("user_id", "identity_user")), <muted>),
    tbl((2, 4), "notification_push_token", (pk("id"), fk("user_id", "identity_user"), fk("session_id (UQ)", "identity_session"), uq("token")), <push>),
    tbl((2, 5), "notification_reminder", (pk("key"), at("напоминание о встрече или сроке: revision, starts_at")), <remind>),
    tbl((0, 3), "realtime_channel_grant", (pk("(channel, user_id)"), fk("user_id", "identity_user"), at("право подписки на канал Centrifugo")), <grant>),
    tbl((0, 4), "Привязка Telegram", (at("пользователь (UQ), чат Telegram, одноразовая ссылка, время привязки"),), <tg>, plan: true),

    fkrel(<member>, <chat>), fkrel(<msg>, <chat>), fkrel(<archive>, <chat>),
    fkrel(<dedup>, <chat>, bend: 40deg),
    fkrel(<snapphoto>, <snap>),
  )) + v(1mm) + er-legend-short,
) <fig-db-chat>

#figure(
  kind: image,
  caption: [Схема базы данных: публикации, модерация, ИИ-ассистент, служебные таблицы],
  erd((
    tbl((0, 0), "publication", (pk("listing_id"), fk("listing_id", "listing"), at("закреплённое информационное объявление; срок закрепления")), <pub>),
    tbl((0, 1), "Страница", (at("вид (общежитие, факультет, клуб, личная), область, владелец, признак «заморожено», кто комментирует личную страницу"),), <page>, plan: true),
    tbl((0, 2), "Редактор страницы", (at("страница, пользователь, роль (владелец / соредактор), время назначения"), uq("(страница, пользователь)")), <editor>, plan: true),
    tbl((0, 3), "Публикация", (at("страница или раздел форума, автор, вид (тема, пост, опрос, информационное объявление), состояние, источник скрытия, признаки «изменено», «закреплено», «закрыто», «вопрос решён»"),), <post>, plan: true),
    tbl((0, 4), "Прежняя версия", (at("публикация или комментарий, текст, срок хранения 30 дней"),), <pver>, plan: true),
    tbl((0, 5), "Комментарий", (at("публикация, автор, ответ на (один уровень), состояние, источник скрытия"),), <comment>, plan: true),
    tbl((0, 6), "Реакция, подписка", (at("публикация, пользователь"), uq("(публикация, пользователь, вид)")), <react>, plan: true),
    tbl((0, 7), "Опрос и голос", (at("публикация, варианты; голос: опрос, аккаунт, вариант"), uq("(опрос, аккаунт)")), <poll>, plan: true),

    tbl((1, 0), "moderation_complaint_reason", (pk("id"), uq("code"), fk("rules_document_id", "identity_document_version"), at("пункт правил, версия, активна")), <reason>),
    tbl((1, 1), "moderation_dispute", (pk("id"), fk("listing_id", "listing"), fk("interaction_id", "listing_interaction"), fk("payment_claim_id (UQ)", "listing_payment_claim"), fk("opened_by_id, resolved_by_id", "identity_user"), at("kind: no_show / not_returned / payment; status: open / resolved; решение"), pu("interaction_id", "kind IN ('no_show', 'not_returned')"), pu("listing_id", "interaction_id IS NULL")), <dispute>),
    tbl((1, 2), "Жалоба", (at("причина, автор, объект, вес, статус"), uq("(автор, объект)")), <complaint>, plan: true),
    tbl((1, 3), "Решение и блокировка", (at("жалоба или объект, модератор, мера, обоснование, срок"),), <decision>, plan: true),
    tbl((1, 4), "Апелляция", (at("решение (UQ), автор, рассматривающий ≠ автор решения, итог"),), <appeal>, plan: true),

    tbl((2, 0), "Диалог ассистента", (at("пользователь, сообщения, срок хранения 30 дней"),), <dialog>, plan: true),
    tbl((2, 1), "Предложенное действие", (at("диалог, функция, неизменяемые параметры, состояние, срок, результат; идентификатор – ключ идемпотентности"),), <action>, plan: true),
    tbl((2, 2), "Документ справочника и фрагменты", (at("документ (файл, версия); фрагмент: текст, эмбеддинг (pgvector)"),), <doc>, plan: true),
    tbl((2, 3), "Учёт расхода ИИ", (at("пользователь, день, токены, запросы"),), <usage>, plan: true),
    tbl((2, 4), "Служебные таблицы", (
      at("idempotency_key – ключи идемпотентности и ответы"),
      at("outbox_message – события для воркера"),
      at("deadline – события по сроку"),
      at("audit_record – журнал действий модераторов и администраторов"),
      at("notification_dispatch, identity_consent_dispatch, identity_session_dispatch – отметки доставки событий"),
    ), <service>, w: 56mm),

    fkrel(<editor>, <page>), fkrel(<post>, <page>, bend: 40deg), fkrel(<pver>, <post>), fkrel(<comment>, <post>, bend: -40deg),
    fkrel(<react>, <post>, bend: 45deg), fkrel(<poll>, <post>, bend: -50deg),
    fkrel(<complaint>, <reason>, bend: 40deg), fkrel(<decision>, <complaint>), fkrel(<appeal>, <decision>),
    fkrel(<action>, <dialog>),
  )) + v(1mm) + er-legend-short,
) <fig-db-content>

// ---------------------------------------------------------------- states
#let sd(body, spacing: (14mm, 20mm)) = scheme(diagram(spacing: spacing, edge-stroke: 0.6pt, node-inset: 4pt, label-size: 8pt, ..body))

#figure(
  kind: image,
  caption: [Диаграмма состояний взаимодействия: общие статусы],
  sd(spacing: (12mm, 20mm), (
    start((0, 0), <s0>),
    st((1, 0), [«заявка»], <pending>),
    st((3, 0), [«принято»\ (этапы сценария -- \ #ref(<fig-st-stages>, supplement: [рис.]))], <accepted>),
    st((1, 2), [«отклонено»], <rejected>, final: true),
    st((2, 2), [«отменено»], <cancelled>, final: true),
    st((3, 2), [«завершено»], <completed>, final: true),
    st((4.5, 1), [«не состоялось»], <noshow>, final: true),
    tr(<s0>, <pending>, [отклик, бронь,\ предложение], label-side: left),
    tr(<s0>, <accepted>, bend: 40deg, [запись на мероприятие, в поездку или закупку --\ принимается сразу; место из очереди], label-side: left),
    tr(<pending>, <accepted>, [автор принимает\ или выбирает], label-side: left),
    tr(<pending>, <rejected>, [автор отклонил,\ выбрал другого\ или закрыл\ объявление;\ объявление\ истекло; нет\ ответа 24 ч\ (вещи, навык)], label-side: right),
    tr(<pending>, <cancelled>, [участник\ отменил], label-side: right, label-pos: 0.7),
    tr(<accepted>, <cancelled>, [участник (поздняя\ отмена -- менее 24 ч\ до встречи); автор\ с причиной; бронь\ истекла без встречи], label-side: right, label-pos: 0.45),
    tr(<accepted>, <completed>, [QR-код; взаимно\ «без встречи»;\ решение модератора], label-side: left),
    tr(<accepted>, <noshow>, [неявка (через 24 ч\ после встречи); 7 дней\ без отметки и подтвер-\ ждения -- без неявок;\ «не возвращено»;\ модератор], label-side: left),
    tr(<noshow>, <completed>, [QR-код, сформированный\ до отметки; модератор], label-side: left),
  )) + v(1mm) + st-legend,
) <fig-st-interaction>

#figure(
  kind: image,
  caption: [Диаграмма состояний взаимодействия: этапы «одолжу» и совместной закупки внутри статуса «принято»],
  scheme({
    note[*а) «Одолжу»*]
    sd((
      start((0, 0), <s0>),
      st((1, 0), [«принято»\ (до выдачи)], <acc>),
      st((3, 0), [этап «выдано»\ флаг «просрочено» после срока возврата], <issued>),
      st((3, 1.6), [«завершено»], <done>, final: true),
      st((1, 1.6), [«отменено»], <cancel>, final: true),
      st((4.3, 1.6), [«не состоялось»], <ns>, final: true),
      tr(<s0>, <acc>, [бронь\ принята], label-side: left),
      tr(<acc>, <issued>, [QR-код с действием\ «выдача»], label-side: left),
      tr(<issued>, <done>, [QR-код\ «возврат»], label-side: left),
      tr(<acc>, <done>, [QR-код «возврат» раньше выдачи --\ пометка «выдача подтверждена возвратом»], label-side: right, label-pos: 0.55),
      tr(<acc>, <cancel>, [до выдачи --\ общее правило], label-side: right),
      tr(<issued>, <ns>, [«не возвращено» -- владелец, не ранее\ 3 дней после срока; заёмщику неявка], label-side: left),
    ))
    v(3mm)
    note[*б) Совместная закупка*]
    sd((
      start((0, 0), <s0>),
      st((1, 0), [этап «сбор»], <collect>),
      st((2, 0), [этап «состав\ зафиксирован»], <fixed>),
      st((3, 0), [этап «оплачено»], <paid>),
      st((4, 0), [«завершено»], <done>, final: true),
      st((1.5, 1.4), [«отменено»], <cancel>, final: true),
      tr(<s0>, <collect>, [запись\ с долей], label-side: left),
      tr(<collect>, <fixed>, [дедлайн сбора,\ минимум набран], label-side: left),
      tr(<fixed>, <paid>, [организатор\ подтвердил оплату], label-side: left),
      tr(<paid>, <done>, [QR-код при\ выдаче доли], label-side: left),
      tr(<collect>, <cancel>, [выход участника;\ недобор минимума], label-side: right),
      tr(<fixed>, <cancel>, [выход с согласия организатора;\ выход в течение 24 ч после\ изменения цены], label-side: left),
    ))
    v(3mm)
    note[*в) Отметка оплаты доли в закупке*]
    sd((
      start((0, 0), <s0>),
      st((1, 0), [«я оплатил»\ (отметка участника)], <claimed>),
      st((2.4, 0), [«подтверждено»], <confirmed>, final: true),
      st((2.4, 1), [«отклонено»], <rejected>, final: true),
      st((1, 1), [спор], <disputed>),
      tr(<s0>, <claimed>, [участник\ отметил], label-side: left),
      tr(<claimed>, <confirmed>, [организатор\ подтвердил], label-side: left),
      tr(<claimed>, <rejected>, [организатор\ отклонил], label-side: left),
      tr(<claimed>, <disputed>, [нет ответа 24 ч,\ участник открыл спор], label-side: right),
      tr(<disputed>, <confirmed>, [модератор], label-side: left, label-pos: 0.3),
      tr(<disputed>, <rejected>, [модератор], label-side: right),
    ))
  }) + v(1mm) + note[
    Время и место выдачи задаёт организатор при начале оплаты. Подтверждённая отметка оплаты переводит долю на этап «оплачено». Отменить выданную вещь «одолжу» участник не может. Остальные сценарии этапов не имеют.
  ] + st-legend,
) <fig-st-stages>

#figure(
  kind: image,
  caption: [Диаграмма состояний объявления],
  sd(spacing: (16mm, 18mm), (
    start((0, 0), <s0>),
    st((1, 0), [черновик], <draft>),
    st((2, 0), [активно], <active>),
    st((4, 0), [занято], <busy>),
    st((2, 1.5), [отменено], <cancelled>),
    st((3.3, 1.5), [истекло], <expired>),
    st((4.6, 1.5), [завершено], <completed>),
    node(enclose: (<active>, <busy>, <cancelled>, <expired>, <completed>), stroke: dashed, fill: none, inset: 6pt, snap: false, name: <closed>),
    st((2.8, 2.7), [скрыто], <hidden>, final: true),
    tr(<s0>, <draft>),
    tr(<draft>, <active>, [публикация], label-side: left),
    tr(<draft>, <cancelled>, [автор], label-side: right),
    tr(<active>, <busy>, bend: 12deg, [вещь забронирована\ или все места заняты], label-side: left),
    tr(<busy>, <active>, bend: 12deg, [отказ участника,\ место освободилось], label-side: left),
    tr(<active>, <cancelled>, [автор], label-side: left),
    tr(<busy>, <cancelled>, [автор; при принятых\ заявках -- с причиной], label-side: right, label-pos: 0.3),
    tr(<active>, <expired>, bend: 10deg, [срок\ жизни], label-side: right, label-pos: 0.5),
    tr(<expired>, <active>, bend: 10deg),
    tr(<busy>, <expired>, bend: 10deg),
    tr(<expired>, <busy>, bend: 10deg, [продление], label-side: right, label-pos: 0.5),
    tr(<busy>, <completed>, [взаимодействие\ завершено], label-side: left),
    tr(<closed>, <hidden>, [модератор: из любого состояния\ в рамке], label-side: left),
  )) + v(1mm) + note[
    Из «активно» и «занято» объявление истекает по сроку жизни; продление возвращает истёкшее в «активно» или «занято». Объявления о навыках занятыми не становятся. «Скрыто» -- решение модерации; восстановление скрытого -- через апелляцию. Истёкшие, завершённые и отменённые объявления уходят в архив.
  ] + st-legend,
) <fig-st-listing>

#figure(
  kind: image,
  caption: [Диаграмма состояний позиции в очереди и предложения места],
  sd((
    start((0, 0), <s0>),
    st((1, 0), [«в очереди»], <waiting>),
    st((3, 0), [«предложено»\ таймер 2 ч], <offered>),
    st((4.2, 0), [«принято»\ (взаимодействие)], <claimed>, final: true),
    st((4.2, 1.3), [«отказ»], <declined>, final: true),
    st((3, 1.3), [«истекло»], <expired>, final: true),
    st((1, 1.3), [«вышел»], <left>, final: true),
    st((2, 1.3), [«снято»], <removed>, final: true),
    tr(<s0>, <waiting>, [встал\ в очередь], label-side: left),
    tr(<waiting>, <offered>, [место (единицы закупки)\ освободилось, первый в очереди], label-side: left),
    tr(<offered>, <claimed>, [подтвердил;\ порог доверия], label-side: left),
    tr(<offered>, <declined>, [отказался], label-side: left, label-pos: 0.75),
    tr(<offered>, <expired>, [таймер истёк; менее 1 ч\ до начала -- место\ «открыто для всех»], label-side: left),
    tr(<waiting>, <left>, [пользователь], label-side: right),
    tr(<waiting>, <removed>, [объявление закрыто], label-side: left, label-pos: 0.6),
    tr(<offered>, <removed>),
  )) + v(1mm) + note[
    После отказа или истечения предложение переходит следующему в очереди. В закупке предлагается освободившееся число единиц: если оно меньше нужной доли, можно согласиться на меньшую долю или отказаться. Если до начала мероприятия, поездки или слота остаётся меньше 1 часа, место не предлагается по очереди, а открывается для всех, и стоящие в очереди получают уведомление одновременно; для вещей и закупок это правило не применяется.
  ] + st-legend,
) <fig-st-offer>

#figure(
  kind: image,
  caption: [Диаграмма состояний предложенного действия ИИ-ассистента],
  sd((
    start((0, 0), <s0>),
    st((1, 0), [«предложено»\ карточка, срок 10 мин], <proposed>),
    st((2.5, 0), [«подтверждено»], <confirmed>),
    st((3.6, 0), [«выполнено»], <done>, final: true),
    st((3.6, 1), [«ошибка выполнения»], <failed>, final: true),
    st((1, 1.2), [«отклонено»], <rejected>, final: true),
    st((2.2, 1.2), [«истекло»], <expired>, final: true),
    tr(<s0>, <proposed>, [модель предложила\ вызов; ИИ-шлюз\ проверил], label-side: left),
    tr(<proposed>, <confirmed>, [пользователь --\ только кнопкой], label-side: left),
    tr(<confirmed>, <done>, [доменный\ API], label-side: left),
    tr(<confirmed>, <failed>, [повторная проверка\ не пройдена], label-side: right),
    tr(<proposed>, <rejected>, [пользователь], label-side: right),
    tr(<proposed>, <expired>, [10 мин или\ изменение объекта], label-side: left, label-pos: 0.6),
  )) + v(1mm) + note[
    Проверяющие по этапам: модель только предлагает вызов функции из каталога OpenAPI; ИИ-шлюз проверяет схему аргументов, видимость объектов, перевод относительных дат в абсолютные, лимит действий и выполняет предпроверку без изменения данных; пользователь подтверждает карточку с неизменяемыми параметрами; доменный API при выполнении проверяет всё заново в обычной транзакции. Идентификатор действия -- ключ идемпотентности. Недостающие обязательные параметры не угадываются: до карточки ассистент задаёт уточняющий вопрос с вариантами (не более 3 раз).
  ] + st-legend,
) <fig-st-ai>

#figure(
  kind: image,
  caption: [Диаграмма состояний подтверждения принадлежности к общежитию или факультету],
  sd(spacing: (16mm, 16mm), (
    start((0, 0), <s0>),
    st((1, 0), [«не указано»], <none>),
    st((2.5, 0), [«заявлено»], <claimed>),
    st((4, 0), [«подтверждено»], <confirmed>),
    st((3.4, 1.4), [«истекло»], <expired>),
    st((4.6, 1.4), [«отозвано»], <revoked>),
    node(enclose: (<confirmed>, <expired>, <revoked>), stroke: dashed, fill: none, inset: 6pt, snap: false, name: <set>),
    tr(<s0>, <none>),
    tr(<none>, <claimed>, bend: 15deg, [пользователь\ указал значение], label-side: left),
    tr(<claimed>, <none>, bend: 15deg, [значение\ удалено], label-side: left),
    tr(<claimed>, <confirmed>, [официальный список;\ староста очно;\ администратор], label-side: left),
    tr(<none>, <confirmed>, bend: 40deg, [адрес почты есть в официальном списке -- значение подставляется и подтверждается], label-side: left),
    tr(<confirmed>, <expired>, bend: -12deg, [срок], label-side: right),
    tr(<expired>, <confirmed>, bend: -12deg),
    tr(<confirmed>, <revoked>, bend: 12deg, [староста или\ администратор], label-side: left),
    tr(<revoked>, <confirmed>, bend: 12deg),
    tr(<set>, <claimed>, bend: 25deg, [смена значения из любого\ состояния в рамке], label-side: left),
  )) + v(1mm) + note[
    Состояние ведётся отдельно для общежития и для факультета. Подтверждение общежития истекает в конце окна ежегодного подтверждения статуса. Из «истекло» в «подтверждено» -- повторное подтверждение любым каналом, из «отозвано» -- по итогам апелляции. Закрытое содержимое области (лента и объявления, опросы, ресурсы, разделы форума) доступно только в состоянии «подтверждено»; старостой назначается только пользователь с подтверждённой принадлежностью к области.
  ] + st-legend,
) <fig-st-affiliation>

#figure(
  kind: image,
  caption: [Диаграмма состояний публикации и комментария],
  sd((
    start((0, 0), <s0>),
    st((1, 0), [«опубликовано»], <published>),
    st((3, 0), [«скрыто»\ (источник скрытия)], <hidden>),
    st((2, 1.3), [«удалено»\ хранится скрыто 30 дней], <deleted>, final: true),
    tr(<s0>, <published>, [публикация], label-side: left),
    tr(<published>, <hidden>, bend: 15deg, [редактор страницы (только комментарии),\ староста, автоскрытие, модератор], label-side: left),
    tr(<hidden>, <published>, bend: 15deg, [восстановлено: модератор,\ апелляция], label-side: left),
    tr(<published>, <deleted>, [автор, редактор страницы\ (публикации страницы), модератор], label-side: right),
    tr(<hidden>, <deleted>, [модератор; редактор --\ скрытые им комментарии], label-side: left),
  )) + v(1mm) + note[
    Публикация -- тема форума, пост страницы, опрос или информационное объявление; комментарий проходит те же состояния. Признаки, а не состояния: «изменено» (прежние версии хранятся скрыто 30 дней), «закреплено», «закрыто», «вопрос решён» (только у темы форума), «заморожено» (у клуба). Скрытие модерацией попадает в очередь, автор видит причину и может подать одну апелляцию. Премодерации нет.
  ] + st-legend,
) <fig-st-publication>

= ПРИЛОЖЕНИЕ 2. ТЕХНОЛОГИЧЕСКИЙ СТЕК

#let layer(title, fill, ..items) = grid.cell(
  stroke: 0.6pt,
  inset: 6pt,
  fill: fill,
  {
    set text(size: 9pt)
    set par(justify: false, leading: 0.5em)
    align(center, strong(title))
    v(1mm)
    let cells = items.pos().map(it => box(
      stroke: 0.4pt,
      fill: white,
      radius: 2pt,
      inset: 4pt,
      width: 100%,
      align(center, it),
    ))
    grid(columns: (1fr,) * calc.min(cells.len(), 4), gutter: 3pt, ..cells)
  },
)

#figure(
  kind: image,
  caption: [Технологический стек],
  grid(
    columns: 1fr,
    row-gutter: 3pt,
    layer([Клиенты для студентов: Android, веб, Telegram Mini App, десктоп], c-client,
      [Flutter, Dart 3], [Riverpod\ (состояние)], [Drift / SQLite\ (офлайн)], [`go_router`\ (навигация)],
      [FCM, Web Push], [Сканер QR], [Клиент Centrifugo], [i18n RU / EN]),
    layer([Веб-панель администратора], c-client,
      [TypeScript], [React], [react-admin], [TOTP (2FA)]),
    layer([Серверная часть (модульный монолит, Python)], c-server,
      [FastAPI\ REST + OpenAPI], [Pydantic 2], [SQLAlchemy 2,\ Alembic], [import-linter],
      [Taskiq\ (воркер, планировщик)], [Pydantic AI\ (ИИ-шлюз)], [Centrifugo\ (реальное время)], [JWT, TOTP,\ лимиты частоты]),
    layer([Данные], c-data,
      [PostgreSQL 18\ + pgvector, FTS], [Redis], [S3-совместимое\ хранилище (RustFS)], [WAL-G → внешнее\ хранилище копий]),
    layer([Внешние сервисы], c-ext,
      [Почтовый сервис], [Firebase Cloud\ Messaging], [Telegram Bot API,\ Mini Apps], [Провайдер языковой\ модели]),
    layer([Инфраструктура и мониторинг], c-ext,
      [Docker Compose,\ VPS в РФ], [Caddy (TLS)], [GitHub Actions\ (CI/CD)], [Sentry SDK, GlitchTip,\ Prometheus, Grafana]),
    layer([Тестирование], c-ai,
      [pytest, testcontainers,\ time-machine], [Schemathesis], [Flutter test,\ `integration_test`], [Playwright, Locust]),
  ),
)

= ПРИЛОЖЕНИЕ 3. ГЛОССАРИЙ

#figure(
  caption: [Термины и определения],
  {
    set text(size: 10pt)
    set par(justify: false, leading: 0.55em)
    table(
      columns: (4.2cm, 1fr),
      align: (left + horizon, left + horizon),
      table.header([*Термин*], [*Определение*]),
      [Кампус (город-кампус)], [Верхний уровень видимости внутри вуза: город, в котором учится пользователь; «весь кампус» означает «мой город».],
      [Объявление], [Публикация автора в одном из сценариев (вещь, навык, помощь, мероприятие, закупка, поездка, находка) с областью видимости, аудиторией, сроком жизни и, при необходимости, лимитом мест.],
      [Информационное объявление], [Закреплённая в ленте публикация старосты или администрации без взаимодействий (например, «отключение воды»); имеет срок закрепления.],
      [Взаимодействие], [Участие конкретного пользователя в объявлении: бронь, отклик, запись или доля в закупке. Имеет общий статус («заявка», «принято», «завершено», «отменено», «не состоялось»; не принятая заявка -- «отклонено») и этапы сценария; к нему относятся подтверждение встречи, отзывы, хронология и баллы.],
      [Заявка], [Начальный статус взаимодействия до принятия автором; запись на мероприятие, в закупку и поездку принимается сразу, минуя этот статус.],
      [Выбор автора], [Способ распределения при нескольких желающих (вещи, обмен, помощь, навык, находка): взаимодействие принимает или выбирает автор объявления; остальные ждут в очереди или в резерве либо отклоняются.],
      [Первым пришёл -- первым принят], [Способ распределения при нескольких желающих (мероприятие, поездка, закупка, слот ресурса): запись принимается сразу, пока есть места или единицы, дальше -- очередь.],
      [Подтверждение встречи], [Завершение очного взаимодействия или его этапа: любой из двух участников показывает QR-код, второй сканирует его (или вводит 6-значный код) и подтверждает показанное действие. Только подтверждённое взаимодействие даёт право на отзыв.],
      [QR-код подтверждения], [Одноразовый код, подписанный ключом Ed25519 устройства показывающего участника и содержащий идентификатор взаимодействия, идентификатор участника, подтверждаемое действие (завершение, выдача или возврат «одолжу»), время и одноразовое число; онлайн действителен 30 секунд, офлайн принимается сервером в течение 24 часов.],
      [Взаимодействие «без встречи»], [Онлайн-занятие или помощь, завершённые взаимным подтверждением обоих участников в приложении; учитываются в рейтинге с меньшим весом.],
      [Назначенная встреча], [Время и место встречи участников взаимодействия в статусе «принято»; в закупке -- время и место выдачи, общие для всех долей; от неё отсчитываются напоминание и окно отметки неявки.],
      [Неявка], [Отметка «не состоялось», поставленная участником, если встреча не подтверждена в течение суток после назначенного времени встречи; может быть оспорена.],
      [Репутация], [Совокупность рейтинга (сглаженного среднего оценок), числа завершённых взаимодействий, неявок, отмен после принятия, поздних отмен и счётчиков тегов отзывов.],
      [Поздняя отмена], [Отмена участником принятого взаимодействия незадолго до встречи, мероприятия или поездки либо выход из закупки после фиксации состава; учитывается счётчиком в профиле, на рейтинг не влияет.],
      [Спор], [Обращение участника к модератору по неявке, отметке «не возвращено», оплате в закупке или сумме баллов; решение модератора записывается в хронологию и может быть обжаловано один раз.],
      [Правила сообщества], [Опубликованный в сервисе документ с версиями, который пользователь принимает при регистрации; содержит перечень запрещённого, по пунктам которого подаются жалобы.],
      [Чёрный список], [Список пользователей, которым запрещено писать владельцу списка, откликаться на его объявления и видеть его личную страницу; объявления сторон взаимно скрываются.],
      [Порог доверия], [Необязательный фильтр в объявлении («не меньше N завершённых взаимодействий», «без неоспоренных неявок»), проверяемый при принятии заявки или сервером при записи.],
      [Очередь (лист ожидания)], [Упорядоченный по времени постановки список желающих на занятое место, вещь или единицы закупки; освободившееся место молча не занимается, а предлагается первому в очереди с таймером подтверждения, при отказе или без ответа -- следующему; менее чем за 1 час до начала мероприятия, поездки или слота место открывается для всех.],
      [Слот], [Интервал времени фиксированной длины, на который бронируется общий ресурс (стиральная машина, переговорная).],
      [Поездка (попутчики)], [Объявление о совместной поездке с лимитом мест, временем и местом отправления; работает по механике мероприятия.],
      [Фудшеринг], [Объявление «отдам» в категории «Еда» с коротким сроком актуальности.],
      [Клуб], [Страница сообщества, созданная студентом, с владельцем и соредакторами (не более 10). Клуб без владельца переходит к соредактору, назначенному раньше всех, а если соредакторов нет -- замораживается до передачи владения администратором.],
      [Публикация], [Тема форума, пост страницы (сообщества или личной), опрос или информационное объявление; состояния -- «опубликовано», «скрыто», «удалено», остальное (изменено, закреплено, закрыто, вопрос решён) -- признаки.],
      [Редактор страницы], [Владелец или соредактор клуба, староста или администратор для страницы общежития или факультета, владелец личной страницы: публикует от имени страницы и курирует комментарии под её публикациями; курирование не является мерой модерации.],
      [Тайм-банк (баллы благодарности)], [Учёт баллов за помощь и занятия: один час -- один балл; при выборе исполнителя баллы резервируются, при завершении переводятся; доступный баланс не ниже −3.],
      [Студент, сотрудник, выпускник, бывший сотрудник], [Типы аккаунта, определяемые способом подтверждения (домен почты, ежегодное подтверждение), а не выбором пользователя; выпускник и бывший сотрудник имеют одинаковые ограниченные права.],
      [Резервный адрес почты], [Личный адрес, привязанный к аккаунту только для входа и уведомлений о безопасности; тип аккаунта и права не определяет.],
      [Староста], [Студент с подтверждённой принадлежностью к общежитию или факультету, назначенный администратором для этой области: публикует закреплённые объявления, ведёт ресурсы и страницы своей области, очно подтверждает принадлежность к ней, временно скрывает нарушения.],
      [Область (роли, видимости)], [Общежитие, факультет или город-кампус, в пределах которых действует роль или виден контент; «своя область» общежития или факультета -- область подтверждённой принадлежности пользователя.],
      [Подтверждение принадлежности], [Проверка того, что пользователь живёт в заявленном общежитии или учится на заявленном факультете: по официальному списку, очно у старосты области или у администратора; состояния «не указано», «заявлено», «подтверждено», «истекло», «отозвано».],
      [Аудитория объявления], [«только студенты» (по умолчанию) или «всё сообщество» (включая сотрудников).],
      [Взвешенное автоскрытие], [Автоматическое скрытие контента до решения модератора, когда сумма весов жалоб достигает порога; вес жалобщика зависит от точности его прошлых жалоб.],
      [Апелляция], [Однократное обжалование блокировки, скрытия или решения спора; рассматривается другим модератором или администратором.],
      [Хронология взаимодействия], [Неизменяемый журнал всех действий по взаимодействию с указанием автора, времени и пометок «через ассистента», «офлайн-QR».],
      [ИИ-ассистент], [Чат-ассистент, выполняющий поиск и действия в сервисе по запросу на естественном языке в правах пользователя; изменяющие действия выполняются только после подтверждения пользователем, недостающие обязательные параметры не угадываются, а уточняются вопросом с вариантами.],
      [Карточка подтверждения], [Элемент ответа ИИ-ассистента с предлагаемым действием, объектом, всеми параметрами (включая подставленные по умолчанию), последствиями и кнопками «Подтвердить», «Изменить», «Отменить»; параметры неизменяемы, карточка действует ограниченное время и подтверждается только кнопкой.],
      [Справочник по кампусу], [ИИ-функция, отвечающая на вопросы только на основе загруженных правил и решённых тем форума со ссылками на источники.],
    )
  },
) <tab-glossary>

= ПРИЛОЖЕНИЕ 4. ПАРАМЕТРЫ ПО УМОЛЧАНИЮ И НАБОР БЕЙДЖЕЙ

#h(2em) Значения параметров, используемые в п. 5.1.1, если они не указаны в тексте. Значения по умолчанию задаются конфигурацией; границы месяца UTC и порог показа числового рейтинга фиксированы. Проверка в ПМИ выполняется на значениях по умолчанию.

#figure(
  caption: [Параметры по умолчанию],
  {
    set text(size: 10pt)
    set par(justify: false, leading: 0.6em)
    table(
      columns: (3cm, 1fr, 4.8cm),
      align: (left + horizon, left + horizon, left + horizon),
      table.header([*Модуль*], [*Параметр*], [*Значение*]),
      table.cell(rowspan: 9)[Аутентификация и профиль],
      [Срок действия кода входа; попыток ввода], [10 мин; 5],
      [Срок подтверждения общежития], [до конца следующего окна ежегодного подтверждения статуса (31 октября)],
      [Срок действия личного кода подтверждения принадлежности], [30 с],
      [Размер файла официального списка принадлежности (CSV)], [не более 5 МБ],
      [Запросов кода на адрес], [3 в 15 мин, 10 в сутки],
      [Сессия модератора и администратора в веб-панели], [12 ч, без активности -- 30 мин],
      [Резервных кодов второго фактора], [10],
      [Попыток ввода кода второго фактора (TOTP или резервного)], [5, затем блокировка ввода на 15 мин],
      [Смена имени], [не чаще 1 раза в 90 дней],
      table.cell(rowspan: 11)[Объявления и взаимодействия],
      [Срок жизни объявления], [30 дней],
      [Срок ответа автора на заявку (вещи, занятия по навыку)], [24 ч, затем заявка отклоняется],
      [Бронь вещи до назначения встречи], [48 ч],
      [Напоминание о сроке возврата «одолжу»; о встрече и мероприятии], [за 24 ч; за 24 ч и за 1 ч],
      [Таймер предложения места (единиц закупки) из очереди], [2 ч (не позднее 1 ч до начала мероприятия, поездки или слота)],
      [Место по очереди не предлагается, а открывается для всех], [менее 1 ч до начала],
      [Срок актуальности еды (фудшеринг)], [24 ч, автор может сократить; бронь -- не дольше срока актуальности],
      [Срок открытия спора об оплате без подтверждения], [через 24 ч после отметки],
      [Выход из закупки после изменения фактической цены без учёта поздней отмены], [в течение 24 ч после уведомления],
      [Порог поздней отмены], [менее 24 ч до встречи, начала мероприятия или поездки],
      [Отметка «не возвращено» («одолжу»)], [не ранее 3 дней после срока возврата],
      table.cell(rowspan: 12)[Подтверждение и репутация],
      [Максимальный возраст онлайн-QR (TTL); окно приёма офлайн-QR], [30 с; 24 ч],
      [Допустимый интервал $Delta$ для онлайн-QR], [от $-10$ с до $+30$ с включительно],
      [Допуск расхождения часов для онлайн-QR], [10 с],
      [Окно самоотметки: мероприятие; поездка], [от 30 мин до начала до окончания; ±30 мин от времени отправления],
      [Неявка на мероприятие или поездку; отметка «мероприятие не состоялось»], [через 24 ч после окончания (поездки -- после отправления); в течение 7 дней, порог -- треть записавшихся],
      [Срок действия 6-значного кода; попыток ввода], [30 с; 5],
      [Окно отметки неявки; автоперевод в «не состоялось»], [с 24 ч после встречи; через 7 дней],
      [Окно отзыва и раскрытие взаимных отзывов], [14 дней],
      [Рейтинг: константа $C$; вес QR и мероприятия; вес «без встречи»], [5; 1; 0,5],
      [Рейтинг: лимит одной неупорядоченной пары], [первые 3 завершённых взаимодействия за календарный месяц UTC],
      [Рейтинг: период действия лимита], [с 00:00 первого числа UTC включительно до 00:00 первого числа следующего месяца],
      [Рейтинг: порог числового значения], [с 4-й допустимой полученной оценки; при 0–3 -- «Мало оценок»],
      table.cell(rowspan: 2)[Баллы],
      [Стартовый баланс; нижняя граница доступного баланса], [3; −3],
      [Лимит «без встречи» в месяц: на пару; на пользователя], [2 балла; 6 баллов],
      table.cell(rowspan: 2)[Уведомления],
      [Окно группировки однотипных событий], [5 мин],
      [Тихие часы], [23:00--08:00, настраиваются пользователем],
      table.cell(rowspan: 5)[Модерация],
      [Начальный вес жалобщика; диапазон], [1,0; от 0 до 2],
      [Вес жалобщика], [$2 dot (a + 1) / (n + 2)$, где $n$ -- рассмотренные жалобы, $a$ -- подтверждённые; 0 после 3 ложных жалоб подряд],
      [Порог автоскрытия (сумма весов)], [3,0],
      [Срок открытия спора], [7 дней после спорного события],
      [Целевое время рассмотрения], [автоскрытое и споры -- 24 ч; жалобы и апелляции -- 72 ч],
      table.cell(rowspan: 6)[ИИ],
      [Квота пользователя], [30 запросов и 50 тыс. токенов в сутки],
      [Срок действия карточки подтверждения], [10 мин],
      [Уточняющих вопросов на один запрос], [не более 3],
      [Квота сервиса], [10 млн токенов в месяц, из них 2 млн -- резерв на эмбеддинги; уведомление при 80 %],
      [Изменяющих действий за один запрос], [не более 3],
      [Таймаут получения вектора запроса в поиске], [300 мс],
      table.cell(rowspan: 6)[Лимиты частоты (на пользователя)],
      [Публикация объявлений], [10 в сутки],
      [Отклики, брони, записи], [30 в час],
      [Сообщения], [60 в минуту],
      [Комментарии и ответы на форуме], [10 в минуту],
      [Жалобы], [20 в сутки],
      [Запросы API с одного IP без входа], [60 в минуту],
      table.cell(rowspan: 3)[Содержимое],
      [Заголовок; описание объявления], [до 100; до 5 000 символов],
      [Фото в объявлении; в сообщении], [до 10; до 10],
      [Текст сообщения; комментария], [до 4 000; до 2 000 символов],
      table.cell(rowspan: 4)[Структура вуза и сообщества],
      [Окно ежегодного подтверждения статуса], [1 сентября -- 31 октября],
      [Отправка дайджеста], [понедельник, 10:00 по времени города],
      [Клуб помечается неактивным], [после 6 месяцев без публикаций],
      [Соредакторов клуба], [не более 10],
      table.cell(rowspan: 3)[Данные и безопасность],
      [Хранение удалённых и прежних версий сообщений, публикаций и комментариев], [30 дней],
      [Срок доступности архива выгрузки данных], [7 дней],
      [Свежесть данных запуска Telegram Mini App], [не старше 24 ч],
    )
  },
) <tab-params>

#h(2em) *Примеры расчёта рейтинга (п. 5.1.1, модуль 5).* Используются параметры по умолчанию. Все взаимодействия завершены по QR, кроме явно указанного «без встречи». Других оценок в сервисе нет.

+ *Граница месяца.* А и Б завершили в октябре два взаимодействия с опубликованными оценками 4 от А для Б. Третье завершилось 31 октября в 23:59 UTC, четвёртое -- в 23:59:30 UTC, пятое -- 1 ноября в 00:00 UTC. Оценка 1 для Б из четвёртого взаимодействия опубликована, но за пределами октябрьского лимита. Оценка 4 для Б из пятого взаимодействия «без встречи» входит в ноябрьский лимит с весом 0,5. Пока отзывы из третьего взаимодействия не раскрыты, у Б 3 допустимые оценки и метка «Мало оценок», $m = 4$.
+ *Два отзыва и позднее раскрытие.* В ноябре раскрылись отзывы за третье, октябрьское, взаимодействие: А поставил Б оценку 5, Б поставил А оценку 2. Оба отзыва используют то же одно место в октябрьском лимите. У А одна допустимая оценка и метка «Мало оценок», у Б четыре оценки и числовой рейтинг. $m = (4 + 4 + 4 + 5 + 2) / 5 = 3.8$; $R$ пользователя Б равен $(5 dot 3.8 + 4 + 4 + 0.5 dot 4 + 5) / (5 + 3.5) = 4$.
+ *Скрытие отзыва.* Если модератор скрывает оценку 5, она больше не учитывается в рейтинге, общем среднем и счётчиках тегов. Оценка 2 для А остаётся допустимой, октябрьская оценка 1 для Б по-прежнему за пределами лимита. $m = (4 + 4 + 4 + 2) / 4 = 3.5$, у Б снова 3 допустимые оценки и метка «Мало оценок».

#h(2em) Бейджи модуля 17 выдаются фоновой задачей один раз и только за завершённые взаимодействия; взаимодействия «без встречи» учитываются с теми же месячными лимитами пары, что и в рейтинге. Пороги задаются конфигурацией.

#figure(
  caption: [Набор бейджей],
  {
    set text(size: 10pt)
    set par(justify: false, leading: 0.6em)
    table(
      columns: (4cm, 1fr),
      align: (left + horizon, left + horizon),
      table.header([*Бейдж*], [*Условие выдачи*]),
      [Первый шаг], [Первое завершённое взаимодействие в любом сценарии],
      [Щедрая рука], [5 завершённых передач вещей «отдам» в роли автора],
      [Наставник], [10 проведённых занятий по навыку],
      [Вечный студент], [5 посещённых занятий по навыку],
      [Выручил], [10 выполненных запросов о помощи в роли исполнителя],
      [Организатор], [3 проведённых мероприятия, на каждом не менее 5 отмеченных участников],
      [Закупщик], [3 завершённые закупки в роли организатора],
      [Попутчик], [5 завершённых поездок],
      [Добрая находка], [Возврат найденной вещи владельцу],
      [Надёжный], [20 завершённых взаимодействий без неоспоренных неявок],
    )
  },
) <tab-badges>
