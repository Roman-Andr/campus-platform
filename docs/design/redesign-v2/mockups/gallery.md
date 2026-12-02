# Галерея экранов и состояний

Откройте лист для просмотра в натуральном размере. Под основным экраном
и справа от него показаны состояния. Исходные правила доступа,
состав компонентов и маршруты приведены в [реестре](../screens.md).

## Семейства реестра

| ID | Макет | Состояния на листе | Задача |
| --- | --- | --- | --- |
| A01 | [Вход в Кампус](plates/a01.webp) | Недопустимый домен · Лимит запросов · Нет сети · Сервер недоступен | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| A02 | [Код из письма](plates/a02.webp) | Неверный код · Просроченный код · Лимит попыток · Незарегистрированный запрос · После закрытия клавиатуры | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| A03 | [Имя и фамилия](plates/a03.webp) | Пробелы и длинное имя · Сессия входа потеряна · Ошибка отправки | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| A04 | [Ваш кампус](plates/a04.webp) | Справочники загружаются · Смена города · Справочник изменился · Конфликт · Ошибки полей | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| A05 | [Фото профиля](plates/a05.webp) | Доступ запрещён · Обработка · Ошибка загрузки · Размер файла | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| A06 | [Ваши навыки](plates/a06.webp) | Пустой справочник · Запрос без результатов · Длинные теги | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| A07 | [Документы и согласия](plates/a07.webp) | Документ не загрузился · Новая версия во время чтения · Отзыв optional · Отправка | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| A08 | [Обновите Кампус](plates/a08.webp) | Ссылка не открылась · Версия не изменилась · Нет сети | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| H01 | [Кампус](plates/h01.webp) | Первый пустой кампус · Первая загрузка · Кэш и обновление · Часть данных недоступна · Аудитория недоступна | [#385](https://github.com/Roman-Andr/campus-platform/issues/385) |
| H02 | [Поиск](plates/h02.webp) | Устаревший ответ · Ничего не найдено · Ошибка следующей страницы · Тип или область недоступны | [#385](https://github.com/Roman-Andr/campus-platform/issues/385) |
| H03 | [Избранное](plates/h03.webp) | Нет сохранённого · Запись скрыта или исчезла · Сохранение отменено · Офлайн-кэш | [#385](https://github.com/Roman-Andr/campus-platform/issues/385) |
| H04 | [Что хотите разместить?](plates/h04.webp) | Ограничение роли · Клавиатурный фокус · Возврат | [#384](https://github.com/Roman-Andr/campus-platform/issues/384) |
| L01 | [Настольная лампа](plates/l01.webp) | Заявитель · Принятый участник · Автор · Просрочено · Скрыто · Отменено · Последнее место занято · Без фотографии · Устаревшая версия | [#397](https://github.com/Roman-Andr/campus-platform/issues/397) |
| E01 | [Новая вещь](plates/e01.webp) | Фото обрабатывается · Ошибка фото · Конфликт правки · Аудитория недоступна · Валидация · Черновик офлайн | [#394](https://github.com/Roman-Andr/campus-platform/issues/394) |
| E02 | [Новый навык](plates/e02.webp) | Тегов нет · Несовместимые значения · Длинное описание · Повторное нажатие | [#395](https://github.com/Roman-Andr/campus-platform/issues/395) |
| E03 | [Просьба о помощи](plates/e03.webp) | Срок прошёл · Серверная ошибка · Справочник не загрузился · Клавиатура | [#395](https://github.com/Roman-Andr/campus-platform/issues/395) |
| E04 | [Новое событие](plates/e04.webp) | Неверный диапазон · Ёмкость · Ограничение роли · Время и зона · Ошибка сохранения | [#396](https://github.com/Roman-Andr/campus-platform/issues/396) |
| E05 | [Изменить событие](plates/e05.webp) | Ёмкость ниже регистрации · Конфликт версии · Отмена события · Сбой сохранения | [#396](https://github.com/Roman-Andr/campus-platform/issues/396) |
| E06 | [Новая закупка](plates/e06.webp) | Цена или срок · Неясная единица · Повторное нажатие | [#396](https://github.com/Roman-Andr/campus-platform/issues/396) |
| E07 | [Новая публикация](plates/e07.webp) | Вне области · Срок закрепления · Роль отозвана | [#396](https://github.com/Roman-Andr/campus-platform/issues/396) |
| M01 | [Мои дела](plates/m01.webp) | Нет дел · Частичный сбой · Сохранённые данные · Истекающее предложение · Неизвестный статус | [#400](https://github.com/Roman-Andr/campus-platform/issues/400) |
| M02 | [Дело · Настольная лампа](plates/m02.webp) | Меняющееся состояние · Ожидаем другую сторону · Отменено · Спор открыт · Событие устарело | [#400](https://github.com/Roman-Andr/campus-platform/issues/400) |
| M03 | [Место и время](plates/m03.webp) | Предложение другой стороны · Устаревшая версия · Дата недоступна · Встреча отменена | [#401](https://github.com/Roman-Andr/campus-platform/issues/401) |
| M04 | [Предложить занятие](plates/m04.webp) | Срок слота истёк · Повторное занятие · Контрпредложение · Онлайн | [#401](https://github.com/Roman-Andr/campus-platform/issues/401) |
| M05 | [Завершение без встречи](plates/m05.webp) | Ответ другой стороны · Уже подтверждено · Отмена · Повтор после сбоя | [#401](https://github.com/Roman-Andr/campus-platform/issues/401) |
| M06 | [Неявка на встречу](plates/m06.webp) | Слишком рано · Вопрос решён · Противоречивые отметки · Отправка | [#401](https://github.com/Roman-Andr/campus-platform/issues/401) |
| M07 | [Предложение места](plates/m07.webp) | Срок истёк · Принято · Место отменено · Нет сети · Повтор ответа | [#400](https://github.com/Roman-Andr/campus-platform/issues/400) |
| M08 | [Посещение события](plates/m08.webp) | Без регистрации · Участник выбыл · Событие перенесено или отменено · Кэш · Нет прав на список | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| M09 | [Неявка на событие](plates/m09.webp) | До допустимого срока · Посещение подтверждено · Изменённая регистрация | [#401](https://github.com/Roman-Andr/campus-platform/issues/401) |
| Q01 | [Код передачи](plates/q01.webp) | Нет ключа · Срок истёк · Готов к офлайн · Этап отменён или закрыт · Другой этап займа | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| Q02 | [Сканирование кода](plates/q02.webp) | Камера запрещена или недоступна · Чужой, старый или повторный код · Локально сохранено · Сервер отклонил | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| C01 | [Чаты](plates/c01.webp) | Список пуст · Сохранённый список · Переподключение · Доступ отозван | [#390](https://github.com/Roman-Andr/campus-platform/issues/390) |
| C02 | [Поиск в чатах](plates/c02.webp) | Нет совпадений · Сообщение удалено · Диалог недоступен · Предыдущий запрос | [#390](https://github.com/Roman-Andr/campus-platform/issues/390) |
| C03 | [Анна Морозова](plates/c03.webp) | В очереди · Ошибка отправки · Прочитано · Изменение и удаление · Фото обрабатывается · Доступ к переписке ограничен · Подгрузка истории · Якорь поиска | [#391](https://github.com/Roman-Andr/campus-platform/issues/391) |
| P01 | [Мой профиль](plates/p01.webp) | Профиль без фото, навыков или отзывов · Ограничение учётной записи · Поле удалено · Ошибка загрузки | [#388](https://github.com/Roman-Andr/campus-platform/issues/388) |
| P02 | [Мои навыки](plates/p02.webp) | Нет результатов · Длинный тег · Лимит · Ошибка сохранения | [#388](https://github.com/Roman-Andr/campus-platform/issues/388) |
| P03 | [Адреса почты](plates/p03.webp) | Лимит кодов · Адрес занят · Последний обязательный адрес · Подтверждение истекло | [#389](https://github.com/Roman-Andr/campus-platform/issues/389) |
| P04 | [Кто может писать](plates/p04.webp) | Сохранение · Политика обновилась · Ошибка · Роль изменилась | [#389](https://github.com/Roman-Andr/campus-platform/issues/389) |
| P05 | [Заблокированные](plates/p05.webp) | Список пуст · Частичная загрузка · Уже разблокирован · Ошибка | [#389](https://github.com/Roman-Andr/campus-platform/issues/389) |
| P06 | [Устройства и сессии](plates/p06.webp) | Текущий сеанс · Истёкший сеанс · Ошибка запроса · Удалённое завершение | [#389](https://github.com/Roman-Andr/campus-platform/issues/389) |
| P07 | [Настройки](plates/p07.webp) | Старое значение · Запись настройки · Как в системе · Без сессии | [#389](https://github.com/Roman-Andr/campus-platform/issues/389) |
| N01 | [Уведомления](plates/n01.webp) | Срок предложения истёк · Цель удалена · Ошибка · Следующая страница · Ссылка без сессии | [#392](https://github.com/Roman-Andr/campus-platform/issues/392) |
| R01 | [Отзыв о передаче](plates/r01.webp) | Ожидание раскрытия · Окно закрыто · Отзыв скрыт · Загрузка · Ошибка и повтор | [#404](https://github.com/Roman-Andr/campus-platform/issues/404) |
| R02 | [Отзывы участника](plates/r02.webp) | Загрузка · Пустой список · Сбой первой страницы · Ошибка следующей страницы | [#404](https://github.com/Roman-Andr/campus-platform/issues/404) |

## Поверхности Среза 1

| ID | Макет | Состояния на листе | Задача |
| --- | --- | --- | --- |
| S73 | [Подтвердите статус](plates/s73.webp) | Статус не подтверждён · Подтверждено | [#73](https://github.com/Roman-Andr/campus-platform/issues/73) |
| S75 | [Анна Морозова](plates/s75.webp) | Поля скрыты · Сообщения закрыты | [#75](https://github.com/Roman-Andr/campus-platform/issues/75) |
| S76 | [Удаление аккаунта](plates/s76.webp) | Отсрочка · Сбой | [#76](https://github.com/Roman-Andr/campus-platform/issues/76) |
| S79 | [Копия ваших данных](plates/s79.webp) | В обработке · Доступно · Недоступно | [#79](https://github.com/Roman-Andr/campus-platform/issues/79) |
| S65 | [Условия участия](plates/s65.webp) | Автор | [#65](https://github.com/Roman-Andr/campus-platform/issues/65) |
| S225 | [Моя доля](plates/s225.webp) | Участник отметил оплату · Организатор проверил · Выдано | [#225](https://github.com/Roman-Andr/campus-platform/issues/225) |
| S265 | [Ввод кода](plates/s265.webp) | Неверный код · Истечение | [#265](https://github.com/Roman-Andr/campus-platform/issues/265) |
| S269 | [Репутация](plates/s269.webp) | Данных пока нет · Показатели недоступны | [#269](https://github.com/Roman-Andr/campus-platform/issues/269) |
| S271 | [Офлайн-подтверждение](plates/s271.webp) | Сканирование сохранено · Принято · Отклонено | [#271](https://github.com/Roman-Andr/campus-platform/issues/271) |
| S276 | [Push на устройстве](plates/s276.webp) | Запрет системы · Разрешено | [#276](https://github.com/Roman-Andr/campus-platform/issues/276) |
| S277 | [Уведомления](plates/s277.webp) | Запись не удалась · Канал отключён | [#277](https://github.com/Roman-Andr/campus-platform/issues/277) |
| S278 | [Анна Морозова](plates/s278.webp) | Переподключение · Статус недоступен | [#278](https://github.com/Roman-Andr/campus-platform/issues/278) |
| S281 | [Настольные игры](plates/s281.webp) | Выбытие | [#281](https://github.com/Roman-Andr/campus-platform/issues/281) |
| S283 | [Жалоба](plates/s283.webp) | Отправлено · Ошибка вложения | [#283](https://github.com/Roman-Andr/campus-platform/issues/283) |
| S284 | [Действие ограничено](plates/s284.webp) | Истёкшее ограничение · Доступна апелляция | [#284](https://github.com/Roman-Andr/campus-platform/issues/284) |
| S286 | [Спор о встрече](plates/s286.webp) | Решение принято · Вне доступа | [#286](https://github.com/Roman-Andr/campus-platform/issues/286) |
| S287 | [Апелляция](plates/s287.webp) | Отправлена · Исчерпана | [#287](https://github.com/Roman-Andr/campus-platform/issues/287) |

## Варианты и служебные состояния

| ID | Макет | Состояния на листе | Задача |
| --- | --- | --- | --- |
| L01-exchange | [Обменяю учебник](plates/l01-exchange.webp) | Автор | [#397](https://github.com/Roman-Andr/campus-platform/issues/397) |
| L01-loan | [Одолжу проектор](plates/l01-loan.webp) | Вещь выдана · Срок возврата прошёл | [#397](https://github.com/Roman-Andr/campus-platform/issues/397) |
| L01-skill | [Разбор задач по Python](plates/l01-skill.webp) | Автор | [#398](https://github.com/Roman-Andr/campus-platform/issues/398) |
| L01-help | [Помогите перевезти книги](plates/l01-help.webp) | Исполнитель уже выбран · Автор | [#398](https://github.com/Roman-Andr/campus-platform/issues/398) |
| L01-event | [Настольные игры](plates/l01-event.webp) | Мест нет · Записан | [#399](https://github.com/Roman-Andr/campus-platform/issues/399) |
| L01-purchase | [Пачки бумаги](plates/l01-purchase.webp) | Есть доля | [#399](https://github.com/Roman-Andr/campus-platform/issues/399) |
| L01-post | [Перенос семинара](plates/l01-post.webp) | Автор в своей области | [#399](https://github.com/Roman-Andr/campus-platform/issues/399) |
| H02-filters | [Фильтры](plates/h02-filters.webp) | Основная композиция | [#385](https://github.com/Roman-Andr/campus-platform/issues/385) |
| H04-headman | [Что хотите разместить?](plates/h04-headman.webp) | Основная композиция | [#384](https://github.com/Roman-Andr/campus-platform/issues/384) |
| E01-exchange | [Вещь для обмена](plates/e01-exchange.webp) | Основная композиция | [#394](https://github.com/Roman-Andr/campus-platform/issues/394) |
| E01-loan | [Вещь взаймы](plates/e01-loan.webp) | Основная композиция | [#394](https://github.com/Roman-Andr/campus-platform/issues/394) |
| E01-photo | [Фотографии](plates/e01-photo.webp) | Локальный файл · Сбой загрузки | [#394](https://github.com/Roman-Andr/campus-platform/issues/394) |
| E01-preview | [Предпросмотр](plates/e01-preview.webp) | Отправка · Подтверждено | [#394](https://github.com/Roman-Andr/campus-platform/issues/394) |
| E01-dirty | [Сохранить изменения?](plates/e01-dirty.webp) | Удаление | [#394](https://github.com/Roman-Andr/campus-platform/issues/394) |
| M02-request | [Заявка · Настольная лампа](plates/m02-request.webp) | Основная композиция | [#400](https://github.com/Roman-Andr/campus-platform/issues/400) |
| M02-accepted | [Бронь · Настольная лампа](plates/m02-accepted.webp) | Подтверждено | [#397](https://github.com/Roman-Andr/campus-platform/issues/397) |
| M02-meeting | [Встреча согласована](plates/m02-meeting.webp) | Основная композиция | [#401](https://github.com/Roman-Andr/campus-platform/issues/401) |
| M02-cancel | [Отменить участие?](plates/m02-cancel.webp) | Основная композиция | [#401](https://github.com/Roman-Andr/campus-platform/issues/401) |
| M02-completed | [Передача завершена](plates/m02-completed.webp) | Основная композиция | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| M08-organizer | [Отметки посещения](plates/m08-organizer.webp) | Основная композиция | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| Q01-return | [Код возврата](plates/q01-return.webp) | Основная композиция | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| Q02-return | [Сканирование возврата](plates/q02-return.webp) | Основная композиция | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| C03-reply | [Анна Морозова](plates/c03-reply.webp) | Основная композиция | [#391](https://github.com/Roman-Andr/campus-platform/issues/391) |
| C03-attachment | [Фото в сообщении](plates/c03-attachment.webp) | Ошибка | [#391](https://github.com/Roman-Andr/campus-platform/issues/391) |
| P07-appearance | [Оформление](plates/p07-appearance.webp) | Основная композиция | [#389](https://github.com/Roman-Andr/campus-platform/issues/389) |
| P01-edit | [Редактировать профиль](plates/p01-edit.webp) | Основная композиция | [#388](https://github.com/Roman-Andr/campus-platform/issues/388) |
| X01 | [Объявления](plates/x01.webp) | Страница загружается · Список закончился · Офлайн, требуется сервер · Сохранение не подтверждено · Контент удалён | Общий паттерн |
| X02 | [Категория](plates/x02.webp) | Пусто | Общий паттерн |
| X03 | [Настройки согласий](plates/x03.webp) | Смена версии | Общий паттерн |
| X04 | [Мои дела](plates/x04.webp) | Сотрудник · Гость | Общий паттерн |
| M08-organizer-scan | [Отметки посещения](plates/m08-organizer-scan.webp) | Основная композиция | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| M08-participant-code | [Мой код посещения](plates/m08-participant-code.webp) | Основная композиция | [#402](https://github.com/Roman-Andr/campus-platform/issues/402) |
| S225-organizer | [Оплата и выдача](plates/s225-organizer.webp) | Оплата подтверждена | [#225](https://github.com/Roman-Andr/campus-platform/issues/225) |
| C03-actions | [Действия с сообщением](plates/c03-actions.webp) | Удаление | [#391](https://github.com/Roman-Andr/campus-platform/issues/391) |
| S281-members | [Участники чата](plates/s281-members.webp) | Доступ ограничен | [#281](https://github.com/Roman-Andr/campus-platform/issues/281) |
| A07-document | [Условия использования](plates/a07-document.webp) | Новая версия | [#387](https://github.com/Roman-Andr/campus-platform/issues/387) |
| R01-reply | [Ответ на отзыв](plates/r01-reply.webp) | Опубликовано | [#404](https://github.com/Roman-Andr/campus-platform/issues/404) |
| R01-oneway | [Отзыв о событии](plates/r01-oneway.webp) | Действие недоступно | [#404](https://github.com/Roman-Andr/campus-platform/issues/404) |
