# Нагрузочный стенд v0.2.0

Для повторов #110 используйте четыре отдельных процесса API и равномерную
балансировку HTTP без повторов. В [прогоне с одним процессом][one] API
занимал одно ядро и исчерпал пул на прогреве. В [повторе с четырьмя][four]
за прогрев, основное окно, пик и повторы ошибок исчерпания пула не было.
В обоих случаях в код уже входило [исправление кеширования SQL][cache].

На процесс оставлены штатные 10 соединений и до 10 дополнительных.
Максимум для четырёх API равен 80 при 100 подключениях PostgreSQL на этом
стенде. Учитывайте также резерв PostgreSQL, worker, scheduler и мониторинг.
Эта конфигурация проверена на отдельном стенде с синтетическими данными.
Ресурсы пилотного VPS и обычный запуск с одним API требуют отдельных замеров.

## Повтор

Подготовьте выделенный стенд и отдельный генератор по
[инструкции Locust](../load/README.md). Нужны Docker Compose 2.24.4+
для `!override`, чистый checkout одного SHA, приватный `infra/.env`
с новым проектом, пустой БД `campus_test_load` и отключённой отправкой
наружу. Используйте собранный из этого SHA образ. Из `infra/` на стенде
задайте настройки для **всех** команд протокола, включая сбор статистики.

```sh
export COMPOSE_PROJECT_NAME="campus-release-110-$(date -u +%Y%m%d%H%M%S)"
export COMPOSE_FILE=compose.yaml:compose.metrics.yaml:load/compose.smoke.yaml:release/compose.replicas.yaml.example
docker compose config --quiet
docker compose up -d --wait caddy worker scheduler
for index in 1 2 3 4; do
  docker compose port --index "$index" api 8000
  docker compose port --index "$index" api 9001
done
```

Файл `compose.smoke.yaml` открывает на loopback порт Centrifugo. Последний
файл заменяет фиксированные порты API и метрик динамическими портами на
loopback и задаёт четыре реплики. После пересоздания контейнеров заново
получите номера портов. Не добавляйте флаг `--smoke` к командам нагрузки.

1. Через приватную сеть или SSH перенаправьте четыре порта HTTP на
   `127.0.0.1:18101`…`18104` генератора, четыре порта метрик на
   `127.0.0.1:19011`…`19014`, WebSocket на `18001`. Пробросьте также
   метрики worker и scheduler на `19002` и `19003`.
2. Направьте Locust на локальный HAProxy. Пример для HAProxy 2.6 приведён
   ниже. Задайте `LOAD_API_URL=http://127.0.0.1:18000` и
   `LOAD_WEBSOCKET_URL=ws://127.0.0.1:18001/connection/websocket`.
3. Укажите все четыре адреса в `campus-api` у Prometheus. Перечислите
   соответствующие полные URL метрик через пробел в `LOAD_API_METRICS_URLS`.
   Проверьте доступность каждого источника перед подготовкой сессий.
4. Продолжите [команды протокола](../load/README.md#команды) с генерации
   синтетических данных. Сохраните исходные метрики, журналы счётчиков
   ошибок всех реплик, хеши образов, коды выхода и отчёт. Проверяйте
   `report.py` даже при сбое генератора или сверки БД.

```haproxy
global
  maxconn 18000
  nbthread 2
defaults
  mode http
  timeout connect 3s
  timeout client 45s
  timeout server 45s
  retries 0
frontend load
  bind 127.0.0.1:18000
  default_backend replicas
backend replicas
  balance roundrobin
  http-reuse safe
  server api1 127.0.0.1:18101
  server api2 127.0.0.1:18102
  server api3 127.0.0.1:18103
  server api4 127.0.0.1:18104
```

## Результат 12 декабря 2026, UTC

Проверен сервер из `30c8044d` на WSL2. Генератор работал в отдельной
Debian KVM на том же компьютере с раздельным назначением CPU.
Порты HTTP были доступны гостю через приватную сеть QEMU.
В основном окне за 300 с прошли все 29 700 запросов, 1 500 подписок
оставались открыты. Верхние границы серверного p95 составили 75–100 мс
для чтения и 100–150 мс для записи. Все шесть дедлайнов обработаны.

**Общий результат отрицательный.** За 3 с ответ получили 44 участника
из 500, всего исходных HTTP-ответов было 119. В БД занято 100 мест из 100.
За окно доставлено 658 из 675 сообщений чата. Открыты [пик и повторы
#834][burst], [доставка #835][chat] и [качество измерений #836][metrics].
В [протоколе #110][report] разделены результаты этих проверок и #681.

[one]: https://github.com/Roman-Andr/campus-platform/issues/681#issuecomment-7661949884
[four]: https://github.com/Roman-Andr/campus-platform/issues/681#issuecomment-7662175285
[cache]: https://github.com/Roman-Andr/campus-platform/pull/683
[burst]: https://github.com/Roman-Andr/campus-platform/issues/834
[chat]: https://github.com/Roman-Andr/campus-platform/issues/835
[metrics]: https://github.com/Roman-Andr/campus-platform/issues/836
[report]: https://github.com/Roman-Andr/campus-platform/issues/110#issuecomment-7662183795
