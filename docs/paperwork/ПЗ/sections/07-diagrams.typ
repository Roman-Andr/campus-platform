#import "../../diagrams.typ": *

#set heading(numbering: none)
= ПРИЛОЖЕНИЕ 3. СХЕМЫ БАЗЫ ДАННЫХ И ПОСЛЕДОВАТЕЛЬНОСТИ ПОДТВЕРЖДЕНИЯ ВСТРЕЧИ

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
