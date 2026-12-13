// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appTitle => 'Кампус';

  @override
  String get homeWelcome => 'Добро пожаловать в Кампус';

  @override
  String get homePlaceholder =>
      'Здесь появятся объявления, мероприятия и закупки вашего сообщества.';

  @override
  String get settingsTitle => 'Настройки';

  @override
  String get settingsLanguage => 'Язык';

  @override
  String get settingsLanguageSystem => 'Как в системе';

  @override
  String get settingsLanguageRussian => 'Русский';

  @override
  String get settingsLanguageEnglish => 'English';

  @override
  String get settingsTheme => 'Тема';

  @override
  String get settingsThemeSystem => 'Как в системе';

  @override
  String get settingsThemeLight => 'Светлая';

  @override
  String get settingsThemeDark => 'Тёмная';

  @override
  String get settingsAppearance => 'Оформление';

  @override
  String settingsAppearanceSummary(String palette, String mode) {
    return '$palette · $mode';
  }

  @override
  String get settingsNotificationInbox => 'Лента уведомлений';

  @override
  String get settingsPrivacy => 'Приватность';

  @override
  String get settingsSaveError =>
      'Не удалось сохранить настройку на этом устройстве.';

  @override
  String get settingsLoadError =>
      'Не удалось загрузить настройки с этого устройства.';

  @override
  String get errorNetwork =>
      'Нет связи с сервером. Проверьте подключение к интернету и попробуйте ещё раз.';

  @override
  String get errorServer => 'На сервере что-то пошло не так. Попробуйте позже.';

  @override
  String get errorRequest =>
      'Не удалось выполнить действие. Попробуйте ещё раз.';

  @override
  String get errorNotFound => 'Не найдено: возможно, это уже удалили.';

  @override
  String get errorForbidden => 'Нет доступа к этому действию.';

  @override
  String get errorValidation => 'Проверьте введённые данные.';

  @override
  String get errorListChanged => 'Список изменился. Обновите его.';

  @override
  String get errorUpdateRequired =>
      'Эта версия приложения устарела. Обновите приложение.';

  @override
  String get errorUnexpected => 'Что-то пошло не так. Попробуйте ещё раз.';

  @override
  String get errorRetry => 'Повторить';

  @override
  String get offlineActionsHint =>
      'Для брони, отмены, оплаты и работы с ассистентом нужна сеть.';

  @override
  String offlineSavedAt(String time) {
    return 'Нет связи · Данные от $time';
  }

  @override
  String get localListingDrafts => 'Черновики на устройстве';

  @override
  String get offlineBanner => 'Нет подключения к сети';

  @override
  String get updateTitle => 'Требуется обновление';

  @override
  String get updateBody =>
      'Эта версия приложения больше не поддерживается. Чтобы продолжить, установите новую версию.';

  @override
  String updateBodyVersion(String version) {
    return 'Эта версия приложения больше не поддерживается. Чтобы продолжить, установите версию $version или новее.';
  }

  @override
  String get updateDownload => 'Скачать обновление';

  @override
  String get updateDownloadFailed => 'Не удалось открыть страницу загрузки.';

  @override
  String get updateRecheck => 'Повторить проверку';

  @override
  String get updateChecking => 'Проверяем версию…';

  @override
  String get updateCheckUnsupported =>
      'Сервер по-прежнему требует более новую версию приложения.';

  @override
  String get updateCheckFailed =>
      'Не удалось проверить версию. Попробуйте ещё раз.';

  @override
  String get errorRateLimited =>
      'Слишком много запросов. Подождите немного и попробуйте ещё раз.';

  @override
  String get signInAccessTitle => 'Только для нашего вуза';

  @override
  String get signInEmailIntro => 'Почта вуза или привязанный резервный адрес.';

  @override
  String get signInEmailLabel => 'Электронная почта';

  @override
  String get signInEmailHint => 'name@edu.ru';

  @override
  String get signInEmailHelp =>
      'Укажите адрес, к которому у вас есть доступ. Мы пришлём на него код для входа.';

  @override
  String get signInEmailInvalid =>
      'Введите адрес почты, например ivanov@edu.hse.ru.';

  @override
  String get signInGetCode => 'Получить код';

  @override
  String get signInCodeTitle => 'Код из письма';

  @override
  String signInCodeSent(String email) {
    return 'Мы отправили код на $email. Если письма нет, проверьте папку «Спам».';
  }

  @override
  String get signInCodeLabel => 'Код из 6 цифр';

  @override
  String get signInCodeIncomplete => 'Введите все 6 цифр кода.';

  @override
  String get signInSubmit => 'Войти';

  @override
  String get signInResend => 'Отправить код ещё раз';

  @override
  String signInResendIn(String wait) {
    return 'Отправить код ещё раз можно через $wait';
  }

  @override
  String get signInResent => 'Новый код отправлен';

  @override
  String get signInChangeEmail => 'Изменить почту';

  @override
  String get signInNameTitle => 'Регистрация';

  @override
  String get signInNameIntro =>
      'Вы входите впервые. Укажите имя и фамилию — их увидят другие студенты.';

  @override
  String get signInFirstName => 'Имя';

  @override
  String get signInLastName => 'Фамилия';

  @override
  String get signInNameRequired => 'Заполните это поле.';

  @override
  String get signInNameInvalid =>
      'Можно использовать только буквы, пробелы, дефисы и апострофы.';

  @override
  String get signInFinish => 'Зарегистрироваться';

  @override
  String get authErrorDomain =>
      'Этот адрес не из почты вуза. Войдите с адресом в домене вуза.';

  @override
  String get authErrorCodeInvalid =>
      'Неверный код. Проверьте письмо и попробуйте ещё раз.';

  @override
  String get authErrorCodeExpired =>
      'Код истёк или уже использован. Запросите новый код.';

  @override
  String get authErrorAttemptsExceeded =>
      'Слишком много неверных попыток. Запросите новый код.';

  @override
  String authErrorRateLimitedFor(String wait) {
    return 'Слишком много попыток. Повторите через $wait.';
  }

  @override
  String waitSeconds(int count) {
    return '$count с';
  }

  @override
  String waitMinutes(int count) {
    return '$count мин';
  }

  @override
  String get accountDeletionTitle => 'Удалить аккаунт';

  @override
  String get accountDeletionBody =>
      'После отсрочки профиль, фотографии и объявления будут удалены. Ваши сообщения и отзывы останутся под именем «Удалённый пользователь». Пока аккаунт не удалён, запрос можно отменить.';

  @override
  String get accountDeletionConfirmBody =>
      'Запланировать удаление аккаунта? Пока запрос действует, вы не сможете публиковать объявления и откликаться на них.';

  @override
  String get accountDeletionKeep => 'Сохранить аккаунт';

  @override
  String get accountDeletionConfirm => 'Запланировать удаление';

  @override
  String accountDeletionScheduled(String date, String time) {
    return 'Удаление аккаунта запланировано на $date, $time.';
  }

  @override
  String accountDeletionDeferred(String date, String time) {
    return 'Удаление, запланированное на $date, $time, отложено до выполнения обязательств.';
  }

  @override
  String get accountDeletionCancel => 'Отменить удаление';

  @override
  String get accountDeletionObligations =>
      'Выполните эти обязательства перед удалением аккаунта';

  @override
  String accountDeletionLoan(String title) {
    return 'Вещь не возвращена · $title';
  }

  @override
  String accountDeletionPurchase(String title) {
    return 'Оплаченный заказ не выдан · $title';
  }

  @override
  String accountDeletionDispute(String title) {
    return 'Открытый спор · $title';
  }

  @override
  String get accountDeletionPendingError =>
      'Отмените удаление аккаунта, чтобы снова публиковать объявления и откликаться.';

  @override
  String get settingsAccount => 'Аккаунт';

  @override
  String get signOut => 'Выйти из аккаунта';

  @override
  String get profileTitle => 'Профиль';

  @override
  String get profileSetupTitle => 'Ваш профиль';

  @override
  String get profileSetupIntro =>
      'Укажите, где вы учитесь и живёте: по этим данным вы увидите объявления своего общежития, факультета и города.';

  @override
  String get profileEditTitle => 'Изменить профиль';

  @override
  String get profileCity => 'Город-кампус';

  @override
  String get profileDormitory => 'Общежитие';

  @override
  String get profileNoDormitory => 'Не живу в общежитии';

  @override
  String get profileFaculty => 'Факультет';

  @override
  String get profileCourse => 'Курс';

  @override
  String get profileChoose => 'Выберите из списка.';

  @override
  String get profilePlaceUnavailable =>
      'Этого варианта больше нет, выберите другой.';

  @override
  String get profileContinue => 'Продолжить';

  @override
  String get profileSave => 'Сохранить';

  @override
  String get profileEmail => 'Почта';

  @override
  String get profileAccountStudent => 'Студент';

  @override
  String get profileAccountEmployee => 'Сотрудник';

  @override
  String get profileAccountAlumni => 'Выпускник';

  @override
  String get profileAccountFormerEmployee => 'Бывший сотрудник';

  @override
  String profileCourseValue(int course) {
    return '$course курс';
  }

  @override
  String get profileEmails => 'Адреса почты';

  @override
  String get emailsBackupHint =>
      'Резервный адрес нужен только для входа и уведомлений о безопасности. Он не даёт прав и не меняет тип аккаунта.';

  @override
  String get emailsKindCorporate => 'Корпоративный';

  @override
  String get emailsKindBackup => 'Резервный';

  @override
  String get emailsAddCorporate => 'Добавить корпоративный адрес';

  @override
  String get emailsAddBackup => 'Добавить резервный адрес';

  @override
  String get emailsReplaceBackup => 'Заменить резервный адрес';

  @override
  String get emailsEmailLabel => 'Адрес почты';

  @override
  String get emailsGetCode => 'Получить код';

  @override
  String emailsCodeSent(String email) {
    return 'Мы отправили код на $email.';
  }

  @override
  String get emailsConfirm => 'Подтвердить';

  @override
  String get emailsDelete => 'Удалить';

  @override
  String get emailsCancel => 'Отмена';

  @override
  String emailsDeleteConfirm(String email) {
    return 'Удалить адрес $email?';
  }

  @override
  String get emailsDeleted => 'Адрес удалён';

  @override
  String get emailsSaved => 'Адрес добавлен';

  @override
  String get emailsLastCorporateNote =>
      'Единственный корпоративный адрес нельзя удалить.';

  @override
  String get emailsEmpty => 'Нет связанных адресов';

  @override
  String get emailsEmptyHint =>
      'Добавьте адрес и подтвердите его кодом из письма.';

  @override
  String get emailsVerified => 'Подтверждён';

  @override
  String get emailsErrorTaken => 'Этот адрес уже занят. Укажите другой.';

  @override
  String get emailsErrorCorporateDomain => 'Укажите адрес в домене вуза.';

  @override
  String get emailsErrorBackupDomain =>
      'Резервный адрес не должен быть в домене вуза.';

  @override
  String emailsErrorRateLimitedFor(String wait) {
    return 'Слишком много запросов. Повторите через $wait.';
  }

  @override
  String get listingsCity => 'Город';

  @override
  String get listingsEmpty => 'Пока ничего нет';

  @override
  String get listingsMore => 'Загрузить ещё';

  @override
  String get listingsFirst => 'В начало';

  @override
  String get itemDetailTitle => 'Вещь';

  @override
  String get itemAskAuthor => 'Задать вопрос';

  @override
  String get itemMyArrangement => 'Моя договорённость';

  @override
  String get itemProposeExchange => 'Предложить обмен';

  @override
  String get itemAuthorUnavailable => 'Автор недоступен';

  @override
  String get itemScopeUniversity => 'Университет';

  @override
  String get itemOpenPhoto => 'Открыть фото';

  @override
  String get listingDetails => 'Объявление';

  @override
  String listingAuthor(String name) {
    return 'Автор: $name';
  }

  @override
  String get listingReserve => 'Забронировать';

  @override
  String get listingCreate => 'Отдам вещь';

  @override
  String get listingTitle => 'Название';

  @override
  String get listingDescription => 'Описание';

  @override
  String get listingScope => 'Область видимости';

  @override
  String get listingAudience => 'Аудитория';

  @override
  String get listingStudents => 'Студенты';

  @override
  String get listingCommunity => 'Все участники';

  @override
  String get listingPublish => 'Опубликовать';

  @override
  String get listingsMine => 'Мои объявления и участие';

  @override
  String get listingsOwn => 'Мои объявления';

  @override
  String get listingsReservations => 'Моё участие';

  @override
  String get listingIncoming => 'Входящие заявки';

  @override
  String get feedPinned => 'Закреплённые';

  @override
  String feedPinnedUntil(String date) {
    return 'Закреплено до $date';
  }

  @override
  String get feedFilterAllKinds => 'Все типы';

  @override
  String get feedFilterAllCategories => 'Все категории';

  @override
  String get feedFilterAllDormitories => 'Все общежития';

  @override
  String get feedFiltersReset => 'Сбросить фильтры';

  @override
  String get feedCreatePublication => 'Разместить объявление';

  @override
  String get feedEditPublication => 'Редактировать объявление';

  @override
  String get feedPublicationScope => 'Где опубликовать';

  @override
  String get feedPinUntil => 'Закрепить до';

  @override
  String get feedPinInFuture => 'Выберите будущие дату и время.';

  @override
  String get feedNoScope => 'Нет области для публикации.';

  @override
  String get feedUnpin => 'Снять закреп';

  @override
  String get listingKindPublication => 'Объявление';

  @override
  String get reservationPending => 'Ожидает решения';

  @override
  String get reservationAccepted => 'Принята';

  @override
  String get reservationRejected => 'Отклонена';

  @override
  String get reservationCancelled => 'Отменена';

  @override
  String get reservationAccept => 'Принять';

  @override
  String get reservationReject => 'Отклонить';

  @override
  String get listingActive => 'Доступно';

  @override
  String get listingBusy => 'Уже забронировано';

  @override
  String get listingExpired => 'Срок истёк';

  @override
  String get listingConflict =>
      'Вещь уже забронирована или больше недоступна. Обновите объявление.';

  @override
  String get listingForbidden => 'Это действие недоступно для вашего аккаунта.';

  @override
  String get listingCategory => 'Категория';

  @override
  String get listingCategoriesEmpty =>
      'Категории пока недоступны. Попробуйте позже.';

  @override
  String get listingDraft => 'Черновик';

  @override
  String get listingCompleted => 'Завершено';

  @override
  String get listingHidden => 'Скрыто';

  @override
  String get reservationNoShow => 'Неявка';

  @override
  String get listingStatusUnknown => 'Статус недоступен';

  @override
  String cityTimeZone(String time, String city, String offset) {
    return '$time, $city, $offset';
  }

  @override
  String cityDateTimeHelp(String city) {
    return 'Дата и время: $city';
  }

  @override
  String get chooseCityDateTime => 'Выбрать дату и время';

  @override
  String get cityTimeDoesNotExist =>
      'Такого времени нет в часовом поясе города. Выберите другое время.';

  @override
  String get consentDocuments => 'Согласия и документы';

  @override
  String get consentOptionalTitle => 'Дополнительное согласие';

  @override
  String get consentDocumentsEmpty => 'Нет доступных документов';

  @override
  String get consentDocumentsEmptyHint =>
      'Попробуйте снова загрузить актуальные версии.';

  @override
  String get consentRules => 'Правила сообщества';

  @override
  String get consentPrivacy => 'Политика обработки персональных данных';

  @override
  String get consentProcessing => 'Согласие на обработку персональных данных';

  @override
  String get consentCrossBorder => 'Трансграничная передача данных';

  @override
  String get consentAcceptRequired =>
      'Я принимаю правила сообщества, политику и согласие на обработку персональных данных (обязательно).';

  @override
  String get consentCrossBorderOptional =>
      'Я согласен на трансграничную передачу данных (необязательно).';

  @override
  String get consentCrossBorderEffects =>
      'Разрешает полный текст push-уведомлений, Telegram-бота и ИИ-функции.';

  @override
  String get consentUpdateTitle => 'Обновление документов';

  @override
  String get consentUpdateIntro =>
      'Для продолжения прочитайте и примите текущие версии документов.';

  @override
  String get consentContinue => 'Принять и продолжить';

  @override
  String get consentClose => 'Закрыть';

  @override
  String get consentCancel => 'Отмена';

  @override
  String get consentRevoke => 'Отозвать согласие';

  @override
  String get consentRevokeTitle => 'Отозвать согласие на передачу данных?';

  @override
  String get consentRevokeEffects =>
      'Push-уведомления будут без имён и текста. Telegram-бот и ИИ-функции будут отключены.';

  @override
  String get devicesTitle => 'Устройства';

  @override
  String get devicesCurrent => 'Текущее устройство';

  @override
  String get devicesUnknown => 'Устройство без названия';

  @override
  String get devicesSignOutAll => 'Выйти на всех устройствах';

  @override
  String get devicesConfirmAll => 'Выйти со всех устройств, включая текущее?';

  @override
  String get devicesEndOthers => 'Завершить другие сеансы';

  @override
  String get devicesConfirmOthers =>
      'На других устройствах потребуется войти заново. На этом устройстве вы останетесь в аккаунте.';

  @override
  String devicesConfirmOne(String device) {
    return 'Выйти с устройства «$device»?';
  }

  @override
  String get devicesCancel => 'Отмена';

  @override
  String devicesSignedIn(String time) {
    return 'Вход: $time';
  }

  @override
  String devicesLastActive(String time) {
    return 'Последняя активность: $time';
  }

  @override
  String get devicesEmpty => 'Нет активных сессий';

  @override
  String get devicesConfirmCurrent => 'Выйти на этом устройстве?';

  @override
  String get devicesCurrentEffect => 'Вы вернётесь на экран входа.';

  @override
  String get devicesOtherEffect =>
      'На этом устройстве вы останетесь в аккаунте.';

  @override
  String get devicesEmptyHint =>
      'Потяните вниз, чтобы обновить список сеансов.';

  @override
  String devicesPlatform(String platform) {
    String _temp0 = intl.Intl.selectLogic(platform, {
      'android': 'Android',
      'web': 'Браузер',
      'desktop': 'Компьютер',
      'telegram': 'Telegram',
      'admin': 'Панель администратора',
      'other': 'Другая платформа',
    });
    return '$_temp0';
  }

  @override
  String photoCount(int count, int limit) {
    return 'Фото: $count из $limit';
  }

  @override
  String get photoChoose => 'Выбрать фото';

  @override
  String get photoTake => 'Сделать фото';

  @override
  String photoUploading(int percent) {
    return 'Загружается: $percent%';
  }

  @override
  String get photoProcessing => 'Обрабатывается…';

  @override
  String photoRejected(String reason) {
    return 'Отклонено: $reason';
  }

  @override
  String photoRejectedTooLarge(int megabytes) {
    return 'файл больше $megabytes МБ';
  }

  @override
  String get photoRejectedUnsupported =>
      'формат не поддерживается, нужен JPEG, PNG, WebP или HEIC';

  @override
  String get photoRejectedTooManyPixels => 'слишком большое разрешение';

  @override
  String get photoRejectedInvalidImage =>
      'файл повреждён или не является изображением';

  @override
  String get photoRejectedOther => 'фото нельзя использовать';

  @override
  String get photoRemove => 'Удалить фото';

  @override
  String get photoMoveEarlier => 'Переместить левее';

  @override
  String photoLimit(int limit) {
    return 'Можно добавить не больше $limit фото';
  }

  @override
  String photoTooLarge(String name, int megabytes) {
    return '$name: файл больше $megabytes МБ';
  }

  @override
  String get photoWait => 'Дождитесь окончания загрузки фото';

  @override
  String photoOf(int index, int count) {
    return 'Фото $index из $count';
  }

  @override
  String get photoPreview => 'Превью фото';

  @override
  String get listingSaveDraft => 'Сохранить черновик';

  @override
  String get listingSaveChanges => 'Сохранить изменения';

  @override
  String get listingEditDraft => 'Редактировать черновик';

  @override
  String get itemEditorNew => 'Новая вещь';

  @override
  String get itemEditorFormat => 'Формат';

  @override
  String get itemEditorGiveaway => 'Отдам';

  @override
  String get itemEditorExchange => 'Обменяю';

  @override
  String get itemEditorLoan => 'Одолжу';

  @override
  String get itemEditorDetails => 'О вещи';

  @override
  String get itemEditorEdit => 'Редактировать объявление';

  @override
  String get itemExchangeTerms => 'Что хотите взамен';

  @override
  String get itemExchangeTermsOptional => 'Необязательно';

  @override
  String get itemExchangeTermsTooLong =>
      'Сократите текст в поле «Что хотите взамен».';

  @override
  String get itemEditorLoanTerms => 'Условия возврата';

  @override
  String get itemEditorArea => 'Область';

  @override
  String get itemEditorUnavailableScope =>
      'Эта область недоступна. Выберите другую.';

  @override
  String get itemEditorVisibilityFixed =>
      'Область и аудитория задаются при создании.';

  @override
  String get itemEditorEmployeeAudience =>
      'Сотрудники публикуют для всего сообщества.';

  @override
  String get itemEditorPhotos => 'Фотографии';

  @override
  String get itemEditorLoadingPhotos => 'Загружаем прикреплённые фотографии…';

  @override
  String get itemEditorCover => 'Обложка';

  @override
  String get itemEditorPhotoReady => 'Фото готово';

  @override
  String get itemEditorPhotoLater => 'Переместить фото дальше';

  @override
  String get itemEditorLoadingCategories => 'Загружаем категории…';

  @override
  String get itemDraftDiscard => 'Удалить локальный черновик';

  @override
  String get itemDraftDiscardBody =>
      'Удалить черновик и его фотографии с этого устройства?';

  @override
  String get itemDraftSaveLocal => 'Сохранить на устройстве';

  @override
  String get itemDraftOnDevice =>
      'Черновик хранится на этом устройстве. Чтобы вернуться к нему, выберите тот же формат вещи в меню «Создать».';

  @override
  String get itemDraftOffline =>
      'Черновик можно сохранить на устройстве. Для сохранения в Кампусе, загрузки фото и публикации нужна сеть.';

  @override
  String get itemDraftLocalPhoto => 'На устройстве';

  @override
  String get itemDraftReadFailed =>
      'Не удалось открыть черновик на этом устройстве.';

  @override
  String get itemDraftWriteFailed =>
      'Не удалось сохранить черновик на этом устройстве.';

  @override
  String get itemDraftRetryServer => 'Повторить сохранение в Кампусе';

  @override
  String get itemDraftRetryPending =>
      'Кампус пока не подтвердил последнее сохранение. Повторите запрос, чтобы узнать результат и завершить сохранение.';

  @override
  String get itemDraftRetryExpired =>
      'Не удалось вовремя подтвердить последнее сохранение. Проверьте наличие вещи в «Моих объявлениях».';

  @override
  String get itemEditorOffline =>
      'Нет сети. Продолжайте редактирование. Для сохранения и публикации понадобится подключение.';

  @override
  String get itemEditorPreview => 'Предпросмотр';

  @override
  String get itemEditorPreviewNotice =>
      'Так объявление будет выглядеть перед публикацией.';

  @override
  String get itemEditorUnsavedTitle => 'Сохранить изменения?';

  @override
  String get itemEditorUnsavedBody =>
      'Сохраните изменения, чтобы вернуться к ним позже. Если выйти без сохранения, правки будут потеряны.';

  @override
  String get itemEditorKeepEditing => 'Продолжить редактирование';

  @override
  String get itemEditorDiscard => 'Выйти без сохранения';

  @override
  String get itemEditorPhotosUnsaved =>
      'Объявление сохранено. Осталось прикрепить фотографии.';

  @override
  String get itemEditorSavePhotos => 'Сохранить фотографии';

  @override
  String get listingRepublish => 'Опубликовать снова';

  @override
  String get listingExtend => 'Продлить объявление';

  @override
  String get listingsArchive => 'Архив';

  @override
  String get reservationCancel => 'Отменить заявку или бронь';

  @override
  String get reservationRejectedExpired => 'Срок объявления истёк.';

  @override
  String get reservationRejectedClosed => 'Автор закрыл объявление.';

  @override
  String get reservationRejectedTimeout => 'Автор не ответил вовремя.';

  @override
  String get reservationRejectedAuthor => 'Автор отклонил заявку.';

  @override
  String get reservationRejectedOther => 'Заявка отклонена.';

  @override
  String listingHiddenReason(String reason) {
    return 'Причина скрытия: $reason';
  }

  @override
  String listingRateLimitedFor(int seconds) {
    return 'Слишком много запросов. Повторите через $seconds с.';
  }

  @override
  String get listingVersionConflict =>
      'Объявление изменилось. Откройте его заново перед правкой.';

  @override
  String get listingShare => 'Поделиться';

  @override
  String get listingShareTelegram => 'Поделиться ссылкой для Telegram';

  @override
  String get listingLinkCopied => 'Ссылка скопирована';

  @override
  String get listingShareFailed => 'Не удалось поделиться ссылкой';

  @override
  String get listingPoster => 'QR для афиши';

  @override
  String get listingPosterClose => 'Закрыть';

  @override
  String get listingPosterSavePng => 'Сохранить PNG';

  @override
  String get listingPosterSavePdf => 'Сохранить PDF для печати';

  @override
  String get listingPosterSharePng => 'Отправить PNG';

  @override
  String get listingPosterSharePdf => 'Отправить PDF';

  @override
  String get listingPosterExportFailed => 'Не удалось экспортировать афишу';

  @override
  String get listingUnavailable =>
      'Объявление недоступно. Возможно, оно удалено или доступ изменился.';

  @override
  String get listingTransitionConflict =>
      'Действие недоступно в текущем статусе. Обновите объявление.';

  @override
  String get listingExtended => 'Срок объявления продлён.';

  @override
  String get listingCancel => 'Отменить объявление';

  @override
  String get helpDraftDiscard => 'Удалить закрытый черновик';

  @override
  String get helpDraftDiscardTitle => 'Удалить закрытый черновик?';

  @override
  String get helpDraftDiscardBody =>
      'Черновик и его фотографии будут удалены. Объявление не будет опубликовано.';

  @override
  String get listingCancelTitle => 'Отменить объявление?';

  @override
  String get listingCancelBody =>
      'Объявление закроется, а принятые заявки и брони будут отменены.';

  @override
  String listingCancelAcceptedWarning(int count) {
    return 'Принятых взаимодействий: $count. Участники получат уведомление с причиной.';
  }

  @override
  String get listingCancelReason => 'Причина отмены';

  @override
  String get listingCancelReasonRequired =>
      'Укажите причину: объявление уже принято.';

  @override
  String get listingCancelReasonMissing => 'Укажите причину отмены.';

  @override
  String listingCancelReasonTooLong(int max) {
    return 'Причина длиннее $max символов.';
  }

  @override
  String get listingCancelReasonInvalid => 'Проверьте причину отмены.';

  @override
  String get listingCancelConfirm => 'Отменить объявление';

  @override
  String get listingCancelKeep => 'Оставить';

  @override
  String get listingCancelled => 'Объявление отменено.';

  @override
  String listingCancelledByAuthor(String reason) {
    return 'Автор отменил: $reason';
  }

  @override
  String get interactionCancelOptionalReason =>
      'Причина отмены (необязательно)';

  @override
  String get interactionCancelReasonVisibility =>
      'Другая сторона увидит причину в хронологии.';

  @override
  String get interactionCancelTitle => 'Отменить взаимодействие?';

  @override
  String get interactionCancelBody => 'Заявка или бронь будут отменены.';

  @override
  String get interactionLateCancellation =>
      'Это поздняя отмена: она будет учтена как поздняя.';

  @override
  String get interactionCancellationApproval =>
      'Организатор должен подтвердить выход.';

  @override
  String get interactionCancelKeep => 'Оставить';

  @override
  String get interactionCancelConfirm => 'Всё равно отменить';

  @override
  String get meetingTitle => 'Встреча';

  @override
  String get meetingNotScheduled => 'Встреча ещё не назначена';

  @override
  String get meetingCurrent => 'Действующая встреча';

  @override
  String get meetingYourProposal => 'Ваше предложение';

  @override
  String get meetingNewProposal => 'Новое предложение';

  @override
  String meetingPlace(String place) {
    return 'Место: $place';
  }

  @override
  String get meetingAwaitingAnswer => 'Ждём ответа второго участника';

  @override
  String get meetingAwaitingYourAnswer => 'Ждёт вашего ответа';

  @override
  String get meetingOpen => 'Открыть встречу';

  @override
  String get meetingAccept => 'Подтвердить';

  @override
  String get meetingReschedule => 'Перенести';

  @override
  String get meetingSuggest => 'Предложить время и место';

  @override
  String get meetingChangeProposal => 'Изменить предложение';

  @override
  String get meetingProposalNextStep =>
      'Второй участник должен подтвердить предложение. До этого действует прежняя договорённость, если она есть.';

  @override
  String get meetingFormTitle => 'Предложить встречу';

  @override
  String get meetingPlaceLabel => 'Место встречи';

  @override
  String get meetingDateLabel => 'Дата';

  @override
  String get meetingTimeLabel => 'Время';

  @override
  String get meetingCampusZone => 'Часовой пояс кампуса';

  @override
  String get meetingPlaceRequired => 'Укажите место встречи.';

  @override
  String get meetingTimeRequired => 'Выберите время встречи.';

  @override
  String get meetingTimePast => 'Нельзя выбрать время в прошлом.';

  @override
  String get meetingSaveProposal => 'Отправить предложение';

  @override
  String get meetingDismiss => 'Отмена';

  @override
  String get meetingStale =>
      'Предложение уже изменилось. Проверьте новое время и место.';

  @override
  String get meetingStateConflict =>
      'Встречу можно назначить только для принятого взаимодействия.';

  @override
  String get meetingTimeInvalid => 'Выберите время в будущем.';

  @override
  String get meetingPlaceInvalid => 'Проверьте место встречи.';

  @override
  String get meetingUnavailable => 'Встреча недоступна.';

  @override
  String get meetingConfirmed => 'Встреча подтверждена.';

  @override
  String get meetingProposalSent => 'Предложение отправлено.';

  @override
  String get meetingCancelInteraction => 'Отменить взаимодействие';

  @override
  String get meetingCancelTitle => 'Отменить взаимодействие?';

  @override
  String get meetingCancelBody => 'Встреча и напоминания о ней будут отменены.';

  @override
  String get meetingCancelKeep => 'Оставить';

  @override
  String get meetingCancelConfirm => 'Отменить';

  @override
  String get noMeetingTitle => 'Без встречи';

  @override
  String get noMeetingBothConfirm =>
      'Оба участника подтверждают, что взаимодействие состоялось без встречи.';

  @override
  String get noMeetingOpen => 'Открыть подтверждение';

  @override
  String get noMeetingIntro =>
      'Подтвердите, что взаимодействие состоялось без встречи. Оно завершится после согласия обоих участников.';

  @override
  String get noMeetingConfirm => 'Подтвердить без встречи';

  @override
  String get noMeetingYourConsent => 'Ваше согласие';

  @override
  String get noMeetingOtherConsent => 'Согласие второго участника';

  @override
  String noMeetingConfirmedAt(String time) {
    return 'Подтверждено $time';
  }

  @override
  String get noMeetingNotConfirmed => 'Пока нет';

  @override
  String get noMeetingWaiting => 'Ожидаем подтверждения второго участника.';

  @override
  String get noMeetingRefresh => 'Обновить';

  @override
  String get noMeetingCompletedStatus => 'Завершено без встречи';

  @override
  String get noMeetingCompleted => 'Взаимодействие завершено без встречи.';

  @override
  String noMeetingAgreedAt(String time) {
    return 'Согласованное время: $time';
  }

  @override
  String noMeetingCompletedAt(String time) {
    return 'Завершено: $time';
  }

  @override
  String get noMeetingSent => 'Согласие отправлено.';

  @override
  String get noMeetingUnavailable =>
      'Это взаимодействие нельзя завершить без встречи.';

  @override
  String get noMeetingForbidden =>
      'Вы не можете подтвердить это взаимодействие.';

  @override
  String get mySectionDrafts => 'Черновики';

  @override
  String get mySectionActive => 'Активные';

  @override
  String get mySectionBusy => 'Занятые';

  @override
  String get activityAll => 'Все';

  @override
  String get activityNext => 'Ближайшее дело';

  @override
  String get activityParticipationEmpty => 'В этом разделе пока нет участий.';

  @override
  String get activityEmptyPage => 'На этой странице нет подходящих дел.';

  @override
  String activityMeetingAt(String time) {
    return 'Встреча: $time';
  }

  @override
  String activityHoldUntil(String time) {
    return 'Бронь действует до $time';
  }

  @override
  String activityResponseBy(String time) {
    return 'Срок ответа: $time';
  }

  @override
  String get listingKindGiveaway => 'Отдам даром';

  @override
  String get favoritesTitle => 'Избранное';

  @override
  String get favoritesEmpty => 'В избранном пока ничего нет';

  @override
  String get favoriteAdd => 'Добавить в избранное';

  @override
  String get favoriteRemove => 'Убрать из избранного';

  @override
  String get favoriteUnavailable => 'Объявление недоступно';

  @override
  String get savedCopy => 'Нет сети: показаны сохранённые данные';

  @override
  String participationStage(String stage) {
    return 'Этап: $stage';
  }

  @override
  String get timelineTitle => 'История взаимодействия';

  @override
  String get activityHistory => 'Хронология';

  @override
  String get timelineOpen => 'История';

  @override
  String get timelineEmpty => 'Событий пока нет';

  @override
  String get timelineForbidden =>
      'История доступна только автору объявления и участнику.';

  @override
  String get timelineSystem => 'Система';

  @override
  String get timelineYou => 'Вы';

  @override
  String get timelineParticipant => 'Участник';

  @override
  String get timelineRequested => 'Заявка отправлена';

  @override
  String get timelineTransition => 'Статус изменён';

  @override
  String get timelineAutoRejected => 'Заявка отклонена автоматически';

  @override
  String get timelineStageChanged => 'Этап изменён';

  @override
  String get timelineMeetingProposed => 'Предложено время';

  @override
  String get timelineMeetingScheduled => 'Время согласовано';

  @override
  String get timelineMeetingRescheduled => 'Время изменено';

  @override
  String get timelineOther => 'Действие';

  @override
  String timelineStatusChange(String from, String to) {
    return '$from → $to';
  }

  @override
  String timelineReason(String reason) {
    return 'Причина: $reason';
  }

  @override
  String get timelineReasonHidden => 'Объявление скрыто модерацией.';

  @override
  String get timelineViaAssistant => 'Через ассистента';

  @override
  String get timelineOfflineQr => 'Офлайн-QR';

  @override
  String get profilePhoto => 'Фото профиля';

  @override
  String get profilePhotoChoose => 'Выбрать фото';

  @override
  String get profilePhotoReplace => 'Заменить фото';

  @override
  String get profilePhotoCamera => 'Сделать снимок';

  @override
  String get profilePhotoRemove => 'Удалить фото';

  @override
  String get profilePhotoUploading => 'Фото загружается…';

  @override
  String get profilePhotoProcessing => 'Фото проверяется…';

  @override
  String profilePhotoTooLarge(int megabytes) {
    return 'Файл больше $megabytes МБ — выберите фото поменьше.';
  }

  @override
  String get profilePhotoRejected =>
      'Это не похоже на фото: выберите изображение JPEG, PNG, WebP или HEIC.';

  @override
  String get profilePhotoTimeout =>
      'Фото проверяется слишком долго. Попробуйте ещё раз.';

  @override
  String get profileSkills => 'Навыки';

  @override
  String get profileSkillsCan => 'Умею';

  @override
  String get profileSkillsWants => 'Хочу научиться';

  @override
  String get profileSkillsNone => 'Не указаны';

  @override
  String get profileSkillsEdit => 'Изменить навыки';

  @override
  String get profileSkillsAdd => 'Добавить';

  @override
  String get profileSkillsSearch => 'Найти навык';

  @override
  String get profileSkillsNotFound => 'Ничего не найдено';

  @override
  String profileSkillRemove(String name) {
    return 'Убрать «$name»';
  }

  @override
  String get profileSkillsUnavailable =>
      'Некоторых навыков больше нет в справочнике — уберите их и сохраните снова.';

  @override
  String get profileNameChange => 'Изменить имя';

  @override
  String get profileNameRule =>
      'Смена имени записывается в журнал, а следующая будет доступна не сразу. Указывайте настоящие имя и фамилию.';

  @override
  String profileNameNextChange(String date) {
    return 'Следующая смена имени — не раньше $date';
  }

  @override
  String profileNameTooSoon(String date) {
    return 'Имя недавно менялось. Следующая смена — не раньше $date.';
  }

  @override
  String get profileSetupPhotoIntro =>
      'Добавьте фото, чтобы вас узнавали при встрече. Этот шаг можно пропустить.';

  @override
  String get profileSetupSkillsIntro =>
      'Отметьте, что вы умеете и чему хотите научиться, — так проще найти, с кем обменяться навыками. Этот шаг можно пропустить.';

  @override
  String get profileSkip => 'Пропустить';

  @override
  String get profileDone => 'Готово';

  @override
  String get feedSearch => 'Поиск объявлений';

  @override
  String get feedSearchClear => 'Сбросить поиск';

  @override
  String get feedSearchEmpty => 'Объявления не найдены';

  @override
  String get listingsQueue => 'Очереди и предложения';

  @override
  String get waitlistJoin => 'Встать в очередь';

  @override
  String get waitlistLeave => 'Выйти из очереди';

  @override
  String waitlistPosition(int position) {
    return 'Ваше место в очереди: $position';
  }

  @override
  String get waitlistRefresh => 'Обновить позицию';

  @override
  String get waitlistWaiting => 'Ожидание в очереди';

  @override
  String get waitlistEmpty => 'Вы не стоите в очередях, предложений места нет';

  @override
  String get waitlistSection => 'Ваши очереди';

  @override
  String get activityQueueError => 'Не удалось загрузить очередь.';

  @override
  String get activityQueueLeft => 'Вы вышли из очереди';

  @override
  String get activityQueueRemoved => 'Запись снята с очереди';

  @override
  String get activityQueueArchiveEmpty => 'В архиве очереди пока нет записей.';

  @override
  String get waitlistFree => 'Место уже свободно: забронируйте вещь.';

  @override
  String get waitlistDuplicate => 'Вы уже стоите в этой очереди.';

  @override
  String get waitlistParticipating => 'Вы уже участвуете в этом объявлении.';

  @override
  String get waitlistUnavailable => 'У этого объявления нет очереди.';

  @override
  String get waitlistOfferPending => 'Место предложено другому участнику.';

  @override
  String get waitlistOfferMissing => 'Предложение места больше не действует.';

  @override
  String get waitlistOfferExpired => 'Срок предложения места истёк.';

  @override
  String get offerSection => 'Предложения места';

  @override
  String get offerTitle => 'Предложение места';

  @override
  String get offerOffered => 'Вам предложили место';

  @override
  String offerCountdown(String time) {
    return 'Предложение истекает через $time';
  }

  @override
  String get offerExpired => 'Срок предложения истёк.';

  @override
  String get offerAccept => 'Подтвердить';

  @override
  String get offerDecline => 'Отказаться';

  @override
  String get offerConfirmed =>
      'Предложение подтверждено. Заявка ждёт ответа автора.';

  @override
  String get offerDeclined => 'Вы отказались от предложения.';

  @override
  String get offerRevoked => 'Предложение места отозвано.';

  @override
  String get offerUnavailable => 'Это предложение больше не действует.';

  @override
  String get offerOpenListing => 'Открыть объявление';

  @override
  String get activityOfferClaimed => 'Предложение принято';

  @override
  String activityOfferBy(String time) {
    return 'Подтвердите до $time';
  }

  @override
  String get activityOfferHint =>
      'Подтвердите место, пока действует предложение.';

  @override
  String get activityOfferOffline =>
      'Подключитесь к сети, чтобы ответить на предложение.';

  @override
  String get realtimeConnecting => 'Подключение к реальному времени…';

  @override
  String get realtimeReconnecting =>
      'Связь с реальным временем потеряна. Переподключение…';

  @override
  String get realtimeConnected => 'Реальное время подключено';

  @override
  String get realtimeOffline => 'Реальное время отключено';

  @override
  String get realtimeUpdating => 'Обновляем данные…';

  @override
  String get realtimeSessionEnded => 'Сессия завершена. Войдите снова.';

  @override
  String get realtimeChannelForbidden => 'Нет доступа к этому каналу.';

  @override
  String get realtimeChannelInvalid => 'Канал недоступен.';

  @override
  String get realtimeUnavailable =>
      'Реальное время временно недоступно. Попробуем снова.';

  @override
  String get realtimeHistoryLost =>
      'Часть событий уже недоступна — данные обновлены.';

  @override
  String get realtimeNetworkLost => 'Нет связи. Переподключение…';

  @override
  String get realtimeError =>
      'Не удалось обновить реальное время. Попробуйте позже.';

  @override
  String realtimeLastEvent(String time) {
    return 'Последнее событие: $time';
  }

  @override
  String get pushGenericBody => 'У вас новое уведомление.';

  @override
  String get notificationsTitle => 'Уведомления';

  @override
  String get notificationsEmpty => 'Пока нет уведомлений';

  @override
  String get notificationsMarkAllRead => 'Отметить все прочитанными';

  @override
  String get notificationsNoScreen =>
      'Для этого уведомления в приложении пока нет экрана.';

  @override
  String get notificationsUnread => 'Непрочитанное уведомление';

  @override
  String get notificationsImportant => 'Важное уведомление';

  @override
  String get notificationsGrouped => 'Сводка';

  @override
  String notificationsUnreadCount(int count) {
    return 'Непрочитанные ($count)';
  }

  @override
  String get notificationsEarlier => 'Прочитанные';

  @override
  String get notificationsReading => 'Отмечаем прочитанными';

  @override
  String get notificationsLoadFailed => 'Не удалось загрузить уведомления';

  @override
  String notificationsRefreshFailed(String reason) {
    return 'Не удалось обновить уведомления. $reason';
  }

  @override
  String notificationsReadFailed(String reason) {
    return 'Не удалось отметить уведомления прочитанными. $reason';
  }

  @override
  String get notificationsEmptyDescription =>
      'Здесь появятся новые сообщения, отклики и напоминания.';

  @override
  String get notificationsLoadEarlier => 'Загрузить более ранние уведомления';

  @override
  String get notificationsCategoryChat => 'Чаты';

  @override
  String get notificationsCategoryOffers => 'Предложения из очереди';

  @override
  String get notificationsCategoryMeetings => 'Встречи';

  @override
  String get notificationsCategoryListings => 'Объявления';

  @override
  String get notificationsCategoryOther => 'Другие уведомления';

  @override
  String get notificationsOpenChat => 'Открыть чат';

  @override
  String get notificationsOpenOffer => 'Посмотреть предложение';

  @override
  String get notificationsOpenMeeting => 'Открыть встречу';

  @override
  String get notificationsOpenInteraction => 'Открыть взаимодействие';

  @override
  String get notificationSettingsLoadFailed => 'Не удалось загрузить настройки';

  @override
  String get notificationSettingsInboxChannel => 'В приложении';

  @override
  String get notificationSettingsInboxChannelDescription =>
      'Доступны все уведомления';

  @override
  String get notificationSettingsPushAllowed =>
      'Системные push-уведомления разрешены';

  @override
  String get notificationSettingsPushBlocked =>
      'Push-уведомления отключены в системе. Разрешите уведомления для «Кампуса» в настройках устройства.';

  @override
  String get notificationSettingsThisDevice => 'На этом устройстве';

  @override
  String get notificationSettingsBrowser => 'Уведомления в браузере';

  @override
  String get notificationSettingsBrowserTypes => 'Типы уведомлений в браузере';

  @override
  String get notificationSettingsBrowserTypesDescription =>
      'Выберите, какие из включённых типов могут приходить в браузере.';

  @override
  String get notificationSettingsBrowserEnable => 'Включить в этом браузере';

  @override
  String get notificationSettingsBrowserDisable => 'Отключить в этом браузере';

  @override
  String get notificationSettingsBrowserBlocked =>
      'Разрешите уведомления в настройках браузера и вернитесь сюда.';

  @override
  String get notificationSettingsBrowserUnavailable =>
      'Уведомления в браузере сейчас недоступны.';

  @override
  String get notificationSettingsBrowserUnsupported =>
      'Здесь нельзя получать push-уведомления. На iPhone или iPad откройте Кампус с экрана «Домой».';

  @override
  String get notificationSettingsBrowserFailed =>
      'Не удалось обновить уведомления в браузере.';

  @override
  String get notificationTrayOpen => 'Открыть';

  @override
  String get notificationTrayExit => 'Выход';

  @override
  String get notificationSettingsPushConsent => 'Содержимое push-уведомлений';

  @override
  String get notificationSettingsPushConsentDescription =>
      'Без согласия на передачу текста уведомлений push на Android и в браузере приходит без имён и текста сообщений.';

  @override
  String get notificationSettingsMutedChats => 'Отключённые чаты';

  @override
  String get notificationSettingsMutedChatsEmpty => 'Нет отключённых чатов';

  @override
  String get notificationSettingsMutedChatsDescription =>
      'Здесь появятся чаты, для которых вы отключите уведомления.';

  @override
  String get notificationSettingsMutedChatsFailed =>
      'Не удалось загрузить отключённые чаты';

  @override
  String get notificationSettingsTitle => 'Настройки уведомлений';

  @override
  String get notificationSettingsChatTitle => 'Уведомления чата';

  @override
  String get notificationSettingsChatSection => 'Этот чат';

  @override
  String get notificationSettingsChatDescription =>
      'Сообщения этого чата остаются доступны в приложении.';

  @override
  String get notificationSettingsMute => 'Отключить уведомления этого чата';

  @override
  String get notificationSettingsQuiet => 'Тихие часы';

  @override
  String get notificationSettingsQuietDescription =>
      'Важные уведомления включённых типов могут приходить и в тихие часы.';

  @override
  String get notificationSettingsQuietEnabled => 'Включить тихие часы';

  @override
  String notificationSettingsZone(String zone) {
    return 'Часовой пояс города: $zone';
  }

  @override
  String get notificationSettingsStart => 'Начало';

  @override
  String get notificationSettingsEnd => 'Окончание';

  @override
  String notificationSettingsNextDay(String time) {
    return '$time (на следующий день)';
  }

  @override
  String get notificationSettingsEqualTimes =>
      'Укажите разное время начала и окончания.';

  @override
  String get notificationSettingsTypes => 'Каналы доставки';

  @override
  String get notificationSettingsTypesDescription =>
      'Выберите типы push-уведомлений и системных уведомлений на компьютере. Настройки действуют на всех устройствах аккаунта.';

  @override
  String get notificationSettingsSave => 'Сохранить изменения';

  @override
  String get notificationSettingsSaved => 'Изменения сохранены';

  @override
  String notificationSettingsSaveFailed(String reason) {
    return 'Не удалось сохранить изменения. $reason';
  }

  @override
  String get notificationSettingsConflict =>
      'Настройки изменились на другом устройстве. Проверьте актуальные значения и повторите попытку.';

  @override
  String get notificationSettingsChatForbidden =>
      'Изменить уведомления этого чата могут только его участники.';

  @override
  String get notificationSettingsTypeUnavailable =>
      'Этот тип уведомлений недоступен.';

  @override
  String get notificationTypeListingActivity => 'Активность в объявлениях';

  @override
  String get notificationTypeListingCancelled => 'Отмена объявлений';

  @override
  String get notificationTypeWaitlistJoined => 'Новые участники очереди';

  @override
  String get notificationTypeWaitlistCleared => 'Отмена очереди';

  @override
  String get notificationTypeWaitlistOpen =>
      'Свободные места для участников очереди';

  @override
  String get notificationTypeOffer => 'Предложения места из очереди';

  @override
  String get notificationTypeOfferExpired => 'Истечение предложений из очереди';

  @override
  String get notificationTypePurchaseConditions =>
      'Изменение условий совместной закупки';

  @override
  String get notificationTypePurchaseFixed => 'Фиксация совместной закупки';

  @override
  String get notificationTypePurchaseCancelled => 'Отмена совместной закупки';

  @override
  String get notificationTypePurchaseReminder =>
      'Напоминания о совместной закупке';

  @override
  String get notificationTypeWithdrawalRequested =>
      'Запросы на выход из закупки';

  @override
  String get notificationTypeWithdrawalDecided =>
      'Решения по выходу из закупки';

  @override
  String get notificationTypePurchasePayment => 'Оплата совместной закупки';

  @override
  String get notificationTypeMeetingProposed => 'Предложения о встрече';

  @override
  String get notificationTypeMeetingScheduled => 'Назначенные встречи';

  @override
  String get notificationTypeMeetingRescheduled => 'Перенос встреч';

  @override
  String get notificationTypeMeetingReminder => 'Напоминания о встречах';

  @override
  String get notificationTypeResponse => 'Новые отклики';

  @override
  String get notificationTypeBooking => 'Изменения бронирований';

  @override
  String get notificationTypeStatus => 'Изменения статусов';

  @override
  String get notificationTypeMessage => 'Новые сообщения в чатах';

  @override
  String get notificationTypeDeadline => 'Напоминания о сроках';

  @override
  String get notificationTypeModeration => 'Решения модераторов';

  @override
  String get notificationTypeEvent => 'Напоминания о мероприятиях';

  @override
  String get notificationTypeReturn => 'Напоминания о возврате';

  @override
  String notificationTypeOther(String type) {
    return 'Другой тип уведомления ($type)';
  }

  @override
  String get listingKindEvent => 'Мероприятие';

  @override
  String get eventCreate => 'Новое событие';

  @override
  String get eventEdit => 'Изменить событие';

  @override
  String get eventStartsAt => 'Начало';

  @override
  String get eventEndsAt => 'Окончание';

  @override
  String get eventLocation => 'Место';

  @override
  String eventLocationValue(String location) {
    return 'Место: $location';
  }

  @override
  String get eventCapacity => 'Лимит мест';

  @override
  String eventSeatsLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Осталось $count места',
      many: 'Осталось $count мест',
      few: 'Осталось $count места',
      one: 'Осталось $count место',
      zero: 'Мест нет',
    );
    return '$_temp0';
  }

  @override
  String get eventNoSeats => 'Мест нет';

  @override
  String get eventSignup => 'Записаться';

  @override
  String get eventRegistered => 'Вы записаны';

  @override
  String get eventQueued => 'Вы в очереди';

  @override
  String get eventJoinQueue => 'Встать в очередь';

  @override
  String get eventCancelSignup => 'Отменить запись';

  @override
  String get eventParticipants => 'Записавшиеся';

  @override
  String get eventParticipantRegistered => 'Записан';

  @override
  String get eventParticipantsEmpty => 'Пока никто не записался';

  @override
  String get eventSignupClosed => 'Запись закрыта';

  @override
  String get eventTimeInvalid =>
      'Мероприятие должно начинаться в будущем и заканчиваться после начала.';

  @override
  String eventTimeRange(String start, String end) {
    return '$start — $end';
  }

  @override
  String get eventCapacityInvalid => 'Лимит мест должен быть не меньше 1.';

  @override
  String eventCapacityBelowRegistered(int registered) {
    return 'Лимит не может быть меньше числа записавшихся: $registered.';
  }

  @override
  String get eventCapacityConflict =>
      'Нельзя уменьшить лимит мест ниже числа записавшихся.';

  @override
  String get moreActions => 'Ещё';

  @override
  String get listingKindExchange => 'Обменяю';

  @override
  String get feedCreateExchange => 'Создать «Обменяю»';

  @override
  String get exchangeCreateTitle => 'Новое объявление «Обменяю»';

  @override
  String get exchangeOfferTitle => 'Предложения';

  @override
  String get exchangeOfferFormTitle => 'Предложите свою вещь';

  @override
  String get exchangeOfferDescriptionLabel => 'Что вы предлагаете';

  @override
  String get exchangeOfferRequired => 'Опишите, что вы предлагаете.';

  @override
  String get exchangeOfferSend => 'Отправить предложение';

  @override
  String get exchangeOfferSent => 'Предложение отправлено.';

  @override
  String exchangeOfferMine(String description) {
    return 'Ваше предложение: $description';
  }

  @override
  String get exchangeOfferListEmpty => 'Предложений пока нет.';

  @override
  String get exchangeOfferAccept => 'Выбрать';

  @override
  String get exchangeOfferAccepted => 'Предложение выбрано.';

  @override
  String get exchangeOfferRejectedAnother => 'Автор выбрал другое предложение.';

  @override
  String get exchangeOfferDuplicate =>
      'Вы уже предложили вещь: дождитесь ответа автора.';

  @override
  String get exchangeOfferInvalid => 'Проверьте описание предложения.';

  @override
  String reservationTimeLeft(int hours, int minutes) {
    return 'До снятия брони: $hours ч $minutes мин';
  }

  @override
  String reservationTimeLeftMinutes(int minutes) {
    return 'До снятия брони: $minutes мин';
  }

  @override
  String get reservationTimeLeftSoon =>
      'Бронь снимается меньше чем через минуту.';

  @override
  String get reservationTimeLeftEnded => 'Срок брони истёк.';

  @override
  String get reservationMeetingHint =>
      'Назначьте встречу, чтобы сохранить бронь.';

  @override
  String reservationUntilMeeting(String time) {
    return 'Бронь продлена до встречи: $time';
  }

  @override
  String get reservationExpiredByDeadline =>
      'Бронь снята: встреча не назначена вовремя.';

  @override
  String exchangeOfferItem(String description) {
    return 'Предлагает: $description';
  }

  @override
  String get listingKindSkill => 'Навык';

  @override
  String get listingEditorDetails => 'Подробности';

  @override
  String get listingEditorVisibility => 'Кто увидит объявление';

  @override
  String get listingEditorPreview => 'Предпросмотр';

  @override
  String get listingEditorTerms => 'Условия участия';

  @override
  String get listingEditorFree => 'Безвозмездно';

  @override
  String get listingEditorCheckField => 'Проверьте значение.';

  @override
  String get listingEditorCategoryInvalid => 'Выберите доступную категорию.';

  @override
  String get helpEditorTask => 'Что нужно сделать?';

  @override
  String get skillDirection => 'Направление';

  @override
  String get skillCreateTitle => 'Новое объявление о навыке';

  @override
  String get skillDirectionTeach => 'Могу научить';

  @override
  String get skillDirectionLearn => 'Хочу научиться';

  @override
  String get skillDirectionRequired =>
      'Выберите, чему вы можете научить или хотите научиться.';

  @override
  String get skillPublished => 'Объявление о навыке опубликовано.';

  @override
  String get lessonOptionsTitle => 'Варианты времени';

  @override
  String get lessonPropose => 'Предложить занятие';

  @override
  String get lessonProposeTitle => 'Время занятия';

  @override
  String get lessonRepeat => 'Ещё занятие';

  @override
  String lessonRepeatTitle(String name) {
    return 'Ещё занятие с $name';
  }

  @override
  String lessonCounterpart(String name) {
    return 'С кем: $name';
  }

  @override
  String get lessonProposalNextStep =>
      'Другой участник увидит варианты и сможет подтвердить подходящее время.';

  @override
  String lessonOptionsHint(int min, int max) {
    return 'Выберите от $min до $max вариантов времени.';
  }

  @override
  String lessonOptionNumber(int number) {
    return 'Вариант $number';
  }

  @override
  String get lessonAddOption => 'Добавить вариант времени';

  @override
  String get lessonRemoveOption => 'Удалить вариант';

  @override
  String lessonOptionsTooFew(int min) {
    return 'Добавьте хотя бы $min варианта времени.';
  }

  @override
  String lessonOptionsTooMany(int max) {
    return 'Можно добавить не больше $max вариантов времени.';
  }

  @override
  String lessonOptionsInvalid(int min, int max) {
    return 'У занятия должно быть от $min до $max вариантов времени в будущем.';
  }

  @override
  String get lessonConflict => 'На занятие уже ответили. Обновите объявление.';

  @override
  String get lessonForbidden =>
      'Отвечать на занятие могут только автор и участник.';

  @override
  String get lessonOnline => 'Онлайн';

  @override
  String get lessonOffline => 'Очно';

  @override
  String get lessonOnlineSwitch => 'Онлайн-встреча';

  @override
  String get lessonPlaceLabel => 'Место занятия';

  @override
  String get lessonOptionProposed => 'Ждёт ответа';

  @override
  String get lessonOptionSelected => 'Выбран';

  @override
  String get lessonOptionDeclined => 'Отклонён';

  @override
  String get lessonOptionByYou => 'Ваш вариант';

  @override
  String get lessonOptionByParticipant => 'Вариант участника';

  @override
  String get lessonOptionByAuthor => 'Вариант автора';

  @override
  String get lessonAccept => 'Выбрать это время';

  @override
  String get lessonCounter => 'Предложить другое время';

  @override
  String get lessonCounterTitle => 'Другое время';

  @override
  String get lessonSend => 'Отправить';

  @override
  String get lessonSent => 'Занятие предложено.';

  @override
  String get lessonCounterSent => 'Предложено другое время.';

  @override
  String get lessonAccepted => 'Занятие назначено.';

  @override
  String get lessonRepeated => 'Ещё одно занятие предложено.';

  @override
  String get lessonNoOptions => 'Вариантов времени нет.';

  @override
  String get lessonAwaitingAnswer => 'Ждём ответа автора';

  @override
  String get lessonAwaitingYourAnswer => 'Ждёт вашего ответа';

  @override
  String get lessonAwaitingParticipant => 'Ждём ответа участника';

  @override
  String lessonResponseDue(String time) {
    return 'Ответить нужно до $time';
  }

  @override
  String get meetingOnline => 'Онлайн-встреча';

  @override
  String get listingKindHelp => 'Помощь';

  @override
  String get feedCreateHelp => 'Попросить помощь';

  @override
  String get helpCreateTitle => 'Новый запрос о помощи';

  @override
  String get helpPublished => 'Запрос о помощи опубликован.';

  @override
  String get helpDeadline => 'Актуален до';

  @override
  String get helpDeadlinePast => 'Выберите срок в будущем.';

  @override
  String get helpDeadlineInvalid =>
      'Срок должен быть в будущем и не позже срока жизни объявления.';

  @override
  String get helpRespond => 'Откликнуться';

  @override
  String get helpResponded => 'Отклик отправлен.';

  @override
  String get helpApplicationPending => 'Отклик ждёт решения автора.';

  @override
  String get helpReserve => 'Резерв';

  @override
  String get helpReserveNotice =>
      'Исполнитель уже выбран; вы остаётесь в резерве.';

  @override
  String get helpExecutor => 'Исполнитель';

  @override
  String get helpYouAreExecutor => 'Вы исполнитель.';

  @override
  String get helpSelectExecutor => 'Выбрать исполнителя';

  @override
  String get helpSelected => 'Исполнитель выбран.';

  @override
  String get helpConflict => 'Запрос уже изменился. Обновите объявление.';

  @override
  String get helpForbidden => 'Вы не можете действовать по этому запросу.';

  @override
  String get helpSelectionConflict =>
      'Отклики изменились. Обновите запрос, чтобы узнать, выбран ли уже исполнитель.';

  @override
  String get helpExecutorFound => 'Исполнитель выбран';

  @override
  String helpSelectedExecutor(String name) {
    return 'Исполнитель: $name';
  }

  @override
  String get helpResponsesClosed =>
      'Исполнитель уже выбран. Новые отклики закрыты.';

  @override
  String get helpRefreshRequest => 'Обновить запрос';

  @override
  String get helpViewResponses => 'К откликам';

  @override
  String get skillViewLessons => 'К занятиям';

  @override
  String get helpNoResponses => 'Откликов пока нет.';

  @override
  String get skillNoLessons => 'Занятий пока нет.';

  @override
  String get helpResponseSelectionHint =>
      'Выберите одного исполнителя. Остальные отклики останутся в резерве.';

  @override
  String get helpIncoming => 'Отклики';

  @override
  String helpDeadlineHint(int days) {
    return 'Не позже срока жизни объявления ($days дн.).';
  }

  @override
  String helpDeadlineTooLate(int days) {
    return 'Срок не может быть больше срока жизни объявления ($days дн.).';
  }

  @override
  String helpRelevantUntil(String date) {
    return 'Актуален до $date';
  }

  @override
  String get chatsEmptyTitle => 'Чатов пока нет';

  @override
  String get chatsPhotoPreview => 'Фото';

  @override
  String get chatsReconnecting =>
      'Восстанавливаем связь… Сохранённые чаты доступны.';

  @override
  String get chatSearchUpdating => 'Ищем сообщения…';

  @override
  String get chatSearchAnotherQuery => 'Попробуйте другое слово или фразу.';

  @override
  String get chatsTitle => 'Чаты';

  @override
  String get chatsEmpty =>
      'Напишите автору объявления, чтобы начать переписку.';

  @override
  String get chatsNoMessages => 'Сообщений пока нет';

  @override
  String get chatsUnnamed => 'Диалог';

  @override
  String get chatTitle => 'Чат';

  @override
  String get chatTyping => 'Печатает…';

  @override
  String get chatGroupTyping => 'Кто-то печатает…';

  @override
  String get chatsNoUnreadMessages => 'Нет непрочитанных сообщений';

  @override
  String chatsUnreadCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count непрочитанных сообщений',
      many: '$count непрочитанных сообщений',
      few: '$count непрочитанных сообщения',
      one: '$count непрочитанное сообщение',
    );
    return '$_temp0';
  }

  @override
  String get chatIncomingRead => 'Прочитано вами';

  @override
  String get chatOutgoingRead => 'Прочитано собеседником';

  @override
  String get chatGroupInputHint => 'Сообщение в группу';

  @override
  String get chatOpenContext => 'Открыть связанное объявление';

  @override
  String get chatListingContext => 'Связанное объявление';

  @override
  String get chatPhotoReady => 'Фото готово';

  @override
  String get chatEmpty => 'Сообщений пока нет. Напишите первым.';

  @override
  String get chatInputHint => 'Сообщение';

  @override
  String get chatSend => 'Отправить';

  @override
  String get chatVoiceRecord => 'Записать голосовое';

  @override
  String get chatVoicePermission => 'Разрешить доступ к микрофону';

  @override
  String get chatVoicePermissionWait => 'Ожидаем разрешение на микрофон';

  @override
  String get chatVoiceStart => 'Начинаем запись…';

  @override
  String get chatVoiceStop => 'Остановить запись';

  @override
  String get chatVoiceStopWait => 'Завершаем запись…';

  @override
  String get chatVoiceType => 'Голосовое сообщение';

  @override
  String get chatVoicePlay => 'Воспроизвести голосовое';

  @override
  String get chatVoicePause => 'Приостановить голосовое';

  @override
  String get chatVoicePosition => 'Позиция воспроизведения';

  @override
  String get chatVoiceDiscard => 'Удалить запись';

  @override
  String get chatVoiceRetry => 'Повторить';

  @override
  String get chatVoiceUnavailable =>
      'Голосовое недоступно. Попробуйте ещё раз.';

  @override
  String get chatVoiceSending => 'Отправляем голосовое…';

  @override
  String get chatVoiceNotDelivered =>
      'Отправка не подтверждена. Можно повторить.';

  @override
  String get chatMessageEmpty => 'Введите сообщение.';

  @override
  String chatMessageTooLong(int max) {
    return 'Сообщение длиннее $max символов.';
  }

  @override
  String get chatMessageSending => 'Отправляется…';

  @override
  String get chatMessageWaiting => 'Ждёт отправки';

  @override
  String get chatMessageFailed => 'Не отправлено';

  @override
  String get chatMessageRetry => 'Повторить';

  @override
  String get chatMessageDiscard => 'Удалить';

  @override
  String get chatLoadMoreFailed => 'Не удалось загрузить ещё диалоги.';

  @override
  String get chatLoadOlderFailed =>
      'Не удалось загрузить более ранние сообщения.';

  @override
  String get chatSyncFailed => 'Не удалось обновить чат.';

  @override
  String get chatLoadOlder => 'Показать ранее';

  @override
  String get chatStart => 'Написать сообщение';

  @override
  String get chatGroupOpen => 'Открыть групповой чат';

  @override
  String get chatGroupMembers => 'Участники';

  @override
  String get chatGroupOrganizer => 'Организатор';

  @override
  String get chatEventGroup => 'Чат мероприятия';

  @override
  String get chatPurchaseGroup => 'Чат закупки';

  @override
  String get chatGroupFormerMember => 'Бывший участник';

  @override
  String chatGroupLoadFailed(String error) {
    return 'Не удалось загрузить групповой чат. $error';
  }

  @override
  String get chatNotFound => 'Диалог недоступен';

  @override
  String get chatForbiddenAlumni =>
      'Выпускники могут писать только в существующие диалоги.';

  @override
  String get chatFailureConflict =>
      'Это сообщение уже отправлено с другим текстом.';

  @override
  String get chatFailureInvalid => 'Сообщение не отправлено: проверьте текст.';

  @override
  String get chatFailureRateLimited =>
      'Слишком много сообщений. Попробуйте позже.';

  @override
  String get chatFailureNetwork =>
      'Нет сети. Сообщение отправится, когда связь вернётся.';

  @override
  String get chatFailureForbidden => 'Вы не можете писать в этот диалог.';

  @override
  String get chatFailureUnauthorized => 'Сессия истекла. Войдите снова.';

  @override
  String get chatFailureServer => 'Сообщение не отправлено: сервер недоступен.';

  @override
  String get chatFailureUnexpected =>
      'Сообщение не отправлено. Попробуйте ещё раз.';

  @override
  String get chatSharedTitle => 'Общие вложения';

  @override
  String get chatSharedMedia => 'Медиа';

  @override
  String get chatSharedLinks => 'Ссылки';

  @override
  String get chatSharedSearch => 'Поиск по общим вложениям';

  @override
  String get chatSharedEmptyWindow =>
      'В этих сообщениях совпадений нет. Можно проверить более ранние.';

  @override
  String get chatSharedEmpty => 'Общие вложения не найдены.';

  @override
  String get chatSharedUnavailable => 'Общие вложения больше недоступны.';

  @override
  String get chatSharedRefreshHint => 'Обновите список или выполните поиск.';

  @override
  String get chatSharedOpenSource => 'Открыть исходное сообщение';

  @override
  String get chatSharedMore => 'Ещё';

  @override
  String get chatSharedClose => 'Закрыть';

  @override
  String chatSharedPhotos(int count) {
    return 'Фото: $count';
  }

  @override
  String get chatSearchTitle => 'Поиск в чатах';

  @override
  String get chatSearchHint => 'Слово или фраза';

  @override
  String get chatSharedFiles => 'Файлы';

  @override
  String get chatSharedFileSearch => 'Поиск по имени файла';

  @override
  String get chatSearchClear => 'Очистить поиск';

  @override
  String get chatSearchPrompt =>
      'Введите слово или фразу, чтобы найти сообщения в своих диалогах.';

  @override
  String chatSearchEmpty(String query) {
    return 'По запросу «$query» ничего не найдено.';
  }

  @override
  String get chatSearchFailed =>
      'Не удалось выполнить поиск. Попробуйте ещё раз.';

  @override
  String get chatSearchNetwork =>
      'Нет сети. Проверьте подключение и повторите поиск.';

  @override
  String get chatSearchTooLong => 'Запрос слишком длинный. Сократите его.';

  @override
  String get chatSearchLoadMore => 'Загрузить ещё';

  @override
  String get chatSearchLoadMoreFailed => 'Не удалось загрузить ещё результаты.';

  @override
  String get chatSearchMessageUnavailable =>
      'Найденное сообщение больше недоступно.';

  @override
  String get profileChats => 'Мои диалоги';

  @override
  String get listingKindPurchase => 'Совместная закупка';

  @override
  String get purchaseCreateTitle => 'Новая закупка';

  @override
  String get purchasePublished => 'Закупка опубликована.';

  @override
  String get purchasePrice => 'Цена за единицу';

  @override
  String get purchasePriceInvalid =>
      'Укажите положительную цену не более чем с двумя знаками после запятой.';

  @override
  String get purchaseMinUnits => 'Минимальный объём';

  @override
  String get purchaseMaxUnits => 'Максимальный объём';

  @override
  String get purchaseMinInvalid => 'Объём должен быть не меньше 1.';

  @override
  String purchaseMaxBelowMin(int min) {
    return 'Максимум не может быть меньше минимума ($min).';
  }

  @override
  String get purchaseCollectionDeadline => 'Сбор до';

  @override
  String get purchaseDeadlinePast => 'Выберите срок сбора в будущем.';

  @override
  String purchaseDeadlineTooLate(int days) {
    return 'Срок сбора не может быть позже $days дн.';
  }

  @override
  String get purchaseStageCollecting => 'Идёт сбор';

  @override
  String get purchaseStageFixed => 'Состав зафиксирован';

  @override
  String get purchaseStageCancelled => 'Закупка отменена';

  @override
  String purchaseUnitPriceValue(String price) {
    return 'Цена за единицу: $price';
  }

  @override
  String purchaseCollected(int taken, int limit) {
    return 'Набрано $taken из $limit ед.';
  }

  @override
  String purchaseMinimumValue(int min) {
    return 'Минимум для закупки: $min ед.';
  }

  @override
  String purchaseFixedUnitsValue(int units) {
    return 'Зафиксировано: $units ед.';
  }

  @override
  String purchaseCollectionDeadlineValue(String date) {
    return 'Сбор до $date';
  }

  @override
  String get purchaseShareTitle => 'Ваша доля';

  @override
  String purchaseShareAvailable(int available) {
    return 'Свободно: $available ед.';
  }

  @override
  String get purchaseShareInput => 'Сколько единиц';

  @override
  String purchaseShareAmount(String amount) {
    return 'Сумма: $amount';
  }

  @override
  String purchaseNewAmount(String amount) {
    return 'Новая сумма: $amount';
  }

  @override
  String get purchaseShareJoin => 'Записаться';

  @override
  String get purchaseShareJoined => 'Вы записались в закупку.';

  @override
  String get purchaseShareChange => 'Изменить долю';

  @override
  String get purchaseShareChanged => 'Доля изменена.';

  @override
  String get purchaseShareLeave => 'Выйти из закупки';

  @override
  String get purchaseShareLeft => 'Вы вышли из закупки.';

  @override
  String purchaseShareUnits(int units) {
    return 'Доля: $units ед.';
  }

  @override
  String get purchaseShareNoUnits => 'Свободных единиц не осталось.';

  @override
  String get purchaseUnitsPositive => 'Укажите хотя бы одну единицу.';

  @override
  String purchaseUnitsUnavailable(int available) {
    return 'Доступно только $available ед.';
  }

  @override
  String get purchaseLeaveApprovalRequired =>
      'После фиксации состава выход только с согласия организатора.';

  @override
  String get purchaseLeaveRequest => 'Запросить выход';

  @override
  String get purchaseLeaveRequestSent =>
      'Запрос на выход отправлен организатору.';

  @override
  String get purchaseLeaveRequestPending =>
      'Запрос на выход ждёт решения организатора.';

  @override
  String get purchaseLeaveCancel => 'Отменить запрос';

  @override
  String get purchaseLeaveRequestCancelled => 'Запрос на выход отменён.';

  @override
  String get purchaseCompositionTitle => 'Состав закупки';

  @override
  String get purchaseCompositionEmpty => 'Пока никто не записался.';

  @override
  String purchaseCompositionTotal(int units, String amount) {
    return 'Итого: $units ед. на $amount';
  }

  @override
  String get purchaseLeaveRequestedBy => 'Просит выйти';

  @override
  String get purchaseLeaveApprove => 'Разрешить выход';

  @override
  String get purchaseLeaveReject => 'Отклонить';

  @override
  String get purchaseLeaveApproved => 'Выход разрешён.';

  @override
  String get purchaseLeaveRejected => 'Запрос на выход отклонён.';

  @override
  String get purchaseShareExists => 'Вы уже участвуете в этой закупке.';

  @override
  String get purchaseVolumeInvalid => 'Проверьте цену и объёмы закупки.';

  @override
  String get purchaseDeadlineInvalid =>
      'Срок сбора должен быть в будущем и не позже срока жизни объявления.';

  @override
  String get purchaseLeaveRequestMissing => 'Запроса на выход нет.';

  @override
  String get purchaseNotFixed => 'Состав закупки ещё не зафиксирован.';

  @override
  String get purchaseCapacityConflict =>
      'Объём закупки уже изменился. Обновите карточку.';

  @override
  String get purchaseCollectionClosed => 'Сбор завершён.';

  @override
  String get purchaseManageShare => 'Доля меняется в карточке закупки.';

  @override
  String get profilePrivacy => 'Приватность';

  @override
  String get messagePolicyTitle => 'Кто может мне писать';

  @override
  String get messagePolicyIntro =>
      'Настройка действует на всех ваших устройствах.';

  @override
  String get messagePolicyAll => 'Все пользователи';

  @override
  String get messagePolicyAllHint =>
      'Любой студент или сотрудник может начать с вами личный диалог.';

  @override
  String get messagePolicyRelated => 'Только по объявлениям и взаимодействиям';

  @override
  String get messagePolicyRelatedHint =>
      'Писать могут только те, с кем у вас есть общее объявление или начатое взаимодействие.';

  @override
  String get blockedUsersTitle => 'Чёрный список';

  @override
  String get blockedUsersEmpty => 'В чёрном списке пока никого нет.';

  @override
  String get blockedUsersHint =>
      'После разблокировки снова действуют ваши настройки сообщений.';

  @override
  String blockedUsersBlockedAt(String date) {
    return 'В чёрном списке с $date';
  }

  @override
  String get blockedUsersMore => 'Загрузить ещё';

  @override
  String get blockedUsersUnblock => 'Разблокировать';

  @override
  String get chatBlock => 'Заблокировать';

  @override
  String get chatUnblock => 'Разблокировать';

  @override
  String get chatBlockTitle => 'Заблокировать пользователя?';

  @override
  String get chatBlockExplanation =>
      'Новые личные сообщения и отклики в обе стороны станут недоступны. Начатые взаимодействия и история диалога сохранятся.';

  @override
  String get chatBlockCancel => 'Отмена';

  @override
  String get chatBlocked => 'Пользователь заблокирован.';

  @override
  String get chatUnblocked => 'Пользователь разблокирован.';

  @override
  String get chatBlockedNotice =>
      'Вы заблокировали этого пользователя. Новые сообщения недоступны.';

  @override
  String get chatUnavailable =>
      'Личные сообщения с этим пользователем недоступны.';

  @override
  String get chatMessageEdited => 'изменено';

  @override
  String get chatReply => 'Ответить';

  @override
  String get chatReplyCancel => 'Отменить ответ';

  @override
  String get chatQuoteDeleted => 'Сообщение удалено';

  @override
  String get chatEdit => 'Редактировать';

  @override
  String get chatDelete => 'Удалить сообщение';

  @override
  String get chatEditTitle => 'Редактировать сообщение';

  @override
  String get chatDeleteTitle => 'Удалить сообщение?';

  @override
  String get chatDeleteExplanation =>
      'Текст исчезнет у собеседника. Скрытая копия хранится 30 дней только для жалоб.';

  @override
  String get chatCancel => 'Отмена';

  @override
  String get chatSave => 'Сохранить';

  @override
  String get chatEditFailed =>
      'Не удалось изменить сообщение. Попробуйте ещё раз.';

  @override
  String get chatDeleteFailed =>
      'Не удалось удалить сообщение. Попробуйте ещё раз.';

  @override
  String get chatMessageDeleted => 'Сообщение уже удалено.';

  @override
  String get chatMessageUnavailable => 'Сообщение больше недоступно.';

  @override
  String get chatActionForbidden => 'Действие недоступно: изменились права.';

  @override
  String get chatPhotoInvalid =>
      'Фото не обработано или устарело. Добавьте его заново.';

  @override
  String get chatPhotoExpired =>
      'Срок загрузки фото истёк. Добавьте его заново.';

  @override
  String get chatAttachmentAdd => 'Добавить вложение';

  @override
  String get chatDocumentChoose => 'Выбрать документ';

  @override
  String get chatDocumentRemove => 'Удалить документ';

  @override
  String get chatDocumentCancel => 'Отменить загрузку';

  @override
  String get chatDocumentRetry => 'Повторить отправку';

  @override
  String get chatDocumentUnsupported => 'Выберите файл PDF или TXT.';

  @override
  String get chatDocumentTooLarge => 'Размер файла не должен превышать 10 МиБ.';

  @override
  String get chatDocumentFailed =>
      'Не удалось подготовить или загрузить документ.';

  @override
  String get chatDocumentSave => 'Сохранить документ';

  @override
  String get chatDocumentSaveFailed => 'Не удалось сохранить документ.';

  @override
  String chatDocumentBytes(int size) {
    return '$size байт';
  }

  @override
  String chatDocumentPending(int count) {
    return 'Документов ожидает отправки: $count';
  }

  @override
  String get chatPhotoAdd => 'Прикрепить фото';

  @override
  String get chatPhotoFailed => 'Не удалось загрузить фото';

  @override
  String get chatPhotoWait => 'Дождитесь обработки фото.';

  @override
  String get chatPhotoFix => 'Уберите или повторите неудачные фото.';

  @override
  String get chatPhotosUnavailable => 'Фото недоступны.';

  @override
  String get chatYou => 'Вы';

  @override
  String get attendanceOrganizerRole => 'Организатор';

  @override
  String get attendanceParticipantRole => 'Участник';

  @override
  String get attendanceOnlineRequired =>
      'Чтобы отметить посещение, нужно подключение к сети.';

  @override
  String get attendanceFindParticipant => 'Найти участника';

  @override
  String get attendanceNoMatches => 'Нет подходящих отметок.';

  @override
  String get attendanceScanCamera => 'Сканировать QR-код';

  @override
  String get attendanceManualCode => 'Ввести код вручную';

  @override
  String get attendancePresent => 'Присутствие подтверждено';

  @override
  String get attendanceShowQr => 'Показать QR-код события';

  @override
  String get attendanceReloadEvent => 'Обновить событие';

  @override
  String get attendanceTitle => 'Отметка на мероприятии';

  @override
  String get attendanceManageAction => 'Отметка участников';

  @override
  String get attendanceOpenAction => 'Отметка на мероприятии';

  @override
  String get attendanceUnavailable => 'У этого мероприятия нет отметки.';

  @override
  String get attendanceModeTitle => 'Режим отметки';

  @override
  String get attendanceModeSelf => 'Участники отмечаются сами';

  @override
  String get attendanceModeScan => 'Организатор отмечает участников';

  @override
  String get attendanceModeSelfHint =>
      'Покажите код участникам: они введут его в приложении.';

  @override
  String get attendanceModeScanHint =>
      'Участник показывает личный код, вы отмечаете его.';

  @override
  String get attendanceModeMissing =>
      'Организатор ещё не выбрал режим отметки.';

  @override
  String attendanceWindowBefore(String time) {
    return 'Отметка откроется $time.';
  }

  @override
  String attendanceWindowOpen(String time) {
    return 'Отметка открыта до $time.';
  }

  @override
  String get attendanceWindowAfter =>
      'Отметка закрыта: мероприятие закончилось.';

  @override
  String get attendanceCodeTitle => 'Код организатора';

  @override
  String get attendanceCodeHint =>
      'Покажите этот код участникам: он обновляется автоматически.';

  @override
  String get attendanceParticipantCodeTitle => 'Ваш код';

  @override
  String get attendanceParticipantCodeHint =>
      'Покажите этот код организатору. Он обновляется автоматически.';

  @override
  String attendanceCodeExpires(int seconds) {
    return 'Код обновится через $seconds с.';
  }

  @override
  String get attendanceCodeCopy => 'Скопировать код';

  @override
  String get attendanceCodeRefresh => 'Показать новый код';

  @override
  String get attendanceCodeCopied => 'Код скопирован.';

  @override
  String get attendanceCodeRequired => 'Введите код.';

  @override
  String get attendanceOrganizerCodeLabel => 'Код организатора';

  @override
  String get attendanceParticipantCodeLabel => 'Личный код участника';

  @override
  String get attendanceSelfHint => 'Отсканируйте или введите код организатора.';

  @override
  String get attendanceScanHint => 'Введите личный код участника.';

  @override
  String get attendanceSubmitSelf => 'Отметить меня';

  @override
  String get attendanceSubmitScan => 'Отметить участника';

  @override
  String get attendanceSelfMarked => 'Вы отмечены на мероприятии.';

  @override
  String get attendanceSelfAlreadyMarked => 'Вы уже отмечены на мероприятии.';

  @override
  String attendanceScanMarked(String name) {
    return '$name: отметка поставлена.';
  }

  @override
  String attendanceScanAlreadyMarked(String name) {
    return '$name: уже отмечен.';
  }

  @override
  String get attendanceListTitle => 'Отметившиеся';

  @override
  String attendanceListCount(int count) {
    return 'Отмечено: $count';
  }

  @override
  String get attendanceListEmpty => 'Пока никто не отмечен.';

  @override
  String get attendanceRefreshList => 'Обновить список';

  @override
  String get attendanceRemoved => 'отметка снята';

  @override
  String get attendanceRemovedDone => 'Отметка снята.';

  @override
  String get attendanceRemove => 'Снять отметку';

  @override
  String get attendanceNoLongerRegistered => 'запись отменена';

  @override
  String get attendanceMethodSelf => 'Самоотметка';

  @override
  String get attendanceMethodScan => 'Сканирование';

  @override
  String get attendanceForbidden => 'Это может только организатор мероприятия.';

  @override
  String get attendanceNotRegistered =>
      'Отметиться может только записавшийся участник.';

  @override
  String get attendanceModeConflict =>
      'Мероприятие переключилось на другой режим отметки.';

  @override
  String get attendanceCodeInvalid => 'Код не подходит для этого мероприятия.';

  @override
  String get offlineQrAnotherCode => 'Использовать другой QR';

  @override
  String get offlineQrSavedScan => 'Сохранённый скан';

  @override
  String get offlineQrTitle => 'Офлайн-подтверждение';

  @override
  String get offlineQrEntry => 'Использовать QR без сети';

  @override
  String get offlineQrHint => 'Сканирует тот, у кого есть сеть.';

  @override
  String get offlineQrAndroidOnly => 'Офлайн-QR доступен на Android.';

  @override
  String get offlineQrPrepareTitle => 'Подготовьтесь заранее';

  @override
  String get offlineQrPrepare => 'Подготовить устройство';

  @override
  String get offlineQrPrepareHint =>
      'Подключитесь к интернету, чтобы подготовить устройство к показу офлайн-кодов.';

  @override
  String get offlineQrShow => 'Показать офлайн-QR';

  @override
  String get offlineQrShowHint => 'Покажите код собеседнику для сканирования.';

  @override
  String get offlineQrScan => 'Сканировать офлайн-QR';

  @override
  String get offlineQrScanHint => 'Наведите камеру на офлайн-QR собеседника.';

  @override
  String get offlineQrOnlineCode =>
      'Этот код нужно сканировать в онлайн-режиме.';

  @override
  String get offlineQrSwapRoles =>
      'Попросите собеседника показать офлайн-QR или поменяйтесь ролями, чтобы сканировал тот, у кого есть сеть.';

  @override
  String get offlineQrSave => 'Сохранить скан';

  @override
  String get offlineQrDiscard => 'Отмена';

  @override
  String get offlineQrConfirmHint =>
      'Проверьте действие перед сохранением скана для проверки сервером.';

  @override
  String get offlineQrPending => 'Ожидает отправки';

  @override
  String get offlineQrPendingHint =>
      'Скан сохранён на устройстве. Он отправится на сервер, когда восстановится связь.';

  @override
  String get offlineQrAlreadyConfirmed => 'Действие уже подтверждено';

  @override
  String get offlineQrConfirmed => 'Подтверждено сервером';

  @override
  String get offlineQrConfirmedHint =>
      'Откройте дело, чтобы увидеть его текущее состояние.';

  @override
  String get offlineQrRejected => 'Сканирование не принято';

  @override
  String get offlineQrRetryConnection => 'Проверить соединение';

  @override
  String get offlineQrOpenTask => 'Открыть дело';

  @override
  String get offlineQrCompleteAction => 'Подтверждение встречи';

  @override
  String get offlineQrHandoverAction => 'Подтверждение выдачи';

  @override
  String get offlineQrReturnAction => 'Подтверждение возврата';

  @override
  String get offlineQrKeyInvalid =>
      'Ключ устройства недействителен или отозван. Попросите собеседника показать новый код.';

  @override
  String get offlineQrConflict =>
      'Этот идентификатор подтверждения уже используется для другого кода. Попросите показать новый код.';

  @override
  String get offlineQrAcceptanceUnknown =>
      'Сервер не смог проверить время принятия дела. Проверьте его историю.';

  @override
  String offlineQrExpires(String time) {
    return 'Действует до $time';
  }

  @override
  String get attendanceCodeExpired => 'Код устарел. Попросите показать новый.';

  @override
  String get attendanceNotFound => 'У этого участника нет отметки.';

  @override
  String get qrConfirmationTitle => 'Подтверждение встречи';

  @override
  String get qrConfirmationHint =>
      'Один участник показывает код, второй сканирует или вводит его.';

  @override
  String get qrShowOpen => 'Показать QR-код';

  @override
  String get qrScanOpen => 'Сканировать QR-код';

  @override
  String get qrPresenterTitle => 'QR-код встречи';

  @override
  String get qrPresenterIntro =>
      'Покажите этот код второму участнику: он подтвердит встречу сканированием. Код обновляется автоматически.';

  @override
  String qrPresenterValidUntil(String time) {
    return 'Код действует до $time';
  }

  @override
  String get qrPresenterRefresh => 'Обновить код';

  @override
  String get qrPresenterCompleted => 'Встреча подтверждена по QR-коду.';

  @override
  String get qrPresenterAlreadyCompleted =>
      'Взаимодействие уже завершено другим способом.';

  @override
  String get qrPresenterNotAccepted =>
      'Подтвердить можно только принятое взаимодействие.';

  @override
  String get qrPresenterUnavailable =>
      'Это взаимодействие нельзя завершить по QR-коду.';

  @override
  String get qrScannerTitle => 'Сканирование QR-кода';

  @override
  String get qrScannerIntro =>
      'Наведите камеру на QR-код, который показывает второй участник.';

  @override
  String get qrScannerSending => 'Подтверждаем встречу…';

  @override
  String get qrScannerSuccess => 'Встреча подтверждена';

  @override
  String get qrScannerAlreadyConfirmed =>
      'Встреча уже подтверждена по QR-коду.';

  @override
  String get qrScannerAlreadyCompleted =>
      'Взаимодействие уже завершено другим способом.';

  @override
  String get qrScannerNotAccepted =>
      'Взаимодействие не принято и не может быть подтверждено.';

  @override
  String get qrScannerUnavailable =>
      'Это взаимодействие нельзя подтвердить по QR-коду.';

  @override
  String get qrScannerScanAgain => 'Сканировать другой код';

  @override
  String get qrScannerCameraDenied =>
      'Нет доступа к камере. Разрешите камеру в настройках приложения.';

  @override
  String get qrScannerCameraError => 'Не удалось включить камеру.';

  @override
  String get qrScannerCameraUnsupported =>
      'Сканирование камерой недоступно на этом устройстве.';

  @override
  String get qrScannerMalformed => 'Это не код подтверждения встречи.';

  @override
  String get qrScannerWrongInteraction =>
      'Код относится к другому взаимодействию.';

  @override
  String get qrScannerOwnCode =>
      'Это ваш код: покажите его второму участнику, а сканировать должен он.';

  @override
  String get qrScannerExpired =>
      'Срок действия кода истёк. Попросите показать новый.';

  @override
  String get qrScannerNotYetValid =>
      'Время кода опережает сервер. Попросите обновить код.';

  @override
  String get qrScannerBeforeAcceptance =>
      'Код сформирован до принятия взаимодействия. Попросите показать новый.';

  @override
  String get qrScannerUnknownKey =>
      'Ключ устройства не подходит. Попросите обновить код на устройстве показывающего.';

  @override
  String get qrScannerUsed =>
      'Этот код уже использован. Попросите показать новый.';

  @override
  String get qrScannerNotParticipant =>
      'Вы не участник этого взаимодействия и не можете его подтвердить.';

  @override
  String get qrScannerSameParticipant =>
      'Показывающий не может подтвердить собственный код.';

  @override
  String get qrScannerStageUnavailable =>
      'Сейчас подтверждается другой этап взаимодействия.';

  @override
  String get qrScannerAfterNoShow =>
      'Взаимодействие отмечено как несостоявшееся, этот код не подходит.';

  @override
  String get qrKeyConflict =>
      'Ключ устройства уже занят другой сессией. Попробуйте ещё раз.';

  @override
  String get qrDone => 'Готово';

  @override
  String qrCompletedAt(String time) {
    return 'Завершено $time';
  }

  @override
  String get noShowSummaryTitle => 'Встреча не состоялась';

  @override
  String get noShowSummaryHint =>
      'Отметьте, что встреча не состоялась: причина обязательна.';

  @override
  String get noShowSummaryWaiting => 'Отметка станет доступна позже.';

  @override
  String noShowOpensAt(String time) {
    return 'Отметить неявку можно с $time.';
  }

  @override
  String get noShowAction => 'Встреча не состоялась';

  @override
  String get noShowOpenResult => 'Посмотреть отметку';

  @override
  String get noShowScreenTitle => 'Встреча не состоялась';

  @override
  String get noShowIntro =>
      'Отметьте, что встреча не состоялась, если другой участник не пришёл. Причина обязательна и будет видна ему.';

  @override
  String get noShowBasisUnmarked => 'Отметок нет';

  @override
  String get noShowBasisMarked => 'Отметка участника';

  @override
  String get noShowBasisAutomatic => '«Не состоялось» по сроку';

  @override
  String get noShowBasisMutualDispute => 'Взаимные отметки: идёт спор';

  @override
  String get noShowBasisCompleted => 'Встреча состоялась';

  @override
  String noShowAt(String time) {
    return 'Отмечено: $time';
  }

  @override
  String noShowWindowOpen(String time) {
    return 'Отметить неявку можно до $time.';
  }

  @override
  String get noShowClosedMessage =>
      'Отметка неявки закрыта: взаимодействие уже перешло в «не состоялось».';

  @override
  String get noShowUnavailable =>
      'Для этого взаимодействия неявку отметить нельзя.';

  @override
  String get noShowReasonHint => 'Почему встреча не состоялась?';

  @override
  String get noShowReasonLabel => 'Причина';

  @override
  String get interactionReasonLabel => 'Причина';

  @override
  String get noShowAnswerLabel => 'Почему встреча всё-таки состоялась';

  @override
  String get noShowReasonRequired => 'Опишите причину неявки.';

  @override
  String get noShowMarkAction => 'Отметить неявку';

  @override
  String get noShowAnswerAction => 'Оспорить: встреча состоялась';

  @override
  String get noShowMarkedDone => 'Неявка отмечена.';

  @override
  String get noShowAnswerDone =>
      'Возражение записано: спор рассмотрит модератор.';

  @override
  String get noShowAlreadyMarked => 'Вы уже отметили эту встречу.';

  @override
  String get noShowNoAction => 'Сейчас вам нечего здесь сделать.';

  @override
  String get noShowDisputeOpenNotice =>
      'Оба участника отметили, что встреча не состоялась. Пока модератор не решит спор, неявки не учитываются.';

  @override
  String get noShowDisputeClosedNotice => 'Спор закрыт.';

  @override
  String get noShowLiftedAfterQr =>
      'Неявка снята: встреча подтверждена поздним QR-кодом.';

  @override
  String get noShowMarksTitle => 'Отметки';

  @override
  String get noShowMarksEmpty => 'Отметок пока нет.';

  @override
  String noShowMarkChargedTo(String name) {
    return 'Записано на: $name';
  }

  @override
  String noShowMarkBy(String name) {
    return 'Отметил: $name';
  }

  @override
  String get noShowMarkAutomatic => 'автоматическое правило';

  @override
  String get noShowMarkCounted => 'учитывается';

  @override
  String get noShowMarkDisputed => 'приостановлена спором';

  @override
  String get noShowMarkRemoved => 'снята';

  @override
  String noShowMarkReason(String reason) {
    return 'Причина: $reason';
  }

  @override
  String noShowRemovedAt(String time) {
    return 'снята $time';
  }

  @override
  String get noShowRefresh => 'Обновить';

  @override
  String get noShowChargedYou => 'вы';

  @override
  String get noShowForbidden =>
      'Неявку могут отметить только двое участников взаимодействия.';

  @override
  String get noShowTooEarly =>
      'Время встречи ещё слишком свежее: отметить неявку пока нельзя.';

  @override
  String get noShowStateConflict => 'Взаимодействие уже нельзя отметить.';

  @override
  String get noShowReasonInvalid => 'Причина пустая или слишком длинная.';

  @override
  String get eventNoShowTitle => 'Мероприятие не состоялось';

  @override
  String get eventNoShowAction => 'Мероприятие не состоялось';

  @override
  String get eventNoShowResultAction => 'Итог мероприятия';

  @override
  String get eventNoShowIntro =>
      'Записавшиеся участники решают, состоялось ли мероприятие. Если за несостоявшееся выскажется треть записей (с округлением вверх), неявку получает организатор.';

  @override
  String eventNoShowVotes(int votes, int threshold, int registered) {
    return 'Голоса: $votes из $threshold нужных · записей: $registered';
  }

  @override
  String eventNoShowVoteOpensAt(String time) {
    return 'Голосование откроется в $time.';
  }

  @override
  String eventNoShowVoteClosesAt(String time) {
    return 'Голосование идёт до $time.';
  }

  @override
  String get eventNoShowVoteWindowClosed =>
      'Голосование закрыто: прошло больше недели после мероприятия.';

  @override
  String get eventNoShowOptionalReason => 'Причина (необязательно)';

  @override
  String get eventNoShowReasonVisibility => 'Эту причину видите только вы.';

  @override
  String get eventNoShowVoteAction => 'Голосовать: не состоялось';

  @override
  String get eventNoShowVoted =>
      'Вы проголосовали, что мероприятие не состоялось.';

  @override
  String get eventNoShowVotedDone => 'Голос учтён.';

  @override
  String get eventNoShowNoVote => 'Голосовать сейчас нельзя.';

  @override
  String eventNoShowOrganizerCharged(String time) {
    return 'Вам начислена неявка: $time';
  }

  @override
  String get eventNoShowOrganizerClear => 'Неявка вам не начислена.';

  @override
  String get eventNoShowDisputeAction => 'Оспорить неявку';

  @override
  String eventNoShowDisputeUntil(String time) {
    return 'Оспорить можно до $time.';
  }

  @override
  String get eventNoShowDisputeOpen =>
      'Спор у модератора: пока решение не принято, неявка не учитывается.';

  @override
  String get eventNoShowDisputeResolved => 'Спор закрыт.';

  @override
  String get eventNoShowDisputeDone => 'Спор открыт.';

  @override
  String get eventNoShowParticipantMarksTitle => 'Неявки участников';

  @override
  String get eventNoShowParticipantMarksEmpty =>
      'Никому из участников неявка не начислена.';

  @override
  String get eventNoShowParticipant => 'участник';

  @override
  String get eventNoShowModerationNote =>
      'Спор решает модератор в панели модерации; решение в приложении пока не показывается.';

  @override
  String get eventNoShowNotRegistered =>
      'Голосовать может только записавшийся участник.';

  @override
  String get eventNoShowForbidden =>
      'Итог мероприятия видят организатор и записавшиеся участники.';

  @override
  String get eventNoShowUnavailable => 'Для этого мероприятия итог недоступен.';

  @override
  String get eventNoShowVoteClosed => 'Голосование закрыто.';

  @override
  String get eventNoShowDisputeClosed => 'Спор уже закрыт.';

  @override
  String get eventNoShowDisputeForbidden =>
      'Оспорить неявку может только организатор мероприятия.';

  @override
  String get eventNoShowDisputeUnavailable =>
      'Начисленной неявки, которую можно оспорить, нет.';

  @override
  String get noShowOtherParticipant => 'другой участник';

  @override
  String get noShowAnswerHint =>
      'Если встреча всё-таки состоялась, ответьте: это взаимное возражение, спор рассмотрит модератор.';

  @override
  String get noShowLoanUnavailable =>
      'Неявку в займе нельзя отметить: вещь уже передана. После срока возврата владелец отмечает «не вернули».';

  @override
  String get listingKindLoan => 'Одолжу';

  @override
  String get loanCreateTitle => 'Создать «Одолжу»';

  @override
  String get loanPeriodLabel => 'Срок возврата, дней';

  @override
  String loanPeriodHint(int max) {
    return 'От 1 до $max дней';
  }

  @override
  String loanPeriodInvalid(int max) {
    return 'Срок возврата — от 1 до $max дней';
  }

  @override
  String loanPeriodShort(int days) {
    return '$days дн.';
  }

  @override
  String loanPeriodValue(int days) {
    return 'Срок возврата: $days дн. после выдачи';
  }

  @override
  String loanPeriodFixed(int days) {
    return 'Срок возврата задан при публикации: $days дн.';
  }

  @override
  String get loanCardTitle => '«Одолжу»';

  @override
  String get loanStepAccepted => 'Принято';

  @override
  String get loanStepIssued => 'Выдано';

  @override
  String get loanStepReturned => 'Возвращено';

  @override
  String loanReturnDue(String time) {
    return 'Вернуть до $time';
  }

  @override
  String get loanOverdueChip => 'Просрочено';

  @override
  String get loanShowHandover => 'Показать QR выдачи';

  @override
  String get loanScanHandover => 'Сканировать QR выдачи';

  @override
  String get loanShowReturn => 'Показать QR возврата';

  @override
  String get loanScanReturn => 'Сканировать QR возврата';

  @override
  String get loanHandoverHint =>
      'При выдаче владелец показывает QR-код, заёмщик его сканирует.';

  @override
  String get loanReturnHint =>
      'При возврате заёмщик показывает QR-код, владелец его сканирует.';

  @override
  String get loanNotReturned => 'Вещь не возвращена';

  @override
  String loanNotReturnedUntil(String time) {
    return 'Доступно с $time';
  }

  @override
  String get loanNotReturnedConfirmTitle => 'Отметить «не возвращено»?';

  @override
  String get loanNotReturnedConfirmBody =>
      'Заёмщику будет засчитана неявка, и он сможет её оспорить. Вещь остаётся занятой, пока спор не решится.';

  @override
  String get loanNotReturnedConfirm => 'Отметить';

  @override
  String get loanNotReturnedKeep => 'Отмена';

  @override
  String get loanNotReturnedMarked =>
      'Владелец отметил, что вещь не возвращена.';

  @override
  String get loanBorrowerNoShow =>
      'Заёмщик не вернул вещь в срок: засчитана неявка.';

  @override
  String get loanDisputeOpen => 'Неявка оспорена: решение примет модератор.';

  @override
  String get loanDisputeWaiting =>
      'Заёмщик может оспорить неявку в течение окна спора.';

  @override
  String get loanDispute => 'Оспорить неявку';

  @override
  String get loanDisputeTitle => 'Оспаривание неявки';

  @override
  String get loanDisputeReason => 'Причина';

  @override
  String get loanDisputeReasonRequired => 'Опишите причину';

  @override
  String loanDisputeReasonInvalid(int max) {
    return 'Причина — не длиннее $max символов';
  }

  @override
  String get loanDisputeSend => 'Отправить';

  @override
  String get loanDisputeKeep => 'Отмена';

  @override
  String get loanDisputeClosed => 'Окно оспаривания уже закрыто.';

  @override
  String get loanDisputeForbidden =>
      'Оспорить неявку может только её участник.';

  @override
  String get loanNoShowUnavailable => 'Оспорить эту неявку нельзя.';

  @override
  String get loanQrAlreadyReturned => 'Вещь уже возвращена.';

  @override
  String get loanQrHandoverUnavailable =>
      'Выдача уже подтверждена или заём закрыт.';

  @override
  String get loanQrReturnUnavailable => 'Возврат возможен только после выдачи.';

  @override
  String loanNotReturnedTooEarly(String time) {
    return 'Отметить «не возвращено» можно с $time.';
  }

  @override
  String get loanNotReturnedLater => 'Отметить «не возвращено» пока нельзя.';

  @override
  String get loanNotReturnedForbidden =>
      'Отметить «не возвращено» может только владелец.';

  @override
  String get loanNotReturnedUnavailable =>
      'Отметить «не возвращено» можно только для выданной вещи.';

  @override
  String loanReturnedAt(String time) {
    return 'Возвращено $time';
  }

  @override
  String get loanQrHandoverPresenterTitle => 'QR-код выдачи';

  @override
  String get loanQrHandoverPresenterIntro =>
      'Покажите этот код заёмщику: он подтвердит получение вещи.';

  @override
  String get loanQrReturnPresenterTitle => 'QR-код возврата';

  @override
  String get loanQrReturnPresenterIntro =>
      'Покажите этот код владельцу: он подтвердит возврат вещи.';

  @override
  String get loanQrHandoverScanTitle => 'Сканирование выдачи';

  @override
  String get loanQrHandoverScanIntro =>
      'Наведите камеру на QR-код, который показывает владелец.';

  @override
  String get loanQrReturnScanTitle => 'Сканирование возврата';

  @override
  String get loanQrReturnScanIntro =>
      'Наведите камеру на QR-код, который показывает заёмщик.';

  @override
  String get loanQrHandoverDone => 'Выдача подтверждена.';

  @override
  String get loanQrReturnDone => 'Возврат подтверждён, заём завершён.';

  @override
  String get qrScannerLoanNotHandedOver => 'Сначала подтвердите выдачу вещи.';

  @override
  String get qrScannerLoanAlreadyIssued =>
      'Выдача уже подтверждена. Для возврата покажите или отсканируйте код возврата.';

  @override
  String get qrScannerLoanReturnMarked =>
      'Владелец отметил вещь не возвращённой; исход решит спор.';

  @override
  String get qrScannerLoanActionRequired =>
      'Займ подтверждается отдельно выдачей и возвратом.';

  @override
  String get timelineLoanHandedOver => 'Выдача вещи подтверждена';

  @override
  String get timelineLoanReturned => 'Возврат вещи подтверждён';

  @override
  String get timelineHandoverConfirmedByReturn =>
      'Выдача подтверждена возвратом';

  @override
  String get timelineLoanNotReturned => 'Вещь отмечена не возвращённой';

  @override
  String get reviewSummaryTitle => 'Отзыв о взаимодействии';

  @override
  String get reviewSummaryHint =>
      'Оцените звёздами и готовыми тегами; отзыв раскрывается взаимно.';

  @override
  String get reviewSummaryOrganizerHint =>
      'Участники оценивают организатора; вы отвечаете на их отзывы.';

  @override
  String get reviewSummaryAction => 'Открыть отзыв';

  @override
  String get reviewTitle => 'Отзыв';

  @override
  String get reviewIntro =>
      'Взаимные отзывы раскрываются после второго отзыва или по истечении срока.';

  @override
  String get reviewIntroOneWay =>
      'Участники мероприятия оценивают организатора; организатор отвечает на отзывы и свой не пишет.';

  @override
  String get reviewOwnTitle => 'Ваш отзыв';

  @override
  String get reviewTheirsTitle => 'Отзыв о вас';

  @override
  String get reviewTagsNone => 'Без тегов';

  @override
  String reviewRatingOf(int rating) {
    return '$rating из 5';
  }

  @override
  String get reviewTextLabel => 'Комментарий (необязательно)';

  @override
  String get reviewTextHint => 'Необязательно';

  @override
  String get reviewTagsLabel => 'Что запомнилось?';

  @override
  String get reviewRatingLabel => 'Как всё прошло?';

  @override
  String get reviewRatingRequired => 'Поставьте оценку от 1 до 5.';

  @override
  String get reviewSubmit => 'Отправить отзыв';

  @override
  String get reviewSave => 'Сохранить изменения';

  @override
  String get reviewEdit => 'Изменить отзыв';

  @override
  String get reviewSaved => 'Отзыв сохранён.';

  @override
  String get reviewWaiting => 'Ваш отзыв скрыт: ждём отзыв второй стороны.';

  @override
  String reviewWaitingUntil(String time) {
    return 'Отзыв станет виден после отзыва второй стороны или $time.';
  }

  @override
  String get reviewRevealed => 'Отзывы раскрыты; изменить свой больше нельзя.';

  @override
  String get reviewPublishedOwn => 'Ваш отзыв опубликован.';

  @override
  String reviewWindowMissed(String time) {
    return 'Окно отзыва закрылось $time, отзывов нет.';
  }

  @override
  String get reviewUnavailableNotCompleted =>
      'Отзыв можно оставить после завершения взаимодействия.';

  @override
  String get reviewUnavailableOrganizer =>
      'Вы организатор: участники оценивают вас, а вы можете ответить на их отзывы.';

  @override
  String get reviewUnavailable => 'Отзыв для этого взаимодействия недоступен.';

  @override
  String get reviewHiddenByModerator =>
      'Отзыв скрыт модератором; изменить его нельзя.';

  @override
  String get reviewRefresh => 'Обновить';

  @override
  String get reviewReplyTitle => 'Ответ на отзыв';

  @override
  String get reviewReplyLabel => 'Ответ';

  @override
  String get reviewReplyHint => 'Ответ публичный и единственный.';

  @override
  String get reviewReplyAction => 'Ответить';

  @override
  String get reviewReplyRequired => 'Напишите ответ.';

  @override
  String get reviewReplied => 'Ответ сохранён.';

  @override
  String reviewReplyBy(String name) {
    return 'Ответ: $name';
  }

  @override
  String get reviewTagOther => 'Другой тег';

  @override
  String get reviewTagPunctual => 'Пунктуально';

  @override
  String get reviewTagItemAsDescribed => 'Вещь как в описании';

  @override
  String get reviewTagFriendly => 'Дружелюбно';

  @override
  String get reviewTagClearCommunication => 'Понятно договорились';

  @override
  String get reviewTagFairOffer => 'Честное предложение';

  @override
  String get reviewTagItemInOrder => 'Вещь в порядке';

  @override
  String get reviewTagReturnedOnTime => 'Вернули вовремя';

  @override
  String get reviewTagClearExplanation => 'Понятно объясняет';

  @override
  String get reviewTagPatient => 'Терпеливо';

  @override
  String get reviewTagUseful => 'Полезно';

  @override
  String get reviewTagHelpedAsPromised => 'Помог как обещал';

  @override
  String get reviewTagResponsive => 'Быстро отвечает';

  @override
  String get reviewTagInteresting => 'Интересно';

  @override
  String get reviewTagWellOrganized => 'Хорошо организовано';

  @override
  String get reviewTagOrganizerPunctual => 'Организатор пунктуален';

  @override
  String get reviewTagAsDescribed => 'Как и было заявлено';

  @override
  String get reviewTagTransparentTerms => 'Прозрачные условия';

  @override
  String get reviewErrorForbidden =>
      'Отзыв может оставить только участник взаимодействия.';

  @override
  String get reviewErrorOneWay =>
      'Участники оценивают организатора; организатор не пишет отзыв.';

  @override
  String get reviewErrorUnavailable =>
      'Отзыв доступен только после завершения взаимодействия.';

  @override
  String get reviewErrorWindowClosed => 'Окно отзыва закрылось.';

  @override
  String get reviewErrorExists =>
      'Вы уже оставили отзыв об этом взаимодействии.';

  @override
  String get reviewErrorPublished => 'После раскрытия отзыв изменить нельзя.';

  @override
  String get reviewErrorHidden => 'Отзыв скрыт модератором.';

  @override
  String get reviewErrorRating => 'Оценка — целое число звёзд от 1 до 5.';

  @override
  String get reviewErrorTags => 'Эти теги не подходят к сценарию.';

  @override
  String get reviewErrorText => 'Текст отзыва слишком длинный.';

  @override
  String get reviewErrorReplyExists => 'На отзыв уже ответили.';

  @override
  String get reviewErrorReplyInvalid =>
      'Напишите ответ в пределах допустимой длины.';

  @override
  String get reviewErrorNotFound => 'Отзыв пока недоступен.';

  @override
  String get profileReviews => 'Отзывы';

  @override
  String get profileReputationAndReviews => 'Репутация и отзывы';

  @override
  String get profileOwnLimited =>
      'В публичном профиле видны только имя, тип аккаунта, рейтинг и отзывы.';

  @override
  String get profileUnsavedChanges => 'Данные кампуса не сохранены';

  @override
  String get profileUniversityEmailConfirmed => 'Почта вуза подтверждена';

  @override
  String get profileReputationTitle => 'Репутация';

  @override
  String get publicProfileTitle => 'Профиль';

  @override
  String get publicProfileLimited =>
      'Профиль выпускника или бывшего сотрудника: видны только рейтинг и отзывы.';

  @override
  String get publicProfileRating => 'Рейтинг';

  @override
  String publicProfileRatingValue(String rating, int count) {
    return '$rating из 5 · оценок: $count';
  }

  @override
  String get publicProfileFewReviews => 'Пока мало отзывов';

  @override
  String get publicProfileCounters => 'Взаимодействия';

  @override
  String get publicProfileCompleted => 'Завершено';

  @override
  String get publicProfileNoShows => 'Неявки';

  @override
  String get publicProfileCancelledAfterAcceptance => 'Отменено после принятия';

  @override
  String get publicProfileLateCancellations => 'Поздние отмены';

  @override
  String get publicProfileTags => 'Отмечают в отзывах';

  @override
  String publicProfileTagCount(String tag, int count) {
    return '$tag: $count';
  }

  @override
  String get publicProfileDetails => 'Учёба и проживание';

  @override
  String get publicProfileDetailsHidden =>
      'Общежитие, факультет и курс скрыты настройками приватности.';

  @override
  String get publicProfileDetailsEmpty => 'Профиль ещё не заполнен.';

  @override
  String get publicProfilePreview => 'Как мой профиль видят другие';

  @override
  String get detailsPolicyTitle => 'Кто видит общежитие, факультет и курс';

  @override
  String get detailsPolicyIntro =>
      'Настройка действует на всех ваших устройствах. Почта в профиле не показывается никому.';

  @override
  String get detailsPolicyStudents => 'Все студенты';

  @override
  String get detailsPolicyStudentsHint =>
      'Студенты видят их всегда; сотрудники и выпускники — после принятого взаимодействия с вами.';

  @override
  String get detailsPolicyRelated => 'Только участники общих взаимодействий';

  @override
  String get detailsPolicyRelatedHint =>
      'Видны только второй стороне взаимодействия, принятого автором объявления. Откликнувшиеся без принятия их не видят.';

  @override
  String get profileReputationFewRatings => 'Мало оценок';

  @override
  String profileReputationRating(num rating) {
    final intl.NumberFormat ratingNumberFormat =
        intl.NumberFormat.decimalPatternDigits(
          locale: localeName,
          decimalDigits: 2,
        );
    final String ratingString = ratingNumberFormat.format(rating);

    return 'Рейтинг $ratingString из 5';
  }

  @override
  String get profileReputationRatingUnavailable => 'Рейтинг недоступен';

  @override
  String profileReputationCompleted(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Завершённые взаимодействия: $countString';
  }

  @override
  String profileReputationNoShows(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Неявки: $countString';
  }

  @override
  String profileReputationCancelled(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Отмены после принятия: $countString';
  }

  @override
  String profileReputationLateCancellations(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return 'Поздние отмены: $countString';
  }

  @override
  String get profileReputationTags => 'Теги отзывов';

  @override
  String profileReputationTagCount(String tag, int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    return '$tag · $countString';
  }

  @override
  String get profileReviewsTitle => 'Отзывы обо мне';

  @override
  String get profileReviewsIntro =>
      'Опубликованные отзывы о вас. Скрытые и нераскрытые отзывы здесь не показываются.';

  @override
  String get profileReviewsEmpty => 'Пока нет опубликованных отзывов.';

  @override
  String get profileReviewsMore => 'Показать ещё';

  @override
  String get settingsPalette => 'Палитра';

  @override
  String get paletteLavender => 'Лаванда';

  @override
  String get paletteSage => 'Шалфей';

  @override
  String get paletteSky => 'Небо';

  @override
  String get palettePeach => 'Персик';

  @override
  String get shellHome => 'Главная';

  @override
  String get shellTasks => 'Мои дела';

  @override
  String get shellCreate => 'Создать';

  @override
  String get shellCreateLoading =>
      'Профиль пока недоступен. Повторите после его загрузки.';

  @override
  String get shellCreateUnavailable =>
      'Создание доступно действующим студентам и сотрудникам.';

  @override
  String get signInCommunityIntro =>
      'Закрытое сообщество для студентов и сотрудников нашего университета';

  @override
  String get signInCodeDelivery => 'Проверьте почту';

  @override
  String get signInPasteCode => 'Вставить код';

  @override
  String get profileCampusDetails => 'Данные кампуса';

  @override
  String get consentCurrentDocuments => 'Действующие документы';

  @override
  String get consentHistory => 'История согласий';

  @override
  String get consentHistoryLoading => 'Загрузка истории согласий';

  @override
  String get consentHistoryEmpty => 'Записей о согласиях пока нет';

  @override
  String get consentHistoryAccepted => 'Принято';

  @override
  String get consentHistoryRevoked => 'Отозвано';

  @override
  String consentDocumentVersion(int version) {
    return 'Версия $version';
  }

  @override
  String updateInstalledVersion(String version) {
    return 'Установленная версия: $version';
  }

  @override
  String get profilePhotoPickerFailed =>
      'Не удалось открыть фото. Проверьте разрешения и попробуйте ещё раз.';

  @override
  String get discoveryCampus => 'Весь кампус';

  @override
  String get discoveryArea => 'Область';

  @override
  String get discoveryKind => 'Тип объявления';

  @override
  String get discoveryCategory => 'Категория';

  @override
  String get discoveryFilters => 'Фильтры';

  @override
  String get discoveryApply => 'Применить фильтры';

  @override
  String get discoveryUnavailableFilter => 'Вариант недоступен';

  @override
  String get discoveryAreaLimited =>
      'В этой области вам доступны только объявления для всего университета.';

  @override
  String get discoveryExplore => 'Всё рядом';

  @override
  String get discoveryThingsHint => 'Отдать, взять или обменять';

  @override
  String get discoverySkillsHint => 'Делиться знаниями';

  @override
  String get discoveryHelpHint => 'Поддержать или попросить';

  @override
  String get discoveryEventsHint => 'Встречи, игры, лекции';

  @override
  String get discoveryPurchasesHint => 'Покупать вместе';

  @override
  String get discoveryThings => 'Вещи';

  @override
  String get discoverySkills => 'Навыки';

  @override
  String get discoveryHelp => 'Помощь';

  @override
  String get discoveryEvents => 'События';

  @override
  String get discoveryPurchases => 'Закупки';

  @override
  String get discoveryFeed => 'Лента кампуса';

  @override
  String get discoveryResults => 'Результаты';

  @override
  String get discoveryLoading => 'Загружаем объявления';

  @override
  String get discoveryLoadFailed => 'Не удалось загрузить объявления';

  @override
  String discoveryMoreFailed(String reason) {
    return 'Не удалось загрузить ещё. $reason';
  }

  @override
  String get discoveryEmptyFeed => 'Здесь появятся новые объявления.';

  @override
  String get discoveryEmptyResults =>
      'Попробуйте другой запрос или расширьте фильтры.';

  @override
  String get discoveryEmptyFavorites =>
      'Сохраните объявление, чтобы найти его здесь позже.';

  @override
  String get favoritesFilterEmpty => 'Нет сохранённых объявлений этого типа';

  @override
  String get favoritesFilterEmptyDescription =>
      'Выберите «Все типы», чтобы удалить недоступные объявления из избранного.';

  @override
  String get collectiveEditorDetails => 'Содержание';

  @override
  String get listingEditorScopeAndAudience => 'Видимость и аудитория';

  @override
  String get listingEditorRequired => 'Заполните это поле.';

  @override
  String listingEditorDraftRetained(String message) {
    return '$message Введённые данные сохранены в форме.';
  }

  @override
  String get listingEditorVersionChanged =>
      'Объявление изменилось. Посмотрите актуальную версию перед сохранением. Ваши правки остались в форме.';

  @override
  String get listingEditorViewVersion => 'Посмотреть актуальную версию';

  @override
  String get listingEditorLoadingVersion => 'Загружаем актуальную версию…';

  @override
  String get listingEditorCurrentVersion => 'Актуальная версия';

  @override
  String get listingEditorKeepDraft => 'Продолжить со своими правками';

  @override
  String get listingEditorReviewHint =>
      'Если продолжить со своими правками, следующее сохранение заменит изменяемые поля, показанные здесь.';

  @override
  String get eventEditorSchedule => 'Расписание';

  @override
  String get eventEditorVenue => 'Место проведения';

  @override
  String get eventEditorCapacity => 'Вместимость';

  @override
  String eventEditorRegistered(int count) {
    return 'Записано участников: $count';
  }

  @override
  String get eventEditorReadOnly =>
      'Название, описание и аудитория заданы при создании. Если время или место изменятся, участники получат уведомление.';

  @override
  String get purchaseEditorTerms => 'Цена и объём';

  @override
  String get purchaseEditorDirectPayment =>
      'Участники платят организатору напрямую.';

  @override
  String get publicationEditorScope => 'Роль и область публикации';

  @override
  String get publicationEditorRole =>
      'Старосты могут публиковать и закреплять объявления в назначенных областях.';

  @override
  String get publicationEditorFixedScope =>
      'Публикация остаётся в исходной области.';

  @override
  String get publicationEditorPermissionChanged =>
      'У вас больше нет права публиковать и закреплять объявления в этой области.';

  @override
  String get publicationEditorPin => 'Закрепление';

  @override
  String get publicationEditorUnpinned => 'Не закреплено';

  @override
  String get complaintAction => 'Пожаловаться';

  @override
  String get complaintTargetListing => 'Объявление';

  @override
  String get complaintTargetMessage => 'Сообщение в чате';

  @override
  String get complaintTargetReview => 'Отзыв';

  @override
  String get complaintTargetProfile => 'Профиль';

  @override
  String get complaintTargetOther => 'Материал';

  @override
  String get complaintReason => 'Причина жалобы';

  @override
  String get complaintNoReasons => 'Нет доступных причин для жалобы.';

  @override
  String complaintRule(String clause) {
    return 'Правила сообщества, пункт $clause';
  }

  @override
  String get complaintAttachments => 'Приложенные сообщения';

  @override
  String get complaintAttachmentsHint =>
      'Выберите другие загруженные сообщения, которые хотите приложить. Модератору будут доступны только приложенные сообщения.';

  @override
  String complaintEvidenceCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Приложено $count сообщения',
      many: 'Приложено $count сообщений',
      few: 'Приложено $count сообщения',
      one: 'Приложено $count сообщение',
    );
    return '$_temp0';
  }

  @override
  String get moderationViewDecision => 'Посмотреть решение';

  @override
  String get complaintReportedMessage =>
      'Сообщение, на которое вы жалуетесь · прикладывается всегда';

  @override
  String complaintPhotoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count фото',
      many: '$count фото',
      few: '$count фото',
      one: '$count фото',
    );
    return '$_temp0';
  }

  @override
  String get complaintComment => 'Комментарий (необязательно)';

  @override
  String get complaintSend => 'Отправить жалобу';

  @override
  String get complaintSending => 'Отправляем…';

  @override
  String complaintSent(String status) {
    return 'Жалоба принята. $status';
  }

  @override
  String get complaintReasonInvalid =>
      'Эта причина больше недоступна. Выберите другую.';

  @override
  String get complaintOwnContent =>
      'Пожаловаться можно только на чужой материал.';

  @override
  String get complaintMessagesInvalid =>
      'Часть приложенных сообщений недоступна или их слишком много. Попробуйте приложить меньше сообщений.';

  @override
  String get complaintCommentInvalid =>
      'Сократите комментарий и попробуйте снова.';

  @override
  String get complaintConflict =>
      'Этот запрос конфликтует с предыдущей жалобой. Перед повтором проверьте свои жалобы.';

  @override
  String get complaintsTitle => 'Жалобы и модерация';

  @override
  String get complaintsFiled => 'Мои жалобы';

  @override
  String get complaintsHidden => 'Скрытые материалы';

  @override
  String get complaintsFiledEmpty => 'Вы ещё не подавали жалобы.';

  @override
  String get complaintsHiddenEmpty =>
      'У вас нет материалов, скрытых до решения модератора.';

  @override
  String get complaintStatusOpen => 'На рассмотрении';

  @override
  String get complaintStatusConfirmed => 'Подтверждена';

  @override
  String get complaintStatusRejected => 'Отклонена';

  @override
  String get complaintStatusUnknown => 'Статус недоступен';

  @override
  String complaintFiledAt(String date) {
    return 'Подана $date';
  }

  @override
  String complaintReviewedAt(String date) {
    return 'Рассмотрена $date';
  }

  @override
  String complaintHiddenAt(String date) {
    return 'Скрыто $date';
  }

  @override
  String get complaintOpenListing => 'Открыть объявление';

  @override
  String get complaintsPrevious => 'Предыдущие жалобы';

  @override
  String get complaintsNext => 'Более ранние жалобы';

  @override
  String get complaintChooseMessages => 'Выбрать ещё сообщения';

  @override
  String get complaintUseMessages => 'Приложить выбранные';

  @override
  String get listingTrustTitle => 'Порог доверия';

  @override
  String get listingTrustMinimum => 'Минимум завершённых взаимодействий';

  @override
  String listingTrustMinimumValue(int count) {
    return 'Завершённых взаимодействий не меньше $count';
  }

  @override
  String get listingTrustNoShows => 'Без неоспоренных неявок';

  @override
  String get listingTrustFewReviews => 'Мало отзывов';

  @override
  String listingTrustRating(double rating) {
    final intl.NumberFormat ratingNumberFormat =
        intl.NumberFormat.decimalPatternDigits(
          locale: localeName,
          decimalDigits: 1,
        );
    final String ratingString = ratingNumberFormat.format(rating);

    return 'Рейтинг: $ratingString';
  }

  @override
  String listingTrustCompleted(int count) {
    return 'Завершено взаимодействий: $count';
  }

  @override
  String listingTrustNoShowCount(int count) {
    return 'Неоспоренных неявок: $count';
  }

  @override
  String get listingTrustDoesNotMeet => 'Не проходит порог доверия';

  @override
  String get listingTrustRejected =>
      'Вы не проходите порог доверия для этого объявления.';

  @override
  String get affiliationConfirmed => 'Подтверждено';

  @override
  String get affiliationUnconfirmed => 'Не подтверждено';

  @override
  String get affiliationExpired => 'Срок подтверждения истёк';

  @override
  String get affiliationRevoked => 'Подтверждение отозвано';

  @override
  String get affiliationNoArea => 'Область не указана';

  @override
  String get affiliationChooseArea =>
      'Укажите свою область в профиле, чтобы её подтвердить.';

  @override
  String get affiliationMethods =>
      'Если ваша университетская почта есть в официальном списке, принадлежность подтвердится автоматически. В остальных случаях покажите документ и код старосте. Если в вашей области нет старосты, покажите документ администратору.';

  @override
  String get affiliationAppealHint => 'Вы можете обжаловать это решение.';

  @override
  String get affiliationShowCode => 'Показать код старосте';

  @override
  String get affiliationRenewalCode => 'Показать код для продления';

  @override
  String get affiliationCodeInstructions =>
      'Покажите этот код и документ старосте. Код обновляется автоматически.';

  @override
  String get affiliationCodeExpired =>
      'Срок действия кода истёк. Попросите показать новый код и отсканируйте его.';

  @override
  String get affiliationCodeUsed => 'Этот код уже использован.';

  @override
  String get affiliationInvalidCode =>
      'Отсканируйте действительный код подтверждения принадлежности.';

  @override
  String get affiliationWrongArea =>
      'Это действие доступно только старосте этой области.';

  @override
  String get affiliationClaimChanged =>
      'Заявленная область изменилась. Попросите показать новый код.';

  @override
  String get affiliationStateChanged =>
      'Подтверждение недоступно в текущем состоянии. Проверьте статус в профиле.';

  @override
  String get affiliationFeedLocked =>
      'Подтвердите принадлежность, чтобы открыть ленту этой области.';

  @override
  String get affiliationHowToVerify => 'Как подтвердить';

  @override
  String get affiliationScan => 'Сканировать код подтверждения';

  @override
  String get affiliationScanInstructions =>
      'Наведите камеру на код подтверждения принадлежности.';

  @override
  String get affiliationCheckDocument =>
      'Перед подтверждением проверьте пропуск в общежитие или студенческий билет.';

  @override
  String get affiliationConfirm => 'Подтверждаю';

  @override
  String get affiliationScanAgain => 'Сканировать другой код';

  @override
  String get affiliationManagedClaims => 'Подтверждения в ваших областях';

  @override
  String get affiliationRevoke => 'Отозвать подтверждение';

  @override
  String get affiliationReason => 'Причина отзыва';

  @override
  String get affiliationReasonRequired => 'Укажите причину отзыва.';

  @override
  String get affiliationCancel => 'Отмена';

  @override
  String get affiliationRoster => 'Подтверждённые участники';

  @override
  String get affiliationRosterEmpty =>
      'В этой области нет подтверждённых участников.';

  @override
  String get confirmationCodeShow => 'Показать шестизначный код';

  @override
  String get confirmationCodeEnter => 'Ввести код';

  @override
  String get confirmationCodeShowHint =>
      'Покажите код другому участнику, чтобы он подтвердил этот этап.';

  @override
  String get confirmationCodeEnterHint => 'Его покажет другой участник.';

  @override
  String get confirmationCodeField => 'Код встречи';

  @override
  String get confirmationCodeCheck => 'Проверить код';

  @override
  String confirmationCodeCountdown(String time) {
    return 'Код истечёт через $time';
  }

  @override
  String get confirmationCodeEnded =>
      'Срок действия кода истёк. Получите новый код и покажите его другому участнику.';

  @override
  String get confirmationCodeRenew => 'Получить новый код';

  @override
  String get confirmationCodeInvalid =>
      'Проверьте код и введите актуальный код для этого этапа.';

  @override
  String get confirmationCodeExpired =>
      'Код больше не действует. Попросите другого участника показать новый код.';

  @override
  String get confirmationCodeEnterNew => 'Ввести новый код';

  @override
  String get confirmationCodeAttemptsExceeded =>
      'Попытки ввода кода для этого взаимодействия исчерпаны.';

  @override
  String get confirmationCodeOwn => 'Введите код другого участника.';

  @override
  String get confirmationCodeUnavailable =>
      'Для этого взаимодействия шестизначный код недоступен.';

  @override
  String get confirmationCodeHandover => 'Передача вещи';

  @override
  String get confirmationCodeReturn => 'Возврат вещи';

  @override
  String get confirmationCodePrompt => 'Введите шестизначный код';

  @override
  String get confirmationCodeScan => 'Сканировать камерой';

  @override
  String get reviewComposeTitle => 'Оставить отзыв';

  @override
  String get reviewPublishedLabel => 'Опубликован';

  @override
  String get reviewSending => 'Отправляем…';

  @override
  String get reviewEventPublication =>
      'Участники оценивают организатора. Отзыв о мероприятии публикуется сразу.';

  @override
  String get profileParticipantReviewsTitle => 'Отзывы участника';

  @override
  String get profileReviewsPublishedTitle => 'Отзывы о взаимодействиях';

  @override
  String get profileReviewsPublishedSubtitle =>
      'Опубликованные отзывы и ответы';

  @override
  String get profileReputationTrustTitle => 'Доверие в сообществе';

  @override
  String get profileReputationTrustBody =>
      'Отзывы помогают понять, как проходят взаимодействия в Кампусе.';

  @override
  String get profileReputationHow => 'Из чего складывается рейтинг';

  @override
  String get profileReputationPublishedTitle => 'Завершённые взаимодействия';

  @override
  String get profileReputationPublishedBody =>
      'Учитываются опубликованные оценки по завершённым взаимодействиям. Для оценок между одной парой действует месячный лимит.';

  @override
  String get profileReputationMeetingTitle => 'Подтверждённая встреча';

  @override
  String get profileReputationMeetingBody =>
      'Способ подтверждения взаимодействия влияет на вес оценки.';

  @override
  String get profileReputationRemoteTitle => 'Взаимодействие без встречи';

  @override
  String get profileReputationRemoteBody =>
      'Оценки за некоторые взаимодействия без очной встречи тоже учитываются, если выполнение подтверждено.';

  @override
  String get profileReputationEligibilityBody =>
      'Рейтинг появляется, когда накопится достаточно подходящих оценок. Их число может отличаться от числа опубликованных отзывов.';

  @override
  String profileReputationRatingCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Учтено оценок: $count',
      many: '$count оценок учтено',
      few: '$count оценки учтены',
      one: '$count оценка учтена',
    );
    return '$_temp0';
  }

  @override
  String get reviewExchangeScenario => 'Обмен вещами';

  @override
  String get reviewLoanScenario => 'Вещь во временное пользование';

  @override
  String get reviewGiveawayScenario => 'Передача вещи';

  @override
  String get reviewTextPlaceholder => 'Расскажите, как всё прошло';

  @override
  String get disputeTitle => 'Спор';

  @override
  String get disputeOpen => 'Открыть спор';

  @override
  String get disputeView => 'Открыть карточку спора';

  @override
  String get disputeReason => 'Суть спора';

  @override
  String get disputeReasonHint =>
      'Опишите, что произошло и почему вы оспариваете отметку.';

  @override
  String get disputeReasonRequired => 'Опишите причину спора.';

  @override
  String get disputeReasonInvalid => 'Укажите причину спора допустимой длины.';

  @override
  String get disputeSubmit => 'Отправить спор';

  @override
  String get disputeUnderReview => 'На рассмотрении';

  @override
  String get disputeUnderReviewDetail =>
      'Модераторы изучают ситуацию и примут решение.';

  @override
  String get disputeDecided => 'Принято решение';

  @override
  String get disputeDecidedDetail => 'Решение и его обоснование указаны ниже.';

  @override
  String get disputeDecisionTitle => 'Решение по спору';

  @override
  String get disputeDecisionOutcome => 'Итог';

  @override
  String get disputeDecisionPending => 'Ожидается';

  @override
  String get disputeTimeline => 'Хронология';

  @override
  String get disputeEarlierEvents => 'Предыдущие события';

  @override
  String get disputeOpened => 'Спор открыт';

  @override
  String get disputeNoShow => 'Неявка';

  @override
  String get disputeNoShowUnderReview => 'Неявка оспорена';

  @override
  String get disputeNotReturned => 'Невозврат вещи';

  @override
  String get disputeInteractionNotHeld => 'Взаимодействие не состоялось';

  @override
  String get disputeWrongSubject =>
      'Тип спора больше не соответствует отметке. Откройте актуальное событие.';

  @override
  String get disputeRequestChanged =>
      'Сервер уже получил запрос с другими данными. Откройте карточку события повторно.';

  @override
  String get disputePayment => 'Отметка об оплате доли';

  @override
  String get disputeOpenPayment => 'Оспорить отметку об оплате';

  @override
  String get disputeDecisionKeep => 'Отметка оставлена в силе';

  @override
  String get disputeDecisionLift => 'Неявка снята';

  @override
  String get disputeDecisionConfirmPayment => 'Оплата подтверждена';

  @override
  String get disputeDecisionRejectPayment => 'Отметка об оплате отклонена';

  @override
  String get disputeForbidden => 'У вас нет доступа к этому спору.';

  @override
  String get disputeUnavailable =>
      'По этому событию сейчас нельзя открыть спор.';

  @override
  String get disputeWindowClosed => 'Срок подачи спора истёк.';

  @override
  String get disputeTooEarly => 'Спор пока нельзя открыть.';

  @override
  String disputeAvailableAt(String time) {
    return 'Спор можно открыть с $time.';
  }

  @override
  String get disputeListingUnavailable =>
      'Объявление недоступно. Время указано по UTC.';

  @override
  String get disputeAttachments => 'Фотографии к спору';

  @override
  String get disputeAttachmentsWait =>
      'Дождитесь загрузки фотографий или удалите те, которые не удалось загрузить.';

  @override
  String get disputeAttachmentsInvalid =>
      'Удалите недоступные фотографии и загрузите их заново перед отправкой.';

  @override
  String get disputeAttachmentUnavailable => 'Эта фотография недоступна.';

  @override
  String get purchasePaymentToOrganiser => 'Оплата организатору';

  @override
  String get purchaseVerifyReceipt =>
      'Подтвердите получение оплаты за эту долю.';

  @override
  String get purchaseOpenPickup => 'Перейти к выдаче';

  @override
  String get purchaseOwnShareHeading => 'Моя доля';

  @override
  String get purchaseIssuedHistory => 'Запись доступна в истории.';

  @override
  String get purchaseWaitForOrganiser =>
      'Дождитесь подтверждения от организатора.';

  @override
  String get purchasePickupAfterPayment => 'Откройте детали выдачи.';

  @override
  String get purchaseVerifyHeading => 'Что проверяем';

  @override
  String purchasePaymentUnits(int units) {
    String _temp0 = intl.Intl.pluralLogic(
      units,
      locale: localeName,
      other: '$units доли',
      many: '$units долей',
      few: '$units доли',
      one: '$units доля',
    );
    return '$_temp0';
  }

  @override
  String get purchasePaymentTitle => 'Оплата и выдача';

  @override
  String get purchasePaymentDirect =>
      'Способ оплаты согласуйте с организатором.';

  @override
  String get purchasePaymentUnmarked => 'Оплата ещё не отмечена';

  @override
  String get purchasePaymentWaiting => 'Организатор проверяет оплату';

  @override
  String get purchasePaymentMarked => 'Участник отметил оплату';

  @override
  String get purchasePaymentApproved => 'Оплата подтверждена';

  @override
  String get purchasePaymentDeclined =>
      'Оплата отклонена. Её можно отметить повторно.';

  @override
  String get purchasePaymentDeclinedOwner => 'Оплата отклонена';

  @override
  String get purchasePaymentDisputed => 'Спор об оплате рассматривается';

  @override
  String get purchaseMarkPaid => 'Отметить оплату';

  @override
  String get purchaseConfirmPaid => 'Подтвердить оплату';

  @override
  String get purchaseRejectPaid => 'Отклонить оплату';

  @override
  String get purchaseDisputeAvailable => 'Можно открыть спор об оплате';

  @override
  String get purchaseShareIssued => 'Доля выдана';

  @override
  String get purchaseQrHint =>
      'Код может показать любой из двоих. Сканирует тот, у кого есть сеть.';

  @override
  String get purchasePickupTitle => 'Выдача';

  @override
  String get purchasePickupPlace => 'Место выдачи';

  @override
  String get purchaseStartPayment => 'Начать оплату';

  @override
  String get purchaseReschedulePickup => 'Перенести выдачу';

  @override
  String get purchaseRescheduleHint =>
      'Участники получат уведомление о переносе.';

  @override
  String get purchaseActualPrice => 'Фактическая цена за единицу';

  @override
  String get purchaseChangePrice => 'Изменить цену';

  @override
  String get purchasePriceReason => 'Причина изменения цены';

  @override
  String get purchasePriceReasonInvalid =>
      'Укажите причину и проверьте её длину.';

  @override
  String purchasePriceChangedReason(String reason) {
    return 'Цена изменилась: $reason';
  }

  @override
  String purchaseWithdrawalRemaining(int hours, int minutes) {
    return 'Выход без последствий доступен ещё $hours ч $minutes мин';
  }

  @override
  String get purchaseWithdrawalClosed => 'Окно выхода без последствий закрыто.';

  @override
  String get purchaseLeaveWithoutPenalty => 'Выйти без последствий';

  @override
  String get purchaseWithdrawalPaymentPending =>
      'Долю с отмеченной оплатой отменить нельзя.';

  @override
  String get purchaseRefundWarning =>
      'Перед отменой закупки верните все отмеченные оплаты.';

  @override
  String get purchaseRefundConfirmed => 'Я вернул все отмеченные оплаты';

  @override
  String get purchaseRefreshData => 'Обновить данные';

  @override
  String get purchaseRefreshPayment => 'Обновить статус оплаты';

  @override
  String get purchasePaymentChanged =>
      'Статус оплаты изменился. Обновите его перед повтором.';

  @override
  String get purchaseStalePayment => 'Показанный статус оплаты мог измениться.';

  @override
  String get accountAccessCheckTitle => 'Проверка доступа к аккаунту';

  @override
  String get accountAccessCheckBody =>
      'Проверьте доступ на сервере, чтобы продолжить работу с аккаунтом.';

  @override
  String get accountBlockTitle => 'Аккаунт заблокирован';

  @override
  String get accountBlockSignInBody =>
      'Войдите снова, чтобы проверить статус блокировки, подать апелляцию, выгрузить данные или удалить аккаунт.';

  @override
  String get accountBlockSignInAction => 'Войти снова';

  @override
  String get accountBlockBody =>
      'Доступ восстановится после того, как сервер подтвердит снятие блокировки.';

  @override
  String get accountBlockReason => 'Причина';

  @override
  String get accountBlockReasonUnavailable => 'Сервер не сообщил причину.';

  @override
  String get accountBlockEnd => 'Срок блокировки';

  @override
  String get accountBlockIndefinite => 'Бессрочно';

  @override
  String get accountBlockCheck => 'Проверить статус';

  @override
  String accountBlockCheckFailed(String message) {
    return 'Не удалось проверить статус аккаунта. $message';
  }

  @override
  String get appealsTitle => 'Апелляции';

  @override
  String get appealsEmpty => 'Здесь нет решений, которые можно обжаловать.';

  @override
  String get appealTitle => 'Апелляция';

  @override
  String get appealOriginalDecision => 'Исходное решение';

  @override
  String get appealOriginalReason => 'Основание исходного решения';

  @override
  String get appealContentHide => 'Скрытие контента';

  @override
  String appealHiddenTarget(String target) {
    return 'Скрытие контента: $target';
  }

  @override
  String get appealAffiliationRevocation =>
      'Отзыв подтверждения принадлежности';

  @override
  String get appealReasonUnavailable => 'Основание недоступно';

  @override
  String get appealOpenDecision => 'Обжаловать блокировку';

  @override
  String get appealYourReason => 'Ваше обоснование апелляции';

  @override
  String get appealReasonRequired => 'Укажите, почему вы обжалуете решение.';

  @override
  String get appealOnce =>
      'На каждое решение можно подать одну апелляцию. Решение по апелляции окончательное.';

  @override
  String get appealSubmit => 'Подать апелляцию';

  @override
  String get appealUnavailable => 'Это решение или апелляция вам недоступны.';

  @override
  String get appealAlreadyFiled => 'На это решение уже подана апелляция.';

  @override
  String get appealView => 'Открыть апелляцию';

  @override
  String get appealPending => 'На рассмотрении';

  @override
  String get appealUpheld => 'Апелляция удовлетворена';

  @override
  String get appealDismissed => 'Апелляция отклонена';

  @override
  String get appealFinalReason => 'Обоснование окончательного решения';

  @override
  String appealFiledAt(String time) {
    return 'Подана $time';
  }

  @override
  String appealDecidedAt(String time) {
    return 'Решение принято $time';
  }

  @override
  String appealDeadline(String time) {
    return 'Целевой срок рассмотрения: $time';
  }

  @override
  String appealOverdue(String time) {
    return 'Срок рассмотрения истёк $time';
  }

  @override
  String get eventSeatsReserved => 'Свободные места удерживаются для очереди.';

  @override
  String get eventQueueOffer =>
      'Подтвердите предложение, чтобы записаться на мероприятие.';

  @override
  String get purchaseQueueFixed =>
      'Состав зафиксирован. Освободившиеся единицы могут предложить участникам очереди.';

  @override
  String purchaseQueueRequested(int units) {
    return 'Запрошено единиц: $units';
  }

  @override
  String purchaseQueueOffer(int offered, int requested) {
    return 'Предложено единиц: $offered из $requested запрошенных';
  }

  @override
  String get dataExportTitle => 'Выгрузить мои данные';

  @override
  String get dataExportDescription =>
      'Запросите архив своих данных Кампуса в формате JSON. Когда он будет готов, мы пришлём письмо.';

  @override
  String get dataExportRequest => 'Запросить выгрузку';

  @override
  String get dataExportRefresh => 'Обновить статус';

  @override
  String get dataExportEmpty => 'Вы ещё не запрашивали выгрузку.';

  @override
  String get dataExportPending => 'Готовим архив';

  @override
  String get dataExportReady => 'Готов к скачиванию';

  @override
  String get dataExportFailed =>
      'Не удалось подготовить выгрузку. Можно запросить новый архив.';

  @override
  String get dataExportExpired => 'Срок хранения архива истёк';

  @override
  String get dataExportUnknown => 'Статус недоступен';

  @override
  String dataExportAvailableUntil(String date) {
    return 'Доступен до $date';
  }

  @override
  String get dataExportDownload => 'Скачать JSON';

  @override
  String get dataExportDownloadFailed =>
      'Не удалось открыть ссылку для скачивания. Попробуйте ещё раз.';

  @override
  String get dataExportLoadMore => 'Показать предыдущие выгрузки';

  @override
  String get skillTags => 'Теги';

  @override
  String get skillAddTag => 'Добавить тег';

  @override
  String get skillPreferredFormat => 'Предпочтительный формат';

  @override
  String get skillPreferredFormatHint =>
      'Формат каждого занятия можно выбрать отдельно.';

  @override
  String get skillFormatInPerson => 'Очно';

  @override
  String get skillFormatAny => 'Любой формат';

  @override
  String get helpLocation => 'Место';

  @override
  String get helpEditorLocation => 'Предполагаемое место (необязательно)';

  @override
  String get serviceListingSaved => 'Изменения сохранены';

  @override
  String get serviceListingSave => 'Сохранить изменения';

  @override
  String get serviceDraftDiscardBody => 'Удалить черновик с этого устройства?';

  @override
  String get serviceDraftOnDevice =>
      'Черновик сохранён на этом устройстве. Чтобы открыть его снова, выберите тот же тип объявления в меню «Создать».';

  @override
  String get serviceDraftOffline =>
      'Черновик можно сохранить на этом устройстве. Для публикации нужно подключение к сети.';

  @override
  String get serviceEditOffline =>
      'Подключитесь к сети, чтобы сохранить изменения.';

  @override
  String get serviceDraftRetryPending =>
      'Кампус пока не подтвердил публикацию. Повторите попытку, когда появится сеть.';

  @override
  String get serviceDraftRetryExpired =>
      'Не удалось вовремя подтвердить публикацию. Проверьте раздел «Мои объявления».';

  @override
  String get listingLocalDraftSaved => 'Черновик сохранён на устройстве.';

  @override
  String get listingLocalDraftSaveFailed =>
      'Не удалось сохранить черновик на устройстве.';

  @override
  String get listingLocalDraftDeleteFailed =>
      'Объявление сохранено. Не удалось удалить локальный черновик.';

  @override
  String get listingLocalPhotoRetry =>
      'Загрузите это фото снова перед публикацией.';

  @override
  String get listingLocalEventPhotos => 'Фотографии события';

  @override
  String get purchaseUnitLabel => 'Единица доли';

  @override
  String get purchaseUnitHint => 'Например, 1 пачка';

  @override
  String purchaseUnitValue(String unit) {
    return 'Одна единица доли: $unit';
  }

  @override
  String get annualStatusTitle => 'Подтвердить статус';

  @override
  String annualStatusDeadline(String date) {
    return 'Подтвердите почту вуза до $date включительно, чтобы сохранить доступ.';
  }

  @override
  String get annualStatusExplanation =>
      'Подтвердите статус кодом с почты вуза. Если срок истечёт, вы сможете завершить начатые взаимодействия и посмотреть историю. Создавать объявления и откликаться на новые смогут только пользователи с действующим статусом.';

  @override
  String get annualStatusChooseAddress =>
      'Выберите адрес почты вуза для получения кода.';

  @override
  String get annualStatusNoAddresses =>
      'Добавьте почту вуза в настройках аккаунта, чтобы подтвердить статус.';

  @override
  String get annualStatusConfirmed => 'Статус подтверждён.';

  @override
  String get annualStatusRestricted =>
      'Срок подтверждения статуса истёк. Вы можете завершить начатые взаимодействия и посмотреть историю. Подтвердите статус, чтобы создавать объявления и откликаться на новые.';

  @override
  String get assistantCopyCode => 'Копировать код';

  @override
  String get assistantGalleryBefore => 'Было';

  @override
  String get assistantGalleryAfter => 'Станет';

  @override
  String get assistantGalleryUnavailable =>
      'Фото недоступны или изменились. Запросите новый предпросмотр галереи.';

  @override
  String get assistantGalleryChoose => 'Выбрать фото';

  @override
  String get assistantGalleryApply => 'Применить изменения галереи';

  @override
  String get assistantGalleryEmpty => 'Нет прикреплённых фото';

  @override
  String get assistantGalleryCover => 'Обложка';

  @override
  String get assistantGallerySelectionHelp =>
      'Выберите обложку, измените порядок или открепите фото. Без подтверждения ничего не изменится.';

  @override
  String get assistantGallerySetCover => 'Сделать обложкой';

  @override
  String get assistantGalleryMoveUp => 'Переместить вверх';

  @override
  String get assistantGalleryMoveDown => 'Переместить вниз';

  @override
  String get assistantGalleryDetach => 'Открепить от объявления';

  @override
  String get assistantGalleryReset => 'Сбросить выбор';

  @override
  String get assistantGalleryReview => 'Предпросмотр изменений';

  @override
  String get assistantShareReview =>
      'Проверьте текст, прежде чем добавить его в черновик.';

  @override
  String get assistantShareTooLong =>
      'Два текста не помещаются вместе. Сначала сократите текущий черновик.';

  @override
  String get assistantShareAdd => 'Добавить в черновик';

  @override
  String get assistantShareKeep => 'Оставить черновик как есть';

  @override
  String get assistantSharePhotoReview =>
      'Проверьте фото перед добавлением в этот черновик.';

  @override
  String get assistantSharePhotoName => 'Полученное фото';

  @override
  String get assistantShareNoPhotoSlot =>
      'В черновике нет места для этого фото.';

  @override
  String get assistantSharePhotoBusy =>
      'Не удалось прочитать полученное фото. Выберите его ещё раз через «Прикрепить фото».';

  @override
  String get assistantShareDocumentUnavailable =>
      'Не удалось прочитать переданный документ. Попробуйте ещё раз через «Выбрать документ».';

  @override
  String get assistantPinLimit =>
      'Открепите одно сообщение в этом диалоге, чтобы закрепить другое.';

  @override
  String get assistantPinnedMessages => 'Закреплённые сообщения';

  @override
  String get assistantPinMessage => 'Закрепить сообщение';

  @override
  String get assistantUnpinMessage => 'Открепить сообщение';

  @override
  String get assistantPinsLatest => 'К последним сообщениям';

  @override
  String get assistantPinnedPhoto => 'Сообщение с фото';

  @override
  String get assistantPinnedReply => 'Ответ ассистента';

  @override
  String get assistantTitle => 'Ассистент';

  @override
  String get assistantOpen => 'Открыть ассистента';

  @override
  String get assistantPhotoEdit => 'Изменить фото';

  @override
  String get assistantPhotoEditFailed =>
      'Не удалось изменить фото. Попробуйте файл JPG, PNG или WebP меньшего размера.';

  @override
  String get assistantPhotoEditDrag => 'Выделите нужную область на фото.';

  @override
  String get assistantPhotoEditCrop => 'Обрезать';

  @override
  String get assistantPhotoEditRotate => 'Повернуть вправо';

  @override
  String get assistantPhotoEditMask => 'Скрыть детали';

  @override
  String get assistantPhotoEditUndo => 'Отменить правку';

  @override
  String get assistantPhotoEditApply => 'Применить выделение';

  @override
  String get assistantPhotoEditClearSelection => 'Снять выделение';

  @override
  String get assistantPhotoEditUse => 'Использовать изменённое фото';

  @override
  String get assistantPhotoAttach => 'Прикрепить фото';

  @override
  String get assistantPhoto => 'Прикреплённое фото';

  @override
  String get assistantPhotoUploading => 'Загрузка фотографий';

  @override
  String get assistantPhotoRejected =>
      'Фотография отклонена. Уберите отмеченный файл и выберите другое фото.';

  @override
  String get assistantPhotoFailed =>
      'Не удалось загрузить фотографии. Повторите отправку или уберите файл.';

  @override
  String get assistantPhotoAttaching => 'Прикрепляем фото…';

  @override
  String get assistantPhotoCreatePrivateDraft => 'Создать приватный черновик';

  @override
  String get assistantPhotoOpenPrivateDraft => 'Открыть приватный черновик';

  @override
  String get assistantPhotoDraftUnavailable =>
      'Этот приватный черновик больше недоступен.';

  @override
  String get assistantPhotoCheckStatus => 'Проверить статус';

  @override
  String get assistantPrompt => 'Сообщение ассистенту';

  @override
  String get assistantDictationStart => 'Диктовать на устройстве';

  @override
  String get assistantDictationStop => 'Остановить диктовку';

  @override
  String get assistantDictationProcessing => 'Обработка диктовки';

  @override
  String get assistantDictationUnavailable =>
      'Диктовка на устройстве недоступна. Сообщение можно набрать вручную.';

  @override
  String get assistantDictationPermission =>
      'Для диктовки разрешите доступ к микрофону в настройках Android или наберите сообщение.';

  @override
  String get assistantDictationNoSpeech =>
      'Речь не распознана. Попробуйте ещё раз или наберите сообщение.';

  @override
  String get assistantDictationTooLong =>
      'Диктовка превысит лимит сообщения. Попробуйте фразу покороче.';

  @override
  String get assistantReferenceStarter => 'Спросить справочник';

  @override
  String get assistantReferencePrompt => 'Справка: ';

  @override
  String get assistantAskAboutCard => 'Спросить ассистента';

  @override
  String get assistantContextLoading => 'Загружаем карточку…';

  @override
  String get assistantContextUnavailable =>
      'Карточка недоступна. Уберите её, чтобы отправить сообщение.';

  @override
  String get assistantContextRemove => 'Убрать карточку';

  @override
  String get assistantQuotePick => 'Цитировать ответ';

  @override
  String get assistantQuoteHelp =>
      'Выделите до 400 символов в одном фрагменте. Цитата добавится только в черновик.';

  @override
  String get assistantQuoteAttach => 'Добавить цитату';

  @override
  String get assistantQuoteRemove => 'Убрать цитату';

  @override
  String get assistantQuoteUnavailable =>
      'В этом ответе нет доступных фрагментов для цитирования.';

  @override
  String get assistantDocumentChoose => 'Выбрать документ';

  @override
  String get assistantDocumentTypes => 'Документы (PDF, DOCX, TXT)';

  @override
  String get assistantDocumentTooLarge =>
      'Документ слишком большой для предпросмотра.';

  @override
  String get assistantDocumentNoText =>
      'Не удалось прочитать текст. У PDF со сканами может не быть текстового слоя.';

  @override
  String get assistantDocumentUploadDisclosure =>
      'Выбранный файл отправится на сервер «Кампуса» для извлечения текста. «Кампус» не сохраняет оригинал и не отправляет его ИИ-модели. Модель получит только выбранный вами текст и только после нажатия «Отправить».';

  @override
  String get assistantDocumentPrivacy =>
      'Файл используется только для предпросмотра. При отправке ассистент получит только выбранный текст; он может появиться в ответе.';

  @override
  String assistantDocumentPage(int number) {
    return 'Страница $number';
  }

  @override
  String get assistantDocumentSelectPage => 'Выбрать эту страницу';

  @override
  String get assistantDocumentPreview => 'Предпросмотр текста';

  @override
  String get assistantDocumentUseSelection => 'Использовать выделенный текст';

  @override
  String get assistantDocumentUsePreview => 'Использовать весь этот текст';

  @override
  String get assistantDocumentSelected => 'Текст для прикрепления';

  @override
  String get assistantDocumentExcerptTooLong =>
      'Выбрано слишком много. Сократите отрывок.';

  @override
  String get assistantDocumentAttachSelection => 'Прикрепить выбранный текст';

  @override
  String get assistantDocumentRemove => 'Убрать отрывок документа';

  @override
  String get assistantEmpty =>
      'Задайте ассистенту вопрос, чтобы начать диалог.';

  @override
  String get assistantStarterEvents => 'Что сегодня в кампусе?';

  @override
  String get assistantStarterBookings => 'Покажи мои брони';

  @override
  String get assistantStarterRoom => 'Найди свободную аудиторию';

  @override
  String get assistantSend => 'Отправить сообщение';

  @override
  String get assistantStop => 'Остановить ответ';

  @override
  String get assistantResponseStopped =>
      'Ответ остановлен. Этот фрагмент виден только здесь.';

  @override
  String get assistantEditAndRetry => 'Изменить и повторить';

  @override
  String get assistantSpeechPlay => 'Прочитать ответ вслух';

  @override
  String get assistantSpeechPause => 'Приостановить чтение';

  @override
  String get assistantSpeechResume => 'Продолжить чтение';

  @override
  String get assistantSpeechStop => 'Остановить чтение';

  @override
  String get assistantSpeechUnavailable =>
      'Для этого языка нет доступного установленного голоса. Ответ можно прочитать на экране.';

  @override
  String get assistantSpeechTooLong =>
      'Этот ответ слишком длинный для чтения вслух.';

  @override
  String get assistantSpeechFormula => 'Формула показана на экране.';

  @override
  String get assistantSpeechCode => 'Код показан на экране.';

  @override
  String assistantSpeechFraction(String numerator, String denominator) {
    return '$numerator делить на $denominator';
  }

  @override
  String assistantSpeechSquareRoot(String radicand) {
    return 'квадратный корень из $radicand';
  }

  @override
  String get assistantSpeechPlus => 'плюс';

  @override
  String get assistantSpeechMinus => 'минус';

  @override
  String get assistantSpeechEquals => 'равно';

  @override
  String get assistantSpeechDivide => 'делить на';

  @override
  String get assistantSpeechMultiply => 'умножить на';

  @override
  String get assistantSpeechPower => 'в степени';

  @override
  String get assistantExportAnswer => 'Экспорт ответа';

  @override
  String get assistantExportScope =>
      'Только этот ответ или выбранная таблица. Адреса ссылок, вложения и карточки действий не включаются.';

  @override
  String get assistantExportPdf => 'Сохранить в PDF';

  @override
  String get assistantExportFormulaHint =>
      'Формулы сохраняются в виде читаемого исходного текста TeX.';

  @override
  String get assistantExportMarkdown => 'Сохранить в Markdown';

  @override
  String assistantExportTable(int number) {
    return 'Сохранить таблицу $number в CSV';
  }

  @override
  String get assistantExportFailed =>
      'Не удалось сохранить файл. Попробуйте ещё раз.';

  @override
  String get assistantExportTooLarge =>
      'Этот ответ слишком длинный для экспорта в файл.';

  @override
  String get assistantExportClose => 'Закрыть';

  @override
  String get assistantExportRemovedLink => '[ссылка скрыта]';

  @override
  String get assistantBookmarks => 'Сохранённое';

  @override
  String get assistantBookmarksEmpty => 'Нет сообщений в закладках';

  @override
  String get assistantBookmarkSave => 'Сохранить в закладки';

  @override
  String get assistantBookmarkSavePrompt => 'Сохранить запрос в закладки';

  @override
  String get assistantBookmarkSaveAnswer => 'Сохранить ответ в закладки';

  @override
  String get assistantBookmarkPrompt => 'Запрос';

  @override
  String get assistantBookmarkAnswer => 'Ответ ассистента';

  @override
  String get assistantBookmarkLabel => 'Название закладки (необязательно)';

  @override
  String get assistantBookmarkRename => 'Переименовать закладку';

  @override
  String get assistantBookmarkRemove => 'Убрать закладку';

  @override
  String get assistantBookmarkSaved => 'Сообщение сохранено';

  @override
  String get assistantBookmarksEarlier => 'Более ранние закладки';

  @override
  String get assistantBranch => 'Создать ветку отсюда';

  @override
  String get assistantBranchHelp =>
      'В новый личный чат попадёт доступный текст до этого сообщения, без фото и действий. Ассистент не получит нового запроса.';

  @override
  String get assistantBranchTitle => 'Название нового чата (необязательно)';

  @override
  String get assistantBranchCreate => 'Создать ветку';

  @override
  String get assistantSavedPhotos => 'Фото в этом диалоге';

  @override
  String get assistantAttachmentsEmpty =>
      'В этом диалоге нет сохранённых фото.';

  @override
  String get assistantAttachmentReuse => 'Прикрепить к черновику';

  @override
  String get assistantAttachmentUnavailable =>
      'Сохранённое фото больше недоступно. Удалите его и попробуйте снова.';

  @override
  String get assistantBookmarkLatest => 'К последним сообщениям';

  @override
  String get assistantBookmarkUnavailable =>
      'Это сохранённое сообщение больше недоступно.';

  @override
  String get assistantEarlier => 'Ранние сообщения';

  @override
  String get assistantClear => 'Очистить историю';

  @override
  String get assistantClearPrompt =>
      'Безвозвратно удалить этот диалог на всех ваших устройствах?';

  @override
  String get assistantYou => 'Вы';

  @override
  String get assistantResponding => 'Ассистент отвечает';

  @override
  String get assistantUnavailable =>
      'Ассистент временно недоступен. Попробуйте позже.';

  @override
  String get assistantQuota =>
      'Квота ИИ исчерпана. Попробуйте снова после её обновления.';

  @override
  String get assistantConsentRequired =>
      'Чтобы пользоваться ассистентом, разрешите передачу запросов поставщику ИИ.';

  @override
  String get assistantReviewConsent => 'Условия согласия';

  @override
  String get assistantProviderConsent => 'Передача данных поставщику ИИ';

  @override
  String get assistantConsentConfirm => 'Разрешить передачу поставщику ИИ';

  @override
  String get assistantBusy => 'Ассистент уже отвечает. Попробуйте чуть позже.';

  @override
  String get assistantCleared => 'История была очищена на другом устройстве.';

  @override
  String get assistantCrossBorderConfirm =>
      'Разрешить трансграничную передачу данных';

  @override
  String get assistantConversations => 'Диалоги ассистента';

  @override
  String get assistantConversationNew => 'Новый чат';

  @override
  String get assistantConversationSearch => 'Поиск по диалогам';

  @override
  String get assistantConversationEmpty => 'Диалоги не найдены';

  @override
  String get assistantConversationDefault => 'Основной диалог';

  @override
  String get assistantConversationUntitled => 'Диалог без названия';

  @override
  String get assistantConversationRename => 'Переименовать диалог';

  @override
  String get assistantConversationDelete => 'Удалить диалог';

  @override
  String get assistantConversationDeleteConfirm =>
      'Удалить этот диалог и его сообщения? Отменить действие нельзя.';

  @override
  String get assistantConversationName => 'Название диалога';

  @override
  String get assistantConversationSave => 'Сохранить название';

  @override
  String get assistantConversationMore => 'Показать ещё диалоги';

  @override
  String get assistantConversationDiscardTitle => 'Удалить черновик?';

  @override
  String get assistantConversationDiscardPrompt =>
      'Неотправленный текст и вложения в этом диалоге будут удалены.';

  @override
  String get assistantConversationDiscard => 'Удалить черновик';

  @override
  String get assistantTemporaryTitle => 'Временный чат';

  @override
  String get assistantTemporaryEnd => 'Завершить временный чат';

  @override
  String get assistantTemporaryRetryWarning =>
      'При повторной отправке квота может списаться ещё раз. Это будет новый запрос.';

  @override
  String get assistantTemporaryNotice =>
      'Только текст, без поиска и действий в Кампусе и без вложений. Диалог не добавляется в историю и очищается при выходе с экрана или сворачивании приложения. Провайдер ИИ обрабатывает текст и может хранить его по своим правилам. Кампус хранит данные об использовании и краткосрочные данные о повторах запросов.';

  @override
  String assistantReadCall(String name) {
    return 'Функция чтения: $name';
  }

  @override
  String get assistantListing => 'Открыть объявление';

  @override
  String get assistantListingEditBefore => 'Было';

  @override
  String get assistantListingEditAfter => 'Станет';

  @override
  String get assistantListingEditTitle => 'Название';

  @override
  String get assistantListingEditDescription => 'Описание';

  @override
  String get assistantListingEditApply => 'Применить изменения';

  @override
  String get assistantActionConfirm => 'Подтвердить';

  @override
  String get assistantPublishListing => 'Опубликовать';

  @override
  String get assistantOpenListing => 'Открыть объявление';

  @override
  String assistantMeetingGroupSize(int size) {
    return 'Размер группы: $size';
  }

  @override
  String assistantMeetingEnds(String end, String zone) {
    return 'Окончание: $end ($zone)';
  }

  @override
  String get assistantMeetingInvitation => 'Приглашение на встречу';

  @override
  String get assistantMeetingInvitationDraft => 'Черновик приглашения';

  @override
  String get assistantMeetingInvitationCopy => 'Скопировать приглашение';

  @override
  String get assistantMeetingInvitationCopied => 'Приглашение скопировано';

  @override
  String get assistantMeetingInvitationCopyFailed =>
      'Не удалось скопировать приглашение';

  @override
  String assistantMeetingInvitationText(
    String room,
    String start,
    String end,
    String url,
  ) {
    return 'Приглашаю на встречу: $room.\nС $start до $end.\nРасписание комнаты для участников Кампуса: $url';
  }

  @override
  String get assistantActionEdit => 'Изменить';

  @override
  String get assistantActionSendDraft => 'Отправить черновик';

  @override
  String get assistantActionOpenChat => 'Открыть чат';

  @override
  String get assistantActionOpenScreen => 'Открыть в Кампусе';

  @override
  String get assistantActionConfirmed => 'Подтверждено';

  @override
  String get assistantActionExecuted => 'Выполнено';

  @override
  String get assistantActionFailed => 'Действие не выполнено';

  @override
  String get assistantActionRejected => 'Отменено';

  @override
  String get assistantActionExpired => 'Срок предложения истёк';

  @override
  String get assistantActionJoinQueue => 'Встать в очередь, если нет мест';

  @override
  String get assistantActionSkipQueue => 'Не вставать в очередь, если нет мест';

  @override
  String assistantActionUnits(int units) {
    return 'Единиц: $units';
  }

  @override
  String assistantActionStart(String time, String zone) {
    return 'Начало: $time ($zone)';
  }

  @override
  String assistantActionInteraction(String id) {
    return 'Участие: $id';
  }

  @override
  String assistantActionChange(String action, String target) {
    return 'Измени предложение «$action» для $target. Что изменить: ';
  }

  @override
  String assistantActionChoice(String target) {
    return 'Выбираю $target. Продолжи с этим объявлением.';
  }

  @override
  String get bookingResources => 'Ресурсы кампуса';

  @override
  String get bookingMine => 'Мои брони ресурсов';

  @override
  String get bookingNoResources =>
      'В ваших областях пока нет доступных ресурсов.';

  @override
  String get bookingNoSlots => 'В этот день нет слотов.';

  @override
  String get bookingNoBookings => 'У вас пока нет броней ресурсов.';

  @override
  String get bookingBook => 'Забронировать слоты';

  @override
  String get bookingAvailable => 'Свободно';

  @override
  String get bookingUnavailable => 'Недоступно';

  @override
  String get bookingReservedByYou => 'Забронировано вами';

  @override
  String get bookingPreviousDay => 'Предыдущий день';

  @override
  String get bookingNextDay => 'Следующий день';

  @override
  String get bookingRefresh => 'Обновить слоты';

  @override
  String get bookingOneFewer => 'На один слот меньше';

  @override
  String get bookingOneMore => 'На один слот больше';

  @override
  String get bookingBack => 'Назад';

  @override
  String get bookingConfirm => 'Подтвердить бронь';

  @override
  String get bookingJoinQueue => 'Встать в очередь';

  @override
  String get bookingLeaveQueue => 'Выйти из очереди';

  @override
  String get bookingDecline => 'Отклонить предложение';

  @override
  String get bookingAccept => 'Принять предложение';

  @override
  String get bookingCancel => 'Отменить бронь';

  @override
  String get bookingCancelled => 'Отменена';

  @override
  String get bookingCancelConfirm =>
      'Отменить бронь и освободить все её слоты?';

  @override
  String get bookingBusy =>
      'Один из слотов уже недоступен. Выберите другой слот или встаньте на него в очередь.';

  @override
  String get bookingLimit =>
      'Бронь превышает дневной лимит или лимит слотов подряд.';

  @override
  String get bookingInvalid => 'Выберите свободные будущие слоты по сетке.';

  @override
  String get bookingQueueFree => 'Слот освободился. Его можно забронировать.';

  @override
  String get bookingAlreadyStarted => 'Эта бронь уже началась.';

  @override
  String get bookingOfferUnavailable =>
      'Это предложение из очереди уже недоступно.';

  @override
  String get bookingOfferNotification => 'Предложения из очереди на ресурс';

  @override
  String get bookingReminderNotification => 'Напоминания о брони ресурсов';

  @override
  String get bookingOpenResource => 'Открыть ресурс';

  @override
  String bookingTimeRange(String start, String end) {
    return '$start – $end';
  }

  @override
  String bookingQueuePosition(int position) {
    return 'Место в очереди: $position';
  }

  @override
  String bookingOfferUntil(String time) {
    return 'Предложено вам до $time';
  }

  @override
  String bookingSlotCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count слота',
      many: '$count слотов',
      few: '$count слота',
      one: '$count слот',
    );
    return '$_temp0';
  }

  @override
  String get listingPanePrompt =>
      'Выберите объявление, чтобы посмотреть подробности';

  @override
  String get chatPanePrompt => 'Выберите чат, чтобы посмотреть сообщения';

  @override
  String get keyboardHelpTitle => 'Горячие клавиши';

  @override
  String get keyboardMove => 'Перевести фокус вперёд или назад';

  @override
  String get keyboardActivate => 'Активировать элемент в фокусе';

  @override
  String get keyboardActivateKeys => 'Enter или пробел';

  @override
  String get keyboardDismiss => 'Закрыть диалог или панель';

  @override
  String get keyboardSearch => 'Поиск в ленте, каталоге или чатах';

  @override
  String get keyboardCreateKeys => 'Ctrl+Alt+N';

  @override
  String get listingKindLostAndFound => 'Бюро находок';

  @override
  String get lostFoundLost => 'Я потерял';

  @override
  String get lostFoundFound => 'Я нашёл';

  @override
  String get lostFoundItem => 'Вещь';

  @override
  String get lostFoundDocument => 'Документ';

  @override
  String get lostFoundDocumentType => 'Вид документа';

  @override
  String get lostFoundStudentId => 'Студенческий билет';

  @override
  String get lostFoundPass => 'Пропуск';

  @override
  String get lostFoundPassport => 'Паспорт';

  @override
  String get lostFoundOtherDocument => 'Другой документ';

  @override
  String get lostFoundPlace => 'Место';

  @override
  String get lostFoundDate => 'Дата потери или находки';

  @override
  String get lostFoundPhotosForbidden =>
      'В объявлении о документе видны его вид и место. Фотографии запрещены.';

  @override
  String get lostFoundClaim => 'Это моё';

  @override
  String get lostFoundReport => 'Я нашёл';

  @override
  String get lostFoundClaimDescription => 'Опишите, что вы потеряли';

  @override
  String get lostFoundClaimPrivacy =>
      'Описание увидите только вы и автор объявления.';

  @override
  String get lostFoundResponses => 'Отклики';

  @override
  String get lostFoundNoResponses => 'Откликов пока нет';

  @override
  String get lostFoundSelectOwner => 'Выбрать владельца';

  @override
  String get lostFoundAcceptFinder => 'Принять отклик';

  @override
  String get lostFoundSelected => 'Отклик выбран';

  @override
  String get lostFoundReserve => 'В резерве';

  @override
  String get lostFoundReject => 'Отклонить';

  @override
  String get lostFoundConflict =>
      'Объявление или отклик изменились. Обновите и попробуйте ещё раз.';

  @override
  String get pointsTitle => 'Тайм-банк';

  @override
  String get pointsMode => 'Условия участия';

  @override
  String get pointsModeFree => 'Бесплатно';

  @override
  String get pointsModePaid => 'За баллы';

  @override
  String get pointsDuration => 'Длительность в минутах';

  @override
  String get pointsDurationHint => '1 балл за час, шаг 30 минут';

  @override
  String get pointsDurationInvalid =>
      'Введите положительную длительность, кратную 30 минутам.';

  @override
  String pointsTerms(String amount) {
    return 'За баллы · $amount б.';
  }

  @override
  String pointsAvailable(String amount) {
    return 'Доступно · $amount б.';
  }

  @override
  String pointsBalanceSummary(String balance, String reserved) {
    return 'Баланс $balance · В резерве $reserved';
  }

  @override
  String pointsSelectionReserve(String amount) {
    return 'При принятии будут зарезервированы баллы: $amount.';
  }

  @override
  String pointsSelectionEarn(String amount) {
    return 'После завершения вы получите баллы: $amount.';
  }

  @override
  String get pointsInsufficient => 'Для резерва недостаточно доступных баллов.';

  @override
  String get pointsJournal => 'Журнал баллов';

  @override
  String get pointsJournalEmpty => 'Операций с баллами пока нет.';

  @override
  String get pointsLoadMore => 'Загрузить ещё операции';

  @override
  String get pointsEntryStart => 'Стартовый баланс';

  @override
  String get pointsEntryReserve => 'Баллы зарезервированы';

  @override
  String get pointsEntryRelease => 'Резерв снят';

  @override
  String get pointsEntryReceived => 'Баллы получены';

  @override
  String get pointsEntrySent => 'Баллы переведены';

  @override
  String get pointsEntryDelete => 'Баланс списан при удалении';

  @override
  String get pointsEntryOther => 'Операция с баллами';

  @override
  String get calendarSubscriptionTitle => 'Подписка на календарь';

  @override
  String get calendarSubscriptionHelp =>
      'Добавьте ссылку в свой календарь, чтобы получать изменения расписания и отмены. Любой, у кого есть ссылка, может увидеть ваше расписание. Перевыпуск отключает прежнюю ссылку.';

  @override
  String get calendarSubscriptionActive => 'Подписка включена';

  @override
  String get calendarSubscriptionDisabled => 'Подписка отключена';

  @override
  String get calendarLinkUnavailable =>
      'Перевыпустите ссылку, чтобы она была доступна на этом устройстве.';

  @override
  String get calendarCreateLink => 'Создать ссылку';

  @override
  String get calendarReplaceLink => 'Перевыпустить ссылку';

  @override
  String get calendarCopyLink => 'Копировать ссылку';

  @override
  String get calendarDisableLink => 'Отключить подписку';

  @override
  String get calendarLinkCopied => 'Ссылка на календарь скопирована';

  @override
  String get calendarAdd => 'Добавить в календарь';

  @override
  String get resourceManagementTitle => 'Мои ресурсы';

  @override
  String get resourceManagementForbidden =>
      'У вас нет областей для ведения ресурсов.';

  @override
  String get resourceManagementCreate => 'Создать ресурс';

  @override
  String get resourceManagementEdit => 'Изменить ресурс';

  @override
  String get resourceManagementArchived => 'В архиве';

  @override
  String get resourceManagementArchive => 'Архивировать ресурс';

  @override
  String get resourceManagementArchiveHint =>
      'Действующие брони сохранятся. Очередь будет закрыта.';

  @override
  String get resourceManagementSave => 'Сохранить';

  @override
  String get resourceManagementNameRu => 'Название на русском';

  @override
  String get resourceManagementNameEn => 'Название на английском';

  @override
  String get resourceManagementDescription => 'Описание';

  @override
  String get resourceManagementMeetingCapacity =>
      'Подтверждённое число мест в переговорной';

  @override
  String get resourceManagementMeetingCapacityHint =>
      'Оставьте пустым для оборудования или непроверенной комнаты.';

  @override
  String get resourceManagementMeetingCapacityInvalid =>
      'Введите целое положительное число мест.';

  @override
  String get resourceManagementArea => 'Область';

  @override
  String get resourceManagementStep => 'Длительность слота в минутах';

  @override
  String get resourceManagementConsecutive => 'Слотов подряд на человека';

  @override
  String get resourceManagementDaily => 'Слотов в сутки на человека';

  @override
  String get resourceManagementHours => 'Часы работы';

  @override
  String get resourceManagementAddHours => 'Добавить период работы';

  @override
  String get resourceManagementRemoveHours => 'Удалить период работы';

  @override
  String get resourceManagementDay => 'День недели';

  @override
  String get resourceManagementOpens => 'Открытие';

  @override
  String get resourceManagementCloses => 'Закрытие';

  @override
  String get resourceManagementTimeFormat => 'ЧЧ:ММ';

  @override
  String get resourceManagementTime =>
      'Введите время в формате ЧЧ:ММ. Конец дня — 24:00.';

  @override
  String get resourceManagementRequired => 'Обязательное поле';

  @override
  String get resourceManagementInteger => 'Введите целое число';

  @override
  String resourceManagementRetryAfter(String date) {
    return 'Текущие обязательства действуют до $date. После этого попробуйте сохранить изменения снова.';
  }

  @override
  String resourceManagementPending(String date) {
    return 'Изменение расписания или области запланировано на $date.';
  }

  @override
  String get disputePoints => 'Сумма баллов';

  @override
  String get disputeOpenPoints => 'Оспорить сумму';

  @override
  String get disputeDecisionReducePoints => 'Уменьшить перевод баллов';

  @override
  String get disputeDecisionCancelPoints => 'Отменить перевод баллов';

  @override
  String get pointsEntryCompensation => 'Корректировка по спору';

  @override
  String get timelinePointsMonthlyLimit => 'Применён месячный лимит баллов';

  @override
  String timelinePointsCredited(String credited, String reserved) {
    return 'Переведено $credited из $reserved баллов';
  }

  @override
  String disputePointsRefunded(String refunded, String requested) {
    return 'Возвращено баллов: $refunded из $requested';
  }

  @override
  String get disputePointsBalanceFloor => 'Доступный баланс ограничил возврат.';

  @override
  String get disputePointsAccountClosed =>
      'Возврат не выполнен, так как один из счетов закрыт.';

  @override
  String get listingKindRide => 'Поездка';

  @override
  String get rideCreate => 'Опубликовать поездку';

  @override
  String get rideEdit => 'Изменить поездку';

  @override
  String get rideEditorReadOnly =>
      'Название, описание и аудитория не меняются. Участники получат уведомление, если изменятся условия поездки.';

  @override
  String get rideDepartureTime => 'Время отправления';

  @override
  String get rideDeparturePlace => 'Место отправления';

  @override
  String get rideDestination => 'Место назначения';

  @override
  String rideDepartureValue(String value) {
    return 'Отправление: $value';
  }

  @override
  String rideDeparturePlaceValue(String value) {
    return 'Место сбора: $value';
  }

  @override
  String rideDestinationValue(String value) {
    return 'Место назначения: $value';
  }

  @override
  String get rideTimeInvalid => 'Время отправления должно быть в будущем.';

  @override
  String get rideCostNotice => 'Стоимость сервис не делит.';

  @override
  String get rideAttendanceTitle => 'Отметка на поездке';

  @override
  String get chatRideGroup => 'Чат поездки';

  @override
  String get rideNoShowAction => 'Поездка не состоялась';

  @override
  String get rideNoShowResultAction => 'Итог поездки';

  @override
  String get savedSearchesTitle => 'Сохранённые поиски';

  @override
  String get savedSearchSave => 'Сохранить поиск';

  @override
  String get savedSearchName => 'Название поиска';

  @override
  String get savedSearchRename => 'Переименовать поиск';

  @override
  String get savedSearchDelete => 'Удалить поиск';

  @override
  String get savedSearchDeleteConfirm => 'Удалить этот сохранённый поиск?';

  @override
  String get savedSearchEmpty =>
      'Сохраните поиск в ленте, и он появится здесь.';

  @override
  String get savedSearchSaved => 'Поиск сохранён';

  @override
  String get savedSearchLimit =>
      'Удалите сохранённый поиск, чтобы добавить новый.';

  @override
  String get notificationTypeSavedSearch =>
      'Новые объявления по сохранённым поискам';

  @override
  String get savedSearchOpen => 'Открыть поиск';

  @override
  String get telegramLinkAtSignIn => 'Привязать Telegram для следующих входов';

  @override
  String get telegramProfileTitle => 'Вход через Telegram';

  @override
  String get telegramProfileLinked => 'Аккаунт Telegram привязан';

  @override
  String get telegramProfileUnlinked =>
      'В следующий раз можно войти через этот аккаунт Telegram';

  @override
  String get telegramLink => 'Привязать';

  @override
  String get telegramUnlink => 'Отвязать';

  @override
  String get telegramLinkConflict =>
      'Этот аккаунт Telegram или Кампуса уже привязан. Можно войти только по коду из письма.';

  @override
  String get telegramLaunchInvalid =>
      'Чтобы привязать аккаунт, откройте Кампус заново из Telegram.';

  @override
  String get telegramSignInUnavailable =>
      'Вход через Telegram недоступен. Используйте код из письма.';

  @override
  String get foodReplacementLifetime => 'Новый срок актуальности еды (минуты)';

  @override
  String get foodLifetime => 'Срок актуальности еды (минуты)';

  @override
  String foodLifetimeLimit(int minutes) {
    return 'По умолчанию и максимум: $minutes мин';
  }

  @override
  String foodLifetimeInvalid(int minutes) {
    return 'Введите целое число от 1 до $minutes.';
  }

  @override
  String get foodWarning =>
      'Я понимаю, что Кампус не проверяет качество еды, а алкоголь, табак и лекарства запрещены.';

  @override
  String get foodWarningRequired =>
      'Подтвердите предупреждение о фудшеринге, чтобы опубликовать объявление.';

  @override
  String get foodTimeEnded => 'Срок актуальности еды истёк';

  @override
  String foodTimeLeftMinutes(int minutes) {
    return 'Еда доступна ещё $minutes мин';
  }

  @override
  String foodTimeLeftHours(int hours, int minutes) {
    return 'Еда доступна ещё $hours ч $minutes мин';
  }

  @override
  String get skillMatchesTitle => 'Подходящие пары';

  @override
  String get skillMatchesAll => 'Все пары';

  @override
  String get skillMatchesEmpty => 'Пока нет подходящих пар';

  @override
  String get skillMatchesHide => 'Не показывать';

  @override
  String skillMatchesSimilar(String skill, String viewerSkill) {
    return '$skill ≈ $viewerSkill';
  }

  @override
  String skillMatchesCan(String skills) {
    return 'Умеет: $skills';
  }

  @override
  String skillMatchesWants(String skills) {
    return 'Хочет научиться: $skills';
  }

  @override
  String get profileBadges => 'Бейджи';

  @override
  String get profileBadgeProgress => 'Прогресс по другим бейджам';

  @override
  String profileBadgeCount(int current, int target) {
    return '$current из $target';
  }

  @override
  String get profileBadgeBlockedByNoShows =>
      'Засчитанная неявка мешает получить бейдж.';

  @override
  String get notificationTypeBadgeAwarded => 'Получение бейджа';

  @override
  String get translateText => 'Перевести';

  @override
  String get showOriginalText => 'Показать оригинал';

  @override
  String get translationConsentRequired =>
      'Для перевода нужно согласие на передачу запросов ИИ-провайдеру.';

  @override
  String get translationQuotaExceeded => 'Квота ИИ исчерпана.';

  @override
  String get translationUnavailable => 'Перевод временно недоступен.';

  @override
  String get clubCatalogTitle => 'Клубы';

  @override
  String get clubCatalogSearch => 'Поиск по названию или описанию';

  @override
  String get clubCatalogSort => 'Сортировка';

  @override
  String get clubCatalogByActivity => 'Последняя публикация';

  @override
  String get clubCatalogByName => 'Название';

  @override
  String get clubCatalogEmpty => 'Клубы не найдены.';

  @override
  String get clubCatalogLoadMore => 'Загрузить ещё клубы';

  @override
  String clubCatalogPostCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count публикации',
      many: '$count публикаций',
      few: '$count публикации',
      one: '$count публикация',
    );
    return '$_temp0';
  }

  @override
  String get clubCatalogInactive => 'Неактивен';

  @override
  String get clubCatalogSimilar => 'Клубы с похожими названиями';

  @override
  String get communitiesTitle => 'Страницы сообществ';

  @override
  String get communitiesEmpty => 'Страниц пока нет';

  @override
  String get communityClub => 'Клуб';

  @override
  String get communityDormitory => 'Общежитие';

  @override
  String get communityFaculty => 'Факультет';

  @override
  String get communityFrozen => 'Заморожен';

  @override
  String get pageSubscribe => 'Подписаться';

  @override
  String get pageSubscribed => 'Вы подписаны';

  @override
  String pageSubscriberCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count подписчика',
      many: '$count подписчиков',
      few: '$count подписчика',
      one: '$count подписчик',
    );
    return '$_temp0';
  }

  @override
  String get subscriptionFeedTitle => 'Лента подписок';

  @override
  String get subscriptionFeedEmpty => 'Нет новых записей или объявлений';

  @override
  String get subscriptionFeedReload => 'Обновить ленту';

  @override
  String get subscriptionFeedMore => 'Показать ещё';

  @override
  String get subscriptionFeedLoadFailed => 'Не удалось загрузить ленту';

  @override
  String get subscriptionFeedOpenListing => 'Открыть объявление';

  @override
  String get subscriptionFeedOpenPage => 'Открыть страницу';

  @override
  String get subscriptionFeedWindow =>
      'Обновите ленту, чтобы начать просмотр заново.';

  @override
  String get pageSubscriptionsTitle => 'Мои подписки';

  @override
  String get pageSubscriptionsEmpty => 'У вас пока нет подписок на страницы.';

  @override
  String get pageSubscriptionsPrevious => 'Предыдущая страница';

  @override
  String get pageSubscriptionsNext => 'Следующая страница';

  @override
  String get notificationTypePagePublication =>
      'Новые публикации на страницах ваших подписок';

  @override
  String get notificationOpenPage => 'Открыть страницу';

  @override
  String get communityCreateClub => 'Создать клуб';

  @override
  String get communityName => 'Название';

  @override
  String get communityDescription => 'Описание';

  @override
  String get communityCover => 'Выбрать обложку';

  @override
  String get communityReplaceCover => 'Заменить обложку';

  @override
  String get communityPosts => 'Публикации';

  @override
  String get personalPageTitle => 'Личная страница';

  @override
  String get pageCommentPolicy => 'Кто может комментировать';

  @override
  String get pageMorePosts => 'Показать ещё публикации';

  @override
  String get pageEveryone => 'Все';

  @override
  String get pageSubscribers => 'Подписчики';

  @override
  String get pageNobody => 'Никто';

  @override
  String get pageCloseComments => 'Закрыть комментарии';

  @override
  String get pageOpenComments => 'Открыть комментарии';

  @override
  String get pageUnavailable => 'Страница недоступна.';

  @override
  String get communityNoPosts => 'Публикаций пока нет';

  @override
  String get communityListings => 'Объявления клуба';

  @override
  String get communityNoListings => 'Нет активных объявлений клуба';

  @override
  String get communityNewPost => 'Новая публикация';

  @override
  String get communityAddEditor => 'Назначить соредактора';

  @override
  String get communityRemoveEditor => 'Снять соредактора';

  @override
  String get communityOfferTransfer => 'Предложить передачу клуба';

  @override
  String get communityTransferPending => 'Ожидается принятие передачи клуба';

  @override
  String get communityUserId => 'ID пользователя';

  @override
  String get communityAccept => 'Принять передачу';

  @override
  String get communityCancel => 'Отмена';

  @override
  String get communitySave => 'Сохранить';

  @override
  String get communityEdit => 'Изменить публикацию';

  @override
  String get communityDelete => 'Удалить';

  @override
  String get communityDeletePost => 'Удалить публикацию?';

  @override
  String get communityDeleteClub => 'Удалить клуб';

  @override
  String get communityRetry => 'Повторить';

  @override
  String get communityHidden => 'Скрыто модерацией';

  @override
  String get communityHide => 'Временно скрыть';

  @override
  String get communityHideReason => 'Причина скрытия';

  @override
  String get communityEdited => 'Изменено';

  @override
  String get communityPinned => 'Закреплено';

  @override
  String get communityClosed => 'Комментарии закрыты';

  @override
  String get communityPinUntil => 'Закрепить до';

  @override
  String get communityUnpin => 'Снять закрепление';

  @override
  String get communityPostBody => 'Текст публикации';

  @override
  String get communityClubTag => 'Отметка клуба';

  @override
  String get communityNoClubTag => 'Без отметки клуба';

  @override
  String get complaintTargetPublication => 'Публикация сообщества';

  @override
  String get communityClubEvent => 'Опубликовать мероприятие клуба';

  @override
  String get communityNoEditableClubs =>
      'У вас нет клубов, где вы можете редактировать публикации.';

  @override
  String get telegramBotTitle => 'Уведомления в Telegram';

  @override
  String get telegramBotConnected => 'Подключены';

  @override
  String get telegramBotDisconnected =>
      'Подключите бота, чтобы получать уведомления в Telegram.';

  @override
  String get telegramBotPaused => 'Доставка приостановлена';

  @override
  String get telegramBotConsentRequired =>
      'Разрешите трансграничную передачу данных, чтобы подключить бота.';

  @override
  String get telegramBotConnect => 'Подключить Telegram-бота';

  @override
  String get telegramBotDisconnect => 'Отключить бота';

  @override
  String get telegramBotNewLink => 'Получить новую ссылку';

  @override
  String get telegramBotConsentSettings => 'Настройки согласий';

  @override
  String get telegramBotOpen => 'Открыть в Telegram';

  @override
  String get telegramBotOpenFailed =>
      'Не удалось открыть Telegram. Попробуйте ещё раз.';

  @override
  String get telegramBotRefresh => 'Проверить подключение';

  @override
  String get telegramBotCode => 'Код от бота';

  @override
  String get telegramBotConfirm => 'Подтвердить подключение';

  @override
  String get telegramBotInvalidCode => 'Код подключения неверен или просрочен.';

  @override
  String get forumTitle => 'Форум';

  @override
  String get forumSearch => 'Поиск по обсуждениям';

  @override
  String get forumEmptySections => 'Нет доступных разделов';

  @override
  String get forumEmptyTopics => 'Темы не найдены';

  @override
  String get forumEmptyReplies => 'Пока нет ответов';

  @override
  String get forumNewTopic => 'Новая тема';

  @override
  String get forumEditTopic => 'Изменить тему';

  @override
  String get forumTopicTitle => 'Заголовок темы';

  @override
  String get forumText => 'Текст';

  @override
  String get forumReplies => 'Ответы';

  @override
  String get forumReply => 'Ответить';

  @override
  String get forumEditReply => 'Изменить ответ';

  @override
  String get forumSolved => 'Вопрос решён';

  @override
  String get forumSolve => 'Отметить как решённый';

  @override
  String get forumUnsolve => 'Снять отметку о решении';

  @override
  String get forumClosed => 'Закрыта';

  @override
  String get forumClose => 'Закрыть тему';

  @override
  String get forumReopen => 'Открыть тему';

  @override
  String get forumHidden => 'Скрыто модерацией';

  @override
  String get forumPin => 'Закрепить тему';

  @override
  String get forumUnpin => 'Открепить тему';

  @override
  String get forumPinUntil => 'Закрепить до конца дня';

  @override
  String forumPinUntilDate(String date) {
    return 'Закреплено до $date';
  }

  @override
  String get forumReport => 'Пожаловаться';

  @override
  String get forumConfirmDelete => 'Удалить эту запись?';

  @override
  String get forumDeletedReply => 'Комментарий удалён';

  @override
  String get forumQuoteUnavailable => 'Комментарий недоступен';

  @override
  String get forumPreviousPage => 'Предыдущая страница';

  @override
  String get forumNextPage => 'Следующая страница';

  @override
  String get forumTopicReplyNotification => 'Ответы на ваши темы форума';

  @override
  String get forumCommentReplyNotification =>
      'Ответы на ваши комментарии на форуме';

  @override
  String get complaintTargetComment => 'Комментарий';

  @override
  String get campusReferenceTitle => 'Справочник по кампусу';

  @override
  String get campusReferenceQuestion => 'Ваш вопрос';

  @override
  String get campusReferenceAsk => 'Спросить';

  @override
  String get campusReferenceTextResults => 'Результаты полнотекстового поиска';

  @override
  String get campusReferenceNoAnswer => 'В правилах и на форуме ответа нет.';

  @override
  String get campusReferenceAskForum => 'Спросить на форуме';

  @override
  String get campusReferenceOfficial => 'Официальный источник';

  @override
  String get campusReferenceCommunity => 'Ответ сообщества';

  @override
  String get campusReferenceChooseSection => 'Выберите раздел форума';

  @override
  String campusReferenceVersion(int version) {
    return 'Версия $version';
  }

  @override
  String get forumAcceptedReply => 'Принятый ответ';

  @override
  String get forumAcceptReply => 'Принять ответ';

  @override
  String get weeklyDigestTitle => 'Еженедельный дайджест';

  @override
  String get weeklyDigestInApp => 'Дайджест в приложении';

  @override
  String get weeklyDigestEmail => 'Дайджест по почте';

  @override
  String get weeklyDigestEmailLanguage => 'Язык письма с дайджестом';

  @override
  String get weeklyDigestEvents => 'Ближайшие мероприятия';

  @override
  String get weeklyDigestPurchases => 'Открытые совместные закупки';

  @override
  String get weeklyDigestTopics => 'Популярные обсуждения общежития';

  @override
  String get weeklyDigestEmptySection => 'Нет записей';

  @override
  String get weeklyDigestLoadFailed => 'Не удалось открыть дайджест';

  @override
  String weeklyDigestReplies(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ответа',
      many: '$count ответов',
      few: '$count ответа',
      one: '$count ответ',
    );
    return '$_temp0';
  }

  @override
  String get discussionSummary => 'Кратко о главном';

  @override
  String get discussionSummaryClose => 'Закрыть';

  @override
  String get discussionSummaryConsent =>
      'Разрешите передачу запросов ИИ-провайдеру, чтобы получить пересказ.';

  @override
  String get discussionSummaryQuota =>
      'Лимит запросов к ИИ исчерпан. Попробуйте позже.';

  @override
  String get discussionSummaryUnavailable => 'ИИ-пересказ недоступен.';

  @override
  String get chatSummarySettings => 'Настройки ИИ-пересказа чата';

  @override
  String get chatSummarySwitch => 'Включить ИИ-пересказ';

  @override
  String get chatSummarySharing =>
      'Когда участник запрашивает пересказ, последние сообщения отправляются ИИ-провайдеру с заменой имён участников.';

  @override
  String get chatSummaryAvailable => 'В чате доступен ИИ-пересказ';

  @override
  String get chatSummaryEnabledEvent => 'В чате включили ИИ-пересказ';

  @override
  String get chatSummaryDisabledEvent => 'В чате выключили ИИ-пересказ';

  @override
  String get campusSearchField => 'Поиск по кампусу';

  @override
  String get campusSearchListings => 'Объявления';

  @override
  String get campusSearchEmpty => 'Ничего не найдено';

  @override
  String get communityNewPoll => 'Новый опрос';

  @override
  String get pollQuestion => 'Вопрос';

  @override
  String pollOption(int number) {
    return 'Вариант $number';
  }

  @override
  String get pollAddOption => 'Добавить вариант';

  @override
  String get pollRemoveOption => 'Удалить вариант';

  @override
  String get pollAnonymous => 'Анонимный опрос';

  @override
  String get pollOpen => 'Открытый опрос';

  @override
  String get pollMultiple => 'Разрешить несколько вариантов';

  @override
  String get pollAllowChanges => 'Разрешить смену голоса';

  @override
  String get pollDeadline => 'Установить срок';

  @override
  String get pollClearDeadline => 'Убрать срок';

  @override
  String get pollFutureDeadline => 'Выберите срок в будущем.';

  @override
  String pollEndsAt(String date) {
    return 'До $date';
  }

  @override
  String get pollEnded => 'Голосование завершено';

  @override
  String get pollChooseSingle => 'Выберите один вариант.';

  @override
  String get pollChooseMultiple => 'Выберите один или несколько вариантов.';

  @override
  String pollOptionVotes(int count) {
    return 'Голосов: $count';
  }

  @override
  String pollYourChoice(int count) {
    return 'Ваш выбор · Голосов: $count';
  }

  @override
  String pollTotalVotes(int count) {
    return 'Всего проголосовало: $count';
  }

  @override
  String get pollYouVoted => 'Вы голосовали';

  @override
  String get pollVote => 'Голосовать';

  @override
  String get pollChangeVote => 'Изменить голос';

  @override
  String pollVoters(String option) {
    return 'Кто выбрал «$option»';
  }

  @override
  String get pollNoVoters => 'Нет участников для показа';

  @override
  String get pollPreviousVoters => 'Предыдущая страница';

  @override
  String get pollNextVoters => 'Следующая страница';

  @override
  String get pollCloseVoters => 'Закрыть';

  @override
  String get chatReact => 'Поставить реакцию';

  @override
  String get chatReactionLike => 'Нравится';

  @override
  String get chatReactionLove => 'Люблю';

  @override
  String get chatReactionLaugh => 'Смешно';

  @override
  String get chatReactionWow => 'Удивление';

  @override
  String get chatReactionSad => 'Грустно';

  @override
  String get chatReactionFailed =>
      'Не удалось обновить реакцию. Попробуйте ещё раз.';

  @override
  String chatReactionCountLabel(String reaction, int count) {
    return '$reaction: $count';
  }

  @override
  String get chatPinsTitle => 'Закреплённые сообщения';

  @override
  String get chatPinsEmpty => 'Нет закреплённых сообщений';

  @override
  String get chatPinsUnavailable => 'Закреплённые сообщения недоступны.';

  @override
  String chatPinnedMessage(int sequence) {
    return 'Сообщение $sequence';
  }

  @override
  String get chatPinMessage => 'Закрепить сообщение';

  @override
  String get chatUnpinMessage => 'Открепить сообщение';

  @override
  String get chatPinLimit =>
      'Открепите одно сообщение, прежде чем закрепить другое.';

  @override
  String get chatForwardAction => 'Переслать';

  @override
  String get chatForwardTitle => 'Пересылка сообщения';

  @override
  String get chatForwardChange => 'Выбрать другой чат';

  @override
  String get chatForwardEmpty => 'На этой странице нет доступных чатов.';

  @override
  String get chatForwardUnavailable => 'Сообщение или чат недоступны.';

  @override
  String get chatForwardUnsupported =>
      'Можно переслать только текст без ссылок, цитат и вложений.';

  @override
  String get chatForwardStale =>
      'Предпросмотр устарел. Выберите чат снова и проверьте новый предпросмотр.';

  @override
  String get chatForwardUncertain =>
      'Возможно, сообщение уже переслано. Проверьте чат получателя, прежде чем начать заново.';

  @override
  String get chatForwardBadge => 'Переслано';

  @override
  String get pageThreadTitle => 'Комментарии';

  @override
  String get pageThreadClose => 'Закрыть';

  @override
  String get pageThreadEmpty => 'Комментариев пока нет.';

  @override
  String get pageThreadMore => 'Ещё комментарии';

  @override
  String get pageThreadRefresh => 'Обновить';

  @override
  String get pageThreadDraft => 'Написать комментарий';

  @override
  String get pageThreadClearReply => 'Отменить ответ';

  @override
  String get pageThreadDeleted => 'Комментарий удалён.';

  @override
  String get pageThreadReadOnly =>
      'Здесь можно читать комментарии, но нельзя писать.';

  @override
  String get pageThreadLoadFailed => 'Не удалось загрузить комментарии.';

  @override
  String get pageThreadUnavailable => 'Комментарии недоступны.';

  @override
  String get pageThreadWriteFailed => 'Не удалось добавить комментарий.';

  @override
  String get pageThreadUncertain =>
      'Возможно, комментарий уже опубликован. Проверьте ветку, прежде чем отправлять его снова.';

  @override
  String get pageThreadPosted => 'Комментарий опубликован.';

  @override
  String get publicationReactionsTitle => 'Реакции';

  @override
  String get publicationReactionsLoad => 'Загрузить реакции';

  @override
  String get publicationReactionsError => 'Не удалось обновить реакции.';

  @override
  String get publicationReactionsUncertain =>
      'Возможно, реакция уже сохранена. Проверьте перед новым изменением.';

  @override
  String get publicationReactionLike => 'Нравится';

  @override
  String get publicationReactionLove => 'Обожаю';

  @override
  String get publicationReactionLaugh => 'Смешно';

  @override
  String get publicationReactionWow => 'Удивляет';

  @override
  String get publicationReactionSad => 'Грустно';

  @override
  String publicationReactionCount(String label, int count) {
    return '$label: $count';
  }

  @override
  String get publicationReactionsRefreshFailed =>
      'Реакция сохранена, но не удалось обновить счётчики.';

  @override
  String get publicationReactionsUnavailable => 'Реакции недоступны.';

  @override
  String get pageManageCommentEdit => 'Править комментарий';

  @override
  String get pageManageCommentDelete => 'Удалить комментарий';

  @override
  String get pageManageCommentHide => 'Скрыть комментарий';

  @override
  String get pageManageCommentConfirmDelete => 'Удалить ваш комментарий?';

  @override
  String get pageManageCommentConfirmHide =>
      'Скрыть комментарий от других читателей? Отменить это здесь нельзя.';

  @override
  String get pageManageCommentFailed => 'Не удалось изменить комментарий.';

  @override
  String get pageManageCommentUncertain =>
      'Возможно, изменение уже сохранено. Обновите ветку, чтобы проверить.';
}
