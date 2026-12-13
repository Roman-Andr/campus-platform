import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ru'),
  ];

  /// Application name shown in the app bar, task switcher and browser tab.
  ///
  /// In ru, this message translates to:
  /// **'Кампус'**
  String get appTitle;

  /// Heading on the home screen placeholder.
  ///
  /// In ru, this message translates to:
  /// **'Добро пожаловать в Кампус'**
  String get homeWelcome;

  /// Body text on the home screen placeholder until the feed is implemented.
  ///
  /// In ru, this message translates to:
  /// **'Здесь появятся объявления, мероприятия и закупки вашего сообщества.'**
  String get homePlaceholder;

  /// Title of the settings screen and tooltip of the button that opens it.
  ///
  /// In ru, this message translates to:
  /// **'Настройки'**
  String get settingsTitle;

  /// Header of the interface language section in settings.
  ///
  /// In ru, this message translates to:
  /// **'Язык'**
  String get settingsLanguage;

  /// Language option that follows the device language.
  ///
  /// In ru, this message translates to:
  /// **'Как в системе'**
  String get settingsLanguageSystem;

  /// Russian language option, always written in Russian.
  ///
  /// In ru, this message translates to:
  /// **'Русский'**
  String get settingsLanguageRussian;

  /// English language option, always written in English.
  ///
  /// In ru, this message translates to:
  /// **'English'**
  String get settingsLanguageEnglish;

  /// Header of the color theme section in settings.
  ///
  /// In ru, this message translates to:
  /// **'Тема'**
  String get settingsTheme;

  /// Theme option that follows the device light or dark mode.
  ///
  /// In ru, this message translates to:
  /// **'Как в системе'**
  String get settingsThemeSystem;

  /// Light theme option.
  ///
  /// In ru, this message translates to:
  /// **'Светлая'**
  String get settingsThemeLight;

  /// Dark theme option.
  ///
  /// In ru, this message translates to:
  /// **'Тёмная'**
  String get settingsThemeDark;

  /// settingsAppearance
  ///
  /// In ru, this message translates to:
  /// **'Оформление'**
  String get settingsAppearance;

  /// No description provided for @settingsAppearanceSummary.
  ///
  /// In ru, this message translates to:
  /// **'{palette} · {mode}'**
  String settingsAppearanceSummary(String palette, String mode);

  /// settingsNotificationInbox
  ///
  /// In ru, this message translates to:
  /// **'Лента уведомлений'**
  String get settingsNotificationInbox;

  /// settingsPrivacy
  ///
  /// In ru, this message translates to:
  /// **'Приватность'**
  String get settingsPrivacy;

  /// settingsSaveError
  ///
  /// In ru, this message translates to:
  /// **'Не удалось сохранить настройку на этом устройстве.'**
  String get settingsSaveError;

  /// settingsLoadError
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить настройки с этого устройства.'**
  String get settingsLoadError;

  /// Request failed because the server could not be reached or did not answer in time.
  ///
  /// In ru, this message translates to:
  /// **'Нет связи с сервером. Проверьте подключение к интернету и попробуйте ещё раз.'**
  String get errorNetwork;

  /// Request failed because of an error on the server.
  ///
  /// In ru, this message translates to:
  /// **'На сервере что-то пошло не так. Попробуйте позже.'**
  String get errorServer;

  /// Request was rejected by the server for a reason without its own message.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось выполнить действие. Попробуйте ещё раз.'**
  String get errorRequest;

  /// The requested object does not exist on the server.
  ///
  /// In ru, this message translates to:
  /// **'Не найдено: возможно, это уже удалили.'**
  String get errorNotFound;

  /// The server rejected the action because the user has no rights to it.
  ///
  /// In ru, this message translates to:
  /// **'Нет доступа к этому действию.'**
  String get errorForbidden;

  /// The server rejected some fields of a form.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте введённые данные.'**
  String get errorValidation;

  /// A paged list can no longer be continued and must be reloaded.
  ///
  /// In ru, this message translates to:
  /// **'Список изменился. Обновите его.'**
  String get errorListChanged;

  /// Request failed because the app version is no longer supported.
  ///
  /// In ru, this message translates to:
  /// **'Эта версия приложения устарела. Обновите приложение.'**
  String get errorUpdateRequired;

  /// Request failed for an unexpected reason, e.g. an unreadable response.
  ///
  /// In ru, this message translates to:
  /// **'Что-то пошло не так. Попробуйте ещё раз.'**
  String get errorUnexpected;

  /// Button that repeats a failed request.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get errorRetry;

  /// No description provided for @offlineActionsHint.
  ///
  /// In ru, this message translates to:
  /// **'Для брони, отмены, оплаты и работы с ассистентом нужна сеть.'**
  String get offlineActionsHint;

  /// No description provided for @offlineSavedAt.
  ///
  /// In ru, this message translates to:
  /// **'Нет связи · Данные от {time}'**
  String offlineSavedAt(String time);

  /// No description provided for @localListingDrafts.
  ///
  /// In ru, this message translates to:
  /// **'Черновики на устройстве'**
  String get localListingDrafts;

  /// Strip at the top of the screen while the app is offline.
  ///
  /// In ru, this message translates to:
  /// **'Нет подключения к сети'**
  String get offlineBanner;

  /// Title of the screen shown when the server no longer supports this app version.
  ///
  /// In ru, this message translates to:
  /// **'Требуется обновление'**
  String get updateTitle;

  /// Explanation on the update screen when the minimum version is unknown.
  ///
  /// In ru, this message translates to:
  /// **'Эта версия приложения больше не поддерживается. Чтобы продолжить, установите новую версию.'**
  String get updateBody;

  /// Explanation on the update screen with the oldest supported version.
  ///
  /// In ru, this message translates to:
  /// **'Эта версия приложения больше не поддерживается. Чтобы продолжить, установите версию {version} или новее.'**
  String updateBodyVersion(String version);

  /// Button on the update screen that opens the download page.
  ///
  /// In ru, this message translates to:
  /// **'Скачать обновление'**
  String get updateDownload;

  /// Message when the download page could not be opened.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть страницу загрузки.'**
  String get updateDownloadFailed;

  /// Button that checks whether the server supports the installed version.
  ///
  /// In ru, this message translates to:
  /// **'Повторить проверку'**
  String get updateRecheck;

  /// Status while checking whether the installed app version is supported.
  ///
  /// In ru, this message translates to:
  /// **'Проверяем версию…'**
  String get updateChecking;

  /// Message when rechecking confirms the app is still too old.
  ///
  /// In ru, this message translates to:
  /// **'Сервер по-прежнему требует более новую версию приложения.'**
  String get updateCheckUnsupported;

  /// Message when the version check fails for an unexpected reason.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось проверить версию. Попробуйте ещё раз.'**
  String get updateCheckFailed;

  /// The server limited the rate of requests.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много запросов. Подождите немного и попробуйте ещё раз.'**
  String get errorRateLimited;

  /// Title of the access card on the e-mail sign-in step.
  ///
  /// In ru, this message translates to:
  /// **'Только для нашего вуза'**
  String get signInAccessTitle;

  /// Explanation on the e-mail step of sign-in; a backup personal address works too.
  ///
  /// In ru, this message translates to:
  /// **'Почта вуза или привязанный резервный адрес.'**
  String get signInEmailIntro;

  /// Label of the e-mail field on the sign-in screen; a backup personal address works too.
  ///
  /// In ru, this message translates to:
  /// **'Электронная почта'**
  String get signInEmailLabel;

  /// Example address shown in the empty sign-in field.
  ///
  /// In ru, this message translates to:
  /// **'name@edu.ru'**
  String get signInEmailHint;

  /// Explains where the sign-in code will be sent.
  ///
  /// In ru, this message translates to:
  /// **'Укажите адрес, к которому у вас есть доступ. Мы пришлём на него код для входа.'**
  String get signInEmailHelp;

  /// The entered e-mail address is malformed.
  ///
  /// In ru, this message translates to:
  /// **'Введите адрес почты, например ivanov@edu.hse.ru.'**
  String get signInEmailInvalid;

  /// Button that requests a sign-in code by e-mail.
  ///
  /// In ru, this message translates to:
  /// **'Получить код'**
  String get signInGetCode;

  /// Title of the code step of sign-in.
  ///
  /// In ru, this message translates to:
  /// **'Код из письма'**
  String get signInCodeTitle;

  /// Explanation on the code step of sign-in.
  ///
  /// In ru, this message translates to:
  /// **'Мы отправили код на {email}. Если письма нет, проверьте папку «Спам».'**
  String signInCodeSent(String email);

  /// Label of the sign-in code field.
  ///
  /// In ru, this message translates to:
  /// **'Код из 6 цифр'**
  String get signInCodeLabel;

  /// The entered sign-in code is shorter than 6 digits.
  ///
  /// In ru, this message translates to:
  /// **'Введите все 6 цифр кода.'**
  String get signInCodeIncomplete;

  /// Button that signs in with the entered code.
  ///
  /// In ru, this message translates to:
  /// **'Войти'**
  String get signInSubmit;

  /// Button that requests another sign-in code.
  ///
  /// In ru, this message translates to:
  /// **'Отправить код ещё раз'**
  String get signInResend;

  /// Disabled resend button with the time left.
  ///
  /// In ru, this message translates to:
  /// **'Отправить код ещё раз можно через {wait}'**
  String signInResendIn(String wait);

  /// Confirmation after another sign-in code was requested.
  ///
  /// In ru, this message translates to:
  /// **'Новый код отправлен'**
  String get signInResent;

  /// Button that returns to the e-mail step of sign-in.
  ///
  /// In ru, this message translates to:
  /// **'Изменить почту'**
  String get signInChangeEmail;

  /// Title of the step where a new user enters the names.
  ///
  /// In ru, this message translates to:
  /// **'Регистрация'**
  String get signInNameTitle;

  /// Explanation on the registration step.
  ///
  /// In ru, this message translates to:
  /// **'Вы входите впервые. Укажите имя и фамилию — их увидят другие студенты.'**
  String get signInNameIntro;

  /// Label of the first name field.
  ///
  /// In ru, this message translates to:
  /// **'Имя'**
  String get signInFirstName;

  /// Label of the last name field.
  ///
  /// In ru, this message translates to:
  /// **'Фамилия'**
  String get signInLastName;

  /// A required name field is empty.
  ///
  /// In ru, this message translates to:
  /// **'Заполните это поле.'**
  String get signInNameRequired;

  /// A name contains characters that are not allowed.
  ///
  /// In ru, this message translates to:
  /// **'Можно использовать только буквы, пробелы, дефисы и апострофы.'**
  String get signInNameInvalid;

  /// Button that completes registration.
  ///
  /// In ru, this message translates to:
  /// **'Зарегистрироваться'**
  String get signInFinish;

  /// The e-mail domain is not allowed to sign in.
  ///
  /// In ru, this message translates to:
  /// **'Этот адрес не из почты вуза. Войдите с адресом в домене вуза.'**
  String get authErrorDomain;

  /// The entered sign-in code is wrong.
  ///
  /// In ru, this message translates to:
  /// **'Неверный код. Проверьте письмо и попробуйте ещё раз.'**
  String get authErrorCodeInvalid;

  /// The sign-in code is no longer valid.
  ///
  /// In ru, this message translates to:
  /// **'Код истёк или уже использован. Запросите новый код.'**
  String get authErrorCodeExpired;

  /// The limit of attempts to enter the code is reached.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много неверных попыток. Запросите новый код.'**
  String get authErrorAttemptsExceeded;

  /// Sign-in requests are limited; shows how long to wait.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много попыток. Повторите через {wait}.'**
  String authErrorRateLimitedFor(String wait);

  /// A wait in seconds, e.g. before another attempt.
  ///
  /// In ru, this message translates to:
  /// **'{count} с'**
  String waitSeconds(int count);

  /// A wait in minutes, e.g. before another attempt.
  ///
  /// In ru, this message translates to:
  /// **'{count} мин'**
  String waitMinutes(int count);

  /// Account deletion interface.
  ///
  /// In ru, this message translates to:
  /// **'Удалить аккаунт'**
  String get accountDeletionTitle;

  /// Account deletion interface.
  ///
  /// In ru, this message translates to:
  /// **'После отсрочки профиль, фотографии и объявления будут удалены. Ваши сообщения и отзывы останутся под именем «Удалённый пользователь». Пока аккаунт не удалён, запрос можно отменить.'**
  String get accountDeletionBody;

  /// Account deletion interface.
  ///
  /// In ru, this message translates to:
  /// **'Запланировать удаление аккаунта? Пока запрос действует, вы не сможете публиковать объявления и откликаться на них.'**
  String get accountDeletionConfirmBody;

  /// Account deletion interface.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить аккаунт'**
  String get accountDeletionKeep;

  /// Account deletion interface.
  ///
  /// In ru, this message translates to:
  /// **'Запланировать удаление'**
  String get accountDeletionConfirm;

  /// No description provided for @accountDeletionScheduled.
  ///
  /// In ru, this message translates to:
  /// **'Удаление аккаунта запланировано на {date}, {time}.'**
  String accountDeletionScheduled(String date, String time);

  /// No description provided for @accountDeletionDeferred.
  ///
  /// In ru, this message translates to:
  /// **'Удаление, запланированное на {date}, {time}, отложено до выполнения обязательств.'**
  String accountDeletionDeferred(String date, String time);

  /// Account deletion interface.
  ///
  /// In ru, this message translates to:
  /// **'Отменить удаление'**
  String get accountDeletionCancel;

  /// Account deletion interface.
  ///
  /// In ru, this message translates to:
  /// **'Выполните эти обязательства перед удалением аккаунта'**
  String get accountDeletionObligations;

  /// No description provided for @accountDeletionLoan.
  ///
  /// In ru, this message translates to:
  /// **'Вещь не возвращена · {title}'**
  String accountDeletionLoan(String title);

  /// No description provided for @accountDeletionPurchase.
  ///
  /// In ru, this message translates to:
  /// **'Оплаченный заказ не выдан · {title}'**
  String accountDeletionPurchase(String title);

  /// No description provided for @accountDeletionDispute.
  ///
  /// In ru, this message translates to:
  /// **'Открытый спор · {title}'**
  String accountDeletionDispute(String title);

  /// Account deletion interface.
  ///
  /// In ru, this message translates to:
  /// **'Отмените удаление аккаунта, чтобы снова публиковать объявления и откликаться.'**
  String get accountDeletionPendingError;

  /// Header of the account section in settings.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт'**
  String get settingsAccount;

  /// Settings item that signs out on this device.
  ///
  /// In ru, this message translates to:
  /// **'Выйти из аккаунта'**
  String get signOut;

  /// Title of the own profile screen and tooltip of the button that opens it.
  ///
  /// In ru, this message translates to:
  /// **'Профиль'**
  String get profileTitle;

  /// Title of the screen that fills in the profile after the first sign-in.
  ///
  /// In ru, this message translates to:
  /// **'Ваш профиль'**
  String get profileSetupTitle;

  /// Introduction on the profile setup screen after the first sign-in.
  ///
  /// In ru, this message translates to:
  /// **'Укажите, где вы учитесь и живёте: по этим данным вы увидите объявления своего общежития, факультета и города.'**
  String get profileSetupIntro;

  /// Title of the profile edit screen and tooltip of the button that opens it.
  ///
  /// In ru, this message translates to:
  /// **'Изменить профиль'**
  String get profileEditTitle;

  /// Label of the campus city field and item of the profile.
  ///
  /// In ru, this message translates to:
  /// **'Город-кампус'**
  String get profileCity;

  /// Label of the dormitory field and item of the profile.
  ///
  /// In ru, this message translates to:
  /// **'Общежитие'**
  String get profileDormitory;

  /// Dormitory option and profile value for users who do not live in a dormitory.
  ///
  /// In ru, this message translates to:
  /// **'Не живу в общежитии'**
  String get profileNoDormitory;

  /// Label of the faculty field and item of the profile.
  ///
  /// In ru, this message translates to:
  /// **'Факультет'**
  String get profileFaculty;

  /// Label of the course (year of study) field and item of the profile.
  ///
  /// In ru, this message translates to:
  /// **'Курс'**
  String get profileCourse;

  /// Error under a profile field left empty or rejected.
  ///
  /// In ru, this message translates to:
  /// **'Выберите из списка.'**
  String get profileChoose;

  /// Error under a city, dormitory or faculty that the server no longer offers for the city.
  ///
  /// In ru, this message translates to:
  /// **'Этого варианта больше нет, выберите другой.'**
  String get profilePlaceUnavailable;

  /// Button that saves the profile on the setup screen after the first sign-in.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить'**
  String get profileContinue;

  /// Button that saves changes of the profile.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get profileSave;

  /// Item of the profile: the university e-mail address.
  ///
  /// In ru, this message translates to:
  /// **'Почта'**
  String get profileEmail;

  /// Account type label of students (including postgraduates).
  ///
  /// In ru, this message translates to:
  /// **'Студент'**
  String get profileAccountStudent;

  /// Account type label of university employees.
  ///
  /// In ru, this message translates to:
  /// **'Сотрудник'**
  String get profileAccountEmployee;

  /// Account type label of graduates.
  ///
  /// In ru, this message translates to:
  /// **'Выпускник'**
  String get profileAccountAlumni;

  /// Account type label of former university employees.
  ///
  /// In ru, this message translates to:
  /// **'Бывший сотрудник'**
  String get profileAccountFormerEmployee;

  /// A course (year of study) in the course field and in the profile.
  ///
  /// In ru, this message translates to:
  /// **'{course} курс'**
  String profileCourseValue(int course);

  /// Profile item and screen title listing the account's e-mail addresses.
  ///
  /// In ru, this message translates to:
  /// **'Адреса почты'**
  String get profileEmails;

  /// Explanation of what a backup personal address is for.
  ///
  /// In ru, this message translates to:
  /// **'Резервный адрес нужен только для входа и уведомлений о безопасности. Он не даёт прав и не меняет тип аккаунта.'**
  String get emailsBackupHint;

  /// Kind label of a corporate university address in the list.
  ///
  /// In ru, this message translates to:
  /// **'Корпоративный'**
  String get emailsKindCorporate;

  /// Kind label of the backup personal address in the list.
  ///
  /// In ru, this message translates to:
  /// **'Резервный'**
  String get emailsKindBackup;

  /// Button that starts adding a second corporate address.
  ///
  /// In ru, this message translates to:
  /// **'Добавить корпоративный адрес'**
  String get emailsAddCorporate;

  /// Button that starts adding a backup personal address.
  ///
  /// In ru, this message translates to:
  /// **'Добавить резервный адрес'**
  String get emailsAddBackup;

  /// Button that starts replacing the existing backup personal address.
  ///
  /// In ru, this message translates to:
  /// **'Заменить резервный адрес'**
  String get emailsReplaceBackup;

  /// Label of the address field when adding an e-mail address.
  ///
  /// In ru, this message translates to:
  /// **'Адрес почты'**
  String get emailsEmailLabel;

  /// Button that requests a confirmation code for a new address.
  ///
  /// In ru, this message translates to:
  /// **'Получить код'**
  String get emailsGetCode;

  /// Explanation on the code step of adding an e-mail address.
  ///
  /// In ru, this message translates to:
  /// **'Мы отправили код на {email}.'**
  String emailsCodeSent(String email);

  /// Button that confirms the address with the code.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить'**
  String get emailsConfirm;

  /// Tooltip and confirmation button that delete an e-mail address.
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get emailsDelete;

  /// Button that closes the e-mail address dialog without changes.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get emailsCancel;

  /// Confirmation dialog before deleting an e-mail address.
  ///
  /// In ru, this message translates to:
  /// **'Удалить адрес {email}?'**
  String emailsDeleteConfirm(String email);

  /// Confirmation after an e-mail address was deleted.
  ///
  /// In ru, this message translates to:
  /// **'Адрес удалён'**
  String get emailsDeleted;

  /// Confirmation after an e-mail address was added.
  ///
  /// In ru, this message translates to:
  /// **'Адрес добавлен'**
  String get emailsSaved;

  /// Note that the last corporate address cannot be deleted.
  ///
  /// In ru, this message translates to:
  /// **'Единственный корпоративный адрес нельзя удалить.'**
  String get emailsLastCorporateNote;

  /// emailsEmpty
  ///
  /// In ru, this message translates to:
  /// **'Нет связанных адресов'**
  String get emailsEmpty;

  /// emailsEmptyHint
  ///
  /// In ru, this message translates to:
  /// **'Добавьте адрес и подтвердите его кодом из письма.'**
  String get emailsEmptyHint;

  /// emailsVerified
  ///
  /// In ru, this message translates to:
  /// **'Подтверждён'**
  String get emailsVerified;

  /// The address belongs to another account.
  ///
  /// In ru, this message translates to:
  /// **'Этот адрес уже занят. Укажите другой.'**
  String get emailsErrorTaken;

  /// A new corporate address must be in a university domain.
  ///
  /// In ru, this message translates to:
  /// **'Укажите адрес в домене вуза.'**
  String get emailsErrorCorporateDomain;

  /// A backup address must not be in a university domain.
  ///
  /// In ru, this message translates to:
  /// **'Резервный адрес не должен быть в домене вуза.'**
  String get emailsErrorBackupDomain;

  /// Address changes are rate limited; shows how long to wait.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много запросов. Повторите через {wait}.'**
  String emailsErrorRateLimitedFor(String wait);

  /// listingsCity
  ///
  /// In ru, this message translates to:
  /// **'Город'**
  String get listingsCity;

  /// listingsEmpty
  ///
  /// In ru, this message translates to:
  /// **'Пока ничего нет'**
  String get listingsEmpty;

  /// listingsMore
  ///
  /// In ru, this message translates to:
  /// **'Загрузить ещё'**
  String get listingsMore;

  /// listingsFirst
  ///
  /// In ru, this message translates to:
  /// **'В начало'**
  String get listingsFirst;

  /// No description provided for @itemDetailTitle.
  ///
  /// In ru, this message translates to:
  /// **'Вещь'**
  String get itemDetailTitle;

  /// No description provided for @itemAskAuthor.
  ///
  /// In ru, this message translates to:
  /// **'Задать вопрос'**
  String get itemAskAuthor;

  /// No description provided for @itemMyArrangement.
  ///
  /// In ru, this message translates to:
  /// **'Моя договорённость'**
  String get itemMyArrangement;

  /// No description provided for @itemProposeExchange.
  ///
  /// In ru, this message translates to:
  /// **'Предложить обмен'**
  String get itemProposeExchange;

  /// No description provided for @itemAuthorUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Автор недоступен'**
  String get itemAuthorUnavailable;

  /// No description provided for @itemScopeUniversity.
  ///
  /// In ru, this message translates to:
  /// **'Университет'**
  String get itemScopeUniversity;

  /// No description provided for @itemOpenPhoto.
  ///
  /// In ru, this message translates to:
  /// **'Открыть фото'**
  String get itemOpenPhoto;

  /// listingDetails
  ///
  /// In ru, this message translates to:
  /// **'Объявление'**
  String get listingDetails;

  /// listingAuthor
  ///
  /// In ru, this message translates to:
  /// **'Автор: {name}'**
  String listingAuthor(String name);

  /// listingReserve
  ///
  /// In ru, this message translates to:
  /// **'Забронировать'**
  String get listingReserve;

  /// listingCreate
  ///
  /// In ru, this message translates to:
  /// **'Отдам вещь'**
  String get listingCreate;

  /// listingTitle
  ///
  /// In ru, this message translates to:
  /// **'Название'**
  String get listingTitle;

  /// listingDescription
  ///
  /// In ru, this message translates to:
  /// **'Описание'**
  String get listingDescription;

  /// listingScope
  ///
  /// In ru, this message translates to:
  /// **'Область видимости'**
  String get listingScope;

  /// listingAudience
  ///
  /// In ru, this message translates to:
  /// **'Аудитория'**
  String get listingAudience;

  /// listingStudents
  ///
  /// In ru, this message translates to:
  /// **'Студенты'**
  String get listingStudents;

  /// listingCommunity
  ///
  /// In ru, this message translates to:
  /// **'Все участники'**
  String get listingCommunity;

  /// listingPublish
  ///
  /// In ru, this message translates to:
  /// **'Опубликовать'**
  String get listingPublish;

  /// listingsMine
  ///
  /// In ru, this message translates to:
  /// **'Мои объявления и участие'**
  String get listingsMine;

  /// listingsOwn
  ///
  /// In ru, this message translates to:
  /// **'Мои объявления'**
  String get listingsOwn;

  /// listingsReservations
  ///
  /// In ru, this message translates to:
  /// **'Моё участие'**
  String get listingsReservations;

  /// listingIncoming
  ///
  /// In ru, this message translates to:
  /// **'Входящие заявки'**
  String get listingIncoming;

  /// Heading of the pinned notices above the feed.
  ///
  /// In ru, this message translates to:
  /// **'Закреплённые'**
  String get feedPinned;

  /// Pin deadline shown on a notice.
  ///
  /// In ru, this message translates to:
  /// **'Закреплено до {date}'**
  String feedPinnedUntil(String date);

  /// Feed filter: every kind of entry.
  ///
  /// In ru, this message translates to:
  /// **'Все типы'**
  String get feedFilterAllKinds;

  /// Feed filter: every category.
  ///
  /// In ru, this message translates to:
  /// **'Все категории'**
  String get feedFilterAllCategories;

  /// Feed filter: every dormitory.
  ///
  /// In ru, this message translates to:
  /// **'Все общежития'**
  String get feedFilterAllDormitories;

  /// Clears all feed filters.
  ///
  /// In ru, this message translates to:
  /// **'Сбросить фильтры'**
  String get feedFiltersReset;

  /// Headman action and screen title for a pinned notice.
  ///
  /// In ru, this message translates to:
  /// **'Разместить объявление'**
  String get feedCreatePublication;

  /// Edit action of a pinned notice.
  ///
  /// In ru, this message translates to:
  /// **'Редактировать объявление'**
  String get feedEditPublication;

  /// Area of a pinned notice.
  ///
  /// In ru, this message translates to:
  /// **'Где опубликовать'**
  String get feedPublicationScope;

  /// Label of the pin deadline picker.
  ///
  /// In ru, this message translates to:
  /// **'Закрепить до'**
  String get feedPinUntil;

  /// Validation of a pin deadline in the past.
  ///
  /// In ru, this message translates to:
  /// **'Выберите будущие дату и время.'**
  String get feedPinInFuture;

  /// A headman without a dormitory or faculty scope.
  ///
  /// In ru, this message translates to:
  /// **'Нет области для публикации.'**
  String get feedNoScope;

  /// Removes the pin but keeps the notice in the feed.
  ///
  /// In ru, this message translates to:
  /// **'Снять закреп'**
  String get feedUnpin;

  /// Listing kind name: informational publication.
  ///
  /// In ru, this message translates to:
  /// **'Объявление'**
  String get listingKindPublication;

  /// reservationPending
  ///
  /// In ru, this message translates to:
  /// **'Ожидает решения'**
  String get reservationPending;

  /// reservationAccepted
  ///
  /// In ru, this message translates to:
  /// **'Принята'**
  String get reservationAccepted;

  /// reservationRejected
  ///
  /// In ru, this message translates to:
  /// **'Отклонена'**
  String get reservationRejected;

  /// reservationCancelled
  ///
  /// In ru, this message translates to:
  /// **'Отменена'**
  String get reservationCancelled;

  /// reservationAccept
  ///
  /// In ru, this message translates to:
  /// **'Принять'**
  String get reservationAccept;

  /// reservationReject
  ///
  /// In ru, this message translates to:
  /// **'Отклонить'**
  String get reservationReject;

  /// listingActive
  ///
  /// In ru, this message translates to:
  /// **'Доступно'**
  String get listingActive;

  /// listingBusy
  ///
  /// In ru, this message translates to:
  /// **'Уже забронировано'**
  String get listingBusy;

  /// listingExpired
  ///
  /// In ru, this message translates to:
  /// **'Срок истёк'**
  String get listingExpired;

  /// listingConflict
  ///
  /// In ru, this message translates to:
  /// **'Вещь уже забронирована или больше недоступна. Обновите объявление.'**
  String get listingConflict;

  /// listingForbidden
  ///
  /// In ru, this message translates to:
  /// **'Это действие недоступно для вашего аккаунта.'**
  String get listingForbidden;

  /// listingCategory
  ///
  /// In ru, this message translates to:
  /// **'Категория'**
  String get listingCategory;

  /// listingCategoriesEmpty
  ///
  /// In ru, this message translates to:
  /// **'Категории пока недоступны. Попробуйте позже.'**
  String get listingCategoriesEmpty;

  /// listingDraft
  ///
  /// In ru, this message translates to:
  /// **'Черновик'**
  String get listingDraft;

  /// listingCompleted
  ///
  /// In ru, this message translates to:
  /// **'Завершено'**
  String get listingCompleted;

  /// listingHidden
  ///
  /// In ru, this message translates to:
  /// **'Скрыто'**
  String get listingHidden;

  /// reservationNoShow
  ///
  /// In ru, this message translates to:
  /// **'Неявка'**
  String get reservationNoShow;

  /// listingStatusUnknown
  ///
  /// In ru, this message translates to:
  /// **'Статус недоступен'**
  String get listingStatusUnknown;

  /// No description provided for @cityTimeZone.
  ///
  /// In ru, this message translates to:
  /// **'{time}, {city}, {offset}'**
  String cityTimeZone(String time, String city, String offset);

  /// No description provided for @cityDateTimeHelp.
  ///
  /// In ru, this message translates to:
  /// **'Дата и время: {city}'**
  String cityDateTimeHelp(String city);

  /// No description provided for @chooseCityDateTime.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать дату и время'**
  String get chooseCityDateTime;

  /// No description provided for @cityTimeDoesNotExist.
  ///
  /// In ru, this message translates to:
  /// **'Такого времени нет в часовом поясе города. Выберите другое время.'**
  String get cityTimeDoesNotExist;

  /// Consents and documents
  ///
  /// In ru, this message translates to:
  /// **'Согласия и документы'**
  String get consentDocuments;

  /// consentOptionalTitle
  ///
  /// In ru, this message translates to:
  /// **'Дополнительное согласие'**
  String get consentOptionalTitle;

  /// consentDocumentsEmpty
  ///
  /// In ru, this message translates to:
  /// **'Нет доступных документов'**
  String get consentDocumentsEmpty;

  /// consentDocumentsEmptyHint
  ///
  /// In ru, this message translates to:
  /// **'Попробуйте снова загрузить актуальные версии.'**
  String get consentDocumentsEmptyHint;

  /// Community rules
  ///
  /// In ru, this message translates to:
  /// **'Правила сообщества'**
  String get consentRules;

  /// Privacy policy
  ///
  /// In ru, this message translates to:
  /// **'Политика обработки персональных данных'**
  String get consentPrivacy;

  /// Personal data processing consent
  ///
  /// In ru, this message translates to:
  /// **'Согласие на обработку персональных данных'**
  String get consentProcessing;

  /// Cross-border data transfer
  ///
  /// In ru, this message translates to:
  /// **'Трансграничная передача данных'**
  String get consentCrossBorder;

  /// I accept the community rules, privacy policy and personal data processing consent (required).
  ///
  /// In ru, this message translates to:
  /// **'Я принимаю правила сообщества, политику и согласие на обработку персональных данных (обязательно).'**
  String get consentAcceptRequired;

  /// I consent to cross-border data transfer (optional).
  ///
  /// In ru, this message translates to:
  /// **'Я согласен на трансграничную передачу данных (необязательно).'**
  String get consentCrossBorderOptional;

  /// Enables full push notification text, the Telegram bot and AI features.
  ///
  /// In ru, this message translates to:
  /// **'Разрешает полный текст push-уведомлений, Telegram-бота и ИИ-функции.'**
  String get consentCrossBorderEffects;

  /// Updated documents
  ///
  /// In ru, this message translates to:
  /// **'Обновление документов'**
  String get consentUpdateTitle;

  /// Read and accept the current document versions to continue.
  ///
  /// In ru, this message translates to:
  /// **'Для продолжения прочитайте и примите текущие версии документов.'**
  String get consentUpdateIntro;

  /// Accept and continue
  ///
  /// In ru, this message translates to:
  /// **'Принять и продолжить'**
  String get consentContinue;

  /// Close
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get consentClose;

  /// Cancel
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get consentCancel;

  /// Revoke consent
  ///
  /// In ru, this message translates to:
  /// **'Отозвать согласие'**
  String get consentRevoke;

  /// Revoke data transfer consent?
  ///
  /// In ru, this message translates to:
  /// **'Отозвать согласие на передачу данных?'**
  String get consentRevokeTitle;

  /// Push notifications will contain no names or message text. The Telegram bot and AI features will be disabled.
  ///
  /// In ru, this message translates to:
  /// **'Push-уведомления будут без имён и текста. Telegram-бот и ИИ-функции будут отключены.'**
  String get consentRevokeEffects;

  /// devicesTitle
  ///
  /// In ru, this message translates to:
  /// **'Устройства'**
  String get devicesTitle;

  /// devicesCurrent
  ///
  /// In ru, this message translates to:
  /// **'Текущее устройство'**
  String get devicesCurrent;

  /// devicesUnknown
  ///
  /// In ru, this message translates to:
  /// **'Устройство без названия'**
  String get devicesUnknown;

  /// devicesSignOutAll
  ///
  /// In ru, this message translates to:
  /// **'Выйти на всех устройствах'**
  String get devicesSignOutAll;

  /// devicesConfirmAll
  ///
  /// In ru, this message translates to:
  /// **'Выйти со всех устройств, включая текущее?'**
  String get devicesConfirmAll;

  /// Button and confirmation title for ending sessions on other devices
  ///
  /// In ru, this message translates to:
  /// **'Завершить другие сеансы'**
  String get devicesEndOthers;

  /// Consequences of ending sessions on other devices
  ///
  /// In ru, this message translates to:
  /// **'На других устройствах потребуется войти заново. На этом устройстве вы останетесь в аккаунте.'**
  String get devicesConfirmOthers;

  /// No description provided for @devicesConfirmOne.
  ///
  /// In ru, this message translates to:
  /// **'Выйти с устройства «{device}»?'**
  String devicesConfirmOne(String device);

  /// devicesCancel
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get devicesCancel;

  /// No description provided for @devicesSignedIn.
  ///
  /// In ru, this message translates to:
  /// **'Вход: {time}'**
  String devicesSignedIn(String time);

  /// No description provided for @devicesLastActive.
  ///
  /// In ru, this message translates to:
  /// **'Последняя активность: {time}'**
  String devicesLastActive(String time);

  /// devicesEmpty
  ///
  /// In ru, this message translates to:
  /// **'Нет активных сессий'**
  String get devicesEmpty;

  /// devicesConfirmCurrent
  ///
  /// In ru, this message translates to:
  /// **'Выйти на этом устройстве?'**
  String get devicesConfirmCurrent;

  /// devicesCurrentEffect
  ///
  /// In ru, this message translates to:
  /// **'Вы вернётесь на экран входа.'**
  String get devicesCurrentEffect;

  /// devicesOtherEffect
  ///
  /// In ru, this message translates to:
  /// **'На этом устройстве вы останетесь в аккаунте.'**
  String get devicesOtherEffect;

  /// devicesEmptyHint
  ///
  /// In ru, this message translates to:
  /// **'Потяните вниз, чтобы обновить список сеансов.'**
  String get devicesEmptyHint;

  /// No description provided for @devicesPlatform.
  ///
  /// In ru, this message translates to:
  /// **'{platform, select, android{Android} web{Браузер} desktop{Компьютер} telegram{Telegram} admin{Панель администратора} other{Другая платформа}}'**
  String devicesPlatform(String platform);

  /// photoCount
  ///
  /// In ru, this message translates to:
  /// **'Фото: {count} из {limit}'**
  String photoCount(int count, int limit);

  /// photoChoose
  ///
  /// In ru, this message translates to:
  /// **'Выбрать фото'**
  String get photoChoose;

  /// photoTake
  ///
  /// In ru, this message translates to:
  /// **'Сделать фото'**
  String get photoTake;

  /// photoUploading
  ///
  /// In ru, this message translates to:
  /// **'Загружается: {percent}%'**
  String photoUploading(int percent);

  /// photoProcessing
  ///
  /// In ru, this message translates to:
  /// **'Обрабатывается…'**
  String get photoProcessing;

  /// photoRejected
  ///
  /// In ru, this message translates to:
  /// **'Отклонено: {reason}'**
  String photoRejected(String reason);

  /// photoRejectedTooLarge
  ///
  /// In ru, this message translates to:
  /// **'файл больше {megabytes} МБ'**
  String photoRejectedTooLarge(int megabytes);

  /// photoRejectedUnsupported
  ///
  /// In ru, this message translates to:
  /// **'формат не поддерживается, нужен JPEG, PNG, WebP или HEIC'**
  String get photoRejectedUnsupported;

  /// photoRejectedTooManyPixels
  ///
  /// In ru, this message translates to:
  /// **'слишком большое разрешение'**
  String get photoRejectedTooManyPixels;

  /// photoRejectedInvalidImage
  ///
  /// In ru, this message translates to:
  /// **'файл повреждён или не является изображением'**
  String get photoRejectedInvalidImage;

  /// photoRejectedOther
  ///
  /// In ru, this message translates to:
  /// **'фото нельзя использовать'**
  String get photoRejectedOther;

  /// photoRemove
  ///
  /// In ru, this message translates to:
  /// **'Удалить фото'**
  String get photoRemove;

  /// photoMoveEarlier
  ///
  /// In ru, this message translates to:
  /// **'Переместить левее'**
  String get photoMoveEarlier;

  /// photoLimit
  ///
  /// In ru, this message translates to:
  /// **'Можно добавить не больше {limit} фото'**
  String photoLimit(int limit);

  /// photoTooLarge
  ///
  /// In ru, this message translates to:
  /// **'{name}: файл больше {megabytes} МБ'**
  String photoTooLarge(String name, int megabytes);

  /// photoWait
  ///
  /// In ru, this message translates to:
  /// **'Дождитесь окончания загрузки фото'**
  String get photoWait;

  /// photoOf
  ///
  /// In ru, this message translates to:
  /// **'Фото {index} из {count}'**
  String photoOf(int index, int count);

  /// Alt text of the photo preview in a listing row.
  ///
  /// In ru, this message translates to:
  /// **'Превью фото'**
  String get photoPreview;

  /// No description provided for @listingSaveDraft.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить черновик'**
  String get listingSaveDraft;

  /// No description provided for @listingSaveChanges.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить изменения'**
  String get listingSaveChanges;

  /// No description provided for @listingEditDraft.
  ///
  /// In ru, this message translates to:
  /// **'Редактировать черновик'**
  String get listingEditDraft;

  /// Title of the item creation screen.
  ///
  /// In ru, this message translates to:
  /// **'Новая вещь'**
  String get itemEditorNew;

  /// Item editor: Format.
  ///
  /// In ru, this message translates to:
  /// **'Формат'**
  String get itemEditorFormat;

  /// Item editor: Giveaway.
  ///
  /// In ru, this message translates to:
  /// **'Отдам'**
  String get itemEditorGiveaway;

  /// Item editor: Exchange.
  ///
  /// In ru, this message translates to:
  /// **'Обменяю'**
  String get itemEditorExchange;

  /// Item editor: Loan.
  ///
  /// In ru, this message translates to:
  /// **'Одолжу'**
  String get itemEditorLoan;

  /// Item editor: Details.
  ///
  /// In ru, this message translates to:
  /// **'О вещи'**
  String get itemEditorDetails;

  /// Action and screen title for editing a published item.
  ///
  /// In ru, this message translates to:
  /// **'Редактировать объявление'**
  String get itemEditorEdit;

  /// Label for the exchange author's preferences.
  ///
  /// In ru, this message translates to:
  /// **'Что хотите взамен'**
  String get itemExchangeTerms;

  /// Hint for the optional exchange terms field.
  ///
  /// In ru, this message translates to:
  /// **'Необязательно'**
  String get itemExchangeTermsOptional;

  /// Error when exchange terms exceed the server limit.
  ///
  /// In ru, this message translates to:
  /// **'Сократите текст в поле «Что хотите взамен».'**
  String get itemExchangeTermsTooLong;

  /// Item editor: LoanTerms.
  ///
  /// In ru, this message translates to:
  /// **'Условия возврата'**
  String get itemEditorLoanTerms;

  /// Item editor: Area.
  ///
  /// In ru, this message translates to:
  /// **'Область'**
  String get itemEditorArea;

  /// Item editor: UnavailableScope.
  ///
  /// In ru, this message translates to:
  /// **'Эта область недоступна. Выберите другую.'**
  String get itemEditorUnavailableScope;

  /// Item editor: VisibilityFixed.
  ///
  /// In ru, this message translates to:
  /// **'Область и аудитория задаются при создании.'**
  String get itemEditorVisibilityFixed;

  /// Item editor: EmployeeAudience.
  ///
  /// In ru, this message translates to:
  /// **'Сотрудники публикуют для всего сообщества.'**
  String get itemEditorEmployeeAudience;

  /// Item editor: Photos.
  ///
  /// In ru, this message translates to:
  /// **'Фотографии'**
  String get itemEditorPhotos;

  /// Item editor: LoadingPhotos.
  ///
  /// In ru, this message translates to:
  /// **'Загружаем прикреплённые фотографии…'**
  String get itemEditorLoadingPhotos;

  /// Item editor: Cover.
  ///
  /// In ru, this message translates to:
  /// **'Обложка'**
  String get itemEditorCover;

  /// Item editor: PhotoReady.
  ///
  /// In ru, this message translates to:
  /// **'Фото готово'**
  String get itemEditorPhotoReady;

  /// Item editor: PhotoLater.
  ///
  /// In ru, this message translates to:
  /// **'Переместить фото дальше'**
  String get itemEditorPhotoLater;

  /// Item editor: LoadingCategories.
  ///
  /// In ru, this message translates to:
  /// **'Загружаем категории…'**
  String get itemEditorLoadingCategories;

  /// Action that discards the saved local item draft.
  ///
  /// In ru, this message translates to:
  /// **'Удалить локальный черновик'**
  String get itemDraftDiscard;

  /// Confirmation before discarding a saved local item draft.
  ///
  /// In ru, this message translates to:
  /// **'Удалить черновик и его фотографии с этого устройства?'**
  String get itemDraftDiscardBody;

  /// Action that stores the item draft on this device.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить на устройстве'**
  String get itemDraftSaveLocal;

  /// Where a saved local item draft can be reopened.
  ///
  /// In ru, this message translates to:
  /// **'Черновик хранится на этом устройстве. Чтобы вернуться к нему, выберите тот же формат вещи в меню «Создать».'**
  String get itemDraftOnDevice;

  /// Item editor actions that need network access.
  ///
  /// In ru, this message translates to:
  /// **'Черновик можно сохранить на устройстве. Для сохранения в Кампусе, загрузки фото и публикации нужна сеть.'**
  String get itemDraftOffline;

  /// Status of a photo stored on the device before upload.
  ///
  /// In ru, this message translates to:
  /// **'На устройстве'**
  String get itemDraftLocalPhoto;

  /// Error while opening a local item draft.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть черновик на этом устройстве.'**
  String get itemDraftReadFailed;

  /// Error while writing a local item draft.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось сохранить черновик на этом устройстве.'**
  String get itemDraftWriteFailed;

  /// Action that repeats an unconfirmed item save.
  ///
  /// In ru, this message translates to:
  /// **'Повторить сохранение в Кампусе'**
  String get itemDraftRetryServer;

  /// Notice for an item save that can still be retried.
  ///
  /// In ru, this message translates to:
  /// **'Кампус пока не подтвердил последнее сохранение. Повторите запрос, чтобы узнать результат и завершить сохранение.'**
  String get itemDraftRetryPending;

  /// Notice after the safe retry window has expired.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось вовремя подтвердить последнее сохранение. Проверьте наличие вещи в «Моих объявлениях».'**
  String get itemDraftRetryExpired;

  /// Item editor: Offline.
  ///
  /// In ru, this message translates to:
  /// **'Нет сети. Продолжайте редактирование. Для сохранения и публикации понадобится подключение.'**
  String get itemEditorOffline;

  /// Item editor: Preview.
  ///
  /// In ru, this message translates to:
  /// **'Предпросмотр'**
  String get itemEditorPreview;

  /// Item editor: PreviewNotice.
  ///
  /// In ru, this message translates to:
  /// **'Так объявление будет выглядеть перед публикацией.'**
  String get itemEditorPreviewNotice;

  /// Item editor: UnsavedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить изменения?'**
  String get itemEditorUnsavedTitle;

  /// Item editor: UnsavedBody.
  ///
  /// In ru, this message translates to:
  /// **'Сохраните изменения, чтобы вернуться к ним позже. Если выйти без сохранения, правки будут потеряны.'**
  String get itemEditorUnsavedBody;

  /// Item editor: KeepEditing.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить редактирование'**
  String get itemEditorKeepEditing;

  /// Item editor: Discard.
  ///
  /// In ru, this message translates to:
  /// **'Выйти без сохранения'**
  String get itemEditorDiscard;

  /// Item editor: PhotosUnsaved.
  ///
  /// In ru, this message translates to:
  /// **'Объявление сохранено. Осталось прикрепить фотографии.'**
  String get itemEditorPhotosUnsaved;

  /// Item editor: SavePhotos.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить фотографии'**
  String get itemEditorSavePhotos;

  /// No description provided for @listingRepublish.
  ///
  /// In ru, this message translates to:
  /// **'Опубликовать снова'**
  String get listingRepublish;

  /// No description provided for @listingExtend.
  ///
  /// In ru, this message translates to:
  /// **'Продлить объявление'**
  String get listingExtend;

  /// No description provided for @listingsArchive.
  ///
  /// In ru, this message translates to:
  /// **'Архив'**
  String get listingsArchive;

  /// No description provided for @reservationCancel.
  ///
  /// In ru, this message translates to:
  /// **'Отменить заявку или бронь'**
  String get reservationCancel;

  /// No description provided for @reservationRejectedExpired.
  ///
  /// In ru, this message translates to:
  /// **'Срок объявления истёк.'**
  String get reservationRejectedExpired;

  /// No description provided for @reservationRejectedClosed.
  ///
  /// In ru, this message translates to:
  /// **'Автор закрыл объявление.'**
  String get reservationRejectedClosed;

  /// No description provided for @reservationRejectedTimeout.
  ///
  /// In ru, this message translates to:
  /// **'Автор не ответил вовремя.'**
  String get reservationRejectedTimeout;

  /// No description provided for @reservationRejectedAuthor.
  ///
  /// In ru, this message translates to:
  /// **'Автор отклонил заявку.'**
  String get reservationRejectedAuthor;

  /// No description provided for @reservationRejectedOther.
  ///
  /// In ru, this message translates to:
  /// **'Заявка отклонена.'**
  String get reservationRejectedOther;

  /// No description provided for @listingHiddenReason.
  ///
  /// In ru, this message translates to:
  /// **'Причина скрытия: {reason}'**
  String listingHiddenReason(String reason);

  /// No description provided for @listingRateLimitedFor.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много запросов. Повторите через {seconds} с.'**
  String listingRateLimitedFor(int seconds);

  /// No description provided for @listingVersionConflict.
  ///
  /// In ru, this message translates to:
  /// **'Объявление изменилось. Откройте его заново перед правкой.'**
  String get listingVersionConflict;

  /// Action for sharing a listing link.
  ///
  /// In ru, this message translates to:
  /// **'Поделиться'**
  String get listingShare;

  /// Action for sharing a link that opens the listing in Telegram.
  ///
  /// In ru, this message translates to:
  /// **'Поделиться ссылкой для Telegram'**
  String get listingShareTelegram;

  /// Confirmation that a listing link was copied to the clipboard.
  ///
  /// In ru, this message translates to:
  /// **'Ссылка скопирована'**
  String get listingLinkCopied;

  /// Error after sharing or copying a listing link fails.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось поделиться ссылкой'**
  String get listingShareFailed;

  /// Title and action for an event or ride poster with a QR code.
  ///
  /// In ru, this message translates to:
  /// **'QR для афиши'**
  String get listingPoster;

  /// Action to dismiss the QR poster.
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get listingPosterClose;

  /// Action to save a QR poster as a PNG image.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить PNG'**
  String get listingPosterSavePng;

  /// Action to save a QR poster as a printable PDF.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить PDF для печати'**
  String get listingPosterSavePdf;

  /// Action to share the PNG poster on Android.
  ///
  /// In ru, this message translates to:
  /// **'Отправить PNG'**
  String get listingPosterSharePng;

  /// Action to share the PDF poster on Android.
  ///
  /// In ru, this message translates to:
  /// **'Отправить PDF'**
  String get listingPosterSharePdf;

  /// Error shown when creating or saving a QR poster fails.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось экспортировать афишу'**
  String get listingPosterExportFailed;

  /// No description provided for @listingUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Объявление недоступно. Возможно, оно удалено или доступ изменился.'**
  String get listingUnavailable;

  /// No description provided for @listingTransitionConflict.
  ///
  /// In ru, this message translates to:
  /// **'Действие недоступно в текущем статусе. Обновите объявление.'**
  String get listingTransitionConflict;

  /// No description provided for @listingExtended.
  ///
  /// In ru, this message translates to:
  /// **'Срок объявления продлён.'**
  String get listingExtended;

  /// Owner action that cancels a listing.
  ///
  /// In ru, this message translates to:
  /// **'Отменить объявление'**
  String get listingCancel;

  /// No description provided for @helpDraftDiscard.
  ///
  /// In ru, this message translates to:
  /// **'Удалить закрытый черновик'**
  String get helpDraftDiscard;

  /// No description provided for @helpDraftDiscardTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить закрытый черновик?'**
  String get helpDraftDiscardTitle;

  /// No description provided for @helpDraftDiscardBody.
  ///
  /// In ru, this message translates to:
  /// **'Черновик и его фотографии будут удалены. Объявление не будет опубликовано.'**
  String get helpDraftDiscardBody;

  /// Title of the cancellation dialog.
  ///
  /// In ru, this message translates to:
  /// **'Отменить объявление?'**
  String get listingCancelTitle;

  /// Explains what cancelling a listing does.
  ///
  /// In ru, this message translates to:
  /// **'Объявление закроется, а принятые заявки и брони будут отменены.'**
  String get listingCancelBody;

  /// The listing has accepted interactions; participants will be notified.
  ///
  /// In ru, this message translates to:
  /// **'Принятых взаимодействий: {count}. Участники получат уведомление с причиной.'**
  String listingCancelAcceptedWarning(int count);

  /// Label of the cancellation reason field.
  ///
  /// In ru, this message translates to:
  /// **'Причина отмены'**
  String get listingCancelReason;

  /// The reason is required after acceptance.
  ///
  /// In ru, this message translates to:
  /// **'Укажите причину: объявление уже принято.'**
  String get listingCancelReasonRequired;

  /// Validation error for an empty required reason.
  ///
  /// In ru, this message translates to:
  /// **'Укажите причину отмены.'**
  String get listingCancelReasonMissing;

  /// The cancellation reason exceeds the server limit.
  ///
  /// In ru, this message translates to:
  /// **'Причина длиннее {max} символов.'**
  String listingCancelReasonTooLong(int max);

  /// The server rejected the cancellation reason.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте причину отмены.'**
  String get listingCancelReasonInvalid;

  /// Confirm button of the cancellation dialog.
  ///
  /// In ru, this message translates to:
  /// **'Отменить объявление'**
  String get listingCancelConfirm;

  /// Dismisses the cancellation dialog.
  ///
  /// In ru, this message translates to:
  /// **'Оставить'**
  String get listingCancelKeep;

  /// Confirmation after cancelling a listing.
  ///
  /// In ru, this message translates to:
  /// **'Объявление отменено.'**
  String get listingCancelled;

  /// A participant sees why the author cancelled.
  ///
  /// In ru, this message translates to:
  /// **'Автор отменил: {reason}'**
  String listingCancelledByAuthor(String reason);

  /// Label for the optional participant cancellation reason.
  ///
  /// In ru, this message translates to:
  /// **'Причина отмены (необязательно)'**
  String get interactionCancelOptionalReason;

  /// Explains who can see a participant cancellation reason.
  ///
  /// In ru, this message translates to:
  /// **'Другая сторона увидит причину в хронологии.'**
  String get interactionCancelReasonVisibility;

  /// Title of the participant cancellation warning.
  ///
  /// In ru, this message translates to:
  /// **'Отменить взаимодействие?'**
  String get interactionCancelTitle;

  /// Explains what cancelling an interaction does.
  ///
  /// In ru, this message translates to:
  /// **'Заявка или бронь будут отменены.'**
  String get interactionCancelBody;

  /// Warning before a late cancellation.
  ///
  /// In ru, this message translates to:
  /// **'Это поздняя отмена: она будет учтена как поздняя.'**
  String get interactionLateCancellation;

  /// A fixed purchase share needs the organiser's approval.
  ///
  /// In ru, this message translates to:
  /// **'Организатор должен подтвердить выход.'**
  String get interactionCancellationApproval;

  /// Dismisses the late cancellation warning.
  ///
  /// In ru, this message translates to:
  /// **'Оставить'**
  String get interactionCancelKeep;

  /// Confirms the late cancellation anyway.
  ///
  /// In ru, this message translates to:
  /// **'Всё равно отменить'**
  String get interactionCancelConfirm;

  /// Title of the meeting screen and of the meeting card.
  ///
  /// In ru, this message translates to:
  /// **'Встреча'**
  String get meetingTitle;

  /// An accepted interaction without a meeting yet.
  ///
  /// In ru, this message translates to:
  /// **'Встреча ещё не назначена'**
  String get meetingNotScheduled;

  /// Label of the effective meeting before a pending transfer.
  ///
  /// In ru, this message translates to:
  /// **'Действующая встреча'**
  String get meetingCurrent;

  /// A proposal made by the current user and awaiting the answer.
  ///
  /// In ru, this message translates to:
  /// **'Ваше предложение'**
  String get meetingYourProposal;

  /// A proposal made by the other participant.
  ///
  /// In ru, this message translates to:
  /// **'Новое предложение'**
  String get meetingNewProposal;

  /// Meeting place.
  ///
  /// In ru, this message translates to:
  /// **'Место: {place}'**
  String meetingPlace(String place);

  /// The user proposed a meeting and waits for the answer.
  ///
  /// In ru, this message translates to:
  /// **'Ждём ответа второго участника'**
  String get meetingAwaitingAnswer;

  /// The other participant proposed a meeting.
  ///
  /// In ru, this message translates to:
  /// **'Ждёт вашего ответа'**
  String get meetingAwaitingYourAnswer;

  /// Opens the meeting screen from an interaction card.
  ///
  /// In ru, this message translates to:
  /// **'Открыть встречу'**
  String get meetingOpen;

  /// Accepts the current meeting proposal.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить'**
  String get meetingAccept;

  /// Proposes a new time and place for a scheduled meeting.
  ///
  /// In ru, this message translates to:
  /// **'Перенести'**
  String get meetingReschedule;

  /// Proposes the first time and place.
  ///
  /// In ru, this message translates to:
  /// **'Предложить время и место'**
  String get meetingSuggest;

  /// Replaces the pending proposal.
  ///
  /// In ru, this message translates to:
  /// **'Изменить предложение'**
  String get meetingChangeProposal;

  /// Explains what happens after a meeting proposal is sent.
  ///
  /// In ru, this message translates to:
  /// **'Второй участник должен подтвердить предложение. До этого действует прежняя договорённость, если она есть.'**
  String get meetingProposalNextStep;

  /// Title of the meeting proposal form.
  ///
  /// In ru, this message translates to:
  /// **'Предложить встречу'**
  String get meetingFormTitle;

  /// Field label of the meeting place.
  ///
  /// In ru, this message translates to:
  /// **'Место встречи'**
  String get meetingPlaceLabel;

  /// Label of the meeting date picker.
  ///
  /// In ru, this message translates to:
  /// **'Дата'**
  String get meetingDateLabel;

  /// Label of the meeting time picker.
  ///
  /// In ru, this message translates to:
  /// **'Время'**
  String get meetingTimeLabel;

  /// Label of the city and UTC offset for the selected meeting time.
  ///
  /// In ru, this message translates to:
  /// **'Часовой пояс кампуса'**
  String get meetingCampusZone;

  /// A meeting place is required.
  ///
  /// In ru, this message translates to:
  /// **'Укажите место встречи.'**
  String get meetingPlaceRequired;

  /// A meeting time is required.
  ///
  /// In ru, this message translates to:
  /// **'Выберите время встречи.'**
  String get meetingTimeRequired;

  /// A meeting cannot be proposed in the past.
  ///
  /// In ru, this message translates to:
  /// **'Нельзя выбрать время в прошлом.'**
  String get meetingTimePast;

  /// Sends the meeting proposal.
  ///
  /// In ru, this message translates to:
  /// **'Отправить предложение'**
  String get meetingSaveProposal;

  /// Closes the proposal form without sending it.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get meetingDismiss;

  /// The server rejected an outdated proposal with 409.
  ///
  /// In ru, this message translates to:
  /// **'Предложение уже изменилось. Проверьте новое время и место.'**
  String get meetingStale;

  /// The interaction is not accepted, so a meeting cannot change.
  ///
  /// In ru, this message translates to:
  /// **'Встречу можно назначить только для принятого взаимодействия.'**
  String get meetingStateConflict;

  /// The server rejected the meeting time.
  ///
  /// In ru, this message translates to:
  /// **'Выберите время в будущем.'**
  String get meetingTimeInvalid;

  /// The server rejected the meeting place.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте место встречи.'**
  String get meetingPlaceInvalid;

  /// The interaction or its meeting is not available to the user.
  ///
  /// In ru, this message translates to:
  /// **'Встреча недоступна.'**
  String get meetingUnavailable;

  /// The meeting was accepted.
  ///
  /// In ru, this message translates to:
  /// **'Встреча подтверждена.'**
  String get meetingConfirmed;

  /// A meeting proposal was sent to the other participant.
  ///
  /// In ru, this message translates to:
  /// **'Предложение отправлено.'**
  String get meetingProposalSent;

  /// Withdraws the accepted interaction and its meeting.
  ///
  /// In ru, this message translates to:
  /// **'Отменить взаимодействие'**
  String get meetingCancelInteraction;

  /// Confirmation title before withdrawing the interaction.
  ///
  /// In ru, this message translates to:
  /// **'Отменить взаимодействие?'**
  String get meetingCancelTitle;

  /// Explains that withdrawing the interaction cancels the meeting.
  ///
  /// In ru, this message translates to:
  /// **'Встреча и напоминания о ней будут отменены.'**
  String get meetingCancelBody;

  /// Keeps the interaction in the confirmation dialog.
  ///
  /// In ru, this message translates to:
  /// **'Оставить'**
  String get meetingCancelKeep;

  /// Confirms withdrawing the interaction.
  ///
  /// In ru, this message translates to:
  /// **'Отменить'**
  String get meetingCancelConfirm;

  /// Title of the no-meeting confirmation screen and card.
  ///
  /// In ru, this message translates to:
  /// **'Без встречи'**
  String get noMeetingTitle;

  /// Explains the mutual confirmation without a meeting.
  ///
  /// In ru, this message translates to:
  /// **'Оба участника подтверждают, что взаимодействие состоялось без встречи.'**
  String get noMeetingBothConfirm;

  /// Opens the no-meeting confirmation screen from an interaction card.
  ///
  /// In ru, this message translates to:
  /// **'Открыть подтверждение'**
  String get noMeetingOpen;

  /// Explains that the interaction is completed after both consents.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите, что взаимодействие состоялось без встречи. Оно завершится после согласия обоих участников.'**
  String get noMeetingIntro;

  /// Records the current user's consent.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить без встречи'**
  String get noMeetingConfirm;

  /// Label of the current user's consent.
  ///
  /// In ru, this message translates to:
  /// **'Ваше согласие'**
  String get noMeetingYourConsent;

  /// Label of the other participant's consent.
  ///
  /// In ru, this message translates to:
  /// **'Согласие второго участника'**
  String get noMeetingOtherConsent;

  /// Time of a participant's consent in the city zone.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждено {time}'**
  String noMeetingConfirmedAt(String time);

  /// A participant has not confirmed the interaction yet.
  ///
  /// In ru, this message translates to:
  /// **'Пока нет'**
  String get noMeetingNotConfirmed;

  /// The current user waits for the second consent.
  ///
  /// In ru, this message translates to:
  /// **'Ожидаем подтверждения второго участника.'**
  String get noMeetingWaiting;

  /// Reloads the server state while waiting for the second consent.
  ///
  /// In ru, this message translates to:
  /// **'Обновить'**
  String get noMeetingRefresh;

  /// Completion label of an interaction finished without a meeting.
  ///
  /// In ru, this message translates to:
  /// **'Завершено без встречи'**
  String get noMeetingCompletedStatus;

  /// The interaction became completed after the second consent.
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействие завершено без встречи.'**
  String get noMeetingCompleted;

  /// The agreed server moment in the city zone.
  ///
  /// In ru, this message translates to:
  /// **'Согласованное время: {time}'**
  String noMeetingAgreedAt(String time);

  /// When the interaction was completed, in the city zone.
  ///
  /// In ru, this message translates to:
  /// **'Завершено: {time}'**
  String noMeetingCompletedAt(String time);

  /// The first consent was recorded; the second participant is awaited.
  ///
  /// In ru, this message translates to:
  /// **'Согласие отправлено.'**
  String get noMeetingSent;

  /// The interaction cannot be completed without a meeting.
  ///
  /// In ru, this message translates to:
  /// **'Это взаимодействие нельзя завершить без встречи.'**
  String get noMeetingUnavailable;

  /// The user is not a participant of the interaction.
  ///
  /// In ru, this message translates to:
  /// **'Вы не можете подтвердить это взаимодействие.'**
  String get noMeetingForbidden;

  /// Own listings filter: drafts.
  ///
  /// In ru, this message translates to:
  /// **'Черновики'**
  String get mySectionDrafts;

  /// Own listings filter: active listings.
  ///
  /// In ru, this message translates to:
  /// **'Активные'**
  String get mySectionActive;

  /// Own listings filter: reserved (busy) listings.
  ///
  /// In ru, this message translates to:
  /// **'Занятые'**
  String get mySectionBusy;

  /// No description provided for @activityAll.
  ///
  /// In ru, this message translates to:
  /// **'Все'**
  String get activityAll;

  /// No description provided for @activityNext.
  ///
  /// In ru, this message translates to:
  /// **'Ближайшее дело'**
  String get activityNext;

  /// No description provided for @activityParticipationEmpty.
  ///
  /// In ru, this message translates to:
  /// **'В этом разделе пока нет участий.'**
  String get activityParticipationEmpty;

  /// No description provided for @activityEmptyPage.
  ///
  /// In ru, this message translates to:
  /// **'На этой странице нет подходящих дел.'**
  String get activityEmptyPage;

  /// No description provided for @activityMeetingAt.
  ///
  /// In ru, this message translates to:
  /// **'Встреча: {time}'**
  String activityMeetingAt(String time);

  /// No description provided for @activityHoldUntil.
  ///
  /// In ru, this message translates to:
  /// **'Бронь действует до {time}'**
  String activityHoldUntil(String time);

  /// No description provided for @activityResponseBy.
  ///
  /// In ru, this message translates to:
  /// **'Срок ответа: {time}'**
  String activityResponseBy(String time);

  /// Listing kind name: giveaway.
  ///
  /// In ru, this message translates to:
  /// **'Отдам даром'**
  String get listingKindGiveaway;

  /// Favorites screen title and entry point.
  ///
  /// In ru, this message translates to:
  /// **'Избранное'**
  String get favoritesTitle;

  /// Favorites screen without bookmarks.
  ///
  /// In ru, this message translates to:
  /// **'В избранном пока ничего нет'**
  String get favoritesEmpty;

  /// Bookmark toggle tooltip when not bookmarked.
  ///
  /// In ru, this message translates to:
  /// **'Добавить в избранное'**
  String get favoriteAdd;

  /// Bookmark toggle tooltip when bookmarked.
  ///
  /// In ru, this message translates to:
  /// **'Убрать из избранного'**
  String get favoriteRemove;

  /// A bookmarked listing that can no longer be shown.
  ///
  /// In ru, this message translates to:
  /// **'Объявление недоступно'**
  String get favoriteUnavailable;

  /// Private lists shown from the device cache while offline.
  ///
  /// In ru, this message translates to:
  /// **'Нет сети: показаны сохранённые данные'**
  String get savedCopy;

  /// Scenario stage of own participation.
  ///
  /// In ru, this message translates to:
  /// **'Этап: {stage}'**
  String participationStage(String stage);

  /// No description provided for @timelineTitle.
  ///
  /// In ru, this message translates to:
  /// **'История взаимодействия'**
  String get timelineTitle;

  /// No description provided for @activityHistory.
  ///
  /// In ru, this message translates to:
  /// **'Хронология'**
  String get activityHistory;

  /// No description provided for @timelineOpen.
  ///
  /// In ru, this message translates to:
  /// **'История'**
  String get timelineOpen;

  /// No description provided for @timelineEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Событий пока нет'**
  String get timelineEmpty;

  /// No description provided for @timelineForbidden.
  ///
  /// In ru, this message translates to:
  /// **'История доступна только автору объявления и участнику.'**
  String get timelineForbidden;

  /// No description provided for @timelineSystem.
  ///
  /// In ru, this message translates to:
  /// **'Система'**
  String get timelineSystem;

  /// No description provided for @timelineYou.
  ///
  /// In ru, this message translates to:
  /// **'Вы'**
  String get timelineYou;

  /// No description provided for @timelineParticipant.
  ///
  /// In ru, this message translates to:
  /// **'Участник'**
  String get timelineParticipant;

  /// No description provided for @timelineRequested.
  ///
  /// In ru, this message translates to:
  /// **'Заявка отправлена'**
  String get timelineRequested;

  /// No description provided for @timelineTransition.
  ///
  /// In ru, this message translates to:
  /// **'Статус изменён'**
  String get timelineTransition;

  /// No description provided for @timelineAutoRejected.
  ///
  /// In ru, this message translates to:
  /// **'Заявка отклонена автоматически'**
  String get timelineAutoRejected;

  /// No description provided for @timelineStageChanged.
  ///
  /// In ru, this message translates to:
  /// **'Этап изменён'**
  String get timelineStageChanged;

  /// No description provided for @timelineMeetingProposed.
  ///
  /// In ru, this message translates to:
  /// **'Предложено время'**
  String get timelineMeetingProposed;

  /// No description provided for @timelineMeetingScheduled.
  ///
  /// In ru, this message translates to:
  /// **'Время согласовано'**
  String get timelineMeetingScheduled;

  /// No description provided for @timelineMeetingRescheduled.
  ///
  /// In ru, this message translates to:
  /// **'Время изменено'**
  String get timelineMeetingRescheduled;

  /// No description provided for @timelineOther.
  ///
  /// In ru, this message translates to:
  /// **'Действие'**
  String get timelineOther;

  /// No description provided for @timelineStatusChange.
  ///
  /// In ru, this message translates to:
  /// **'{from} → {to}'**
  String timelineStatusChange(String from, String to);

  /// No description provided for @timelineReason.
  ///
  /// In ru, this message translates to:
  /// **'Причина: {reason}'**
  String timelineReason(String reason);

  /// No description provided for @timelineReasonHidden.
  ///
  /// In ru, this message translates to:
  /// **'Объявление скрыто модерацией.'**
  String get timelineReasonHidden;

  /// No description provided for @timelineViaAssistant.
  ///
  /// In ru, this message translates to:
  /// **'Через ассистента'**
  String get timelineViaAssistant;

  /// No description provided for @timelineOfflineQr.
  ///
  /// In ru, this message translates to:
  /// **'Офлайн-QR'**
  String get timelineOfflineQr;

  /// Title of the profile photo and its step.
  ///
  /// In ru, this message translates to:
  /// **'Фото профиля'**
  String get profilePhoto;

  /// Button choosing the profile photo from the gallery or files.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать фото'**
  String get profilePhotoChoose;

  /// Button replacing the profile photo.
  ///
  /// In ru, this message translates to:
  /// **'Заменить фото'**
  String get profilePhotoReplace;

  /// Button taking the profile photo with the camera.
  ///
  /// In ru, this message translates to:
  /// **'Сделать снимок'**
  String get profilePhotoCamera;

  /// Button removing the profile photo.
  ///
  /// In ru, this message translates to:
  /// **'Удалить фото'**
  String get profilePhotoRemove;

  /// While the profile photo uploads.
  ///
  /// In ru, this message translates to:
  /// **'Фото загружается…'**
  String get profilePhotoUploading;

  /// While the server checks and re-encodes the photo.
  ///
  /// In ru, this message translates to:
  /// **'Фото проверяется…'**
  String get profilePhotoProcessing;

  /// The chosen photo file is too large.
  ///
  /// In ru, this message translates to:
  /// **'Файл больше {megabytes} МБ — выберите фото поменьше.'**
  String profilePhotoTooLarge(int megabytes);

  /// The server rejected the photo.
  ///
  /// In ru, this message translates to:
  /// **'Это не похоже на фото: выберите изображение JPEG, PNG, WebP или HEIC.'**
  String get profilePhotoRejected;

  /// The server did not finish checking the photo in time.
  ///
  /// In ru, this message translates to:
  /// **'Фото проверяется слишком долго. Попробуйте ещё раз.'**
  String get profilePhotoTimeout;

  /// Title of the skills section and step.
  ///
  /// In ru, this message translates to:
  /// **'Навыки'**
  String get profileSkills;

  /// The list of skills the user has.
  ///
  /// In ru, this message translates to:
  /// **'Умею'**
  String get profileSkillsCan;

  /// The list of skills the user wants to learn.
  ///
  /// In ru, this message translates to:
  /// **'Хочу научиться'**
  String get profileSkillsWants;

  /// An empty list of skills.
  ///
  /// In ru, this message translates to:
  /// **'Не указаны'**
  String get profileSkillsNone;

  /// Button and title of changing the skills.
  ///
  /// In ru, this message translates to:
  /// **'Изменить навыки'**
  String get profileSkillsEdit;

  /// Chip adding a skill to a list.
  ///
  /// In ru, this message translates to:
  /// **'Добавить'**
  String get profileSkillsAdd;

  /// Search field of the skill tags.
  ///
  /// In ru, this message translates to:
  /// **'Найти навык'**
  String get profileSkillsSearch;

  /// No skill tag matches the search.
  ///
  /// In ru, this message translates to:
  /// **'Ничего не найдено'**
  String get profileSkillsNotFound;

  /// Tooltip of removing a skill from a list.
  ///
  /// In ru, this message translates to:
  /// **'Убрать «{name}»'**
  String profileSkillRemove(String name);

  /// The server rejected skills removed from the reference.
  ///
  /// In ru, this message translates to:
  /// **'Некоторых навыков больше нет в справочнике — уберите их и сохраните снова.'**
  String get profileSkillsUnavailable;

  /// Button and title of changing the name.
  ///
  /// In ru, this message translates to:
  /// **'Изменить имя'**
  String get profileNameChange;

  /// Explanation in the name change dialog.
  ///
  /// In ru, this message translates to:
  /// **'Смена имени записывается в журнал, а следующая будет доступна не сразу. Указывайте настоящие имя и фамилию.'**
  String get profileNameRule;

  /// When the name may change next.
  ///
  /// In ru, this message translates to:
  /// **'Следующая смена имени — не раньше {date}'**
  String profileNameNextChange(String date);

  /// The server refused a name change made too soon.
  ///
  /// In ru, this message translates to:
  /// **'Имя недавно менялось. Следующая смена — не раньше {date}.'**
  String profileNameTooSoon(String date);

  /// Intro of the optional photo step.
  ///
  /// In ru, this message translates to:
  /// **'Добавьте фото, чтобы вас узнавали при встрече. Этот шаг можно пропустить.'**
  String get profileSetupPhotoIntro;

  /// Intro of the optional skills step.
  ///
  /// In ru, this message translates to:
  /// **'Отметьте, что вы умеете и чему хотите научиться, — так проще найти, с кем обменяться навыками. Этот шаг можно пропустить.'**
  String get profileSetupSkillsIntro;

  /// Skips an optional step of filling in the profile.
  ///
  /// In ru, this message translates to:
  /// **'Пропустить'**
  String get profileSkip;

  /// Finishes filling in the profile.
  ///
  /// In ru, this message translates to:
  /// **'Готово'**
  String get profileDone;

  /// Listing search field label
  ///
  /// In ru, this message translates to:
  /// **'Поиск объявлений'**
  String get feedSearch;

  /// Clear the listing search
  ///
  /// In ru, this message translates to:
  /// **'Сбросить поиск'**
  String get feedSearchClear;

  /// No full-text search matches
  ///
  /// In ru, this message translates to:
  /// **'Объявления не найдены'**
  String get feedSearchEmpty;

  /// Tab of own queues and place offers.
  ///
  /// In ru, this message translates to:
  /// **'Очереди и предложения'**
  String get listingsQueue;

  /// Joins the queue of an occupied listing.
  ///
  /// In ru, this message translates to:
  /// **'Встать в очередь'**
  String get waitlistJoin;

  /// Leaves the own place in a listing queue.
  ///
  /// In ru, this message translates to:
  /// **'Выйти из очереди'**
  String get waitlistLeave;

  /// Own one-based place in the listing queue.
  ///
  /// In ru, this message translates to:
  /// **'Ваше место в очереди: {position}'**
  String waitlistPosition(int position);

  /// Re-reads the own place in the queue.
  ///
  /// In ru, this message translates to:
  /// **'Обновить позицию'**
  String get waitlistRefresh;

  /// Queue entry without a place yet.
  ///
  /// In ru, this message translates to:
  /// **'Ожидание в очереди'**
  String get waitlistWaiting;

  /// The queues and offers tab without active entries.
  ///
  /// In ru, this message translates to:
  /// **'Вы не стоите в очередях, предложений места нет'**
  String get waitlistEmpty;

  /// Heading of active queues in the My tab.
  ///
  /// In ru, this message translates to:
  /// **'Ваши очереди'**
  String get waitlistSection;

  /// No description provided for @activityQueueError.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить очередь.'**
  String get activityQueueError;

  /// No description provided for @activityQueueLeft.
  ///
  /// In ru, this message translates to:
  /// **'Вы вышли из очереди'**
  String get activityQueueLeft;

  /// No description provided for @activityQueueRemoved.
  ///
  /// In ru, this message translates to:
  /// **'Запись снята с очереди'**
  String get activityQueueRemoved;

  /// No description provided for @activityQueueArchiveEmpty.
  ///
  /// In ru, this message translates to:
  /// **'В архиве очереди пока нет записей.'**
  String get activityQueueArchiveEmpty;

  /// The listing has a free place, so a queue is not available.
  ///
  /// In ru, this message translates to:
  /// **'Место уже свободно: забронируйте вещь.'**
  String get waitlistFree;

  /// The user already has an active queue entry.
  ///
  /// In ru, this message translates to:
  /// **'Вы уже стоите в этой очереди.'**
  String get waitlistDuplicate;

  /// A participant cannot join the queue of their own application.
  ///
  /// In ru, this message translates to:
  /// **'Вы уже участвуете в этом объявлении.'**
  String get waitlistParticipating;

  /// The listing type has no limited places to wait for.
  ///
  /// In ru, this message translates to:
  /// **'У этого объявления нет очереди.'**
  String get waitlistUnavailable;

  /// A place offer is already active for another participant.
  ///
  /// In ru, this message translates to:
  /// **'Место предложено другому участнику.'**
  String get waitlistOfferPending;

  /// The own place offer is no longer active.
  ///
  /// In ru, this message translates to:
  /// **'Предложение места больше не действует.'**
  String get waitlistOfferMissing;

  /// The own place offer expired before confirmation.
  ///
  /// In ru, this message translates to:
  /// **'Срок предложения места истёк.'**
  String get waitlistOfferExpired;

  /// Heading of place offers in the My tab.
  ///
  /// In ru, this message translates to:
  /// **'Предложения места'**
  String get offerSection;

  /// Screen opened by the place offer notification.
  ///
  /// In ru, this message translates to:
  /// **'Предложение места'**
  String get offerTitle;

  /// Heading of the place offer card.
  ///
  /// In ru, this message translates to:
  /// **'Вам предложили место'**
  String get offerOffered;

  /// Remaining offer time counted from the server expiry.
  ///
  /// In ru, this message translates to:
  /// **'Предложение истекает через {time}'**
  String offerCountdown(String time);

  /// The countdown reached the server expiry instant.
  ///
  /// In ru, this message translates to:
  /// **'Срок предложения истёк.'**
  String get offerExpired;

  /// Confirms the place offer and creates an application.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить'**
  String get offerAccept;

  /// Declines the place offer; it goes to the next member.
  ///
  /// In ru, this message translates to:
  /// **'Отказаться'**
  String get offerDecline;

  /// The place offer was confirmed.
  ///
  /// In ru, this message translates to:
  /// **'Предложение подтверждено. Заявка ждёт ответа автора.'**
  String get offerConfirmed;

  /// The place offer was declined.
  ///
  /// In ru, this message translates to:
  /// **'Вы отказались от предложения.'**
  String get offerDeclined;

  /// No description provided for @offerRevoked.
  ///
  /// In ru, this message translates to:
  /// **'Предложение места отозвано.'**
  String get offerRevoked;

  /// The notification opens a place offer that is already gone.
  ///
  /// In ru, this message translates to:
  /// **'Это предложение больше не действует.'**
  String get offerUnavailable;

  /// Opens the listing of an unavailable place offer.
  ///
  /// In ru, this message translates to:
  /// **'Открыть объявление'**
  String get offerOpenListing;

  /// No description provided for @activityOfferClaimed.
  ///
  /// In ru, this message translates to:
  /// **'Предложение принято'**
  String get activityOfferClaimed;

  /// No description provided for @activityOfferBy.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите до {time}'**
  String activityOfferBy(String time);

  /// No description provided for @activityOfferHint.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите место, пока действует предложение.'**
  String get activityOfferHint;

  /// No description provided for @activityOfferOffline.
  ///
  /// In ru, this message translates to:
  /// **'Подключитесь к сети, чтобы ответить на предложение.'**
  String get activityOfferOffline;

  /// Shown while the realtime client connects.
  ///
  /// In ru, this message translates to:
  /// **'Подключение к реальному времени…'**
  String get realtimeConnecting;

  /// Shown while the realtime client reconnects after a dropped connection.
  ///
  /// In ru, this message translates to:
  /// **'Связь с реальным временем потеряна. Переподключение…'**
  String get realtimeReconnecting;

  /// Realtime connection is healthy.
  ///
  /// In ru, this message translates to:
  /// **'Реальное время подключено'**
  String get realtimeConnected;

  /// Realtime is not connected.
  ///
  /// In ru, this message translates to:
  /// **'Реальное время отключено'**
  String get realtimeOffline;

  /// The screen is reloading data through the API, e.g. after returning from the background.
  ///
  /// In ru, this message translates to:
  /// **'Обновляем данные…'**
  String get realtimeUpdating;

  /// A realtime token was rejected because the session ended.
  ///
  /// In ru, this message translates to:
  /// **'Сессия завершена. Войдите снова.'**
  String get realtimeSessionEnded;

  /// The user is not a member of the realtime channel.
  ///
  /// In ru, this message translates to:
  /// **'Нет доступа к этому каналу.'**
  String get realtimeChannelForbidden;

  /// The realtime channel name was rejected by the server.
  ///
  /// In ru, this message translates to:
  /// **'Канал недоступен.'**
  String get realtimeChannelInvalid;

  /// The realtime server or its API is temporarily unavailable.
  ///
  /// In ru, this message translates to:
  /// **'Реальное время временно недоступно. Попробуем снова.'**
  String get realtimeUnavailable;

  /// Centrifugo no longer kept the stream position, so the state was reloaded through the API.
  ///
  /// In ru, this message translates to:
  /// **'Часть событий уже недоступна — данные обновлены.'**
  String get realtimeHistoryLost;

  /// The device or the realtime server cannot be reached.
  ///
  /// In ru, this message translates to:
  /// **'Нет связи. Переподключение…'**
  String get realtimeNetworkLost;

  /// An unexpected realtime failure.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось обновить реальное время. Попробуйте позже.'**
  String get realtimeError;

  /// Time of the last realtime event, already formatted in the city time zone.
  ///
  /// In ru, this message translates to:
  /// **'Последнее событие: {time}'**
  String realtimeLastEvent(String time);

  /// Android system notification when personal text is unavailable
  ///
  /// In ru, this message translates to:
  /// **'У вас новое уведомление.'**
  String get pushGenericBody;

  /// Title of the in-app notification centre.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления'**
  String get notificationsTitle;

  /// The notification centre has no records.
  ///
  /// In ru, this message translates to:
  /// **'Пока нет уведомлений'**
  String get notificationsEmpty;

  /// Marks every notification of the inbox read.
  ///
  /// In ru, this message translates to:
  /// **'Отметить все прочитанными'**
  String get notificationsMarkAllRead;

  /// The notification type has no known destination; the app does not open a wrong screen.
  ///
  /// In ru, this message translates to:
  /// **'Для этого уведомления в приложении пока нет экрана.'**
  String get notificationsNoScreen;

  /// No description provided for @notificationsUnread.
  ///
  /// In ru, this message translates to:
  /// **'Непрочитанное уведомление'**
  String get notificationsUnread;

  /// Accessibility label for a notification with important status.
  ///
  /// In ru, this message translates to:
  /// **'Важное уведомление'**
  String get notificationsImportant;

  /// Badge for a notification that groups several events.
  ///
  /// In ru, this message translates to:
  /// **'Сводка'**
  String get notificationsGrouped;

  /// No description provided for @notificationsUnreadCount.
  ///
  /// In ru, this message translates to:
  /// **'Непрочитанные ({count})'**
  String notificationsUnreadCount(int count);

  /// No description provided for @notificationsEarlier.
  ///
  /// In ru, this message translates to:
  /// **'Прочитанные'**
  String get notificationsEarlier;

  /// No description provided for @notificationsReading.
  ///
  /// In ru, this message translates to:
  /// **'Отмечаем прочитанными'**
  String get notificationsReading;

  /// No description provided for @notificationsLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить уведомления'**
  String get notificationsLoadFailed;

  /// No description provided for @notificationsRefreshFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось обновить уведомления. {reason}'**
  String notificationsRefreshFailed(String reason);

  /// No description provided for @notificationsReadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось отметить уведомления прочитанными. {reason}'**
  String notificationsReadFailed(String reason);

  /// No description provided for @notificationsEmptyDescription.
  ///
  /// In ru, this message translates to:
  /// **'Здесь появятся новые сообщения, отклики и напоминания.'**
  String get notificationsEmptyDescription;

  /// No description provided for @notificationsLoadEarlier.
  ///
  /// In ru, this message translates to:
  /// **'Загрузить более ранние уведомления'**
  String get notificationsLoadEarlier;

  /// No description provided for @notificationsCategoryChat.
  ///
  /// In ru, this message translates to:
  /// **'Чаты'**
  String get notificationsCategoryChat;

  /// No description provided for @notificationsCategoryOffers.
  ///
  /// In ru, this message translates to:
  /// **'Предложения из очереди'**
  String get notificationsCategoryOffers;

  /// No description provided for @notificationsCategoryMeetings.
  ///
  /// In ru, this message translates to:
  /// **'Встречи'**
  String get notificationsCategoryMeetings;

  /// No description provided for @notificationsCategoryListings.
  ///
  /// In ru, this message translates to:
  /// **'Объявления'**
  String get notificationsCategoryListings;

  /// No description provided for @notificationsCategoryOther.
  ///
  /// In ru, this message translates to:
  /// **'Другие уведомления'**
  String get notificationsCategoryOther;

  /// No description provided for @notificationsOpenChat.
  ///
  /// In ru, this message translates to:
  /// **'Открыть чат'**
  String get notificationsOpenChat;

  /// No description provided for @notificationsOpenOffer.
  ///
  /// In ru, this message translates to:
  /// **'Посмотреть предложение'**
  String get notificationsOpenOffer;

  /// No description provided for @notificationsOpenMeeting.
  ///
  /// In ru, this message translates to:
  /// **'Открыть встречу'**
  String get notificationsOpenMeeting;

  /// No description provided for @notificationsOpenInteraction.
  ///
  /// In ru, this message translates to:
  /// **'Открыть взаимодействие'**
  String get notificationsOpenInteraction;

  /// No description provided for @notificationSettingsLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить настройки'**
  String get notificationSettingsLoadFailed;

  /// No description provided for @notificationSettingsInboxChannel.
  ///
  /// In ru, this message translates to:
  /// **'В приложении'**
  String get notificationSettingsInboxChannel;

  /// No description provided for @notificationSettingsInboxChannelDescription.
  ///
  /// In ru, this message translates to:
  /// **'Доступны все уведомления'**
  String get notificationSettingsInboxChannelDescription;

  /// No description provided for @notificationSettingsPushAllowed.
  ///
  /// In ru, this message translates to:
  /// **'Системные push-уведомления разрешены'**
  String get notificationSettingsPushAllowed;

  /// No description provided for @notificationSettingsPushBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Push-уведомления отключены в системе. Разрешите уведомления для «Кампуса» в настройках устройства.'**
  String get notificationSettingsPushBlocked;

  /// No description provided for @notificationSettingsThisDevice.
  ///
  /// In ru, this message translates to:
  /// **'На этом устройстве'**
  String get notificationSettingsThisDevice;

  /// No description provided for @notificationSettingsBrowser.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления в браузере'**
  String get notificationSettingsBrowser;

  /// No description provided for @notificationSettingsBrowserTypes.
  ///
  /// In ru, this message translates to:
  /// **'Типы уведомлений в браузере'**
  String get notificationSettingsBrowserTypes;

  /// No description provided for @notificationSettingsBrowserTypesDescription.
  ///
  /// In ru, this message translates to:
  /// **'Выберите, какие из включённых типов могут приходить в браузере.'**
  String get notificationSettingsBrowserTypesDescription;

  /// No description provided for @notificationSettingsBrowserEnable.
  ///
  /// In ru, this message translates to:
  /// **'Включить в этом браузере'**
  String get notificationSettingsBrowserEnable;

  /// No description provided for @notificationSettingsBrowserDisable.
  ///
  /// In ru, this message translates to:
  /// **'Отключить в этом браузере'**
  String get notificationSettingsBrowserDisable;

  /// No description provided for @notificationSettingsBrowserBlocked.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите уведомления в настройках браузера и вернитесь сюда.'**
  String get notificationSettingsBrowserBlocked;

  /// No description provided for @notificationSettingsBrowserUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления в браузере сейчас недоступны.'**
  String get notificationSettingsBrowserUnavailable;

  /// No description provided for @notificationSettingsBrowserUnsupported.
  ///
  /// In ru, this message translates to:
  /// **'Здесь нельзя получать push-уведомления. На iPhone или iPad откройте Кампус с экрана «Домой».'**
  String get notificationSettingsBrowserUnsupported;

  /// No description provided for @notificationSettingsBrowserFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось обновить уведомления в браузере.'**
  String get notificationSettingsBrowserFailed;

  /// No description provided for @notificationTrayOpen.
  ///
  /// In ru, this message translates to:
  /// **'Открыть'**
  String get notificationTrayOpen;

  /// No description provided for @notificationTrayExit.
  ///
  /// In ru, this message translates to:
  /// **'Выход'**
  String get notificationTrayExit;

  /// No description provided for @notificationSettingsPushConsent.
  ///
  /// In ru, this message translates to:
  /// **'Содержимое push-уведомлений'**
  String get notificationSettingsPushConsent;

  /// No description provided for @notificationSettingsPushConsentDescription.
  ///
  /// In ru, this message translates to:
  /// **'Без согласия на передачу текста уведомлений push на Android и в браузере приходит без имён и текста сообщений.'**
  String get notificationSettingsPushConsentDescription;

  /// No description provided for @notificationSettingsMutedChats.
  ///
  /// In ru, this message translates to:
  /// **'Отключённые чаты'**
  String get notificationSettingsMutedChats;

  /// No description provided for @notificationSettingsMutedChatsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Нет отключённых чатов'**
  String get notificationSettingsMutedChatsEmpty;

  /// No description provided for @notificationSettingsMutedChatsDescription.
  ///
  /// In ru, this message translates to:
  /// **'Здесь появятся чаты, для которых вы отключите уведомления.'**
  String get notificationSettingsMutedChatsDescription;

  /// No description provided for @notificationSettingsMutedChatsFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить отключённые чаты'**
  String get notificationSettingsMutedChatsFailed;

  /// No description provided for @notificationSettingsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Настройки уведомлений'**
  String get notificationSettingsTitle;

  /// No description provided for @notificationSettingsChatTitle.
  ///
  /// In ru, this message translates to:
  /// **'Уведомления чата'**
  String get notificationSettingsChatTitle;

  /// No description provided for @notificationSettingsChatSection.
  ///
  /// In ru, this message translates to:
  /// **'Этот чат'**
  String get notificationSettingsChatSection;

  /// No description provided for @notificationSettingsChatDescription.
  ///
  /// In ru, this message translates to:
  /// **'Сообщения этого чата остаются доступны в приложении.'**
  String get notificationSettingsChatDescription;

  /// No description provided for @notificationSettingsMute.
  ///
  /// In ru, this message translates to:
  /// **'Отключить уведомления этого чата'**
  String get notificationSettingsMute;

  /// No description provided for @notificationSettingsQuiet.
  ///
  /// In ru, this message translates to:
  /// **'Тихие часы'**
  String get notificationSettingsQuiet;

  /// No description provided for @notificationSettingsQuietDescription.
  ///
  /// In ru, this message translates to:
  /// **'Важные уведомления включённых типов могут приходить и в тихие часы.'**
  String get notificationSettingsQuietDescription;

  /// No description provided for @notificationSettingsQuietEnabled.
  ///
  /// In ru, this message translates to:
  /// **'Включить тихие часы'**
  String get notificationSettingsQuietEnabled;

  /// No description provided for @notificationSettingsZone.
  ///
  /// In ru, this message translates to:
  /// **'Часовой пояс города: {zone}'**
  String notificationSettingsZone(String zone);

  /// No description provided for @notificationSettingsStart.
  ///
  /// In ru, this message translates to:
  /// **'Начало'**
  String get notificationSettingsStart;

  /// No description provided for @notificationSettingsEnd.
  ///
  /// In ru, this message translates to:
  /// **'Окончание'**
  String get notificationSettingsEnd;

  /// No description provided for @notificationSettingsNextDay.
  ///
  /// In ru, this message translates to:
  /// **'{time} (на следующий день)'**
  String notificationSettingsNextDay(String time);

  /// No description provided for @notificationSettingsEqualTimes.
  ///
  /// In ru, this message translates to:
  /// **'Укажите разное время начала и окончания.'**
  String get notificationSettingsEqualTimes;

  /// No description provided for @notificationSettingsTypes.
  ///
  /// In ru, this message translates to:
  /// **'Каналы доставки'**
  String get notificationSettingsTypes;

  /// No description provided for @notificationSettingsTypesDescription.
  ///
  /// In ru, this message translates to:
  /// **'Выберите типы push-уведомлений и системных уведомлений на компьютере. Настройки действуют на всех устройствах аккаунта.'**
  String get notificationSettingsTypesDescription;

  /// No description provided for @notificationSettingsSave.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить изменения'**
  String get notificationSettingsSave;

  /// No description provided for @notificationSettingsSaved.
  ///
  /// In ru, this message translates to:
  /// **'Изменения сохранены'**
  String get notificationSettingsSaved;

  /// No description provided for @notificationSettingsSaveFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось сохранить изменения. {reason}'**
  String notificationSettingsSaveFailed(String reason);

  /// No description provided for @notificationSettingsConflict.
  ///
  /// In ru, this message translates to:
  /// **'Настройки изменились на другом устройстве. Проверьте актуальные значения и повторите попытку.'**
  String get notificationSettingsConflict;

  /// No description provided for @notificationSettingsChatForbidden.
  ///
  /// In ru, this message translates to:
  /// **'Изменить уведомления этого чата могут только его участники.'**
  String get notificationSettingsChatForbidden;

  /// No description provided for @notificationSettingsTypeUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Этот тип уведомлений недоступен.'**
  String get notificationSettingsTypeUnavailable;

  /// No description provided for @notificationTypeListingActivity.
  ///
  /// In ru, this message translates to:
  /// **'Активность в объявлениях'**
  String get notificationTypeListingActivity;

  /// No description provided for @notificationTypeListingCancelled.
  ///
  /// In ru, this message translates to:
  /// **'Отмена объявлений'**
  String get notificationTypeListingCancelled;

  /// No description provided for @notificationTypeWaitlistJoined.
  ///
  /// In ru, this message translates to:
  /// **'Новые участники очереди'**
  String get notificationTypeWaitlistJoined;

  /// No description provided for @notificationTypeWaitlistCleared.
  ///
  /// In ru, this message translates to:
  /// **'Отмена очереди'**
  String get notificationTypeWaitlistCleared;

  /// No description provided for @notificationTypeWaitlistOpen.
  ///
  /// In ru, this message translates to:
  /// **'Свободные места для участников очереди'**
  String get notificationTypeWaitlistOpen;

  /// No description provided for @notificationTypeOffer.
  ///
  /// In ru, this message translates to:
  /// **'Предложения места из очереди'**
  String get notificationTypeOffer;

  /// No description provided for @notificationTypeOfferExpired.
  ///
  /// In ru, this message translates to:
  /// **'Истечение предложений из очереди'**
  String get notificationTypeOfferExpired;

  /// No description provided for @notificationTypePurchaseConditions.
  ///
  /// In ru, this message translates to:
  /// **'Изменение условий совместной закупки'**
  String get notificationTypePurchaseConditions;

  /// No description provided for @notificationTypePurchaseFixed.
  ///
  /// In ru, this message translates to:
  /// **'Фиксация совместной закупки'**
  String get notificationTypePurchaseFixed;

  /// No description provided for @notificationTypePurchaseCancelled.
  ///
  /// In ru, this message translates to:
  /// **'Отмена совместной закупки'**
  String get notificationTypePurchaseCancelled;

  /// No description provided for @notificationTypePurchaseReminder.
  ///
  /// In ru, this message translates to:
  /// **'Напоминания о совместной закупке'**
  String get notificationTypePurchaseReminder;

  /// No description provided for @notificationTypeWithdrawalRequested.
  ///
  /// In ru, this message translates to:
  /// **'Запросы на выход из закупки'**
  String get notificationTypeWithdrawalRequested;

  /// No description provided for @notificationTypeWithdrawalDecided.
  ///
  /// In ru, this message translates to:
  /// **'Решения по выходу из закупки'**
  String get notificationTypeWithdrawalDecided;

  /// No description provided for @notificationTypePurchasePayment.
  ///
  /// In ru, this message translates to:
  /// **'Оплата совместной закупки'**
  String get notificationTypePurchasePayment;

  /// No description provided for @notificationTypeMeetingProposed.
  ///
  /// In ru, this message translates to:
  /// **'Предложения о встрече'**
  String get notificationTypeMeetingProposed;

  /// No description provided for @notificationTypeMeetingScheduled.
  ///
  /// In ru, this message translates to:
  /// **'Назначенные встречи'**
  String get notificationTypeMeetingScheduled;

  /// No description provided for @notificationTypeMeetingRescheduled.
  ///
  /// In ru, this message translates to:
  /// **'Перенос встреч'**
  String get notificationTypeMeetingRescheduled;

  /// No description provided for @notificationTypeMeetingReminder.
  ///
  /// In ru, this message translates to:
  /// **'Напоминания о встречах'**
  String get notificationTypeMeetingReminder;

  /// No description provided for @notificationTypeResponse.
  ///
  /// In ru, this message translates to:
  /// **'Новые отклики'**
  String get notificationTypeResponse;

  /// No description provided for @notificationTypeBooking.
  ///
  /// In ru, this message translates to:
  /// **'Изменения бронирований'**
  String get notificationTypeBooking;

  /// No description provided for @notificationTypeStatus.
  ///
  /// In ru, this message translates to:
  /// **'Изменения статусов'**
  String get notificationTypeStatus;

  /// No description provided for @notificationTypeMessage.
  ///
  /// In ru, this message translates to:
  /// **'Новые сообщения в чатах'**
  String get notificationTypeMessage;

  /// No description provided for @notificationTypeDeadline.
  ///
  /// In ru, this message translates to:
  /// **'Напоминания о сроках'**
  String get notificationTypeDeadline;

  /// No description provided for @notificationTypeModeration.
  ///
  /// In ru, this message translates to:
  /// **'Решения модераторов'**
  String get notificationTypeModeration;

  /// No description provided for @notificationTypeEvent.
  ///
  /// In ru, this message translates to:
  /// **'Напоминания о мероприятиях'**
  String get notificationTypeEvent;

  /// No description provided for @notificationTypeReturn.
  ///
  /// In ru, this message translates to:
  /// **'Напоминания о возврате'**
  String get notificationTypeReturn;

  /// No description provided for @notificationTypeOther.
  ///
  /// In ru, this message translates to:
  /// **'Другой тип уведомления ({type})'**
  String notificationTypeOther(String type);

  /// Listing kind name: event with seats.
  ///
  /// In ru, this message translates to:
  /// **'Мероприятие'**
  String get listingKindEvent;

  /// Tooltip and title of the event creation screen.
  ///
  /// In ru, this message translates to:
  /// **'Новое событие'**
  String get eventCreate;

  /// Title of the event edit screen and its action.
  ///
  /// In ru, this message translates to:
  /// **'Изменить событие'**
  String get eventEdit;

  /// Label of the event start field.
  ///
  /// In ru, this message translates to:
  /// **'Начало'**
  String get eventStartsAt;

  /// Label of the event end field.
  ///
  /// In ru, this message translates to:
  /// **'Окончание'**
  String get eventEndsAt;

  /// Label of the event location field.
  ///
  /// In ru, this message translates to:
  /// **'Место'**
  String get eventLocation;

  /// Event location on a card.
  ///
  /// In ru, this message translates to:
  /// **'Место: {location}'**
  String eventLocationValue(String location);

  /// Label of the event seat limit field.
  ///
  /// In ru, this message translates to:
  /// **'Лимит мест'**
  String get eventCapacity;

  /// Remaining seats of an event; zero reads as no seats left.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, =0{Мест нет} one{Осталось {count} место} few{Осталось {count} места} many{Осталось {count} мест} other{Осталось {count} места}}'**
  String eventSeatsLeft(int count);

  /// The event has no free seats.
  ///
  /// In ru, this message translates to:
  /// **'Мест нет'**
  String get eventNoSeats;

  /// Sign up for an event with a free seat.
  ///
  /// In ru, this message translates to:
  /// **'Записаться'**
  String get eventSignup;

  /// The user is registered for the event.
  ///
  /// In ru, this message translates to:
  /// **'Вы записаны'**
  String get eventRegistered;

  /// The user is waiting in the event queue.
  ///
  /// In ru, this message translates to:
  /// **'Вы в очереди'**
  String get eventQueued;

  /// Join the event queue when no seats are left.
  ///
  /// In ru, this message translates to:
  /// **'Встать в очередь'**
  String get eventJoinQueue;

  /// Cancel an event registration.
  ///
  /// In ru, this message translates to:
  /// **'Отменить запись'**
  String get eventCancelSignup;

  /// Registered participants list title.
  ///
  /// In ru, this message translates to:
  /// **'Записавшиеся'**
  String get eventParticipants;

  /// Status of a registered participant in the event list.
  ///
  /// In ru, this message translates to:
  /// **'Записан'**
  String get eventParticipantRegistered;

  /// Nobody has registered for the event yet.
  ///
  /// In ru, this message translates to:
  /// **'Пока никто не записался'**
  String get eventParticipantsEmpty;

  /// The event started, so signups are closed.
  ///
  /// In ru, this message translates to:
  /// **'Запись закрыта'**
  String get eventSignupClosed;

  /// The event schedule is invalid.
  ///
  /// In ru, this message translates to:
  /// **'Мероприятие должно начинаться в будущем и заканчиваться после начала.'**
  String get eventTimeInvalid;

  /// Event schedule range with formatted start and end.
  ///
  /// In ru, this message translates to:
  /// **'{start} — {end}'**
  String eventTimeRange(String start, String end);

  /// The seat limit is below one.
  ///
  /// In ru, this message translates to:
  /// **'Лимит мест должен быть не меньше 1.'**
  String get eventCapacityInvalid;

  /// The seat limit is below the registered participant count.
  ///
  /// In ru, this message translates to:
  /// **'Лимит не может быть меньше числа записавшихся: {registered}.'**
  String eventCapacityBelowRegistered(int registered);

  /// The server refused a seat limit below the registered count.
  ///
  /// In ru, this message translates to:
  /// **'Нельзя уменьшить лимит мест ниже числа записавшихся.'**
  String get eventCapacityConflict;

  /// Menu of secondary actions of the home screen.
  ///
  /// In ru, this message translates to:
  /// **'Ещё'**
  String get moreActions;

  /// Kind of a listing: the author exchanges the item for another one.
  ///
  /// In ru, this message translates to:
  /// **'Обменяю'**
  String get listingKindExchange;

  /// Tooltip of the home screen button that opens the exchange form.
  ///
  /// In ru, this message translates to:
  /// **'Создать «Обменяю»'**
  String get feedCreateExchange;

  /// Title of the form that publishes an exchange listing.
  ///
  /// In ru, this message translates to:
  /// **'Новое объявление «Обменяю»'**
  String get exchangeCreateTitle;

  /// Heading of the author's offers list.
  ///
  /// In ru, this message translates to:
  /// **'Предложения'**
  String get exchangeOfferTitle;

  /// Heading of the form where a participant offers an item.
  ///
  /// In ru, this message translates to:
  /// **'Предложите свою вещь'**
  String get exchangeOfferFormTitle;

  /// Label of the field where a participant describes the item they bring.
  ///
  /// In ru, this message translates to:
  /// **'Что вы предлагаете'**
  String get exchangeOfferDescriptionLabel;

  /// The offer description is empty.
  ///
  /// In ru, this message translates to:
  /// **'Опишите, что вы предлагаете.'**
  String get exchangeOfferRequired;

  /// Submits the item offer.
  ///
  /// In ru, this message translates to:
  /// **'Отправить предложение'**
  String get exchangeOfferSend;

  /// The offer reached the author.
  ///
  /// In ru, this message translates to:
  /// **'Предложение отправлено.'**
  String get exchangeOfferSent;

  /// The item the participant offered in exchange.
  ///
  /// In ru, this message translates to:
  /// **'Ваше предложение: {description}'**
  String exchangeOfferMine(String description);

  /// The author has no offers yet.
  ///
  /// In ru, this message translates to:
  /// **'Предложений пока нет.'**
  String get exchangeOfferListEmpty;

  /// The author chooses this offer.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать'**
  String get exchangeOfferAccept;

  /// The author chose the offer.
  ///
  /// In ru, this message translates to:
  /// **'Предложение выбрано.'**
  String get exchangeOfferAccepted;

  /// The offer lost to another one.
  ///
  /// In ru, this message translates to:
  /// **'Автор выбрал другое предложение.'**
  String get exchangeOfferRejectedAnother;

  /// A second offer by the same participant.
  ///
  /// In ru, this message translates to:
  /// **'Вы уже предложили вещь: дождитесь ответа автора.'**
  String get exchangeOfferDuplicate;

  /// The server rejected the offer description.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте описание предложения.'**
  String get exchangeOfferInvalid;

  /// Remaining hold time in hours and minutes.
  ///
  /// In ru, this message translates to:
  /// **'До снятия брони: {hours} ч {minutes} мин'**
  String reservationTimeLeft(int hours, int minutes);

  /// Remaining hold time under an hour.
  ///
  /// In ru, this message translates to:
  /// **'До снятия брони: {minutes} мин'**
  String reservationTimeLeftMinutes(int minutes);

  /// The hold ends in less than a minute.
  ///
  /// In ru, this message translates to:
  /// **'Бронь снимается меньше чем через минуту.'**
  String get reservationTimeLeftSoon;

  /// The hold is over.
  ///
  /// In ru, this message translates to:
  /// **'Срок брони истёк.'**
  String get reservationTimeLeftEnded;

  /// A meeting keeps the hold alive.
  ///
  /// In ru, this message translates to:
  /// **'Назначьте встречу, чтобы сохранить бронь.'**
  String get reservationMeetingHint;

  /// The hold now lasts until the scheduled meeting.
  ///
  /// In ru, this message translates to:
  /// **'Бронь продлена до встречи: {time}'**
  String reservationUntilMeeting(String time);

  /// The reservation was released because no meeting was scheduled in time.
  ///
  /// In ru, this message translates to:
  /// **'Бронь снята: встреча не назначена вовремя.'**
  String get reservationExpiredByDeadline;

  /// The item another participant offers in an exchange.
  ///
  /// In ru, this message translates to:
  /// **'Предлагает: {description}'**
  String exchangeOfferItem(String description);

  /// Название вида объявления: навык.
  ///
  /// In ru, this message translates to:
  /// **'Навык'**
  String get listingKindSkill;

  /// Section heading for a listing title, description, and category.
  ///
  /// In ru, this message translates to:
  /// **'Подробности'**
  String get listingEditorDetails;

  /// Section heading for controls for a listing visibility and audience.
  ///
  /// In ru, this message translates to:
  /// **'Кто увидит объявление'**
  String get listingEditorVisibility;

  /// Action and dialog title to review a listing before publishing.
  ///
  /// In ru, this message translates to:
  /// **'Предпросмотр'**
  String get listingEditorPreview;

  /// Label for terms such as free participation in a listing preview.
  ///
  /// In ru, this message translates to:
  /// **'Условия участия'**
  String get listingEditorTerms;

  /// Current free participation terms for skill and help listings.
  ///
  /// In ru, this message translates to:
  /// **'Безвозмездно'**
  String get listingEditorFree;

  /// Field message when the server rejects a form value.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте значение.'**
  String get listingEditorCheckField;

  /// Field message when the server rejects the selected category.
  ///
  /// In ru, this message translates to:
  /// **'Выберите доступную категорию.'**
  String get listingEditorCategoryInvalid;

  /// Label for the help request description field.
  ///
  /// In ru, this message translates to:
  /// **'Что нужно сделать?'**
  String get helpEditorTask;

  /// Поле направления объявления о навыке.
  ///
  /// In ru, this message translates to:
  /// **'Направление'**
  String get skillDirection;

  /// Заголовок формы создания объявления о навыке.
  ///
  /// In ru, this message translates to:
  /// **'Новое объявление о навыке'**
  String get skillCreateTitle;

  /// Автор предлагает научить навыку.
  ///
  /// In ru, this message translates to:
  /// **'Могу научить'**
  String get skillDirectionTeach;

  /// Автор ищет того, кто научит навыку.
  ///
  /// In ru, this message translates to:
  /// **'Хочу научиться'**
  String get skillDirectionLearn;

  /// Направление навыка не выбрано.
  ///
  /// In ru, this message translates to:
  /// **'Выберите, чему вы можете научить или хотите научиться.'**
  String get skillDirectionRequired;

  /// Объявление о навыке успешно создано.
  ///
  /// In ru, this message translates to:
  /// **'Объявление о навыке опубликовано.'**
  String get skillPublished;

  /// Заголовок списка вариантов времени занятия.
  ///
  /// In ru, this message translates to:
  /// **'Варианты времени'**
  String get lessonOptionsTitle;

  /// Участник предлагает занятие с вариантами времени.
  ///
  /// In ru, this message translates to:
  /// **'Предложить занятие'**
  String get lessonPropose;

  /// Заголовок формы предложения занятия.
  ///
  /// In ru, this message translates to:
  /// **'Время занятия'**
  String get lessonProposeTitle;

  /// Создаёт следующее занятие с тем же участником.
  ///
  /// In ru, this message translates to:
  /// **'Ещё занятие'**
  String get lessonRepeat;

  /// Заголовок формы повторного занятия.
  ///
  /// In ru, this message translates to:
  /// **'Ещё занятие с {name}'**
  String lessonRepeatTitle(String name);

  /// Вторая сторона повторного занятия.
  ///
  /// In ru, this message translates to:
  /// **'С кем: {name}'**
  String lessonCounterpart(String name);

  /// Explains how the other participant responds to lesson options.
  ///
  /// In ru, this message translates to:
  /// **'Другой участник увидит варианты и сможет подтвердить подходящее время.'**
  String get lessonProposalNextStep;

  /// Подсказка о числе вариантов времени.
  ///
  /// In ru, this message translates to:
  /// **'Выберите от {min} до {max} вариантов времени.'**
  String lessonOptionsHint(int min, int max);

  /// Номер варианта времени занятия.
  ///
  /// In ru, this message translates to:
  /// **'Вариант {number}'**
  String lessonOptionNumber(int number);

  /// Добавляет ещё один вариант времени.
  ///
  /// In ru, this message translates to:
  /// **'Добавить вариант времени'**
  String get lessonAddOption;

  /// Удаляет вариант времени из формы.
  ///
  /// In ru, this message translates to:
  /// **'Удалить вариант'**
  String get lessonRemoveOption;

  /// Вариантов времени меньше допустимого.
  ///
  /// In ru, this message translates to:
  /// **'Добавьте хотя бы {min} варианта времени.'**
  String lessonOptionsTooFew(int min);

  /// Достигнут предел вариантов времени.
  ///
  /// In ru, this message translates to:
  /// **'Можно добавить не больше {max} вариантов времени.'**
  String lessonOptionsTooMany(int max);

  /// Сервер отклонил число или значения вариантов времени.
  ///
  /// In ru, this message translates to:
  /// **'У занятия должно быть от {min} до {max} вариантов времени в будущем.'**
  String lessonOptionsInvalid(int min, int max);

  /// Занятие уже обработано, вариант времени недоступен.
  ///
  /// In ru, this message translates to:
  /// **'На занятие уже ответили. Обновите объявление.'**
  String get lessonConflict;

  /// Нет прав на действие с занятием.
  ///
  /// In ru, this message translates to:
  /// **'Отвечать на занятие могут только автор и участник.'**
  String get lessonForbidden;

  /// Занятие проходит онлайн.
  ///
  /// In ru, this message translates to:
  /// **'Онлайн'**
  String get lessonOnline;

  /// Занятие проходит очно.
  ///
  /// In ru, this message translates to:
  /// **'Очно'**
  String get lessonOffline;

  /// Переключатель онлайн-формата занятия.
  ///
  /// In ru, this message translates to:
  /// **'Онлайн-встреча'**
  String get lessonOnlineSwitch;

  /// Поле места очного занятия.
  ///
  /// In ru, this message translates to:
  /// **'Место занятия'**
  String get lessonPlaceLabel;

  /// Вариант времени ожидает ответа.
  ///
  /// In ru, this message translates to:
  /// **'Ждёт ответа'**
  String get lessonOptionProposed;

  /// Выбранный вариант времени занятия.
  ///
  /// In ru, this message translates to:
  /// **'Выбран'**
  String get lessonOptionSelected;

  /// Отклонённый вариант времени занятия.
  ///
  /// In ru, this message translates to:
  /// **'Отклонён'**
  String get lessonOptionDeclined;

  /// Вариант времени предложен текущим пользователем.
  ///
  /// In ru, this message translates to:
  /// **'Ваш вариант'**
  String get lessonOptionByYou;

  /// Вариант времени предложен участником.
  ///
  /// In ru, this message translates to:
  /// **'Вариант участника'**
  String get lessonOptionByParticipant;

  /// Вариант времени предложен автором объявления.
  ///
  /// In ru, this message translates to:
  /// **'Вариант автора'**
  String get lessonOptionByAuthor;

  /// Выбирает вариант времени занятия.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать это время'**
  String get lessonAccept;

  /// Автор предлагает встречное время занятия.
  ///
  /// In ru, this message translates to:
  /// **'Предложить другое время'**
  String get lessonCounter;

  /// Заголовок формы встречного предложения.
  ///
  /// In ru, this message translates to:
  /// **'Другое время'**
  String get lessonCounterTitle;

  /// Отправляет варианты времени занятия.
  ///
  /// In ru, this message translates to:
  /// **'Отправить'**
  String get lessonSend;

  /// Заявка на занятие отправлена.
  ///
  /// In ru, this message translates to:
  /// **'Занятие предложено.'**
  String get lessonSent;

  /// Встречное время занятия отправлено.
  ///
  /// In ru, this message translates to:
  /// **'Предложено другое время.'**
  String get lessonCounterSent;

  /// Вариант времени выбран и встреча назначена.
  ///
  /// In ru, this message translates to:
  /// **'Занятие назначено.'**
  String get lessonAccepted;

  /// Следующее занятие создано.
  ///
  /// In ru, this message translates to:
  /// **'Ещё одно занятие предложено.'**
  String get lessonRepeated;

  /// У занятия нет вариантов времени.
  ///
  /// In ru, this message translates to:
  /// **'Вариантов времени нет.'**
  String get lessonNoOptions;

  /// Участник ждёт ответа на предложенные варианты.
  ///
  /// In ru, this message translates to:
  /// **'Ждём ответа автора'**
  String get lessonAwaitingAnswer;

  /// Автор должен ответить на варианты участника.
  ///
  /// In ru, this message translates to:
  /// **'Ждёт вашего ответа'**
  String get lessonAwaitingYourAnswer;

  /// Автор ждёт ответа участника на свои варианты.
  ///
  /// In ru, this message translates to:
  /// **'Ждём ответа участника'**
  String get lessonAwaitingParticipant;

  /// Срок ответа автора на заявку.
  ///
  /// In ru, this message translates to:
  /// **'Ответить нужно до {time}'**
  String lessonResponseDue(String time);

  /// Встреча проходит онлайн, без места.
  ///
  /// In ru, this message translates to:
  /// **'Онлайн-встреча'**
  String get meetingOnline;

  /// Listing kind name: help request.
  ///
  /// In ru, this message translates to:
  /// **'Помощь'**
  String get listingKindHelp;

  /// Entry point to a new help request.
  ///
  /// In ru, this message translates to:
  /// **'Попросить помощь'**
  String get feedCreateHelp;

  /// Title of the help request form.
  ///
  /// In ru, this message translates to:
  /// **'Новый запрос о помощи'**
  String get helpCreateTitle;

  /// The help request was created.
  ///
  /// In ru, this message translates to:
  /// **'Запрос о помощи опубликован.'**
  String get helpPublished;

  /// Field of the help request relevance deadline.
  ///
  /// In ru, this message translates to:
  /// **'Актуален до'**
  String get helpDeadline;

  /// The relevance deadline is in the past.
  ///
  /// In ru, this message translates to:
  /// **'Выберите срок в будущем.'**
  String get helpDeadlinePast;

  /// The server rejected the relevance deadline.
  ///
  /// In ru, this message translates to:
  /// **'Срок должен быть в будущем и не позже срока жизни объявления.'**
  String get helpDeadlineInvalid;

  /// Applies to a help request.
  ///
  /// In ru, this message translates to:
  /// **'Откликнуться'**
  String get helpRespond;

  /// The application to a help request was sent.
  ///
  /// In ru, this message translates to:
  /// **'Отклик отправлен.'**
  String get helpResponded;

  /// The application is pending while the request is active.
  ///
  /// In ru, this message translates to:
  /// **'Отклик ждёт решения автора.'**
  String get helpApplicationPending;

  /// An application kept in reserve behind the selected executor.
  ///
  /// In ru, this message translates to:
  /// **'Резерв'**
  String get helpReserve;

  /// The respondent is kept in reserve because an executor was chosen.
  ///
  /// In ru, this message translates to:
  /// **'Исполнитель уже выбран; вы остаётесь в резерве.'**
  String get helpReserveNotice;

  /// The selected executor of a help request.
  ///
  /// In ru, this message translates to:
  /// **'Исполнитель'**
  String get helpExecutor;

  /// The current user was selected as the executor.
  ///
  /// In ru, this message translates to:
  /// **'Вы исполнитель.'**
  String get helpYouAreExecutor;

  /// The author selects one application as the executor.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать исполнителя'**
  String get helpSelectExecutor;

  /// The author selected an executor.
  ///
  /// In ru, this message translates to:
  /// **'Исполнитель выбран.'**
  String get helpSelected;

  /// The help request changed after it was loaded.
  ///
  /// In ru, this message translates to:
  /// **'Запрос уже изменился. Обновите объявление.'**
  String get helpConflict;

  /// The user may not act on this help request.
  ///
  /// In ru, this message translates to:
  /// **'Вы не можете действовать по этому запросу.'**
  String get helpForbidden;

  /// Explains a concurrent change when the author acts on a response.
  ///
  /// In ru, this message translates to:
  /// **'Отклики изменились. Обновите запрос, чтобы узнать, выбран ли уже исполнитель.'**
  String get helpSelectionConflict;

  /// Status of a help request with a selected executor.
  ///
  /// In ru, this message translates to:
  /// **'Исполнитель выбран'**
  String get helpExecutorFound;

  /// Name of the executor on a help request.
  ///
  /// In ru, this message translates to:
  /// **'Исполнитель: {name}'**
  String helpSelectedExecutor(String name);

  /// Explains why a busy help request does not accept new responses.
  ///
  /// In ru, this message translates to:
  /// **'Исполнитель уже выбран. Новые отклики закрыты.'**
  String get helpResponsesClosed;

  /// Reloads the listing and responses after a concurrent change.
  ///
  /// In ru, this message translates to:
  /// **'Обновить запрос'**
  String get helpRefreshRequest;

  /// Moves to the responses to an owned help request.
  ///
  /// In ru, this message translates to:
  /// **'К откликам'**
  String get helpViewResponses;

  /// Moves to the lesson requests for an owned skill listing.
  ///
  /// In ru, this message translates to:
  /// **'К занятиям'**
  String get skillViewLessons;

  /// Empty state for an owned help request.
  ///
  /// In ru, this message translates to:
  /// **'Откликов пока нет.'**
  String get helpNoResponses;

  /// Empty state for an owned skill listing.
  ///
  /// In ru, this message translates to:
  /// **'Занятий пока нет.'**
  String get skillNoLessons;

  /// Explains the consequences of choosing an executor.
  ///
  /// In ru, this message translates to:
  /// **'Выберите одного исполнителя. Остальные отклики останутся в резерве.'**
  String get helpResponseSelectionHint;

  /// Heading of the applications to a help request.
  ///
  /// In ru, this message translates to:
  /// **'Отклики'**
  String get helpIncoming;

  /// Hint about the earliest acceptable deadline.
  ///
  /// In ru, this message translates to:
  /// **'Не позже срока жизни объявления ({days} дн.).'**
  String helpDeadlineHint(int days);

  /// The deadline exceeds the listing lifetime.
  ///
  /// In ru, this message translates to:
  /// **'Срок не может быть больше срока жизни объявления ({days} дн.).'**
  String helpDeadlineTooLate(int days);

  /// Relevance deadline shown on a help request.
  ///
  /// In ru, this message translates to:
  /// **'Актуален до {date}'**
  String helpRelevantUntil(String date);

  /// Heading for the empty chats list.
  ///
  /// In ru, this message translates to:
  /// **'Чатов пока нет'**
  String get chatsEmptyTitle;

  /// Preview for a message that contains only photos.
  ///
  /// In ru, this message translates to:
  /// **'Фото'**
  String get chatsPhotoPreview;

  /// Shown while reloading saved chats after a connection is restored.
  ///
  /// In ru, this message translates to:
  /// **'Восстанавливаем связь… Сохранённые чаты доступны.'**
  String get chatsReconnecting;

  /// Shown while waiting for results of the current query.
  ///
  /// In ru, this message translates to:
  /// **'Ищем сообщения…'**
  String get chatSearchUpdating;

  /// Guidance after a search returns no results.
  ///
  /// In ru, this message translates to:
  /// **'Попробуйте другое слово или фразу.'**
  String get chatSearchAnotherQuery;

  /// Заголовок списка личных диалогов.
  ///
  /// In ru, this message translates to:
  /// **'Чаты'**
  String get chatsTitle;

  /// Пустой список личных диалогов.
  ///
  /// In ru, this message translates to:
  /// **'Напишите автору объявления, чтобы начать переписку.'**
  String get chatsEmpty;

  /// В диалоге ещё нет сообщений.
  ///
  /// In ru, this message translates to:
  /// **'Сообщений пока нет'**
  String get chatsNoMessages;

  /// Имя собеседника не удалось определить.
  ///
  /// In ru, this message translates to:
  /// **'Диалог'**
  String get chatsUnnamed;

  /// Заголовок личного чата без имени собеседника.
  ///
  /// In ru, this message translates to:
  /// **'Чат'**
  String get chatTitle;

  /// Typing status in a direct chat.
  ///
  /// In ru, this message translates to:
  /// **'Печатает…'**
  String get chatTyping;

  /// Typing status in a group chat.
  ///
  /// In ru, this message translates to:
  /// **'Кто-то печатает…'**
  String get chatGroupTyping;

  /// Accessible chat list status for a confirmed zero unread count.
  ///
  /// In ru, this message translates to:
  /// **'Нет непрочитанных сообщений'**
  String get chatsNoUnreadMessages;

  /// Accessible label for the number of unread messages.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} непрочитанное сообщение} few{{count} непрочитанных сообщения} many{{count} непрочитанных сообщений} other{{count} непрочитанных сообщений}}'**
  String chatsUnreadCount(int count);

  /// Current member’s read cursor marker in the thread.
  ///
  /// In ru, this message translates to:
  /// **'Прочитано вами'**
  String get chatIncomingRead;

  /// Status of an outgoing direct message the peer has read.
  ///
  /// In ru, this message translates to:
  /// **'Прочитано собеседником'**
  String get chatOutgoingRead;

  /// Placeholder for the group conversation composer.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение в группу'**
  String get chatGroupInputHint;

  /// Opens the listing linked to a group conversation.
  ///
  /// In ru, this message translates to:
  /// **'Открыть связанное объявление'**
  String get chatOpenContext;

  /// Subtitle for the listing linked to a personal conversation.
  ///
  /// In ru, this message translates to:
  /// **'Связанное объявление'**
  String get chatListingContext;

  /// A photo in the message draft is ready to send.
  ///
  /// In ru, this message translates to:
  /// **'Фото готово'**
  String get chatPhotoReady;

  /// Пустая история личного чата.
  ///
  /// In ru, this message translates to:
  /// **'Сообщений пока нет. Напишите первым.'**
  String get chatEmpty;

  /// Подсказка поля ввода сообщения.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение'**
  String get chatInputHint;

  /// Кнопка отправки сообщения.
  ///
  /// In ru, this message translates to:
  /// **'Отправить'**
  String get chatSend;

  /// Ordinary chat voice message control or status: Record.
  ///
  /// In ru, this message translates to:
  /// **'Записать голосовое'**
  String get chatVoiceRecord;

  /// Ordinary chat voice message control or status: Permission.
  ///
  /// In ru, this message translates to:
  /// **'Разрешить доступ к микрофону'**
  String get chatVoicePermission;

  /// Ordinary chat voice message control or status: PermissionWait.
  ///
  /// In ru, this message translates to:
  /// **'Ожидаем разрешение на микрофон'**
  String get chatVoicePermissionWait;

  /// Ordinary chat voice message control or status: Start.
  ///
  /// In ru, this message translates to:
  /// **'Начинаем запись…'**
  String get chatVoiceStart;

  /// Ordinary chat voice message control or status: Stop.
  ///
  /// In ru, this message translates to:
  /// **'Остановить запись'**
  String get chatVoiceStop;

  /// Ordinary chat voice message control or status: StopWait.
  ///
  /// In ru, this message translates to:
  /// **'Завершаем запись…'**
  String get chatVoiceStopWait;

  /// Label of a voice attachment in ordinary chat history.
  ///
  /// In ru, this message translates to:
  /// **'Голосовое сообщение'**
  String get chatVoiceType;

  /// Ordinary chat voice message control or status: Play.
  ///
  /// In ru, this message translates to:
  /// **'Воспроизвести голосовое'**
  String get chatVoicePlay;

  /// Ordinary chat voice message control or status: Pause.
  ///
  /// In ru, this message translates to:
  /// **'Приостановить голосовое'**
  String get chatVoicePause;

  /// Ordinary chat voice message control or status: Position.
  ///
  /// In ru, this message translates to:
  /// **'Позиция воспроизведения'**
  String get chatVoicePosition;

  /// Ordinary chat voice message control or status: Discard.
  ///
  /// In ru, this message translates to:
  /// **'Удалить запись'**
  String get chatVoiceDiscard;

  /// Ordinary chat voice message control or status: Retry.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get chatVoiceRetry;

  /// Ordinary chat voice message control or status: Unavailable.
  ///
  /// In ru, this message translates to:
  /// **'Голосовое недоступно. Попробуйте ещё раз.'**
  String get chatVoiceUnavailable;

  /// Ordinary chat voice message control or status: Sending.
  ///
  /// In ru, this message translates to:
  /// **'Отправляем голосовое…'**
  String get chatVoiceSending;

  /// Ordinary chat voice message control or status: NotDelivered.
  ///
  /// In ru, this message translates to:
  /// **'Отправка не подтверждена. Можно повторить.'**
  String get chatVoiceNotDelivered;

  /// Текст сообщения пуст.
  ///
  /// In ru, this message translates to:
  /// **'Введите сообщение.'**
  String get chatMessageEmpty;

  /// Текст сообщения превышает допустимую длину.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение длиннее {max} символов.'**
  String chatMessageTooLong(int max);

  /// Сообщение отправляется на сервер.
  ///
  /// In ru, this message translates to:
  /// **'Отправляется…'**
  String get chatMessageSending;

  /// Сообщение в очереди ждёт сети.
  ///
  /// In ru, this message translates to:
  /// **'Ждёт отправки'**
  String get chatMessageWaiting;

  /// Сообщение не отправлено из-за ошибки.
  ///
  /// In ru, this message translates to:
  /// **'Не отправлено'**
  String get chatMessageFailed;

  /// Повторить отправку сообщения.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get chatMessageRetry;

  /// Удаляет неотправленное сообщение из очереди.
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get chatMessageDiscard;

  /// The next page of dialogs failed to load.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить ещё диалоги.'**
  String get chatLoadMoreFailed;

  /// The previous page of the chat history failed to load.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить более ранние сообщения.'**
  String get chatLoadOlderFailed;

  /// A realtime update failed to load the missed messages.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось обновить чат.'**
  String get chatSyncFailed;

  /// Загрузить предыдущую страницу истории.
  ///
  /// In ru, this message translates to:
  /// **'Показать ранее'**
  String get chatLoadOlder;

  /// Открыть личный диалог с автором объявления.
  ///
  /// In ru, this message translates to:
  /// **'Написать сообщение'**
  String get chatStart;

  /// Открывает групповой чат объявления.
  ///
  /// In ru, this message translates to:
  /// **'Открыть групповой чат'**
  String get chatGroupOpen;

  /// Открывает список действующих участников.
  ///
  /// In ru, this message translates to:
  /// **'Участники'**
  String get chatGroupMembers;

  /// Роль организатора в списке участников.
  ///
  /// In ru, this message translates to:
  /// **'Организатор'**
  String get chatGroupOrganizer;

  /// Резервный заголовок чата мероприятия.
  ///
  /// In ru, this message translates to:
  /// **'Чат мероприятия'**
  String get chatEventGroup;

  /// Резервный заголовок чата закупки.
  ///
  /// In ru, this message translates to:
  /// **'Чат закупки'**
  String get chatPurchaseGroup;

  /// Подпись к сообщению бывшего участника.
  ///
  /// In ru, this message translates to:
  /// **'Бывший участник'**
  String get chatGroupFormerMember;

  /// Ошибка загрузки группового чата объявления.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить групповой чат. {error}'**
  String chatGroupLoadFailed(String error);

  /// Диалог не существует или недоступен.
  ///
  /// In ru, this message translates to:
  /// **'Диалог недоступен'**
  String get chatNotFound;

  /// Выпускник не может создать новый диалог.
  ///
  /// In ru, this message translates to:
  /// **'Выпускники могут писать только в существующие диалоги.'**
  String get chatForbiddenAlumni;

  /// Один идентификатор сообщения использован с другим текстом.
  ///
  /// In ru, this message translates to:
  /// **'Это сообщение уже отправлено с другим текстом.'**
  String get chatFailureConflict;

  /// Сервер отклонил текст сообщения.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение не отправлено: проверьте текст.'**
  String get chatFailureInvalid;

  /// Превышен лимит отправки сообщений.
  ///
  /// In ru, this message translates to:
  /// **'Слишком много сообщений. Попробуйте позже.'**
  String get chatFailureRateLimited;

  /// Сообщение ждёт восстановления сети.
  ///
  /// In ru, this message translates to:
  /// **'Нет сети. Сообщение отправится, когда связь вернётся.'**
  String get chatFailureNetwork;

  /// Действие в диалоге запрещено.
  ///
  /// In ru, this message translates to:
  /// **'Вы не можете писать в этот диалог.'**
  String get chatFailureForbidden;

  /// Сессия завершена, сообщение не отправлено.
  ///
  /// In ru, this message translates to:
  /// **'Сессия истекла. Войдите снова.'**
  String get chatFailureUnauthorized;

  /// Временная ошибка сервера при отправке.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение не отправлено: сервер недоступен.'**
  String get chatFailureServer;

  /// Неизвестная ошибка отправки.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение не отправлено. Попробуйте ещё раз.'**
  String get chatFailureUnexpected;

  /// Заголовок окна медиа, файлов и ссылок текущего чата.
  ///
  /// In ru, this message translates to:
  /// **'Общие вложения'**
  String get chatSharedTitle;

  /// Вкладка общих фотографий.
  ///
  /// In ru, this message translates to:
  /// **'Медиа'**
  String get chatSharedMedia;

  /// Вкладка ссылок из сообщений.
  ///
  /// In ru, this message translates to:
  /// **'Ссылки'**
  String get chatSharedLinks;

  /// Подсказка поля поиска.
  ///
  /// In ru, this message translates to:
  /// **'Поиск по общим вложениям'**
  String get chatSharedSearch;

  /// Нет совпадений в текущем диапазоне сообщений, но можно продолжить.
  ///
  /// In ru, this message translates to:
  /// **'В этих сообщениях совпадений нет. Можно проверить более ранние.'**
  String get chatSharedEmptyWindow;

  /// Нет совпадений и больше нечего проверять.
  ///
  /// In ru, this message translates to:
  /// **'Общие вложения не найдены.'**
  String get chatSharedEmpty;

  /// Диалог или сообщение больше недоступны.
  ///
  /// In ru, this message translates to:
  /// **'Общие вложения больше недоступны.'**
  String get chatSharedUnavailable;

  /// Подсказка после ошибки загрузки списка.
  ///
  /// In ru, this message translates to:
  /// **'Обновите список или выполните поиск.'**
  String get chatSharedRefreshHint;

  /// Открыть точное исходное сообщение.
  ///
  /// In ru, this message translates to:
  /// **'Открыть исходное сообщение'**
  String get chatSharedOpenSource;

  /// Посмотреть более ранние сообщения.
  ///
  /// In ru, this message translates to:
  /// **'Ещё'**
  String get chatSharedMore;

  /// Закрыть окно общих вложений.
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get chatSharedClose;

  /// Число доступных фотографий в исходном сообщении.
  ///
  /// In ru, this message translates to:
  /// **'Фото: {count}'**
  String chatSharedPhotos(int count);

  /// Заголовок экрана поиска по сообщениям.
  ///
  /// In ru, this message translates to:
  /// **'Поиск в чатах'**
  String get chatSearchTitle;

  /// Подсказка поля поиска по диалогам.
  ///
  /// In ru, this message translates to:
  /// **'Слово или фраза'**
  String get chatSearchHint;

  /// Вкладка файлов из сообщений текущего чата.
  ///
  /// In ru, this message translates to:
  /// **'Файлы'**
  String get chatSharedFiles;

  /// Подсказка поиска по имени файла в текущем чате.
  ///
  /// In ru, this message translates to:
  /// **'Поиск по имени файла'**
  String get chatSharedFileSearch;

  /// Очищает запрос и результаты поиска по диалогам.
  ///
  /// In ru, this message translates to:
  /// **'Очистить поиск'**
  String get chatSearchClear;

  /// Начальное состояние поиска до запроса.
  ///
  /// In ru, this message translates to:
  /// **'Введите слово или фразу, чтобы найти сообщения в своих диалогах.'**
  String get chatSearchPrompt;

  /// Поиск не нашёл сообщений.
  ///
  /// In ru, this message translates to:
  /// **'По запросу «{query}» ничего не найдено.'**
  String chatSearchEmpty(String query);

  /// Первая страница поиска завершилась ошибкой.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось выполнить поиск. Попробуйте ещё раз.'**
  String get chatSearchFailed;

  /// Поиск не удался, потому что устройство без сети.
  ///
  /// In ru, this message translates to:
  /// **'Нет сети. Проверьте подключение и повторите поиск.'**
  String get chatSearchNetwork;

  /// Сервер отклонил слишком длинный запрос поиска.
  ///
  /// In ru, this message translates to:
  /// **'Запрос слишком длинный. Сократите его.'**
  String get chatSearchTooLong;

  /// Загружает следующую страницу результатов поиска.
  ///
  /// In ru, this message translates to:
  /// **'Загрузить ещё'**
  String get chatSearchLoadMore;

  /// Следующая страница результатов поиска не загрузилась.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить ещё результаты.'**
  String get chatSearchLoadMoreFailed;

  /// Контекст найденного сообщения не удалось загрузить.
  ///
  /// In ru, this message translates to:
  /// **'Найденное сообщение больше недоступно.'**
  String get chatSearchMessageUnavailable;

  /// Переход к личным диалогам из профиля.
  ///
  /// In ru, this message translates to:
  /// **'Мои диалоги'**
  String get profileChats;

  /// Listing kind name: group purchase.
  ///
  /// In ru, this message translates to:
  /// **'Совместная закупка'**
  String get listingKindPurchase;

  /// Title of the group purchase form.
  ///
  /// In ru, this message translates to:
  /// **'Новая закупка'**
  String get purchaseCreateTitle;

  /// The group purchase was created.
  ///
  /// In ru, this message translates to:
  /// **'Закупка опубликована.'**
  String get purchasePublished;

  /// Field of the unit price of a group purchase.
  ///
  /// In ru, this message translates to:
  /// **'Цена за единицу'**
  String get purchasePrice;

  /// The unit price is invalid.
  ///
  /// In ru, this message translates to:
  /// **'Укажите положительную цену не более чем с двумя знаками после запятой.'**
  String get purchasePriceInvalid;

  /// Field of the minimum volume of a purchase.
  ///
  /// In ru, this message translates to:
  /// **'Минимальный объём'**
  String get purchaseMinUnits;

  /// Field of the maximum volume of a purchase.
  ///
  /// In ru, this message translates to:
  /// **'Максимальный объём'**
  String get purchaseMaxUnits;

  /// The minimum volume is invalid.
  ///
  /// In ru, this message translates to:
  /// **'Объём должен быть не меньше 1.'**
  String get purchaseMinInvalid;

  /// The maximum volume is below the minimum.
  ///
  /// In ru, this message translates to:
  /// **'Максимум не может быть меньше минимума ({min}).'**
  String purchaseMaxBelowMin(int min);

  /// Field of the collection deadline.
  ///
  /// In ru, this message translates to:
  /// **'Сбор до'**
  String get purchaseCollectionDeadline;

  /// The collection deadline is in the past.
  ///
  /// In ru, this message translates to:
  /// **'Выберите срок сбора в будущем.'**
  String get purchaseDeadlinePast;

  /// The collection deadline exceeds the listing lifetime.
  ///
  /// In ru, this message translates to:
  /// **'Срок сбора не может быть позже {days} дн.'**
  String purchaseDeadlineTooLate(int days);

  /// The purchase is collecting shares.
  ///
  /// In ru, this message translates to:
  /// **'Идёт сбор'**
  String get purchaseStageCollecting;

  /// The purchase composition is fixed.
  ///
  /// In ru, this message translates to:
  /// **'Состав зафиксирован'**
  String get purchaseStageFixed;

  /// The purchase was cancelled.
  ///
  /// In ru, this message translates to:
  /// **'Закупка отменена'**
  String get purchaseStageCancelled;

  /// Unit price on a purchase card.
  ///
  /// In ru, this message translates to:
  /// **'Цена за единицу: {price}'**
  String purchaseUnitPriceValue(String price);

  /// Collected volume of a purchase.
  ///
  /// In ru, this message translates to:
  /// **'Набрано {taken} из {limit} ед.'**
  String purchaseCollected(int taken, int limit);

  /// Minimum volume of a purchase.
  ///
  /// In ru, this message translates to:
  /// **'Минимум для закупки: {min} ед.'**
  String purchaseMinimumValue(int min);

  /// Fixed volume of a purchase.
  ///
  /// In ru, this message translates to:
  /// **'Зафиксировано: {units} ед.'**
  String purchaseFixedUnitsValue(int units);

  /// Collection deadline on a purchase card.
  ///
  /// In ru, this message translates to:
  /// **'Сбор до {date}'**
  String purchaseCollectionDeadlineValue(String date);

  /// Heading of the own share of a purchase.
  ///
  /// In ru, this message translates to:
  /// **'Ваша доля'**
  String get purchaseShareTitle;

  /// Free volume available to take.
  ///
  /// In ru, this message translates to:
  /// **'Свободно: {available} ед.'**
  String purchaseShareAvailable(int available);

  /// Field of the number of units in a share.
  ///
  /// In ru, this message translates to:
  /// **'Сколько единиц'**
  String get purchaseShareInput;

  /// Amount of a purchase share.
  ///
  /// In ru, this message translates to:
  /// **'Сумма: {amount}'**
  String purchaseShareAmount(String amount);

  /// Amount the changed share would cost.
  ///
  /// In ru, this message translates to:
  /// **'Новая сумма: {amount}'**
  String purchaseNewAmount(String amount);

  /// Takes a share of a purchase.
  ///
  /// In ru, this message translates to:
  /// **'Записаться'**
  String get purchaseShareJoin;

  /// The share was taken.
  ///
  /// In ru, this message translates to:
  /// **'Вы записались в закупку.'**
  String get purchaseShareJoined;

  /// Changes the number of units of a share.
  ///
  /// In ru, this message translates to:
  /// **'Изменить долю'**
  String get purchaseShareChange;

  /// The share was changed.
  ///
  /// In ru, this message translates to:
  /// **'Доля изменена.'**
  String get purchaseShareChanged;

  /// Leaves a purchase while collecting.
  ///
  /// In ru, this message translates to:
  /// **'Выйти из закупки'**
  String get purchaseShareLeave;

  /// The participant left the purchase.
  ///
  /// In ru, this message translates to:
  /// **'Вы вышли из закупки.'**
  String get purchaseShareLeft;

  /// Number of units in a share.
  ///
  /// In ru, this message translates to:
  /// **'Доля: {units} ед.'**
  String purchaseShareUnits(int units);

  /// No free volume is left in the purchase.
  ///
  /// In ru, this message translates to:
  /// **'Свободных единиц не осталось.'**
  String get purchaseShareNoUnits;

  /// The share must contain at least one unit.
  ///
  /// In ru, this message translates to:
  /// **'Укажите хотя бы одну единицу.'**
  String get purchaseUnitsPositive;

  /// The requested share exceeds the free volume.
  ///
  /// In ru, this message translates to:
  /// **'Доступно только {available} ед.'**
  String purchaseUnitsUnavailable(int available);

  /// A fixed purchase requires the organiser's approval to leave.
  ///
  /// In ru, this message translates to:
  /// **'После фиксации состава выход только с согласия организатора.'**
  String get purchaseLeaveApprovalRequired;

  /// Asks the organiser to leave a fixed purchase.
  ///
  /// In ru, this message translates to:
  /// **'Запросить выход'**
  String get purchaseLeaveRequest;

  /// The leave request was sent.
  ///
  /// In ru, this message translates to:
  /// **'Запрос на выход отправлен организатору.'**
  String get purchaseLeaveRequestSent;

  /// The leave request is pending.
  ///
  /// In ru, this message translates to:
  /// **'Запрос на выход ждёт решения организатора.'**
  String get purchaseLeaveRequestPending;

  /// Cancels the leave request of the participant.
  ///
  /// In ru, this message translates to:
  /// **'Отменить запрос'**
  String get purchaseLeaveCancel;

  /// The leave request was cancelled.
  ///
  /// In ru, this message translates to:
  /// **'Запрос на выход отменён.'**
  String get purchaseLeaveRequestCancelled;

  /// Heading of the purchase composition for the organiser.
  ///
  /// In ru, this message translates to:
  /// **'Состав закупки'**
  String get purchaseCompositionTitle;

  /// No shares have been taken yet.
  ///
  /// In ru, this message translates to:
  /// **'Пока никто не записался.'**
  String get purchaseCompositionEmpty;

  /// Total volume and amount of a purchase.
  ///
  /// In ru, this message translates to:
  /// **'Итого: {units} ед. на {amount}'**
  String purchaseCompositionTotal(int units, String amount);

  /// A participant asked to leave a fixed purchase.
  ///
  /// In ru, this message translates to:
  /// **'Просит выйти'**
  String get purchaseLeaveRequestedBy;

  /// The organiser approves leaving.
  ///
  /// In ru, this message translates to:
  /// **'Разрешить выход'**
  String get purchaseLeaveApprove;

  /// The organiser rejects the leave request.
  ///
  /// In ru, this message translates to:
  /// **'Отклонить'**
  String get purchaseLeaveReject;

  /// The leave request was approved.
  ///
  /// In ru, this message translates to:
  /// **'Выход разрешён.'**
  String get purchaseLeaveApproved;

  /// The leave request was rejected.
  ///
  /// In ru, this message translates to:
  /// **'Запрос на выход отклонён.'**
  String get purchaseLeaveRejected;

  /// The account already holds a share.
  ///
  /// In ru, this message translates to:
  /// **'Вы уже участвуете в этой закупке.'**
  String get purchaseShareExists;

  /// The server rejected the price or volume bounds.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте цену и объёмы закупки.'**
  String get purchaseVolumeInvalid;

  /// The server rejected the collection deadline.
  ///
  /// In ru, this message translates to:
  /// **'Срок сбора должен быть в будущем и не позже срока жизни объявления.'**
  String get purchaseDeadlineInvalid;

  /// There is no leave request to act on.
  ///
  /// In ru, this message translates to:
  /// **'Запроса на выход нет.'**
  String get purchaseLeaveRequestMissing;

  /// The purchase is not fixed yet.
  ///
  /// In ru, this message translates to:
  /// **'Состав закупки ещё не зафиксирован.'**
  String get purchaseNotFixed;

  /// The purchase volume conflicts with new conditions.
  ///
  /// In ru, this message translates to:
  /// **'Объём закупки уже изменился. Обновите карточку.'**
  String get purchaseCapacityConflict;

  /// The purchase no longer collects shares.
  ///
  /// In ru, this message translates to:
  /// **'Сбор завершён.'**
  String get purchaseCollectionClosed;

  /// A purchase share is managed on the listing card.
  ///
  /// In ru, this message translates to:
  /// **'Доля меняется в карточке закупки.'**
  String get purchaseManageShare;

  /// Section of the own profile with privacy links.
  ///
  /// In ru, this message translates to:
  /// **'Приватность'**
  String get profilePrivacy;

  /// Title of the incoming message policy screen.
  ///
  /// In ru, this message translates to:
  /// **'Кто может мне писать'**
  String get messagePolicyTitle;

  /// Explains that the policy is stored on the server.
  ///
  /// In ru, this message translates to:
  /// **'Настройка действует на всех ваших устройствах.'**
  String get messagePolicyIntro;

  /// Policy: anybody may start a personal chat.
  ///
  /// In ru, this message translates to:
  /// **'Все пользователи'**
  String get messagePolicyAll;

  /// Explanation of the everyone policy.
  ///
  /// In ru, this message translates to:
  /// **'Любой студент или сотрудник может начать с вами личный диалог.'**
  String get messagePolicyAllHint;

  /// Policy: only related users may start a personal chat.
  ///
  /// In ru, this message translates to:
  /// **'Только по объявлениям и взаимодействиям'**
  String get messagePolicyRelated;

  /// Explanation of the related-only policy.
  ///
  /// In ru, this message translates to:
  /// **'Писать могут только те, с кем у вас есть общее объявление или начатое взаимодействие.'**
  String get messagePolicyRelatedHint;

  /// Title of the blacklist screen.
  ///
  /// In ru, this message translates to:
  /// **'Чёрный список'**
  String get blockedUsersTitle;

  /// Empty state of the blacklist.
  ///
  /// In ru, this message translates to:
  /// **'В чёрном списке пока никого нет.'**
  String get blockedUsersEmpty;

  /// blockedUsersHint
  ///
  /// In ru, this message translates to:
  /// **'После разблокировки снова действуют ваши настройки сообщений.'**
  String get blockedUsersHint;

  /// When a user was blocked.
  ///
  /// In ru, this message translates to:
  /// **'В чёрном списке с {date}'**
  String blockedUsersBlockedAt(String date);

  /// Loads the next blacklist page.
  ///
  /// In ru, this message translates to:
  /// **'Загрузить ещё'**
  String get blockedUsersMore;

  /// Action that removes a block.
  ///
  /// In ru, this message translates to:
  /// **'Разблокировать'**
  String get blockedUsersUnblock;

  /// Action that blocks the other chat participant.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать'**
  String get chatBlock;

  /// Action that unblocks the other chat participant.
  ///
  /// In ru, this message translates to:
  /// **'Разблокировать'**
  String get chatUnblock;

  /// Title of the block confirmation dialog.
  ///
  /// In ru, this message translates to:
  /// **'Заблокировать пользователя?'**
  String get chatBlockTitle;

  /// Explains what blocking does and does not do.
  ///
  /// In ru, this message translates to:
  /// **'Новые личные сообщения и отклики в обе стороны станут недоступны. Начатые взаимодействия и история диалога сохранятся.'**
  String get chatBlockExplanation;

  /// Cancels the block confirmation dialog.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get chatBlockCancel;

  /// Confirmation after a successful block.
  ///
  /// In ru, this message translates to:
  /// **'Пользователь заблокирован.'**
  String get chatBlocked;

  /// Confirmation after a successful unblock.
  ///
  /// In ru, this message translates to:
  /// **'Пользователь разблокирован.'**
  String get chatUnblocked;

  /// Shown instead of the composer after blocking the participant.
  ///
  /// In ru, this message translates to:
  /// **'Вы заблокировали этого пользователя. Новые сообщения недоступны.'**
  String get chatBlockedNotice;

  /// Neutral refusal for an unavailable personal dialog; never names a block.
  ///
  /// In ru, this message translates to:
  /// **'Личные сообщения с этим пользователем недоступны.'**
  String get chatUnavailable;

  /// Метка изменённого сообщения рядом со временем.
  ///
  /// In ru, this message translates to:
  /// **'изменено'**
  String get chatMessageEdited;

  /// Пункт меню: ответить с цитатой.
  ///
  /// In ru, this message translates to:
  /// **'Ответить'**
  String get chatReply;

  /// Убрать выбранную цитату.
  ///
  /// In ru, this message translates to:
  /// **'Отменить ответ'**
  String get chatReplyCancel;

  /// Цитата удалённого сообщения: текст скрыт.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение удалено'**
  String get chatQuoteDeleted;

  /// Пункт меню: редактировать своё сообщение.
  ///
  /// In ru, this message translates to:
  /// **'Редактировать'**
  String get chatEdit;

  /// Пункт меню и кнопка подтверждения: удалить своё сообщение.
  ///
  /// In ru, this message translates to:
  /// **'Удалить сообщение'**
  String get chatDelete;

  /// Заголовок диалога редактирования.
  ///
  /// In ru, this message translates to:
  /// **'Редактировать сообщение'**
  String get chatEditTitle;

  /// Заголовок подтверждения удаления.
  ///
  /// In ru, this message translates to:
  /// **'Удалить сообщение?'**
  String get chatDeleteTitle;

  /// Поясняет, что текст исчезает, а скрытая копия остаётся для жалоб.
  ///
  /// In ru, this message translates to:
  /// **'Текст исчезнет у собеседника. Скрытая копия хранится 30 дней только для жалоб.'**
  String get chatDeleteExplanation;

  /// Отмена диалога.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get chatCancel;

  /// Сохранить изменения сообщения.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get chatSave;

  /// Не удалось изменить сообщение.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось изменить сообщение. Попробуйте ещё раз.'**
  String get chatEditFailed;

  /// Не удалось удалить сообщение.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось удалить сообщение. Попробуйте ещё раз.'**
  String get chatDeleteFailed;

  /// Сервер сообщил, что сообщение уже удалено.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение уже удалено.'**
  String get chatMessageDeleted;

  /// Сообщение больше не видно (404).
  ///
  /// In ru, this message translates to:
  /// **'Сообщение больше недоступно.'**
  String get chatMessageUnavailable;

  /// Серверный отказ из-за изменившихся прав (403).
  ///
  /// In ru, this message translates to:
  /// **'Действие недоступно: изменились права.'**
  String get chatActionForbidden;

  /// Фото не обработано, отклонено или принадлежит другому чату.
  ///
  /// In ru, this message translates to:
  /// **'Фото не обработано или устарело. Добавьте его заново.'**
  String get chatPhotoInvalid;

  /// Срок загрузки фото истёк.
  ///
  /// In ru, this message translates to:
  /// **'Срок загрузки фото истёк. Добавьте его заново.'**
  String get chatPhotoExpired;

  /// Кнопка открытия меню вложений в переписке.
  ///
  /// In ru, this message translates to:
  /// **'Добавить вложение'**
  String get chatAttachmentAdd;

  /// Системный выбор PDF или TXT из меню вложений.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать документ'**
  String get chatDocumentChoose;

  /// Удалить документ из черновика сообщения.
  ///
  /// In ru, this message translates to:
  /// **'Удалить документ'**
  String get chatDocumentRemove;

  /// Отменить загрузку документа.
  ///
  /// In ru, this message translates to:
  /// **'Отменить загрузку'**
  String get chatDocumentCancel;

  /// Повторно отправить сообщение с документом.
  ///
  /// In ru, this message translates to:
  /// **'Повторить отправку'**
  String get chatDocumentRetry;

  /// Неподдерживаемый тип выбранного файла.
  ///
  /// In ru, this message translates to:
  /// **'Выберите файл PDF или TXT.'**
  String get chatDocumentUnsupported;

  /// Ограничение размера выбранного документа.
  ///
  /// In ru, this message translates to:
  /// **'Размер файла не должен превышать 10 МиБ.'**
  String get chatDocumentTooLarge;

  /// Ошибка подготовки или загрузки документа.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось подготовить или загрузить документ.'**
  String get chatDocumentFailed;

  /// Сохранить документ из сообщения на устройство.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить документ'**
  String get chatDocumentSave;

  /// Документ не удалось сохранить.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось сохранить документ.'**
  String get chatDocumentSaveFailed;

  /// Размер документа в байтах.
  ///
  /// In ru, this message translates to:
  /// **'{size} байт'**
  String chatDocumentBytes(int size);

  /// Число подготовленных вложений в ожидающем сообщении.
  ///
  /// In ru, this message translates to:
  /// **'Документов ожидает отправки: {count}'**
  String chatDocumentPending(int count);

  /// Кнопка прикрепления фото к сообщению.
  ///
  /// In ru, this message translates to:
  /// **'Прикрепить фото'**
  String get chatPhotoAdd;

  /// Ошибка загрузки фото.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить фото'**
  String get chatPhotoFailed;

  /// Отправка ждёт завершения обработки фото.
  ///
  /// In ru, this message translates to:
  /// **'Дождитесь обработки фото.'**
  String get chatPhotoWait;

  /// Просит убрать или повторить неудачные фото.
  ///
  /// In ru, this message translates to:
  /// **'Уберите или повторите неудачные фото.'**
  String get chatPhotoFix;

  /// Подписанные ссылки на фото не получены.
  ///
  /// In ru, this message translates to:
  /// **'Фото недоступны.'**
  String get chatPhotosUnavailable;

  /// Подпись автора своей цитаты.
  ///
  /// In ru, this message translates to:
  /// **'Вы'**
  String get chatYou;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Организатор'**
  String get attendanceOrganizerRole;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Участник'**
  String get attendanceParticipantRole;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Чтобы отметить посещение, нужно подключение к сети.'**
  String get attendanceOnlineRequired;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Найти участника'**
  String get attendanceFindParticipant;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Нет подходящих отметок.'**
  String get attendanceNoMatches;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Сканировать QR-код'**
  String get attendanceScanCamera;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Ввести код вручную'**
  String get attendanceManualCode;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Присутствие подтверждено'**
  String get attendancePresent;

  /// Event attendance interface.
  ///
  /// In ru, this message translates to:
  /// **'Показать QR-код события'**
  String get attendanceShowQr;

  /// Refresh the event and its attendance window.
  ///
  /// In ru, this message translates to:
  /// **'Обновить событие'**
  String get attendanceReloadEvent;

  /// Заголовок экрана отметки на мероприятии.
  ///
  /// In ru, this message translates to:
  /// **'Отметка на мероприятии'**
  String get attendanceTitle;

  /// Кнопка организатора: открыть отметку участников.
  ///
  /// In ru, this message translates to:
  /// **'Отметка участников'**
  String get attendanceManageAction;

  /// Кнопка участника: открыть экран своей отметки.
  ///
  /// In ru, this message translates to:
  /// **'Отметка на мероприятии'**
  String get attendanceOpenAction;

  /// Отметка есть только у мероприятий.
  ///
  /// In ru, this message translates to:
  /// **'У этого мероприятия нет отметки.'**
  String get attendanceUnavailable;

  /// Заголовок выбора режима отметки организатором.
  ///
  /// In ru, this message translates to:
  /// **'Режим отметки'**
  String get attendanceModeTitle;

  /// Режим: участник вводит код организатора.
  ///
  /// In ru, this message translates to:
  /// **'Участники отмечаются сами'**
  String get attendanceModeSelf;

  /// Режим: организатор вводит личные коды участников.
  ///
  /// In ru, this message translates to:
  /// **'Организатор отмечает участников'**
  String get attendanceModeScan;

  /// Пояснение режима самоотметки организатору.
  ///
  /// In ru, this message translates to:
  /// **'Покажите код участникам: они введут его в приложении.'**
  String get attendanceModeSelfHint;

  /// Пояснение режима отметки организатором.
  ///
  /// In ru, this message translates to:
  /// **'Участник показывает личный код, вы отмечаете его.'**
  String get attendanceModeScanHint;

  /// У мероприятия нет режима отметки.
  ///
  /// In ru, this message translates to:
  /// **'Организатор ещё не выбрал режим отметки.'**
  String get attendanceModeMissing;

  /// Окно отметки ещё не открылось; время в поясе города события.
  ///
  /// In ru, this message translates to:
  /// **'Отметка откроется {time}.'**
  String attendanceWindowBefore(String time);

  /// Окно отметки открыто; время окончания в поясе города события.
  ///
  /// In ru, this message translates to:
  /// **'Отметка открыта до {time}.'**
  String attendanceWindowOpen(String time);

  /// Окно отметки закрылось.
  ///
  /// In ru, this message translates to:
  /// **'Отметка закрыта: мероприятие закончилось.'**
  String get attendanceWindowAfter;

  /// Заголовок обновляемого кода организатора.
  ///
  /// In ru, this message translates to:
  /// **'Код организатора'**
  String get attendanceCodeTitle;

  /// Пояснение к коду организатора.
  ///
  /// In ru, this message translates to:
  /// **'Покажите этот код участникам: он обновляется автоматически.'**
  String get attendanceCodeHint;

  /// Заголовок личного кода участника.
  ///
  /// In ru, this message translates to:
  /// **'Ваш код'**
  String get attendanceParticipantCodeTitle;

  /// Пояснение к личному коду участника.
  ///
  /// In ru, this message translates to:
  /// **'Покажите этот код организатору. Он обновляется автоматически.'**
  String get attendanceParticipantCodeHint;

  /// Обратный отсчёт до обновления кода отметки.
  ///
  /// In ru, this message translates to:
  /// **'Код обновится через {seconds} с.'**
  String attendanceCodeExpires(int seconds);

  /// Кнопка копирования кода отметки.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать код'**
  String get attendanceCodeCopy;

  /// Кнопка досрочного обновления кода отметки.
  ///
  /// In ru, this message translates to:
  /// **'Показать новый код'**
  String get attendanceCodeRefresh;

  /// Код отметки скопирован в буфер обмена.
  ///
  /// In ru, this message translates to:
  /// **'Код скопирован.'**
  String get attendanceCodeCopied;

  /// Поле кода отметки не заполнено.
  ///
  /// In ru, this message translates to:
  /// **'Введите код.'**
  String get attendanceCodeRequired;

  /// Поле ввода кода организатора участником.
  ///
  /// In ru, this message translates to:
  /// **'Код организатора'**
  String get attendanceOrganizerCodeLabel;

  /// Поле ввода личного кода участника организатором.
  ///
  /// In ru, this message translates to:
  /// **'Личный код участника'**
  String get attendanceParticipantCodeLabel;

  /// Пояснение самоотметки участнику.
  ///
  /// In ru, this message translates to:
  /// **'Отсканируйте или введите код организатора.'**
  String get attendanceSelfHint;

  /// Пояснение отметки организатором.
  ///
  /// In ru, this message translates to:
  /// **'Введите личный код участника.'**
  String get attendanceScanHint;

  /// Кнопка самоотметки участника.
  ///
  /// In ru, this message translates to:
  /// **'Отметить меня'**
  String get attendanceSubmitSelf;

  /// Кнопка отметки участника организатором.
  ///
  /// In ru, this message translates to:
  /// **'Отметить участника'**
  String get attendanceSubmitScan;

  /// Участник отмечен на мероприятии.
  ///
  /// In ru, this message translates to:
  /// **'Вы отмечены на мероприятии.'**
  String get attendanceSelfMarked;

  /// Повторная самоотметка не добавила вторую.
  ///
  /// In ru, this message translates to:
  /// **'Вы уже отмечены на мероприятии.'**
  String get attendanceSelfAlreadyMarked;

  /// Организатор отметил участника.
  ///
  /// In ru, this message translates to:
  /// **'{name}: отметка поставлена.'**
  String attendanceScanMarked(String name);

  /// Повторное сканирование не добавило вторую отметку.
  ///
  /// In ru, this message translates to:
  /// **'{name}: уже отмечен.'**
  String attendanceScanAlreadyMarked(String name);

  /// Заголовок списка отметившихся организатору.
  ///
  /// In ru, this message translates to:
  /// **'Отметившиеся'**
  String get attendanceListTitle;

  /// Сколько участников отмечено сейчас.
  ///
  /// In ru, this message translates to:
  /// **'Отмечено: {count}'**
  String attendanceListCount(int count);

  /// Список отметившихся пуст.
  ///
  /// In ru, this message translates to:
  /// **'Пока никто не отмечен.'**
  String get attendanceListEmpty;

  /// Кнопка обновления списка отметившихся.
  ///
  /// In ru, this message translates to:
  /// **'Обновить список'**
  String get attendanceRefreshList;

  /// Подпись снятой отметки в списке организатора.
  ///
  /// In ru, this message translates to:
  /// **'отметка снята'**
  String get attendanceRemoved;

  /// Организатор снял отметку.
  ///
  /// In ru, this message translates to:
  /// **'Отметка снята.'**
  String get attendanceRemovedDone;

  /// Кнопка снятия отметки организатором.
  ///
  /// In ru, this message translates to:
  /// **'Снять отметку'**
  String get attendanceRemove;

  /// Участник отменил запись, но отметка осталась.
  ///
  /// In ru, this message translates to:
  /// **'запись отменена'**
  String get attendanceNoLongerRegistered;

  /// Способ отметки: участник отметился сам.
  ///
  /// In ru, this message translates to:
  /// **'Самоотметка'**
  String get attendanceMethodSelf;

  /// Способ отметки: организатор сканировал код.
  ///
  /// In ru, this message translates to:
  /// **'Сканирование'**
  String get attendanceMethodScan;

  /// Сервер отказал: действие только для организатора.
  ///
  /// In ru, this message translates to:
  /// **'Это может только организатор мероприятия.'**
  String get attendanceForbidden;

  /// Сервер отказал: нет принятой записи на мероприятие.
  ///
  /// In ru, this message translates to:
  /// **'Отметиться может только записавшийся участник.'**
  String get attendanceNotRegistered;

  /// Код относится к другому режиму отметки.
  ///
  /// In ru, this message translates to:
  /// **'Мероприятие переключилось на другой режим отметки.'**
  String get attendanceModeConflict;

  /// Код повреждён или относится к другому мероприятию.
  ///
  /// In ru, this message translates to:
  /// **'Код не подходит для этого мероприятия.'**
  String get attendanceCodeInvalid;

  /// Opens the QR actions again after a scan has been saved.
  ///
  /// In ru, this message translates to:
  /// **'Использовать другой QR'**
  String get offlineQrAnotherCode;

  /// Offline QR result when the task title is unavailable.
  ///
  /// In ru, this message translates to:
  /// **'Сохранённый скан'**
  String get offlineQrSavedScan;

  /// Offline confirmation
  ///
  /// In ru, this message translates to:
  /// **'Офлайн-подтверждение'**
  String get offlineQrTitle;

  /// Use offline QR
  ///
  /// In ru, this message translates to:
  /// **'Использовать QR без сети'**
  String get offlineQrEntry;

  /// The participant with a connection should scan.
  ///
  /// In ru, this message translates to:
  /// **'Сканирует тот, у кого есть сеть.'**
  String get offlineQrHint;

  /// Offline QR is available on Android.
  ///
  /// In ru, this message translates to:
  /// **'Офлайн-QR доступен на Android.'**
  String get offlineQrAndroidOnly;

  /// Prepare in advance
  ///
  /// In ru, this message translates to:
  /// **'Подготовьтесь заранее'**
  String get offlineQrPrepareTitle;

  /// Prepare device
  ///
  /// In ru, this message translates to:
  /// **'Подготовить устройство'**
  String get offlineQrPrepare;

  /// Connect to the internet to prepare this device to show offline codes.
  ///
  /// In ru, this message translates to:
  /// **'Подключитесь к интернету, чтобы подготовить устройство к показу офлайн-кодов.'**
  String get offlineQrPrepareHint;

  /// Show offline QR
  ///
  /// In ru, this message translates to:
  /// **'Показать офлайн-QR'**
  String get offlineQrShow;

  /// Show this code to the other participant to scan.
  ///
  /// In ru, this message translates to:
  /// **'Покажите код собеседнику для сканирования.'**
  String get offlineQrShowHint;

  /// Scan offline QR
  ///
  /// In ru, this message translates to:
  /// **'Сканировать офлайн-QR'**
  String get offlineQrScan;

  /// Point the camera at the other participant’s offline QR code.
  ///
  /// In ru, this message translates to:
  /// **'Наведите камеру на офлайн-QR собеседника.'**
  String get offlineQrScanHint;

  /// Use the online scanner for this code.
  ///
  /// In ru, this message translates to:
  /// **'Этот код нужно сканировать в онлайн-режиме.'**
  String get offlineQrOnlineCode;

  /// Ask the other participant for an offline QR code, or swap roles so the person with a connection scans.
  ///
  /// In ru, this message translates to:
  /// **'Попросите собеседника показать офлайн-QR или поменяйтесь ролями, чтобы сканировал тот, у кого есть сеть.'**
  String get offlineQrSwapRoles;

  /// Save scan
  ///
  /// In ru, this message translates to:
  /// **'Сохранить скан'**
  String get offlineQrSave;

  /// Cancel
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get offlineQrDiscard;

  /// Check the action before saving the scan for server verification.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте действие перед сохранением скана для проверки сервером.'**
  String get offlineQrConfirmHint;

  /// Waiting to send
  ///
  /// In ru, this message translates to:
  /// **'Ожидает отправки'**
  String get offlineQrPending;

  /// The scan is saved on this device. We’ll send it to the server when the connection returns.
  ///
  /// In ru, this message translates to:
  /// **'Скан сохранён на устройстве. Он отправится на сервер, когда восстановится связь.'**
  String get offlineQrPendingHint;

  /// The server already accepted the same meeting action.
  ///
  /// In ru, this message translates to:
  /// **'Действие уже подтверждено'**
  String get offlineQrAlreadyConfirmed;

  /// Confirmed by the server
  ///
  /// In ru, this message translates to:
  /// **'Подтверждено сервером'**
  String get offlineQrConfirmed;

  /// Open the task to see the current status.
  ///
  /// In ru, this message translates to:
  /// **'Откройте дело, чтобы увидеть его текущее состояние.'**
  String get offlineQrConfirmedHint;

  /// Scan rejected
  ///
  /// In ru, this message translates to:
  /// **'Сканирование не принято'**
  String get offlineQrRejected;

  /// Check connection
  ///
  /// In ru, this message translates to:
  /// **'Проверить соединение'**
  String get offlineQrRetryConnection;

  /// Open task
  ///
  /// In ru, this message translates to:
  /// **'Открыть дело'**
  String get offlineQrOpenTask;

  /// Confirm the meeting
  ///
  /// In ru, this message translates to:
  /// **'Подтверждение встречи'**
  String get offlineQrCompleteAction;

  /// Confirm loan handover
  ///
  /// In ru, this message translates to:
  /// **'Подтверждение выдачи'**
  String get offlineQrHandoverAction;

  /// Confirm loan return
  ///
  /// In ru, this message translates to:
  /// **'Подтверждение возврата'**
  String get offlineQrReturnAction;

  /// The device key is unknown or was revoked before this code was issued. Ask for a new code.
  ///
  /// In ru, this message translates to:
  /// **'Ключ устройства недействителен или отозван. Попросите собеседника показать новый код.'**
  String get offlineQrKeyInvalid;

  /// This confirmation ID is already used for a different code. Ask for a new code.
  ///
  /// In ru, this message translates to:
  /// **'Этот идентификатор подтверждения уже используется для другого кода. Попросите показать новый код.'**
  String get offlineQrConflict;

  /// The server could not verify when the task was accepted. Check the task history.
  ///
  /// In ru, this message translates to:
  /// **'Сервер не смог проверить время принятия дела. Проверьте его историю.'**
  String get offlineQrAcceptanceUnknown;

  /// Valid until the city time
  ///
  /// In ru, this message translates to:
  /// **'Действует до {time}'**
  String offlineQrExpires(String time);

  /// Срок действия кода отметки истёк.
  ///
  /// In ru, this message translates to:
  /// **'Код устарел. Попросите показать новый.'**
  String get attendanceCodeExpired;

  /// Отметку нечего снимать.
  ///
  /// In ru, this message translates to:
  /// **'У этого участника нет отметки.'**
  String get attendanceNotFound;

  /// Заголовок карточки подтверждения встречи.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждение встречи'**
  String get qrConfirmationTitle;

  /// Поясняет, как участники подтверждают встречу кодом.
  ///
  /// In ru, this message translates to:
  /// **'Один участник показывает код, второй сканирует или вводит его.'**
  String get qrConfirmationHint;

  /// Кнопка открытия экрана с QR-кодом.
  ///
  /// In ru, this message translates to:
  /// **'Показать QR-код'**
  String get qrShowOpen;

  /// Кнопка открытия сканера QR-кода.
  ///
  /// In ru, this message translates to:
  /// **'Сканировать QR-код'**
  String get qrScanOpen;

  /// Заголовок экрана показа QR-кода.
  ///
  /// In ru, this message translates to:
  /// **'QR-код встречи'**
  String get qrPresenterTitle;

  /// Пояснение на экране показа QR-кода.
  ///
  /// In ru, this message translates to:
  /// **'Покажите этот код второму участнику: он подтвердит встречу сканированием. Код обновляется автоматически.'**
  String get qrPresenterIntro;

  /// До какого времени сервер принимает показанный код; время в поясе города.
  ///
  /// In ru, this message translates to:
  /// **'Код действует до {time}'**
  String qrPresenterValidUntil(String time);

  /// Кнопка обновления QR-кода.
  ///
  /// In ru, this message translates to:
  /// **'Обновить код'**
  String get qrPresenterRefresh;

  /// Взаимодействие уже завершено по QR-коду.
  ///
  /// In ru, this message translates to:
  /// **'Встреча подтверждена по QR-коду.'**
  String get qrPresenterCompleted;

  /// Завершать по QR-коду нечего.
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействие уже завершено другим способом.'**
  String get qrPresenterAlreadyCompleted;

  /// Взаимодействие не в состоянии «принято».
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить можно только принятое взаимодействие.'**
  String get qrPresenterNotAccepted;

  /// Тип или этап взаимодействия не поддерживает подтверждение встречи по QR-коду.
  ///
  /// In ru, this message translates to:
  /// **'Это взаимодействие нельзя завершить по QR-коду.'**
  String get qrPresenterUnavailable;

  /// Заголовок экрана сканирования.
  ///
  /// In ru, this message translates to:
  /// **'Сканирование QR-кода'**
  String get qrScannerTitle;

  /// Подсказка над камерой.
  ///
  /// In ru, this message translates to:
  /// **'Наведите камеру на QR-код, который показывает второй участник.'**
  String get qrScannerIntro;

  /// Запрос подтверждения отправлен на сервер.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждаем встречу…'**
  String get qrScannerSending;

  /// Сервер завершил взаимодействие по отсканированному коду.
  ///
  /// In ru, this message translates to:
  /// **'Встреча подтверждена'**
  String get qrScannerSuccess;

  /// Взаимодействие уже завершено по QR-коду до открытия сканера.
  ///
  /// In ru, this message translates to:
  /// **'Встреча уже подтверждена по QR-коду.'**
  String get qrScannerAlreadyConfirmed;

  /// Сканирование не требуется.
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействие уже завершено другим способом.'**
  String get qrScannerAlreadyCompleted;

  /// Сканирование невозможно из-за статуса взаимодействия.
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействие не принято и не может быть подтверждено.'**
  String get qrScannerNotAccepted;

  /// Тип или этап взаимодействия не поддерживает подтверждение по QR-коду.
  ///
  /// In ru, this message translates to:
  /// **'Это взаимодействие нельзя подтвердить по QR-коду.'**
  String get qrScannerUnavailable;

  /// Кнопка возврата к камере после ошибки.
  ///
  /// In ru, this message translates to:
  /// **'Сканировать другой код'**
  String get qrScannerScanAgain;

  /// Пользователь запретил доступ к камере.
  ///
  /// In ru, this message translates to:
  /// **'Нет доступа к камере. Разрешите камеру в настройках приложения.'**
  String get qrScannerCameraDenied;

  /// Камера недоступна или занята другим приложением.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось включить камеру.'**
  String get qrScannerCameraError;

  /// Платформа не поддерживает сканирование камерой.
  ///
  /// In ru, this message translates to:
  /// **'Сканирование камерой недоступно на этом устройстве.'**
  String get qrScannerCameraUnsupported;

  /// Отсканированный QR-код не является кодом Кампуса.
  ///
  /// In ru, this message translates to:
  /// **'Это не код подтверждения встречи.'**
  String get qrScannerMalformed;

  /// QR-код другого объявления или взаимодействия.
  ///
  /// In ru, this message translates to:
  /// **'Код относится к другому взаимодействию.'**
  String get qrScannerWrongInteraction;

  /// Показывающий участник пытается отсканировать свой код.
  ///
  /// In ru, this message translates to:
  /// **'Это ваш код: покажите его второму участнику, а сканировать должен он.'**
  String get qrScannerOwnCode;

  /// Сервер отклонил код по времени.
  ///
  /// In ru, this message translates to:
  /// **'Срок действия кода истёк. Попросите показать новый.'**
  String get qrScannerExpired;

  /// Код сформирован с часами, ушедшими вперёд.
  ///
  /// In ru, this message translates to:
  /// **'Время кода опережает сервер. Попросите обновить код.'**
  String get qrScannerNotYetValid;

  /// Код старше принятия взаимодействия.
  ///
  /// In ru, this message translates to:
  /// **'Код сформирован до принятия взаимодействия. Попросите показать новый.'**
  String get qrScannerBeforeAcceptance;

  /// Ключ, которым подписан код, отозван или неизвестен серверу.
  ///
  /// In ru, this message translates to:
  /// **'Ключ устройства не подходит. Попросите обновить код на устройстве показывающего.'**
  String get qrScannerUnknownKey;

  /// Одноразовый код уже применён или взаимодействие завершено.
  ///
  /// In ru, this message translates to:
  /// **'Этот код уже использован. Попросите показать новый.'**
  String get qrScannerUsed;

  /// Отказ сервера постороннему.
  ///
  /// In ru, this message translates to:
  /// **'Вы не участник этого взаимодействия и не можете его подтвердить.'**
  String get qrScannerNotParticipant;

  /// Отказ сервера показывающему.
  ///
  /// In ru, this message translates to:
  /// **'Показывающий не может подтвердить собственный код.'**
  String get qrScannerSameParticipant;

  /// Этапное взаимодействие завершается своим действием.
  ///
  /// In ru, this message translates to:
  /// **'Сейчас подтверждается другой этап взаимодействия.'**
  String get qrScannerStageUnavailable;

  /// Код сформирован после отметки о неявке.
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействие отмечено как несостоявшееся, этот код не подходит.'**
  String get qrScannerAfterNoShow;

  /// Сервер нашёл этот публичный ключ у другой сессии устройства.
  ///
  /// In ru, this message translates to:
  /// **'Ключ устройства уже занят другой сессией. Попробуйте ещё раз.'**
  String get qrKeyConflict;

  /// Кнопка закрытия экрана результата.
  ///
  /// In ru, this message translates to:
  /// **'Готово'**
  String get qrDone;

  /// Время завершения взаимодействия; время в поясе города.
  ///
  /// In ru, this message translates to:
  /// **'Завершено {time}'**
  String qrCompletedAt(String time);

  /// Заголовок карточки «не состоялось» у взаимодействия.
  ///
  /// In ru, this message translates to:
  /// **'Встреча не состоялась'**
  String get noShowSummaryTitle;

  /// Подсказка карточки «не состоялось».
  ///
  /// In ru, this message translates to:
  /// **'Отметьте, что встреча не состоялась: причина обязательна.'**
  String get noShowSummaryHint;

  /// Подсказка карточки до открытия окна отметки.
  ///
  /// In ru, this message translates to:
  /// **'Отметка станет доступна позже.'**
  String get noShowSummaryWaiting;

  /// Момент открытия окна отметки (по времени города).
  ///
  /// In ru, this message translates to:
  /// **'Отметить неявку можно с {time}.'**
  String noShowOpensAt(String time);

  /// Кнопка отметки несостоявшейся встречи.
  ///
  /// In ru, this message translates to:
  /// **'Встреча не состоялась'**
  String get noShowAction;

  /// Кнопка открытия уже поставленной отметки.
  ///
  /// In ru, this message translates to:
  /// **'Посмотреть отметку'**
  String get noShowOpenResult;

  /// Заголовок экрана неявки.
  ///
  /// In ru, this message translates to:
  /// **'Встреча не состоялась'**
  String get noShowScreenTitle;

  /// Пояснение на экране неявки.
  ///
  /// In ru, this message translates to:
  /// **'Отметьте, что встреча не состоялась, если другой участник не пришёл. Причина обязательна и будет видна ему.'**
  String get noShowIntro;

  /// Основание состояния: отметок нет.
  ///
  /// In ru, this message translates to:
  /// **'Отметок нет'**
  String get noShowBasisUnmarked;

  /// Основание состояния: отметка участника.
  ///
  /// In ru, this message translates to:
  /// **'Отметка участника'**
  String get noShowBasisMarked;

  /// Основание состояния: автоматическое правило.
  ///
  /// In ru, this message translates to:
  /// **'«Не состоялось» по сроку'**
  String get noShowBasisAutomatic;

  /// Основание состояния: взаимный спор.
  ///
  /// In ru, this message translates to:
  /// **'Взаимные отметки: идёт спор'**
  String get noShowBasisMutualDispute;

  /// Основание состояния: взаимодействие завершено.
  ///
  /// In ru, this message translates to:
  /// **'Встреча состоялась'**
  String get noShowBasisCompleted;

  /// Момент перехода в «не состоялось».
  ///
  /// In ru, this message translates to:
  /// **'Отмечено: {time}'**
  String noShowAt(String time);

  /// Окно отметки открыто.
  ///
  /// In ru, this message translates to:
  /// **'Отметить неявку можно до {time}.'**
  String noShowWindowOpen(String time);

  /// Окно отметки закрыто.
  ///
  /// In ru, this message translates to:
  /// **'Отметка неявки закрыта: взаимодействие уже перешло в «не состоялось».'**
  String get noShowClosedMessage;

  /// Неявка недоступна для этого взаимодействия.
  ///
  /// In ru, this message translates to:
  /// **'Для этого взаимодействия неявку отметить нельзя.'**
  String get noShowUnavailable;

  /// Подсказка к полю причины.
  ///
  /// In ru, this message translates to:
  /// **'Почему встреча не состоялась?'**
  String get noShowReasonHint;

  /// Подпись поля причины неявки.
  ///
  /// In ru, this message translates to:
  /// **'Причина'**
  String get noShowReasonLabel;

  /// Input label for a no-show report or answer.
  ///
  /// In ru, this message translates to:
  /// **'Причина'**
  String get interactionReasonLabel;

  /// Подпись поля причины при возражении.
  ///
  /// In ru, this message translates to:
  /// **'Почему встреча всё-таки состоялась'**
  String get noShowAnswerLabel;

  /// Причина не заполнена.
  ///
  /// In ru, this message translates to:
  /// **'Опишите причину неявки.'**
  String get noShowReasonRequired;

  /// Кнопка отправки неявки.
  ///
  /// In ru, this message translates to:
  /// **'Отметить неявку'**
  String get noShowMarkAction;

  /// Кнопка взаимного возражения.
  ///
  /// In ru, this message translates to:
  /// **'Оспорить: встреча состоялась'**
  String get noShowAnswerAction;

  /// Неявка успешно отмечена.
  ///
  /// In ru, this message translates to:
  /// **'Неявка отмечена.'**
  String get noShowMarkedDone;

  /// Взаимное возражение записано.
  ///
  /// In ru, this message translates to:
  /// **'Возражение записано: спор рассмотрит модератор.'**
  String get noShowAnswerDone;

  /// Повторная отметка тем же участником.
  ///
  /// In ru, this message translates to:
  /// **'Вы уже отметили эту встречу.'**
  String get noShowAlreadyMarked;

  /// Действий для пользователя нет.
  ///
  /// In ru, this message translates to:
  /// **'Сейчас вам нечего здесь сделать.'**
  String get noShowNoAction;

  /// Открытый взаимный спор.
  ///
  /// In ru, this message translates to:
  /// **'Оба участника отметили, что встреча не состоялась. Пока модератор не решит спор, неявки не учитываются.'**
  String get noShowDisputeOpenNotice;

  /// Спор по взаимодействию закрыт.
  ///
  /// In ru, this message translates to:
  /// **'Спор закрыт.'**
  String get noShowDisputeClosedNotice;

  /// Неявка снята поздним подтверждением QR.
  ///
  /// In ru, this message translates to:
  /// **'Неявка снята: встреча подтверждена поздним QR-кодом.'**
  String get noShowLiftedAfterQr;

  /// Заголовок списка отметок.
  ///
  /// In ru, this message translates to:
  /// **'Отметки'**
  String get noShowMarksTitle;

  /// Список отметок пуст.
  ///
  /// In ru, this message translates to:
  /// **'Отметок пока нет.'**
  String get noShowMarksEmpty;

  /// Кому записана отметка.
  ///
  /// In ru, this message translates to:
  /// **'Записано на: {name}'**
  String noShowMarkChargedTo(String name);

  /// Кто поставил отметку.
  ///
  /// In ru, this message translates to:
  /// **'Отметил: {name}'**
  String noShowMarkBy(String name);

  /// Автор отметки — правило сервера.
  ///
  /// In ru, this message translates to:
  /// **'автоматическое правило'**
  String get noShowMarkAutomatic;

  /// Отметка учитывается.
  ///
  /// In ru, this message translates to:
  /// **'учитывается'**
  String get noShowMarkCounted;

  /// Отметка приостановлена спором.
  ///
  /// In ru, this message translates to:
  /// **'приостановлена спором'**
  String get noShowMarkDisputed;

  /// Отметка снята.
  ///
  /// In ru, this message translates to:
  /// **'снята'**
  String get noShowMarkRemoved;

  /// Причина отметки.
  ///
  /// In ru, this message translates to:
  /// **'Причина: {reason}'**
  String noShowMarkReason(String reason);

  /// Время снятия отметки.
  ///
  /// In ru, this message translates to:
  /// **'снята {time}'**
  String noShowRemovedAt(String time);

  /// Кнопка обновления состояния.
  ///
  /// In ru, this message translates to:
  /// **'Обновить'**
  String get noShowRefresh;

  /// Отметка записана на текущего пользователя.
  ///
  /// In ru, this message translates to:
  /// **'вы'**
  String get noShowChargedYou;

  /// Сервер отказал: не участник.
  ///
  /// In ru, this message translates to:
  /// **'Неявку могут отметить только двое участников взаимодействия.'**
  String get noShowForbidden;

  /// Сервер отказал: окно ещё не открылось.
  ///
  /// In ru, this message translates to:
  /// **'Время встречи ещё слишком свежее: отметить неявку пока нельзя.'**
  String get noShowTooEarly;

  /// Сервер отказал: недопустимый статус.
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействие уже нельзя отметить.'**
  String get noShowStateConflict;

  /// Сервер отказал: причина не подходит.
  ///
  /// In ru, this message translates to:
  /// **'Причина пустая или слишком длинная.'**
  String get noShowReasonInvalid;

  /// Заголовок экрана мероприятия.
  ///
  /// In ru, this message translates to:
  /// **'Мероприятие не состоялось'**
  String get eventNoShowTitle;

  /// Кнопка голосования участника.
  ///
  /// In ru, this message translates to:
  /// **'Мероприятие не состоялось'**
  String get eventNoShowAction;

  /// Кнопка итога для организатора.
  ///
  /// In ru, this message translates to:
  /// **'Итог мероприятия'**
  String get eventNoShowResultAction;

  /// Пояснение к голосованию по мероприятию.
  ///
  /// In ru, this message translates to:
  /// **'Записавшиеся участники решают, состоялось ли мероприятие. Если за несостоявшееся выскажется треть записей (с округлением вверх), неявку получает организатор.'**
  String get eventNoShowIntro;

  /// Счётчик голосов и порог.
  ///
  /// In ru, this message translates to:
  /// **'Голоса: {votes} из {threshold} нужных · записей: {registered}'**
  String eventNoShowVotes(int votes, int threshold, int registered);

  /// Окно голосования ещё не открылось.
  ///
  /// In ru, this message translates to:
  /// **'Голосование откроется в {time}.'**
  String eventNoShowVoteOpensAt(String time);

  /// Окно голосования открыто.
  ///
  /// In ru, this message translates to:
  /// **'Голосование идёт до {time}.'**
  String eventNoShowVoteClosesAt(String time);

  /// Окно голосования закрыто.
  ///
  /// In ru, this message translates to:
  /// **'Голосование закрыто: прошло больше недели после мероприятия.'**
  String get eventNoShowVoteWindowClosed;

  /// Label for the optional reason on an event no-show vote.
  ///
  /// In ru, this message translates to:
  /// **'Причина (необязательно)'**
  String get eventNoShowOptionalReason;

  /// Explains who can see the event vote reason.
  ///
  /// In ru, this message translates to:
  /// **'Эту причину видите только вы.'**
  String get eventNoShowReasonVisibility;

  /// Кнопка голоса участника.
  ///
  /// In ru, this message translates to:
  /// **'Голосовать: не состоялось'**
  String get eventNoShowVoteAction;

  /// Голос уже отдан.
  ///
  /// In ru, this message translates to:
  /// **'Вы проголосовали, что мероприятие не состоялось.'**
  String get eventNoShowVoted;

  /// Голос успешно записан.
  ///
  /// In ru, this message translates to:
  /// **'Голос учтён.'**
  String get eventNoShowVotedDone;

  /// Голосование недоступно участнику.
  ///
  /// In ru, this message translates to:
  /// **'Голосовать сейчас нельзя.'**
  String get eventNoShowNoVote;

  /// Организатору начислена неявка.
  ///
  /// In ru, this message translates to:
  /// **'Вам начислена неявка: {time}'**
  String eventNoShowOrganizerCharged(String time);

  /// Организатору неявка не начислена.
  ///
  /// In ru, this message translates to:
  /// **'Неявка вам не начислена.'**
  String get eventNoShowOrganizerClear;

  /// Кнопка оспаривания неявки организатором.
  ///
  /// In ru, this message translates to:
  /// **'Оспорить неявку'**
  String get eventNoShowDisputeAction;

  /// Срок оспаривания неявки.
  ///
  /// In ru, this message translates to:
  /// **'Оспорить можно до {time}.'**
  String eventNoShowDisputeUntil(String time);

  /// Открытый спор организатора.
  ///
  /// In ru, this message translates to:
  /// **'Спор у модератора: пока решение не принято, неявка не учитывается.'**
  String get eventNoShowDisputeOpen;

  /// Спор организатора закрыт.
  ///
  /// In ru, this message translates to:
  /// **'Спор закрыт.'**
  String get eventNoShowDisputeResolved;

  /// Спор успешно открыт.
  ///
  /// In ru, this message translates to:
  /// **'Спор открыт.'**
  String get eventNoShowDisputeDone;

  /// Заголовок списка неявок участников.
  ///
  /// In ru, this message translates to:
  /// **'Неявки участников'**
  String get eventNoShowParticipantMarksTitle;

  /// Список неявок участников пуст.
  ///
  /// In ru, this message translates to:
  /// **'Никому из участников неявка не начислена.'**
  String get eventNoShowParticipantMarksEmpty;

  /// Неявка записана на другого участника.
  ///
  /// In ru, this message translates to:
  /// **'участник'**
  String get eventNoShowParticipant;

  /// Решение по спору относится к модерации (#94).
  ///
  /// In ru, this message translates to:
  /// **'Спор решает модератор в панели модерации; решение в приложении пока не показывается.'**
  String get eventNoShowModerationNote;

  /// Сервер отказал: нет записи.
  ///
  /// In ru, this message translates to:
  /// **'Голосовать может только записавшийся участник.'**
  String get eventNoShowNotRegistered;

  /// Сервер отказал: нет доступа.
  ///
  /// In ru, this message translates to:
  /// **'Итог мероприятия видят организатор и записавшиеся участники.'**
  String get eventNoShowForbidden;

  /// Сервер отказал: мероприятие не подходит.
  ///
  /// In ru, this message translates to:
  /// **'Для этого мероприятия итог недоступен.'**
  String get eventNoShowUnavailable;

  /// Сервер отказал: окно закрыто.
  ///
  /// In ru, this message translates to:
  /// **'Голосование закрыто.'**
  String get eventNoShowVoteClosed;

  /// Сервер отказал: спор закрыт.
  ///
  /// In ru, this message translates to:
  /// **'Спор уже закрыт.'**
  String get eventNoShowDisputeClosed;

  /// Сервер отказал: не организатор.
  ///
  /// In ru, this message translates to:
  /// **'Оспорить неявку может только организатор мероприятия.'**
  String get eventNoShowDisputeForbidden;

  /// Сервер отказал: нечего оспаривать.
  ///
  /// In ru, this message translates to:
  /// **'Начисленной неявки, которую можно оспорить, нет.'**
  String get eventNoShowDisputeUnavailable;

  /// Другой участник взаимодействия.
  ///
  /// In ru, this message translates to:
  /// **'другой участник'**
  String get noShowOtherParticipant;

  /// Пояснение к ответу на чужую отметку.
  ///
  /// In ru, this message translates to:
  /// **'Если встреча всё-таки состоялась, ответьте: это взаимное возражение, спор рассмотрит модератор.'**
  String get noShowAnswerHint;

  /// Сервер отказал: вещь займа передана, неявка недоступна.
  ///
  /// In ru, this message translates to:
  /// **'Неявку в займе нельзя отметить: вещь уже передана. После срока возврата владелец отмечает «не вернули».'**
  String get noShowLoanUnavailable;

  /// Listing kind name: loan.
  ///
  /// In ru, this message translates to:
  /// **'Одолжу'**
  String get listingKindLoan;

  /// Entry point and title of a new loan listing.
  ///
  /// In ru, this message translates to:
  /// **'Создать «Одолжу»'**
  String get loanCreateTitle;

  /// Label of the loan period field, in days.
  ///
  /// In ru, this message translates to:
  /// **'Срок возврата, дней'**
  String get loanPeriodLabel;

  /// Allowed loan period range.
  ///
  /// In ru, this message translates to:
  /// **'От 1 до {max} дней'**
  String loanPeriodHint(int max);

  /// A loan period outside the configured range was entered.
  ///
  /// In ru, this message translates to:
  /// **'Срок возврата — от 1 до {max} дней'**
  String loanPeriodInvalid(int max);

  /// Loan period on a compact card.
  ///
  /// In ru, this message translates to:
  /// **'{days} дн.'**
  String loanPeriodShort(int days);

  /// Loan period on the listing card.
  ///
  /// In ru, this message translates to:
  /// **'Срок возврата: {days} дн. после выдачи'**
  String loanPeriodValue(int days);

  /// Read-only loan period of a draft being edited.
  ///
  /// In ru, this message translates to:
  /// **'Срок возврата задан при публикации: {days} дн.'**
  String loanPeriodFixed(int days);

  /// Title of the loan card of an interaction.
  ///
  /// In ru, this message translates to:
  /// **'«Одолжу»'**
  String get loanCardTitle;

  /// First step of a loan.
  ///
  /// In ru, this message translates to:
  /// **'Принято'**
  String get loanStepAccepted;

  /// Second step of a loan.
  ///
  /// In ru, this message translates to:
  /// **'Выдано'**
  String get loanStepIssued;

  /// Third step of a loan.
  ///
  /// In ru, this message translates to:
  /// **'Возвращено'**
  String get loanStepReturned;

  /// Return deadline of a loan in the city zone.
  ///
  /// In ru, this message translates to:
  /// **'Вернуть до {time}'**
  String loanReturnDue(String time);

  /// The loan is past its return deadline.
  ///
  /// In ru, this message translates to:
  /// **'Просрочено'**
  String get loanOverdueChip;

  /// The owner shows the handover code.
  ///
  /// In ru, this message translates to:
  /// **'Показать QR выдачи'**
  String get loanShowHandover;

  /// The borrower scans the handover code.
  ///
  /// In ru, this message translates to:
  /// **'Сканировать QR выдачи'**
  String get loanScanHandover;

  /// The borrower shows the return code.
  ///
  /// In ru, this message translates to:
  /// **'Показать QR возврата'**
  String get loanShowReturn;

  /// The owner scans the return code.
  ///
  /// In ru, this message translates to:
  /// **'Сканировать QR возврата'**
  String get loanScanReturn;

  /// Who does what at the handover.
  ///
  /// In ru, this message translates to:
  /// **'При выдаче владелец показывает QR-код, заёмщик его сканирует.'**
  String get loanHandoverHint;

  /// Who does what at the return.
  ///
  /// In ru, this message translates to:
  /// **'При возврате заёмщик показывает QR-код, владелец его сканирует.'**
  String get loanReturnHint;

  /// The owner marks the item as not returned.
  ///
  /// In ru, this message translates to:
  /// **'Вещь не возвращена'**
  String get loanNotReturned;

  /// When the owner may mark the item not returned.
  ///
  /// In ru, this message translates to:
  /// **'Доступно с {time}'**
  String loanNotReturnedUntil(String time);

  /// Confirmation of the not-returned mark.
  ///
  /// In ru, this message translates to:
  /// **'Отметить «не возвращено»?'**
  String get loanNotReturnedConfirmTitle;

  /// Consequences of the not-returned mark.
  ///
  /// In ru, this message translates to:
  /// **'Заёмщику будет засчитана неявка, и он сможет её оспорить. Вещь остаётся занятой, пока спор не решится.'**
  String get loanNotReturnedConfirmBody;

  /// Confirm the not-returned mark.
  ///
  /// In ru, this message translates to:
  /// **'Отметить'**
  String get loanNotReturnedConfirm;

  /// Dismiss the not-returned confirmation.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get loanNotReturnedKeep;

  /// The borrower sees the owner's mark.
  ///
  /// In ru, this message translates to:
  /// **'Владелец отметил, что вещь не возвращена.'**
  String get loanNotReturnedMarked;

  /// The owner sees the recorded no-show.
  ///
  /// In ru, this message translates to:
  /// **'Заёмщик не вернул вещь в срок: засчитана неявка.'**
  String get loanBorrowerNoShow;

  /// A dispute is open.
  ///
  /// In ru, this message translates to:
  /// **'Неявка оспорена: решение примет модератор.'**
  String get loanDisputeOpen;

  /// The borrower has not answered the mark yet.
  ///
  /// In ru, this message translates to:
  /// **'Заёмщик может оспорить неявку в течение окна спора.'**
  String get loanDisputeWaiting;

  /// The borrower answers the mark.
  ///
  /// In ru, this message translates to:
  /// **'Оспорить неявку'**
  String get loanDispute;

  /// Title of the dispute dialog.
  ///
  /// In ru, this message translates to:
  /// **'Оспаривание неявки'**
  String get loanDisputeTitle;

  /// Reason field of the dispute dialog.
  ///
  /// In ru, this message translates to:
  /// **'Причина'**
  String get loanDisputeReason;

  /// The dispute reason is empty.
  ///
  /// In ru, this message translates to:
  /// **'Опишите причину'**
  String get loanDisputeReasonRequired;

  /// The dispute reason is too long.
  ///
  /// In ru, this message translates to:
  /// **'Причина — не длиннее {max} символов'**
  String loanDisputeReasonInvalid(int max);

  /// Send the dispute.
  ///
  /// In ru, this message translates to:
  /// **'Отправить'**
  String get loanDisputeSend;

  /// Dismiss the dispute dialog.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get loanDisputeKeep;

  /// The server refused a late dispute.
  ///
  /// In ru, this message translates to:
  /// **'Окно оспаривания уже закрыто.'**
  String get loanDisputeClosed;

  /// The server refused a stranger.
  ///
  /// In ru, this message translates to:
  /// **'Оспорить неявку может только её участник.'**
  String get loanDisputeForbidden;

  /// The server refused the answer.
  ///
  /// In ru, this message translates to:
  /// **'Оспорить эту неявку нельзя.'**
  String get loanNoShowUnavailable;

  /// The loan is completed at the return QR screen.
  ///
  /// In ru, this message translates to:
  /// **'Вещь уже возвращена.'**
  String get loanQrAlreadyReturned;

  /// The handover step cannot run now.
  ///
  /// In ru, this message translates to:
  /// **'Выдача уже подтверждена или заём закрыт.'**
  String get loanQrHandoverUnavailable;

  /// The return step cannot run before the handover.
  ///
  /// In ru, this message translates to:
  /// **'Возврат возможен только после выдачи.'**
  String get loanQrReturnUnavailable;

  /// The server named the first allowed moment.
  ///
  /// In ru, this message translates to:
  /// **'Отметить «не возвращено» можно с {time}.'**
  String loanNotReturnedTooEarly(String time);

  /// The not-returned wait has not passed.
  ///
  /// In ru, this message translates to:
  /// **'Отметить «не возвращено» пока нельзя.'**
  String get loanNotReturnedLater;

  /// The server refused a non-owner.
  ///
  /// In ru, this message translates to:
  /// **'Отметить «не возвращено» может только владелец.'**
  String get loanNotReturnedForbidden;

  /// The loan is not in the issued stage.
  ///
  /// In ru, this message translates to:
  /// **'Отметить «не возвращено» можно только для выданной вещи.'**
  String get loanNotReturnedUnavailable;

  /// When the item was returned; the time is in the city zone.
  ///
  /// In ru, this message translates to:
  /// **'Возвращено {time}'**
  String loanReturnedAt(String time);

  /// Title of the handover presenter screen.
  ///
  /// In ru, this message translates to:
  /// **'QR-код выдачи'**
  String get loanQrHandoverPresenterTitle;

  /// Explanation on the handover presenter screen.
  ///
  /// In ru, this message translates to:
  /// **'Покажите этот код заёмщику: он подтвердит получение вещи.'**
  String get loanQrHandoverPresenterIntro;

  /// Title of the return presenter screen.
  ///
  /// In ru, this message translates to:
  /// **'QR-код возврата'**
  String get loanQrReturnPresenterTitle;

  /// Explanation on the return presenter screen.
  ///
  /// In ru, this message translates to:
  /// **'Покажите этот код владельцу: он подтвердит возврат вещи.'**
  String get loanQrReturnPresenterIntro;

  /// Title of the handover scanner screen.
  ///
  /// In ru, this message translates to:
  /// **'Сканирование выдачи'**
  String get loanQrHandoverScanTitle;

  /// Hint above the handover camera.
  ///
  /// In ru, this message translates to:
  /// **'Наведите камеру на QR-код, который показывает владелец.'**
  String get loanQrHandoverScanIntro;

  /// Title of the return scanner screen.
  ///
  /// In ru, this message translates to:
  /// **'Сканирование возврата'**
  String get loanQrReturnScanTitle;

  /// Hint above the return camera.
  ///
  /// In ru, this message translates to:
  /// **'Наведите камеру на QR-код, который показывает заёмщик.'**
  String get loanQrReturnScanIntro;

  /// The scanned handover is applied.
  ///
  /// In ru, this message translates to:
  /// **'Выдача подтверждена.'**
  String get loanQrHandoverDone;

  /// The scanned return completes the loan.
  ///
  /// In ru, this message translates to:
  /// **'Возврат подтверждён, заём завершён.'**
  String get loanQrReturnDone;

  /// The server refused a return before the handover.
  ///
  /// In ru, this message translates to:
  /// **'Сначала подтвердите выдачу вещи.'**
  String get qrScannerLoanNotHandedOver;

  /// The server refused a repeated handover.
  ///
  /// In ru, this message translates to:
  /// **'Выдача уже подтверждена. Для возврата покажите или отсканируйте код возврата.'**
  String get qrScannerLoanAlreadyIssued;

  /// The server refused a return after the not-returned mark.
  ///
  /// In ru, this message translates to:
  /// **'Владелец отметил вещь не возвращённой; исход решит спор.'**
  String get qrScannerLoanReturnMarked;

  /// The plain QR endpoint refused a loan.
  ///
  /// In ru, this message translates to:
  /// **'Займ подтверждается отдельно выдачей и возвратом.'**
  String get qrScannerLoanActionRequired;

  /// Journal event of a confirmed handover.
  ///
  /// In ru, this message translates to:
  /// **'Выдача вещи подтверждена'**
  String get timelineLoanHandedOver;

  /// Journal event of a confirmed return.
  ///
  /// In ru, this message translates to:
  /// **'Возврат вещи подтверждён'**
  String get timelineLoanReturned;

  /// Note on a return that also confirms the handover.
  ///
  /// In ru, this message translates to:
  /// **'Выдача подтверждена возвратом'**
  String get timelineHandoverConfirmedByReturn;

  /// Journal event of the owner's not-returned mark.
  ///
  /// In ru, this message translates to:
  /// **'Вещь отмечена не возвращённой'**
  String get timelineLoanNotReturned;

  /// Заголовок карточки отзыва у завершённого взаимодействия.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв о взаимодействии'**
  String get reviewSummaryTitle;

  /// Подсказка карточки отзыва для участника.
  ///
  /// In ru, this message translates to:
  /// **'Оцените звёздами и готовыми тегами; отзыв раскрывается взаимно.'**
  String get reviewSummaryHint;

  /// Подсказка карточки отзыва организатору мероприятия.
  ///
  /// In ru, this message translates to:
  /// **'Участники оценивают организатора; вы отвечаете на их отзывы.'**
  String get reviewSummaryOrganizerHint;

  /// Кнопка карточки отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Открыть отзыв'**
  String get reviewSummaryAction;

  /// Заголовок экрана отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв'**
  String get reviewTitle;

  /// Пояснение к форме отзыва во взаимном сценарии.
  ///
  /// In ru, this message translates to:
  /// **'Взаимные отзывы раскрываются после второго отзыва или по истечении срока.'**
  String get reviewIntro;

  /// Пояснение к отзыву мероприятия: сценарий односторонний.
  ///
  /// In ru, this message translates to:
  /// **'Участники мероприятия оценивают организатора; организатор отвечает на отзывы и свой не пишет.'**
  String get reviewIntroOneWay;

  /// Заголовок своего отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Ваш отзыв'**
  String get reviewOwnTitle;

  /// Заголовок отзыва второй стороны о пользователе.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв о вас'**
  String get reviewTheirsTitle;

  /// Отзыв без готовых тегов.
  ///
  /// In ru, this message translates to:
  /// **'Без тегов'**
  String get reviewTagsNone;

  /// Оценка в звёздах.
  ///
  /// In ru, this message translates to:
  /// **'{rating} из 5'**
  String reviewRatingOf(int rating);

  /// Подпись поля текста отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Комментарий (необязательно)'**
  String get reviewTextLabel;

  /// Подсказка необязательного текста отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Необязательно'**
  String get reviewTextHint;

  /// Подпись выбора готовых тегов.
  ///
  /// In ru, this message translates to:
  /// **'Что запомнилось?'**
  String get reviewTagsLabel;

  /// Подпись выбора оценки звёздами.
  ///
  /// In ru, this message translates to:
  /// **'Как всё прошло?'**
  String get reviewRatingLabel;

  /// Оценка не выбрана перед отправкой.
  ///
  /// In ru, this message translates to:
  /// **'Поставьте оценку от 1 до 5.'**
  String get reviewRatingRequired;

  /// Кнопка отправки нового отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Отправить отзыв'**
  String get reviewSubmit;

  /// Кнопка сохранения изменённого отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить изменения'**
  String get reviewSave;

  /// Кнопка правки отзыва до раскрытия.
  ///
  /// In ru, this message translates to:
  /// **'Изменить отзыв'**
  String get reviewEdit;

  /// Успешная запись отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв сохранён.'**
  String get reviewSaved;

  /// Ожидание второго отзыва без известного срока.
  ///
  /// In ru, this message translates to:
  /// **'Ваш отзыв скрыт: ждём отзыв второй стороны.'**
  String get reviewWaiting;

  /// Ожидание второго отзыва со сроком раскрытия; время в поясе города.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв станет виден после отзыва второй стороны или {time}.'**
  String reviewWaitingUntil(String time);

  /// Отзывы раскрыты после второго отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Отзывы раскрыты; изменить свой больше нельзя.'**
  String get reviewRevealed;

  /// Отзыв мероприятия опубликован сразу; отзыва второй стороны нет.
  ///
  /// In ru, this message translates to:
  /// **'Ваш отзыв опубликован.'**
  String get reviewPublishedOwn;

  /// Окно закрылось, а отзывов не было; время в поясе города.
  ///
  /// In ru, this message translates to:
  /// **'Окно отзыва закрылось {time}, отзывов нет.'**
  String reviewWindowMissed(String time);

  /// Взаимодействие ещё не завершено.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв можно оставить после завершения взаимодействия.'**
  String get reviewUnavailableNotCompleted;

  /// Организатор мероприятия не пишет отзыв.
  ///
  /// In ru, this message translates to:
  /// **'Вы организатор: участники оценивают вас, а вы можете ответить на их отзывы.'**
  String get reviewUnavailableOrganizer;

  /// Общий случай недоступного отзыва.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв для этого взаимодействия недоступен.'**
  String get reviewUnavailable;

  /// Отзыв скрыт решением модератора.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв скрыт модератором; изменить его нельзя.'**
  String get reviewHiddenByModerator;

  /// Кнопка перечитывания состояния отзывов.
  ///
  /// In ru, this message translates to:
  /// **'Обновить'**
  String get reviewRefresh;

  /// Заголовок формы ответа адресата.
  ///
  /// In ru, this message translates to:
  /// **'Ответ на отзыв'**
  String get reviewReplyTitle;

  /// Подпись поля ответа.
  ///
  /// In ru, this message translates to:
  /// **'Ответ'**
  String get reviewReplyLabel;

  /// Подсказка к ответу на отзыв.
  ///
  /// In ru, this message translates to:
  /// **'Ответ публичный и единственный.'**
  String get reviewReplyHint;

  /// Кнопка отправки ответа.
  ///
  /// In ru, this message translates to:
  /// **'Ответить'**
  String get reviewReplyAction;

  /// Пустой ответ перед отправкой.
  ///
  /// In ru, this message translates to:
  /// **'Напишите ответ.'**
  String get reviewReplyRequired;

  /// Успешная отправка ответа.
  ///
  /// In ru, this message translates to:
  /// **'Ответ сохранён.'**
  String get reviewReplied;

  /// Подпись ответа с именем автора.
  ///
  /// In ru, this message translates to:
  /// **'Ответ: {name}'**
  String reviewReplyBy(String name);

  /// Код готового тега, неизвестный этой версии клиента.
  ///
  /// In ru, this message translates to:
  /// **'Другой тег'**
  String get reviewTagOther;

  /// Готовый тег: пунктуальность.
  ///
  /// In ru, this message translates to:
  /// **'Пунктуально'**
  String get reviewTagPunctual;

  /// Готовый тег: вещь соответствует описанию.
  ///
  /// In ru, this message translates to:
  /// **'Вещь как в описании'**
  String get reviewTagItemAsDescribed;

  /// Готовый тег: дружелюбие.
  ///
  /// In ru, this message translates to:
  /// **'Дружелюбно'**
  String get reviewTagFriendly;

  /// Готовый тег: понятная договорённость.
  ///
  /// In ru, this message translates to:
  /// **'Понятно договорились'**
  String get reviewTagClearCommunication;

  /// Готовый тег: честное предложение обмена.
  ///
  /// In ru, this message translates to:
  /// **'Честное предложение'**
  String get reviewTagFairOffer;

  /// Готовый тег: вещь возвращена в порядке.
  ///
  /// In ru, this message translates to:
  /// **'Вещь в порядке'**
  String get reviewTagItemInOrder;

  /// Готовый тег: вещь возвращена вовремя.
  ///
  /// In ru, this message translates to:
  /// **'Вернули вовремя'**
  String get reviewTagReturnedOnTime;

  /// Готовый тег: понятное объяснение навыка.
  ///
  /// In ru, this message translates to:
  /// **'Понятно объясняет'**
  String get reviewTagClearExplanation;

  /// Готовый тег: терпеливость.
  ///
  /// In ru, this message translates to:
  /// **'Терпеливо'**
  String get reviewTagPatient;

  /// Готовый тег: занятие было полезным.
  ///
  /// In ru, this message translates to:
  /// **'Полезно'**
  String get reviewTagUseful;

  /// Готовый тег: помощь оказана как обещано.
  ///
  /// In ru, this message translates to:
  /// **'Помог как обещал'**
  String get reviewTagHelpedAsPromised;

  /// Готовый тег: быстрые ответы.
  ///
  /// In ru, this message translates to:
  /// **'Быстро отвечает'**
  String get reviewTagResponsive;

  /// Готовый тег: мероприятие было интересным.
  ///
  /// In ru, this message translates to:
  /// **'Интересно'**
  String get reviewTagInteresting;

  /// Готовый тег: мероприятие хорошо организовано.
  ///
  /// In ru, this message translates to:
  /// **'Хорошо организовано'**
  String get reviewTagWellOrganized;

  /// Готовый тег: организатор пунктуален.
  ///
  /// In ru, this message translates to:
  /// **'Организатор пунктуален'**
  String get reviewTagOrganizerPunctual;

  /// Готовый тег: мероприятие прошло как заявлено.
  ///
  /// In ru, this message translates to:
  /// **'Как и было заявлено'**
  String get reviewTagAsDescribed;

  /// Готовый тег: прозрачные условия покупки.
  ///
  /// In ru, this message translates to:
  /// **'Прозрачные условия'**
  String get reviewTagTransparentTerms;

  /// Отказ review_forbidden.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв может оставить только участник взаимодействия.'**
  String get reviewErrorForbidden;

  /// Отказ review_one_way.
  ///
  /// In ru, this message translates to:
  /// **'Участники оценивают организатора; организатор не пишет отзыв.'**
  String get reviewErrorOneWay;

  /// Отказ review_unavailable.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв доступен только после завершения взаимодействия.'**
  String get reviewErrorUnavailable;

  /// Отказ review_window_closed.
  ///
  /// In ru, this message translates to:
  /// **'Окно отзыва закрылось.'**
  String get reviewErrorWindowClosed;

  /// Отказ review_exists.
  ///
  /// In ru, this message translates to:
  /// **'Вы уже оставили отзыв об этом взаимодействии.'**
  String get reviewErrorExists;

  /// Отказ review_published.
  ///
  /// In ru, this message translates to:
  /// **'После раскрытия отзыв изменить нельзя.'**
  String get reviewErrorPublished;

  /// Отказ review_hidden.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв скрыт модератором.'**
  String get reviewErrorHidden;

  /// Отказ review_rating_invalid.
  ///
  /// In ru, this message translates to:
  /// **'Оценка — целое число звёзд от 1 до 5.'**
  String get reviewErrorRating;

  /// Отказ review_tags_invalid.
  ///
  /// In ru, this message translates to:
  /// **'Эти теги не подходят к сценарию.'**
  String get reviewErrorTags;

  /// Отказ review_text_invalid.
  ///
  /// In ru, this message translates to:
  /// **'Текст отзыва слишком длинный.'**
  String get reviewErrorText;

  /// Отказ review_reply_exists.
  ///
  /// In ru, this message translates to:
  /// **'На отзыв уже ответили.'**
  String get reviewErrorReplyExists;

  /// Отказ review_reply_invalid.
  ///
  /// In ru, this message translates to:
  /// **'Напишите ответ в пределах допустимой длины.'**
  String get reviewErrorReplyInvalid;

  /// Отказ not_found: отзыв скрыт или ещё не раскрыт.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв пока недоступен.'**
  String get reviewErrorNotFound;

  /// Пункт профиля и заголовок списка отзывов.
  ///
  /// In ru, this message translates to:
  /// **'Отзывы'**
  String get profileReviews;

  /// Opens the public reputation and reviews of the listing author.
  ///
  /// In ru, this message translates to:
  /// **'Репутация и отзывы'**
  String get profileReputationAndReviews;

  /// Visibility notice on the account owner’s own profile.
  ///
  /// In ru, this message translates to:
  /// **'В публичном профиле видны только имя, тип аккаунта, рейтинг и отзывы.'**
  String get profileOwnLimited;

  /// Pending city, faculty, course or dormitory edits on the profile form.
  ///
  /// In ru, this message translates to:
  /// **'Данные кампуса не сохранены'**
  String get profileUnsavedChanges;

  /// Подтверждение адреса электронной почты, выданного вузом.
  ///
  /// In ru, this message translates to:
  /// **'Почта вуза подтверждена'**
  String get profileUniversityEmailConfirmed;

  /// Heading of the profile reputation section.
  ///
  /// In ru, this message translates to:
  /// **'Репутация'**
  String get profileReputationTitle;

  /// Title of another user's public profile.
  ///
  /// In ru, this message translates to:
  /// **'Профиль'**
  String get publicProfileTitle;

  /// Notice on a limited public profile.
  ///
  /// In ru, this message translates to:
  /// **'Профиль выпускника или бывшего сотрудника: видны только рейтинг и отзывы.'**
  String get publicProfileLimited;

  /// Rating row of a public profile.
  ///
  /// In ru, this message translates to:
  /// **'Рейтинг'**
  String get publicProfileRating;

  /// Smoothed rating and the number of eligible ratings.
  ///
  /// In ru, this message translates to:
  /// **'{rating} из 5 · оценок: {count}'**
  String publicProfileRatingValue(String rating, int count);

  /// Shown instead of a rating while a profile has up to three ratings.
  ///
  /// In ru, this message translates to:
  /// **'Пока мало отзывов'**
  String get publicProfileFewReviews;

  /// Heading of the public profile counters.
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействия'**
  String get publicProfileCounters;

  /// Counter of completed interactions.
  ///
  /// In ru, this message translates to:
  /// **'Завершено'**
  String get publicProfileCompleted;

  /// Counter of counted no-shows.
  ///
  /// In ru, this message translates to:
  /// **'Неявки'**
  String get publicProfileNoShows;

  /// Counter of cancellations after acceptance.
  ///
  /// In ru, this message translates to:
  /// **'Отменено после принятия'**
  String get publicProfileCancelledAfterAcceptance;

  /// Counter of late cancellations.
  ///
  /// In ru, this message translates to:
  /// **'Поздние отмены'**
  String get publicProfileLateCancellations;

  /// Heading of review tag counters.
  ///
  /// In ru, this message translates to:
  /// **'Отмечают в отзывах'**
  String get publicProfileTags;

  /// A review tag and the number of reviews with it.
  ///
  /// In ru, this message translates to:
  /// **'{tag}: {count}'**
  String publicProfileTagCount(String tag, int count);

  /// Heading of the dormitory, faculty and course section.
  ///
  /// In ru, this message translates to:
  /// **'Учёба и проживание'**
  String get publicProfileDetails;

  /// Shown when the owner's settings hide the details from the reader.
  ///
  /// In ru, this message translates to:
  /// **'Общежитие, факультет и курс скрыты настройками приватности.'**
  String get publicProfileDetailsHidden;

  /// Shown when the owner has not filled in the profile.
  ///
  /// In ru, this message translates to:
  /// **'Профиль ещё не заполнен.'**
  String get publicProfileDetailsEmpty;

  /// Own profile link to the public profile page.
  ///
  /// In ru, this message translates to:
  /// **'Как мой профиль видят другие'**
  String get publicProfilePreview;

  /// Title of the profile details privacy screen.
  ///
  /// In ru, this message translates to:
  /// **'Кто видит общежитие, факультет и курс'**
  String get detailsPolicyTitle;

  /// Explains that the setting is stored on the server.
  ///
  /// In ru, this message translates to:
  /// **'Настройка действует на всех ваших устройствах. Почта в профиле не показывается никому.'**
  String get detailsPolicyIntro;

  /// Policy: every student sees the details.
  ///
  /// In ru, this message translates to:
  /// **'Все студенты'**
  String get detailsPolicyStudents;

  /// Explanation of the all students policy.
  ///
  /// In ru, this message translates to:
  /// **'Студенты видят их всегда; сотрудники и выпускники — после принятого взаимодействия с вами.'**
  String get detailsPolicyStudentsHint;

  /// Policy: only the other side of an accepted interaction sees the details.
  ///
  /// In ru, this message translates to:
  /// **'Только участники общих взаимодействий'**
  String get detailsPolicyRelated;

  /// Explanation of the related-only policy.
  ///
  /// In ru, this message translates to:
  /// **'Видны только второй стороне взаимодействия, принятого автором объявления. Откликнувшиеся без принятия их не видят.'**
  String get detailsPolicyRelatedHint;

  /// Label for the server state few_reviews.
  ///
  /// In ru, this message translates to:
  /// **'Мало оценок'**
  String get profileReputationFewRatings;

  /// Server-computed rating out of five.
  ///
  /// In ru, this message translates to:
  /// **'Рейтинг {rating} из 5'**
  String profileReputationRating(num rating);

  /// Shown when a numeric rating cannot be displayed.
  ///
  /// In ru, this message translates to:
  /// **'Рейтинг недоступен'**
  String get profileReputationRatingUnavailable;

  /// Count of completed interactions.
  ///
  /// In ru, this message translates to:
  /// **'Завершённые взаимодействия: {count}'**
  String profileReputationCompleted(int count);

  /// Count of undisputed no-shows.
  ///
  /// In ru, this message translates to:
  /// **'Неявки: {count}'**
  String profileReputationNoShows(int count);

  /// Count of cancellations after acceptance.
  ///
  /// In ru, this message translates to:
  /// **'Отмены после принятия: {count}'**
  String profileReputationCancelled(int count);

  /// Count of late cancellations.
  ///
  /// In ru, this message translates to:
  /// **'Поздние отмены: {count}'**
  String profileReputationLateCancellations(int count);

  /// Heading of tag counters from published reviews.
  ///
  /// In ru, this message translates to:
  /// **'Теги отзывов'**
  String get profileReputationTags;

  /// A localized review tag and its count.
  ///
  /// In ru, this message translates to:
  /// **'{tag} · {count}'**
  String profileReputationTagCount(String tag, int count);

  /// Заголовок списка опубликованных отзывов о себе.
  ///
  /// In ru, this message translates to:
  /// **'Отзывы обо мне'**
  String get profileReviewsTitle;

  /// Пояснение к списку публичных отзывов.
  ///
  /// In ru, this message translates to:
  /// **'Опубликованные отзывы о вас. Скрытые и нераскрытые отзывы здесь не показываются.'**
  String get profileReviewsIntro;

  /// Пустой список публичных отзывов.
  ///
  /// In ru, this message translates to:
  /// **'Пока нет опубликованных отзывов.'**
  String get profileReviewsEmpty;

  /// Кнопка следующей страницы публичных отзывов.
  ///
  /// In ru, this message translates to:
  /// **'Показать ещё'**
  String get profileReviewsMore;

  /// Appearance palette label.
  ///
  /// In ru, this message translates to:
  /// **'Палитра'**
  String get settingsPalette;

  /// Appearance palette label.
  ///
  /// In ru, this message translates to:
  /// **'Лаванда'**
  String get paletteLavender;

  /// Appearance palette label.
  ///
  /// In ru, this message translates to:
  /// **'Шалфей'**
  String get paletteSage;

  /// Appearance palette label.
  ///
  /// In ru, this message translates to:
  /// **'Небо'**
  String get paletteSky;

  /// Appearance palette label.
  ///
  /// In ru, this message translates to:
  /// **'Персик'**
  String get palettePeach;

  /// Application shell label or create availability explanation.
  ///
  /// In ru, this message translates to:
  /// **'Главная'**
  String get shellHome;

  /// Application shell label or create availability explanation.
  ///
  /// In ru, this message translates to:
  /// **'Мои дела'**
  String get shellTasks;

  /// Application shell label or create availability explanation.
  ///
  /// In ru, this message translates to:
  /// **'Создать'**
  String get shellCreate;

  /// Application shell label or create availability explanation.
  ///
  /// In ru, this message translates to:
  /// **'Профиль пока недоступен. Повторите после его загрузки.'**
  String get shellCreateLoading;

  /// Application shell label or create availability explanation.
  ///
  /// In ru, this message translates to:
  /// **'Создание доступно действующим студентам и сотрудникам.'**
  String get shellCreateUnavailable;

  /// Introduces sign-in for the private university community.
  ///
  /// In ru, this message translates to:
  /// **'Закрытое сообщество для студентов и сотрудников нашего университета'**
  String get signInCommunityIntro;

  /// Introduces where the sign-in code was sent.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте почту'**
  String get signInCodeDelivery;

  /// Pastes a sign-in code from the clipboard.
  ///
  /// In ru, this message translates to:
  /// **'Вставить код'**
  String get signInPasteCode;

  /// Heading above city, faculty, course and dormitory fields.
  ///
  /// In ru, this message translates to:
  /// **'Данные кампуса'**
  String get profileCampusDetails;

  /// Heading for the current versions of legal documents.
  ///
  /// In ru, this message translates to:
  /// **'Действующие документы'**
  String get consentCurrentDocuments;

  /// Heading for the user's recorded consent decisions.
  ///
  /// In ru, this message translates to:
  /// **'История согласий'**
  String get consentHistory;

  /// Accessibility label while consent history is loading.
  ///
  /// In ru, this message translates to:
  /// **'Загрузка истории согласий'**
  String get consentHistoryLoading;

  /// Shown when the account has no recorded consent decisions.
  ///
  /// In ru, this message translates to:
  /// **'Записей о согласиях пока нет'**
  String get consentHistoryEmpty;

  /// Action on an accepted consent or legal document.
  ///
  /// In ru, this message translates to:
  /// **'Принято'**
  String get consentHistoryAccepted;

  /// Action on a revoked consent.
  ///
  /// In ru, this message translates to:
  /// **'Отозвано'**
  String get consentHistoryRevoked;

  /// Version of an individual legal document.
  ///
  /// In ru, this message translates to:
  /// **'Версия {version}'**
  String consentDocumentVersion(int version);

  /// Version of the application running on the device.
  ///
  /// In ru, this message translates to:
  /// **'Установленная версия: {version}'**
  String updateInstalledVersion(String version);

  /// Feedback after the platform could not open the photo picker.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть фото. Проверьте разрешения и попробуйте ещё раз.'**
  String get profilePhotoPickerFailed;

  /// Label for the broadest existing campus feed area.
  ///
  /// In ru, this message translates to:
  /// **'Весь кампус'**
  String get discoveryCampus;

  /// Label for the feed area selector.
  ///
  /// In ru, this message translates to:
  /// **'Область'**
  String get discoveryArea;

  /// Label for the listing type selector.
  ///
  /// In ru, this message translates to:
  /// **'Тип объявления'**
  String get discoveryKind;

  /// Label for the feed category selector.
  ///
  /// In ru, this message translates to:
  /// **'Категория'**
  String get discoveryCategory;

  /// Title and action for the discovery filters sheet.
  ///
  /// In ru, this message translates to:
  /// **'Фильтры'**
  String get discoveryFilters;

  /// Action to confirm pending filter changes.
  ///
  /// In ru, this message translates to:
  /// **'Применить фильтры'**
  String get discoveryApply;

  /// Fallback when a saved filter is missing from the available options.
  ///
  /// In ru, this message translates to:
  /// **'Вариант недоступен'**
  String get discoveryUnavailableFilter;

  /// Explains why a selected faculty or dormitory scope may have limited results.
  ///
  /// In ru, this message translates to:
  /// **'В этой области вам доступны только объявления для всего университета.'**
  String get discoveryAreaLimited;

  /// Heading for the campus discovery grid.
  ///
  /// In ru, this message translates to:
  /// **'Всё рядом'**
  String get discoveryExplore;

  /// What students can do in the things catalog.
  ///
  /// In ru, this message translates to:
  /// **'Отдать, взять или обменять'**
  String get discoveryThingsHint;

  /// What students can do in the skills catalog.
  ///
  /// In ru, this message translates to:
  /// **'Делиться знаниями'**
  String get discoverySkillsHint;

  /// What students can do in the help catalog.
  ///
  /// In ru, this message translates to:
  /// **'Поддержать или попросить'**
  String get discoveryHelpHint;

  /// Examples of campus events.
  ///
  /// In ru, this message translates to:
  /// **'Встречи, игры, лекции'**
  String get discoveryEventsHint;

  /// What students can do in the group purchases catalog.
  ///
  /// In ru, this message translates to:
  /// **'Покупать вместе'**
  String get discoveryPurchasesHint;

  /// Entry to giveaway, exchange and lending listings.
  ///
  /// In ru, this message translates to:
  /// **'Вещи'**
  String get discoveryThings;

  /// Entry to skill listings.
  ///
  /// In ru, this message translates to:
  /// **'Навыки'**
  String get discoverySkills;

  /// Entry to help requests.
  ///
  /// In ru, this message translates to:
  /// **'Помощь'**
  String get discoveryHelp;

  /// Entry to event listings.
  ///
  /// In ru, this message translates to:
  /// **'События'**
  String get discoveryEvents;

  /// Entry to group purchase listings.
  ///
  /// In ru, this message translates to:
  /// **'Закупки'**
  String get discoveryPurchases;

  /// Heading for the main feed.
  ///
  /// In ru, this message translates to:
  /// **'Лента кампуса'**
  String get discoveryFeed;

  /// Heading for search and filter results.
  ///
  /// In ru, this message translates to:
  /// **'Результаты'**
  String get discoveryResults;

  /// Accessibility label for a listing progress indicator.
  ///
  /// In ru, this message translates to:
  /// **'Загружаем объявления'**
  String get discoveryLoading;

  /// Heading for a listing load failure.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить объявления'**
  String get discoveryLoadFailed;

  /// Pagination error shown after the existing results.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить ещё. {reason}'**
  String discoveryMoreFailed(String reason);

  /// Explanation for an empty home feed.
  ///
  /// In ru, this message translates to:
  /// **'Здесь появятся новые объявления.'**
  String get discoveryEmptyFeed;

  /// Suggestion for an empty set of search results.
  ///
  /// In ru, this message translates to:
  /// **'Попробуйте другой запрос или расширьте фильтры.'**
  String get discoveryEmptyResults;

  /// Explanation for an empty favorites list.
  ///
  /// In ru, this message translates to:
  /// **'Сохраните объявление, чтобы найти его здесь позже.'**
  String get discoveryEmptyFavorites;

  /// Title when the selected favorites type has no results.
  ///
  /// In ru, this message translates to:
  /// **'Нет сохранённых объявлений этого типа'**
  String get favoritesFilterEmpty;

  /// Explains where to find unavailable bookmarks.
  ///
  /// In ru, this message translates to:
  /// **'Выберите «Все типы», чтобы удалить недоступные объявления из избранного.'**
  String get favoritesFilterEmptyDescription;

  /// No description provided for @collectiveEditorDetails.
  ///
  /// In ru, this message translates to:
  /// **'Содержание'**
  String get collectiveEditorDetails;

  /// No description provided for @listingEditorScopeAndAudience.
  ///
  /// In ru, this message translates to:
  /// **'Видимость и аудитория'**
  String get listingEditorScopeAndAudience;

  /// No description provided for @listingEditorRequired.
  ///
  /// In ru, this message translates to:
  /// **'Заполните это поле.'**
  String get listingEditorRequired;

  /// No description provided for @listingEditorDraftRetained.
  ///
  /// In ru, this message translates to:
  /// **'{message} Введённые данные сохранены в форме.'**
  String listingEditorDraftRetained(String message);

  /// No description provided for @listingEditorVersionChanged.
  ///
  /// In ru, this message translates to:
  /// **'Объявление изменилось. Посмотрите актуальную версию перед сохранением. Ваши правки остались в форме.'**
  String get listingEditorVersionChanged;

  /// No description provided for @listingEditorViewVersion.
  ///
  /// In ru, this message translates to:
  /// **'Посмотреть актуальную версию'**
  String get listingEditorViewVersion;

  /// No description provided for @listingEditorLoadingVersion.
  ///
  /// In ru, this message translates to:
  /// **'Загружаем актуальную версию…'**
  String get listingEditorLoadingVersion;

  /// No description provided for @listingEditorCurrentVersion.
  ///
  /// In ru, this message translates to:
  /// **'Актуальная версия'**
  String get listingEditorCurrentVersion;

  /// No description provided for @listingEditorKeepDraft.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить со своими правками'**
  String get listingEditorKeepDraft;

  /// No description provided for @listingEditorReviewHint.
  ///
  /// In ru, this message translates to:
  /// **'Если продолжить со своими правками, следующее сохранение заменит изменяемые поля, показанные здесь.'**
  String get listingEditorReviewHint;

  /// No description provided for @eventEditorSchedule.
  ///
  /// In ru, this message translates to:
  /// **'Расписание'**
  String get eventEditorSchedule;

  /// No description provided for @eventEditorVenue.
  ///
  /// In ru, this message translates to:
  /// **'Место проведения'**
  String get eventEditorVenue;

  /// No description provided for @eventEditorCapacity.
  ///
  /// In ru, this message translates to:
  /// **'Вместимость'**
  String get eventEditorCapacity;

  /// No description provided for @eventEditorRegistered.
  ///
  /// In ru, this message translates to:
  /// **'Записано участников: {count}'**
  String eventEditorRegistered(int count);

  /// No description provided for @eventEditorReadOnly.
  ///
  /// In ru, this message translates to:
  /// **'Название, описание и аудитория заданы при создании. Если время или место изменятся, участники получат уведомление.'**
  String get eventEditorReadOnly;

  /// No description provided for @purchaseEditorTerms.
  ///
  /// In ru, this message translates to:
  /// **'Цена и объём'**
  String get purchaseEditorTerms;

  /// No description provided for @purchaseEditorDirectPayment.
  ///
  /// In ru, this message translates to:
  /// **'Участники платят организатору напрямую.'**
  String get purchaseEditorDirectPayment;

  /// No description provided for @publicationEditorScope.
  ///
  /// In ru, this message translates to:
  /// **'Роль и область публикации'**
  String get publicationEditorScope;

  /// No description provided for @publicationEditorRole.
  ///
  /// In ru, this message translates to:
  /// **'Старосты могут публиковать и закреплять объявления в назначенных областях.'**
  String get publicationEditorRole;

  /// No description provided for @publicationEditorFixedScope.
  ///
  /// In ru, this message translates to:
  /// **'Публикация остаётся в исходной области.'**
  String get publicationEditorFixedScope;

  /// No description provided for @publicationEditorPermissionChanged.
  ///
  /// In ru, this message translates to:
  /// **'У вас больше нет права публиковать и закреплять объявления в этой области.'**
  String get publicationEditorPermissionChanged;

  /// No description provided for @publicationEditorPin.
  ///
  /// In ru, this message translates to:
  /// **'Закрепление'**
  String get publicationEditorPin;

  /// No description provided for @publicationEditorUnpinned.
  ///
  /// In ru, this message translates to:
  /// **'Не закреплено'**
  String get publicationEditorUnpinned;

  /// No description provided for @complaintAction.
  ///
  /// In ru, this message translates to:
  /// **'Пожаловаться'**
  String get complaintAction;

  /// No description provided for @complaintTargetListing.
  ///
  /// In ru, this message translates to:
  /// **'Объявление'**
  String get complaintTargetListing;

  /// No description provided for @complaintTargetMessage.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение в чате'**
  String get complaintTargetMessage;

  /// No description provided for @complaintTargetReview.
  ///
  /// In ru, this message translates to:
  /// **'Отзыв'**
  String get complaintTargetReview;

  /// No description provided for @complaintTargetProfile.
  ///
  /// In ru, this message translates to:
  /// **'Профиль'**
  String get complaintTargetProfile;

  /// No description provided for @complaintTargetOther.
  ///
  /// In ru, this message translates to:
  /// **'Материал'**
  String get complaintTargetOther;

  /// No description provided for @complaintReason.
  ///
  /// In ru, this message translates to:
  /// **'Причина жалобы'**
  String get complaintReason;

  /// No description provided for @complaintNoReasons.
  ///
  /// In ru, this message translates to:
  /// **'Нет доступных причин для жалобы.'**
  String get complaintNoReasons;

  /// No description provided for @complaintRule.
  ///
  /// In ru, this message translates to:
  /// **'Правила сообщества, пункт {clause}'**
  String complaintRule(String clause);

  /// No description provided for @complaintAttachments.
  ///
  /// In ru, this message translates to:
  /// **'Приложенные сообщения'**
  String get complaintAttachments;

  /// No description provided for @complaintAttachmentsHint.
  ///
  /// In ru, this message translates to:
  /// **'Выберите другие загруженные сообщения, которые хотите приложить. Модератору будут доступны только приложенные сообщения.'**
  String get complaintAttachmentsHint;

  /// No description provided for @complaintEvidenceCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{Приложено {count} сообщение} few{Приложено {count} сообщения} many{Приложено {count} сообщений} other{Приложено {count} сообщения}}'**
  String complaintEvidenceCount(int count);

  /// No description provided for @moderationViewDecision.
  ///
  /// In ru, this message translates to:
  /// **'Посмотреть решение'**
  String get moderationViewDecision;

  /// No description provided for @complaintReportedMessage.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение, на которое вы жалуетесь · прикладывается всегда'**
  String get complaintReportedMessage;

  /// No description provided for @complaintPhotoCount.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} фото} few{{count} фото} many{{count} фото} other{{count} фото}}'**
  String complaintPhotoCount(int count);

  /// No description provided for @complaintComment.
  ///
  /// In ru, this message translates to:
  /// **'Комментарий (необязательно)'**
  String get complaintComment;

  /// No description provided for @complaintSend.
  ///
  /// In ru, this message translates to:
  /// **'Отправить жалобу'**
  String get complaintSend;

  /// No description provided for @complaintSending.
  ///
  /// In ru, this message translates to:
  /// **'Отправляем…'**
  String get complaintSending;

  /// No description provided for @complaintSent.
  ///
  /// In ru, this message translates to:
  /// **'Жалоба принята. {status}'**
  String complaintSent(String status);

  /// No description provided for @complaintReasonInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Эта причина больше недоступна. Выберите другую.'**
  String get complaintReasonInvalid;

  /// No description provided for @complaintOwnContent.
  ///
  /// In ru, this message translates to:
  /// **'Пожаловаться можно только на чужой материал.'**
  String get complaintOwnContent;

  /// No description provided for @complaintMessagesInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Часть приложенных сообщений недоступна или их слишком много. Попробуйте приложить меньше сообщений.'**
  String get complaintMessagesInvalid;

  /// No description provided for @complaintCommentInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Сократите комментарий и попробуйте снова.'**
  String get complaintCommentInvalid;

  /// No description provided for @complaintConflict.
  ///
  /// In ru, this message translates to:
  /// **'Этот запрос конфликтует с предыдущей жалобой. Перед повтором проверьте свои жалобы.'**
  String get complaintConflict;

  /// No description provided for @complaintsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Жалобы и модерация'**
  String get complaintsTitle;

  /// No description provided for @complaintsFiled.
  ///
  /// In ru, this message translates to:
  /// **'Мои жалобы'**
  String get complaintsFiled;

  /// No description provided for @complaintsHidden.
  ///
  /// In ru, this message translates to:
  /// **'Скрытые материалы'**
  String get complaintsHidden;

  /// No description provided for @complaintsFiledEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Вы ещё не подавали жалобы.'**
  String get complaintsFiledEmpty;

  /// No description provided for @complaintsHiddenEmpty.
  ///
  /// In ru, this message translates to:
  /// **'У вас нет материалов, скрытых до решения модератора.'**
  String get complaintsHiddenEmpty;

  /// No description provided for @complaintStatusOpen.
  ///
  /// In ru, this message translates to:
  /// **'На рассмотрении'**
  String get complaintStatusOpen;

  /// No description provided for @complaintStatusConfirmed.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждена'**
  String get complaintStatusConfirmed;

  /// No description provided for @complaintStatusRejected.
  ///
  /// In ru, this message translates to:
  /// **'Отклонена'**
  String get complaintStatusRejected;

  /// No description provided for @complaintStatusUnknown.
  ///
  /// In ru, this message translates to:
  /// **'Статус недоступен'**
  String get complaintStatusUnknown;

  /// No description provided for @complaintFiledAt.
  ///
  /// In ru, this message translates to:
  /// **'Подана {date}'**
  String complaintFiledAt(String date);

  /// No description provided for @complaintReviewedAt.
  ///
  /// In ru, this message translates to:
  /// **'Рассмотрена {date}'**
  String complaintReviewedAt(String date);

  /// No description provided for @complaintHiddenAt.
  ///
  /// In ru, this message translates to:
  /// **'Скрыто {date}'**
  String complaintHiddenAt(String date);

  /// No description provided for @complaintOpenListing.
  ///
  /// In ru, this message translates to:
  /// **'Открыть объявление'**
  String get complaintOpenListing;

  /// No description provided for @complaintsPrevious.
  ///
  /// In ru, this message translates to:
  /// **'Предыдущие жалобы'**
  String get complaintsPrevious;

  /// No description provided for @complaintsNext.
  ///
  /// In ru, this message translates to:
  /// **'Более ранние жалобы'**
  String get complaintsNext;

  /// No description provided for @complaintChooseMessages.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать ещё сообщения'**
  String get complaintChooseMessages;

  /// No description provided for @complaintUseMessages.
  ///
  /// In ru, this message translates to:
  /// **'Приложить выбранные'**
  String get complaintUseMessages;

  /// Trust requirements
  ///
  /// In ru, this message translates to:
  /// **'Порог доверия'**
  String get listingTrustTitle;

  /// Minimum completed interactions
  ///
  /// In ru, this message translates to:
  /// **'Минимум завершённых взаимодействий'**
  String get listingTrustMinimum;

  /// At least {count} completed interactions
  ///
  /// In ru, this message translates to:
  /// **'Завершённых взаимодействий не меньше {count}'**
  String listingTrustMinimumValue(int count);

  /// No uncontested no-shows
  ///
  /// In ru, this message translates to:
  /// **'Без неоспоренных неявок'**
  String get listingTrustNoShows;

  /// Too few reviews
  ///
  /// In ru, this message translates to:
  /// **'Мало отзывов'**
  String get listingTrustFewReviews;

  /// Rating: {rating}
  ///
  /// In ru, this message translates to:
  /// **'Рейтинг: {rating}'**
  String listingTrustRating(double rating);

  /// Completed interactions: {count}
  ///
  /// In ru, this message translates to:
  /// **'Завершено взаимодействий: {count}'**
  String listingTrustCompleted(int count);

  /// Uncontested no-shows: {count}
  ///
  /// In ru, this message translates to:
  /// **'Неоспоренных неявок: {count}'**
  String listingTrustNoShowCount(int count);

  /// Does not meet trust requirements
  ///
  /// In ru, this message translates to:
  /// **'Не проходит порог доверия'**
  String get listingTrustDoesNotMeet;

  /// You do not meet this listing’s trust requirements.
  ///
  /// In ru, this message translates to:
  /// **'Вы не проходите порог доверия для этого объявления.'**
  String get listingTrustRejected;

  /// Verified
  ///
  /// In ru, this message translates to:
  /// **'Подтверждено'**
  String get affiliationConfirmed;

  /// Unverified
  ///
  /// In ru, this message translates to:
  /// **'Не подтверждено'**
  String get affiliationUnconfirmed;

  /// Verification expired
  ///
  /// In ru, this message translates to:
  /// **'Срок подтверждения истёк'**
  String get affiliationExpired;

  /// Verification revoked
  ///
  /// In ru, this message translates to:
  /// **'Подтверждение отозвано'**
  String get affiliationRevoked;

  /// Area not selected
  ///
  /// In ru, this message translates to:
  /// **'Область не указана'**
  String get affiliationNoArea;

  /// Select your area in your profile to verify it.
  ///
  /// In ru, this message translates to:
  /// **'Укажите свою область в профиле, чтобы её подтвердить.'**
  String get affiliationChooseArea;

  /// Verification is automatic if your university email is on the official list. Otherwise, show your document and code to the headman. If your area has no headman, bring your document to a campus administrator.
  ///
  /// In ru, this message translates to:
  /// **'Если ваша университетская почта есть в официальном списке, принадлежность подтвердится автоматически. В остальных случаях покажите документ и код старосте. Если в вашей области нет старосты, покажите документ администратору.'**
  String get affiliationMethods;

  /// You can appeal this decision.
  ///
  /// In ru, this message translates to:
  /// **'Вы можете обжаловать это решение.'**
  String get affiliationAppealHint;

  /// Show code to headman
  ///
  /// In ru, this message translates to:
  /// **'Показать код старосте'**
  String get affiliationShowCode;

  /// Show renewal code
  ///
  /// In ru, this message translates to:
  /// **'Показать код для продления'**
  String get affiliationRenewalCode;

  /// Show this code and your document to the headman. The code refreshes automatically.
  ///
  /// In ru, this message translates to:
  /// **'Покажите этот код и документ старосте. Код обновляется автоматически.'**
  String get affiliationCodeInstructions;

  /// The code has expired. Ask the holder to show a new code and scan it again.
  ///
  /// In ru, this message translates to:
  /// **'Срок действия кода истёк. Попросите показать новый код и отсканируйте его.'**
  String get affiliationCodeExpired;

  /// This code has already been used.
  ///
  /// In ru, this message translates to:
  /// **'Этот код уже использован.'**
  String get affiliationCodeUsed;

  /// Scan a valid area verification code.
  ///
  /// In ru, this message translates to:
  /// **'Отсканируйте действительный код подтверждения принадлежности.'**
  String get affiliationInvalidCode;

  /// Only the headman of this area can perform this action.
  ///
  /// In ru, this message translates to:
  /// **'Это действие доступно только старосте этой области.'**
  String get affiliationWrongArea;

  /// The holder’s claimed area has changed. Ask for a new code.
  ///
  /// In ru, this message translates to:
  /// **'Заявленная область изменилась. Попросите показать новый код.'**
  String get affiliationClaimChanged;

  /// Verification is unavailable for the current status. Check the profile for updates.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждение недоступно в текущем состоянии. Проверьте статус в профиле.'**
  String get affiliationStateChanged;

  /// Verify your affiliation to see this area’s feed.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите принадлежность, чтобы открыть ленту этой области.'**
  String get affiliationFeedLocked;

  /// How to verify
  ///
  /// In ru, this message translates to:
  /// **'Как подтвердить'**
  String get affiliationHowToVerify;

  /// Scan verification code
  ///
  /// In ru, this message translates to:
  /// **'Сканировать код подтверждения'**
  String get affiliationScan;

  /// Point the camera at the area verification code.
  ///
  /// In ru, this message translates to:
  /// **'Наведите камеру на код подтверждения принадлежности.'**
  String get affiliationScanInstructions;

  /// Check the holder’s dormitory pass or student ID before confirming.
  ///
  /// In ru, this message translates to:
  /// **'Перед подтверждением проверьте пропуск в общежитие или студенческий билет.'**
  String get affiliationCheckDocument;

  /// I confirm
  ///
  /// In ru, this message translates to:
  /// **'Подтверждаю'**
  String get affiliationConfirm;

  /// Scan another code
  ///
  /// In ru, this message translates to:
  /// **'Сканировать другой код'**
  String get affiliationScanAgain;

  /// Verified in your areas
  ///
  /// In ru, this message translates to:
  /// **'Подтверждения в ваших областях'**
  String get affiliationManagedClaims;

  /// Revoke verification
  ///
  /// In ru, this message translates to:
  /// **'Отозвать подтверждение'**
  String get affiliationRevoke;

  /// Reason for revocation
  ///
  /// In ru, this message translates to:
  /// **'Причина отзыва'**
  String get affiliationReason;

  /// Enter a reason for revocation.
  ///
  /// In ru, this message translates to:
  /// **'Укажите причину отзыва.'**
  String get affiliationReasonRequired;

  /// Cancel
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get affiliationCancel;

  /// The headman’s roster of verified area members.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждённые участники'**
  String get affiliationRoster;

  /// Empty state of the verified area roster.
  ///
  /// In ru, this message translates to:
  /// **'В этой области нет подтверждённых участников.'**
  String get affiliationRosterEmpty;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Показать шестизначный код'**
  String get confirmationCodeShow;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Ввести код'**
  String get confirmationCodeEnter;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Покажите код другому участнику, чтобы он подтвердил этот этап.'**
  String get confirmationCodeShowHint;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Его покажет другой участник.'**
  String get confirmationCodeEnterHint;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Код встречи'**
  String get confirmationCodeField;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Проверить код'**
  String get confirmationCodeCheck;

  /// Time remaining before the server code expires.
  ///
  /// In ru, this message translates to:
  /// **'Код истечёт через {time}'**
  String confirmationCodeCountdown(String time);

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Срок действия кода истёк. Получите новый код и покажите его другому участнику.'**
  String get confirmationCodeEnded;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Получить новый код'**
  String get confirmationCodeRenew;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте код и введите актуальный код для этого этапа.'**
  String get confirmationCodeInvalid;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Код больше не действует. Попросите другого участника показать новый код.'**
  String get confirmationCodeExpired;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Ввести новый код'**
  String get confirmationCodeEnterNew;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Попытки ввода кода для этого взаимодействия исчерпаны.'**
  String get confirmationCodeAttemptsExceeded;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Введите код другого участника.'**
  String get confirmationCodeOwn;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Для этого взаимодействия шестизначный код недоступен.'**
  String get confirmationCodeUnavailable;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Передача вещи'**
  String get confirmationCodeHandover;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Возврат вещи'**
  String get confirmationCodeReturn;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Введите шестизначный код'**
  String get confirmationCodePrompt;

  /// Text in the six-digit interaction confirmation flow.
  ///
  /// In ru, this message translates to:
  /// **'Сканировать камерой'**
  String get confirmationCodeScan;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Оставить отзыв'**
  String get reviewComposeTitle;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Опубликован'**
  String get reviewPublishedLabel;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Отправляем…'**
  String get reviewSending;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Участники оценивают организатора. Отзыв о мероприятии публикуется сразу.'**
  String get reviewEventPublication;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Отзывы участника'**
  String get profileParticipantReviewsTitle;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Отзывы о взаимодействиях'**
  String get profileReviewsPublishedTitle;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Опубликованные отзывы и ответы'**
  String get profileReviewsPublishedSubtitle;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Доверие в сообществе'**
  String get profileReputationTrustTitle;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Отзывы помогают понять, как проходят взаимодействия в Кампусе.'**
  String get profileReputationTrustBody;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Из чего складывается рейтинг'**
  String get profileReputationHow;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Завершённые взаимодействия'**
  String get profileReputationPublishedTitle;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Учитываются опубликованные оценки по завершённым взаимодействиям. Для оценок между одной парой действует месячный лимит.'**
  String get profileReputationPublishedBody;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждённая встреча'**
  String get profileReputationMeetingTitle;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Способ подтверждения взаимодействия влияет на вес оценки.'**
  String get profileReputationMeetingBody;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействие без встречи'**
  String get profileReputationRemoteTitle;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Оценки за некоторые взаимодействия без очной встречи тоже учитываются, если выполнение подтверждено.'**
  String get profileReputationRemoteBody;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'Рейтинг появляется, когда накопится достаточно подходящих оценок. Их число может отличаться от числа опубликованных отзывов.'**
  String get profileReputationEligibilityBody;

  /// Reviews and reputation presentation.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} оценка учтена} few{{count} оценки учтены} many{{count} оценок учтено} other{Учтено оценок: {count}}}'**
  String profileReputationRatingCount(int count);

  /// The exchange scenario on a review.
  ///
  /// In ru, this message translates to:
  /// **'Обмен вещами'**
  String get reviewExchangeScenario;

  /// The loan scenario on a review.
  ///
  /// In ru, this message translates to:
  /// **'Вещь во временное пользование'**
  String get reviewLoanScenario;

  /// The giveaway scenario on a review.
  ///
  /// In ru, this message translates to:
  /// **'Передача вещи'**
  String get reviewGiveawayScenario;

  /// Prompt for the optional review comment.
  ///
  /// In ru, this message translates to:
  /// **'Расскажите, как всё прошло'**
  String get reviewTextPlaceholder;

  /// Dispute flow: Dispute
  ///
  /// In ru, this message translates to:
  /// **'Спор'**
  String get disputeTitle;

  /// Dispute flow: Open a dispute
  ///
  /// In ru, this message translates to:
  /// **'Открыть спор'**
  String get disputeOpen;

  /// Dispute flow: View dispute
  ///
  /// In ru, this message translates to:
  /// **'Открыть карточку спора'**
  String get disputeView;

  /// Dispute flow: What happened
  ///
  /// In ru, this message translates to:
  /// **'Суть спора'**
  String get disputeReason;

  /// Dispute flow: Describe what happened and why you dispute the mark.
  ///
  /// In ru, this message translates to:
  /// **'Опишите, что произошло и почему вы оспариваете отметку.'**
  String get disputeReasonHint;

  /// Dispute flow: Describe why you are opening a dispute.
  ///
  /// In ru, this message translates to:
  /// **'Опишите причину спора.'**
  String get disputeReasonRequired;

  /// Dispute flow: Enter a reason within the allowed length.
  ///
  /// In ru, this message translates to:
  /// **'Укажите причину спора допустимой длины.'**
  String get disputeReasonInvalid;

  /// Dispute flow: Submit dispute
  ///
  /// In ru, this message translates to:
  /// **'Отправить спор'**
  String get disputeSubmit;

  /// Dispute flow: Under review
  ///
  /// In ru, this message translates to:
  /// **'На рассмотрении'**
  String get disputeUnderReview;

  /// Dispute flow: Moderators are reviewing the case and will make a decision.
  ///
  /// In ru, this message translates to:
  /// **'Модераторы изучают ситуацию и примут решение.'**
  String get disputeUnderReviewDetail;

  /// Dispute flow: Decision made
  ///
  /// In ru, this message translates to:
  /// **'Принято решение'**
  String get disputeDecided;

  /// Dispute flow: The timeline shows the outcome and the reason.
  ///
  /// In ru, this message translates to:
  /// **'Решение и его обоснование указаны ниже.'**
  String get disputeDecidedDetail;

  /// Dispute flow: Dispute decision
  ///
  /// In ru, this message translates to:
  /// **'Решение по спору'**
  String get disputeDecisionTitle;

  /// No description provided for @disputeDecisionOutcome.
  ///
  /// In ru, this message translates to:
  /// **'Итог'**
  String get disputeDecisionOutcome;

  /// Dispute flow: Pending
  ///
  /// In ru, this message translates to:
  /// **'Ожидается'**
  String get disputeDecisionPending;

  /// Dispute flow: Timeline
  ///
  /// In ru, this message translates to:
  /// **'Хронология'**
  String get disputeTimeline;

  /// Earlier entries below the decision timeline row
  ///
  /// In ru, this message translates to:
  /// **'Предыдущие события'**
  String get disputeEarlierEvents;

  /// Dispute flow: Dispute opened
  ///
  /// In ru, this message translates to:
  /// **'Спор открыт'**
  String get disputeOpened;

  /// Dispute flow: No-show
  ///
  /// In ru, this message translates to:
  /// **'Неявка'**
  String get disputeNoShow;

  /// Dispute flow: No-show under dispute
  ///
  /// In ru, this message translates to:
  /// **'Неявка оспорена'**
  String get disputeNoShowUnderReview;

  /// Short label for a loan dispute
  ///
  /// In ru, this message translates to:
  /// **'Невозврат вещи'**
  String get disputeNotReturned;

  /// Dispute flow feedback
  ///
  /// In ru, this message translates to:
  /// **'Взаимодействие не состоялось'**
  String get disputeInteractionNotHeld;

  /// Dispute flow feedback
  ///
  /// In ru, this message translates to:
  /// **'Тип спора больше не соответствует отметке. Откройте актуальное событие.'**
  String get disputeWrongSubject;

  /// Dispute flow feedback
  ///
  /// In ru, this message translates to:
  /// **'Сервер уже получил запрос с другими данными. Откройте карточку события повторно.'**
  String get disputeRequestChanged;

  /// Dispute flow: Share payment mark
  ///
  /// In ru, this message translates to:
  /// **'Отметка об оплате доли'**
  String get disputePayment;

  /// Dispute flow: Dispute the payment mark
  ///
  /// In ru, this message translates to:
  /// **'Оспорить отметку об оплате'**
  String get disputeOpenPayment;

  /// Dispute flow: Mark upheld
  ///
  /// In ru, this message translates to:
  /// **'Отметка оставлена в силе'**
  String get disputeDecisionKeep;

  /// Dispute flow: No-show removed
  ///
  /// In ru, this message translates to:
  /// **'Неявка снята'**
  String get disputeDecisionLift;

  /// Dispute flow: Payment confirmed
  ///
  /// In ru, this message translates to:
  /// **'Оплата подтверждена'**
  String get disputeDecisionConfirmPayment;

  /// Dispute flow: Payment mark rejected
  ///
  /// In ru, this message translates to:
  /// **'Отметка об оплате отклонена'**
  String get disputeDecisionRejectPayment;

  /// Dispute flow: You do not have access to this dispute.
  ///
  /// In ru, this message translates to:
  /// **'У вас нет доступа к этому спору.'**
  String get disputeForbidden;

  /// Dispute flow: You cannot open a dispute about this event now.
  ///
  /// In ru, this message translates to:
  /// **'По этому событию сейчас нельзя открыть спор.'**
  String get disputeUnavailable;

  /// Dispute flow: The dispute window has closed.
  ///
  /// In ru, this message translates to:
  /// **'Срок подачи спора истёк.'**
  String get disputeWindowClosed;

  /// Dispute flow: The dispute window has not opened yet.
  ///
  /// In ru, this message translates to:
  /// **'Спор пока нельзя открыть.'**
  String get disputeTooEarly;

  /// Dispute flow: You can open a dispute from {time}.
  ///
  /// In ru, this message translates to:
  /// **'Спор можно открыть с {time}.'**
  String disputeAvailableAt(String time);

  /// Dispute flow: The listing is unavailable. Times are shown in UTC.
  ///
  /// In ru, this message translates to:
  /// **'Объявление недоступно. Время указано по UTC.'**
  String get disputeListingUnavailable;

  /// Photo attachments on a participant dispute.
  ///
  /// In ru, this message translates to:
  /// **'Фотографии к спору'**
  String get disputeAttachments;

  /// Photo attachments on a participant dispute.
  ///
  /// In ru, this message translates to:
  /// **'Дождитесь загрузки фотографий или удалите те, которые не удалось загрузить.'**
  String get disputeAttachmentsWait;

  /// Photo attachments on a participant dispute.
  ///
  /// In ru, this message translates to:
  /// **'Удалите недоступные фотографии и загрузите их заново перед отправкой.'**
  String get disputeAttachmentsInvalid;

  /// Photo attachments on a participant dispute.
  ///
  /// In ru, this message translates to:
  /// **'Эта фотография недоступна.'**
  String get disputeAttachmentUnavailable;

  /// No description provided for @purchasePaymentToOrganiser.
  ///
  /// In ru, this message translates to:
  /// **'Оплата организатору'**
  String get purchasePaymentToOrganiser;

  /// No description provided for @purchaseVerifyReceipt.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите получение оплаты за эту долю.'**
  String get purchaseVerifyReceipt;

  /// No description provided for @purchaseOpenPickup.
  ///
  /// In ru, this message translates to:
  /// **'Перейти к выдаче'**
  String get purchaseOpenPickup;

  /// No description provided for @purchaseOwnShareHeading.
  ///
  /// In ru, this message translates to:
  /// **'Моя доля'**
  String get purchaseOwnShareHeading;

  /// No description provided for @purchaseIssuedHistory.
  ///
  /// In ru, this message translates to:
  /// **'Запись доступна в истории.'**
  String get purchaseIssuedHistory;

  /// No description provided for @purchaseWaitForOrganiser.
  ///
  /// In ru, this message translates to:
  /// **'Дождитесь подтверждения от организатора.'**
  String get purchaseWaitForOrganiser;

  /// No description provided for @purchasePickupAfterPayment.
  ///
  /// In ru, this message translates to:
  /// **'Откройте детали выдачи.'**
  String get purchasePickupAfterPayment;

  /// No description provided for @purchaseVerifyHeading.
  ///
  /// In ru, this message translates to:
  /// **'Что проверяем'**
  String get purchaseVerifyHeading;

  /// No description provided for @purchasePaymentUnits.
  ///
  /// In ru, this message translates to:
  /// **'{units, plural, one{{units} доля} few{{units} доли} many{{units} долей} other{{units} доли}}'**
  String purchasePaymentUnits(int units);

  /// No description provided for @purchasePaymentTitle.
  ///
  /// In ru, this message translates to:
  /// **'Оплата и выдача'**
  String get purchasePaymentTitle;

  /// No description provided for @purchasePaymentDirect.
  ///
  /// In ru, this message translates to:
  /// **'Способ оплаты согласуйте с организатором.'**
  String get purchasePaymentDirect;

  /// No description provided for @purchasePaymentUnmarked.
  ///
  /// In ru, this message translates to:
  /// **'Оплата ещё не отмечена'**
  String get purchasePaymentUnmarked;

  /// No description provided for @purchasePaymentWaiting.
  ///
  /// In ru, this message translates to:
  /// **'Организатор проверяет оплату'**
  String get purchasePaymentWaiting;

  /// No description provided for @purchasePaymentMarked.
  ///
  /// In ru, this message translates to:
  /// **'Участник отметил оплату'**
  String get purchasePaymentMarked;

  /// No description provided for @purchasePaymentApproved.
  ///
  /// In ru, this message translates to:
  /// **'Оплата подтверждена'**
  String get purchasePaymentApproved;

  /// No description provided for @purchasePaymentDeclined.
  ///
  /// In ru, this message translates to:
  /// **'Оплата отклонена. Её можно отметить повторно.'**
  String get purchasePaymentDeclined;

  /// No description provided for @purchasePaymentDeclinedOwner.
  ///
  /// In ru, this message translates to:
  /// **'Оплата отклонена'**
  String get purchasePaymentDeclinedOwner;

  /// No description provided for @purchasePaymentDisputed.
  ///
  /// In ru, this message translates to:
  /// **'Спор об оплате рассматривается'**
  String get purchasePaymentDisputed;

  /// No description provided for @purchaseMarkPaid.
  ///
  /// In ru, this message translates to:
  /// **'Отметить оплату'**
  String get purchaseMarkPaid;

  /// No description provided for @purchaseConfirmPaid.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить оплату'**
  String get purchaseConfirmPaid;

  /// No description provided for @purchaseRejectPaid.
  ///
  /// In ru, this message translates to:
  /// **'Отклонить оплату'**
  String get purchaseRejectPaid;

  /// No description provided for @purchaseDisputeAvailable.
  ///
  /// In ru, this message translates to:
  /// **'Можно открыть спор об оплате'**
  String get purchaseDisputeAvailable;

  /// No description provided for @purchaseShareIssued.
  ///
  /// In ru, this message translates to:
  /// **'Доля выдана'**
  String get purchaseShareIssued;

  /// No description provided for @purchaseQrHint.
  ///
  /// In ru, this message translates to:
  /// **'Код может показать любой из двоих. Сканирует тот, у кого есть сеть.'**
  String get purchaseQrHint;

  /// No description provided for @purchasePickupTitle.
  ///
  /// In ru, this message translates to:
  /// **'Выдача'**
  String get purchasePickupTitle;

  /// No description provided for @purchasePickupPlace.
  ///
  /// In ru, this message translates to:
  /// **'Место выдачи'**
  String get purchasePickupPlace;

  /// No description provided for @purchaseStartPayment.
  ///
  /// In ru, this message translates to:
  /// **'Начать оплату'**
  String get purchaseStartPayment;

  /// No description provided for @purchaseReschedulePickup.
  ///
  /// In ru, this message translates to:
  /// **'Перенести выдачу'**
  String get purchaseReschedulePickup;

  /// No description provided for @purchaseRescheduleHint.
  ///
  /// In ru, this message translates to:
  /// **'Участники получат уведомление о переносе.'**
  String get purchaseRescheduleHint;

  /// No description provided for @purchaseActualPrice.
  ///
  /// In ru, this message translates to:
  /// **'Фактическая цена за единицу'**
  String get purchaseActualPrice;

  /// No description provided for @purchaseChangePrice.
  ///
  /// In ru, this message translates to:
  /// **'Изменить цену'**
  String get purchaseChangePrice;

  /// No description provided for @purchasePriceReason.
  ///
  /// In ru, this message translates to:
  /// **'Причина изменения цены'**
  String get purchasePriceReason;

  /// No description provided for @purchasePriceReasonInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Укажите причину и проверьте её длину.'**
  String get purchasePriceReasonInvalid;

  /// No description provided for @purchasePriceChangedReason.
  ///
  /// In ru, this message translates to:
  /// **'Цена изменилась: {reason}'**
  String purchasePriceChangedReason(String reason);

  /// No description provided for @purchaseWithdrawalRemaining.
  ///
  /// In ru, this message translates to:
  /// **'Выход без последствий доступен ещё {hours} ч {minutes} мин'**
  String purchaseWithdrawalRemaining(int hours, int minutes);

  /// No description provided for @purchaseWithdrawalClosed.
  ///
  /// In ru, this message translates to:
  /// **'Окно выхода без последствий закрыто.'**
  String get purchaseWithdrawalClosed;

  /// No description provided for @purchaseLeaveWithoutPenalty.
  ///
  /// In ru, this message translates to:
  /// **'Выйти без последствий'**
  String get purchaseLeaveWithoutPenalty;

  /// No description provided for @purchaseWithdrawalPaymentPending.
  ///
  /// In ru, this message translates to:
  /// **'Долю с отмеченной оплатой отменить нельзя.'**
  String get purchaseWithdrawalPaymentPending;

  /// No description provided for @purchaseRefundWarning.
  ///
  /// In ru, this message translates to:
  /// **'Перед отменой закупки верните все отмеченные оплаты.'**
  String get purchaseRefundWarning;

  /// No description provided for @purchaseRefundConfirmed.
  ///
  /// In ru, this message translates to:
  /// **'Я вернул все отмеченные оплаты'**
  String get purchaseRefundConfirmed;

  /// No description provided for @purchaseRefreshData.
  ///
  /// In ru, this message translates to:
  /// **'Обновить данные'**
  String get purchaseRefreshData;

  /// No description provided for @purchaseRefreshPayment.
  ///
  /// In ru, this message translates to:
  /// **'Обновить статус оплаты'**
  String get purchaseRefreshPayment;

  /// No description provided for @purchasePaymentChanged.
  ///
  /// In ru, this message translates to:
  /// **'Статус оплаты изменился. Обновите его перед повтором.'**
  String get purchasePaymentChanged;

  /// No description provided for @purchaseStalePayment.
  ///
  /// In ru, this message translates to:
  /// **'Показанный статус оплаты мог измениться.'**
  String get purchaseStalePayment;

  /// Title while verifying a possibly revoked session
  ///
  /// In ru, this message translates to:
  /// **'Проверка доступа к аккаунту'**
  String get accountAccessCheckTitle;

  /// Why the app asks the user to verify access
  ///
  /// In ru, this message translates to:
  /// **'Проверьте доступ на сервере, чтобы продолжить работу с аккаунтом.'**
  String get accountAccessCheckBody;

  /// Title of the restricted account screen
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт заблокирован'**
  String get accountBlockTitle;

  /// Explains what is available after signing in again when a block revoked the session
  ///
  /// In ru, this message translates to:
  /// **'Войдите снова, чтобы проверить статус блокировки, подать апелляцию, выгрузить данные или удалить аккаунт.'**
  String get accountBlockSignInBody;

  /// Button that opens sign-in after a block revoked the session
  ///
  /// In ru, this message translates to:
  /// **'Войти снова'**
  String get accountBlockSignInAction;

  /// How the server confirms that access can be restored
  ///
  /// In ru, this message translates to:
  /// **'Доступ восстановится после того, как сервер подтвердит снятие блокировки.'**
  String get accountBlockBody;

  /// Label for the moderation reason
  ///
  /// In ru, this message translates to:
  /// **'Причина'**
  String get accountBlockReason;

  /// Fallback when the server gave no reason
  ///
  /// In ru, this message translates to:
  /// **'Сервер не сообщил причину.'**
  String get accountBlockReasonUnavailable;

  /// Label for the scheduled end of a restriction
  ///
  /// In ru, this message translates to:
  /// **'Срок блокировки'**
  String get accountBlockEnd;

  /// A restriction with no scheduled end
  ///
  /// In ru, this message translates to:
  /// **'Бессрочно'**
  String get accountBlockIndefinite;

  /// Button to refresh the current account restriction
  ///
  /// In ru, this message translates to:
  /// **'Проверить статус'**
  String get accountBlockCheck;

  /// No description provided for @accountBlockCheckFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось проверить статус аккаунта. {message}'**
  String accountBlockCheckFailed(String message);

  /// Appeals
  ///
  /// In ru, this message translates to:
  /// **'Апелляции'**
  String get appealsTitle;

  /// There are no decisions to appeal here.
  ///
  /// In ru, this message translates to:
  /// **'Здесь нет решений, которые можно обжаловать.'**
  String get appealsEmpty;

  /// Appeal
  ///
  /// In ru, this message translates to:
  /// **'Апелляция'**
  String get appealTitle;

  /// Original decision
  ///
  /// In ru, this message translates to:
  /// **'Исходное решение'**
  String get appealOriginalDecision;

  /// Reason for the original decision
  ///
  /// In ru, this message translates to:
  /// **'Основание исходного решения'**
  String get appealOriginalReason;

  /// Content hidden
  ///
  /// In ru, this message translates to:
  /// **'Скрытие контента'**
  String get appealContentHide;

  /// Hidden content: {target}
  ///
  /// In ru, this message translates to:
  /// **'Скрытие контента: {target}'**
  String appealHiddenTarget(String target);

  /// Affiliation revoked
  ///
  /// In ru, this message translates to:
  /// **'Отзыв подтверждения принадлежности'**
  String get appealAffiliationRevocation;

  /// Reason unavailable
  ///
  /// In ru, this message translates to:
  /// **'Основание недоступно'**
  String get appealReasonUnavailable;

  /// Appeal the block
  ///
  /// In ru, this message translates to:
  /// **'Обжаловать блокировку'**
  String get appealOpenDecision;

  /// Your reasons for appealing
  ///
  /// In ru, this message translates to:
  /// **'Ваше обоснование апелляции'**
  String get appealYourReason;

  /// Explain why you are appealing.
  ///
  /// In ru, this message translates to:
  /// **'Укажите, почему вы обжалуете решение.'**
  String get appealReasonRequired;

  /// Each decision can be appealed once. The reviewer’s decision is final.
  ///
  /// In ru, this message translates to:
  /// **'На каждое решение можно подать одну апелляцию. Решение по апелляции окончательное.'**
  String get appealOnce;

  /// File appeal
  ///
  /// In ru, this message translates to:
  /// **'Подать апелляцию'**
  String get appealSubmit;

  /// This decision or appeal is unavailable to you.
  ///
  /// In ru, this message translates to:
  /// **'Это решение или апелляция вам недоступны.'**
  String get appealUnavailable;

  /// An appeal has already been filed for this decision.
  ///
  /// In ru, this message translates to:
  /// **'На это решение уже подана апелляция.'**
  String get appealAlreadyFiled;

  /// View appeal
  ///
  /// In ru, this message translates to:
  /// **'Открыть апелляцию'**
  String get appealView;

  /// Under review
  ///
  /// In ru, this message translates to:
  /// **'На рассмотрении'**
  String get appealPending;

  /// Appeal upheld
  ///
  /// In ru, this message translates to:
  /// **'Апелляция удовлетворена'**
  String get appealUpheld;

  /// Appeal dismissed
  ///
  /// In ru, this message translates to:
  /// **'Апелляция отклонена'**
  String get appealDismissed;

  /// Reason for the final decision
  ///
  /// In ru, this message translates to:
  /// **'Обоснование окончательного решения'**
  String get appealFinalReason;

  /// Filed {time}
  ///
  /// In ru, this message translates to:
  /// **'Подана {time}'**
  String appealFiledAt(String time);

  /// Decided {time}
  ///
  /// In ru, this message translates to:
  /// **'Решение принято {time}'**
  String appealDecidedAt(String time);

  /// Target review date: {time}
  ///
  /// In ru, this message translates to:
  /// **'Целевой срок рассмотрения: {time}'**
  String appealDeadline(String time);

  /// Review overdue since {time}
  ///
  /// In ru, this message translates to:
  /// **'Срок рассмотрения истёк {time}'**
  String appealOverdue(String time);

  /// No description provided for @eventSeatsReserved.
  ///
  /// In ru, this message translates to:
  /// **'Свободные места удерживаются для очереди.'**
  String get eventSeatsReserved;

  /// No description provided for @eventQueueOffer.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите предложение, чтобы записаться на мероприятие.'**
  String get eventQueueOffer;

  /// No description provided for @purchaseQueueFixed.
  ///
  /// In ru, this message translates to:
  /// **'Состав зафиксирован. Освободившиеся единицы могут предложить участникам очереди.'**
  String get purchaseQueueFixed;

  /// No description provided for @purchaseQueueRequested.
  ///
  /// In ru, this message translates to:
  /// **'Запрошено единиц: {units}'**
  String purchaseQueueRequested(int units);

  /// No description provided for @purchaseQueueOffer.
  ///
  /// In ru, this message translates to:
  /// **'Предложено единиц: {offered} из {requested} запрошенных'**
  String purchaseQueueOffer(int offered, int requested);

  /// Settings entry and title of the personal data export screen.
  ///
  /// In ru, this message translates to:
  /// **'Выгрузить мои данные'**
  String get dataExportTitle;

  /// Explains the archive format and readiness email.
  ///
  /// In ru, this message translates to:
  /// **'Запросите архив своих данных Кампуса в формате JSON. Когда он будет готов, мы пришлём письмо.'**
  String get dataExportDescription;

  /// Button to start generating a personal data export.
  ///
  /// In ru, this message translates to:
  /// **'Запросить выгрузку'**
  String get dataExportRequest;

  /// Button to check export status again.
  ///
  /// In ru, this message translates to:
  /// **'Обновить статус'**
  String get dataExportRefresh;

  /// Empty state when the account has never requested an export.
  ///
  /// In ru, this message translates to:
  /// **'Вы ещё не запрашивали выгрузку.'**
  String get dataExportEmpty;

  /// Status of an export that the worker is preparing.
  ///
  /// In ru, this message translates to:
  /// **'Готовим архив'**
  String get dataExportPending;

  /// Status of an export available for download.
  ///
  /// In ru, this message translates to:
  /// **'Готов к скачиванию'**
  String get dataExportReady;

  /// Status of an export that failed permanently.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось подготовить выгрузку. Можно запросить новый архив.'**
  String get dataExportFailed;

  /// Status of an export past its retention period.
  ///
  /// In ru, this message translates to:
  /// **'Срок хранения архива истёк'**
  String get dataExportExpired;

  /// Fallback for an export status the client does not recognize.
  ///
  /// In ru, this message translates to:
  /// **'Статус недоступен'**
  String get dataExportUnknown;

  /// The local date and time when the archive expires.
  ///
  /// In ru, this message translates to:
  /// **'Доступен до {date}'**
  String dataExportAvailableUntil(String date);

  /// Button to download the JSON archive.
  ///
  /// In ru, this message translates to:
  /// **'Скачать JSON'**
  String get dataExportDownload;

  /// Error when the platform could not open the download URL.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть ссылку для скачивания. Попробуйте ещё раз.'**
  String get dataExportDownloadFailed;

  /// Button to load another page of export history.
  ///
  /// In ru, this message translates to:
  /// **'Показать предыдущие выгрузки'**
  String get dataExportLoadMore;

  /// Label for keywords on a skill listing.
  ///
  /// In ru, this message translates to:
  /// **'Теги'**
  String get skillTags;

  /// Label of the field and button for adding one tag.
  ///
  /// In ru, this message translates to:
  /// **'Добавить тег'**
  String get skillAddTag;

  /// Label of the lesson format preference.
  ///
  /// In ru, this message translates to:
  /// **'Предпочтительный формат'**
  String get skillPreferredFormat;

  /// Explains that individual lesson options have their own format.
  ///
  /// In ru, this message translates to:
  /// **'Формат каждого занятия можно выбрать отдельно.'**
  String get skillPreferredFormatHint;

  /// Preferred format for meeting in person.
  ///
  /// In ru, this message translates to:
  /// **'Очно'**
  String get skillFormatInPerson;

  /// The author has no lesson format preference.
  ///
  /// In ru, this message translates to:
  /// **'Любой формат'**
  String get skillFormatAny;

  /// Label for a location suggested on a help listing.
  ///
  /// In ru, this message translates to:
  /// **'Место'**
  String get helpLocation;

  /// Label of the optional help location field.
  ///
  /// In ru, this message translates to:
  /// **'Предполагаемое место (необязательно)'**
  String get helpEditorLocation;

  /// Confirmation after editing a skill or help listing.
  ///
  /// In ru, this message translates to:
  /// **'Изменения сохранены'**
  String get serviceListingSaved;

  /// Button to save changes to a published skill or help listing.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить изменения'**
  String get serviceListingSave;

  /// Confirmation before deleting the local draft.
  ///
  /// In ru, this message translates to:
  /// **'Удалить черновик с этого устройства?'**
  String get serviceDraftDiscardBody;

  /// Location of a saved local draft and how to reopen it.
  ///
  /// In ru, this message translates to:
  /// **'Черновик сохранён на этом устройстве. Чтобы открыть его снова, выберите тот же тип объявления в меню «Создать».'**
  String get serviceDraftOnDevice;

  /// Offline actions in a skill or help creation editor.
  ///
  /// In ru, this message translates to:
  /// **'Черновик можно сохранить на этом устройстве. Для публикации нужно подключение к сети.'**
  String get serviceDraftOffline;

  /// Offline notice when editing a published listing.
  ///
  /// In ru, this message translates to:
  /// **'Подключитесь к сети, чтобы сохранить изменения.'**
  String get serviceEditOffline;

  /// Notice for a local draft with a pending publication attempt.
  ///
  /// In ru, this message translates to:
  /// **'Кампус пока не подтвердил публикацию. Повторите попытку, когда появится сеть.'**
  String get serviceDraftRetryPending;

  /// Notice after the publication retry window has expired.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось вовремя подтвердить публикацию. Проверьте раздел «Мои объявления».'**
  String get serviceDraftRetryExpired;

  /// No description provided for @listingLocalDraftSaved.
  ///
  /// In ru, this message translates to:
  /// **'Черновик сохранён на устройстве.'**
  String get listingLocalDraftSaved;

  /// No description provided for @listingLocalDraftSaveFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось сохранить черновик на устройстве.'**
  String get listingLocalDraftSaveFailed;

  /// No description provided for @listingLocalDraftDeleteFailed.
  ///
  /// In ru, this message translates to:
  /// **'Объявление сохранено. Не удалось удалить локальный черновик.'**
  String get listingLocalDraftDeleteFailed;

  /// No description provided for @listingLocalPhotoRetry.
  ///
  /// In ru, this message translates to:
  /// **'Загрузите это фото снова перед публикацией.'**
  String get listingLocalPhotoRetry;

  /// No description provided for @listingLocalEventPhotos.
  ///
  /// In ru, this message translates to:
  /// **'Фотографии события'**
  String get listingLocalEventPhotos;

  /// No description provided for @purchaseUnitLabel.
  ///
  /// In ru, this message translates to:
  /// **'Единица доли'**
  String get purchaseUnitLabel;

  /// No description provided for @purchaseUnitHint.
  ///
  /// In ru, this message translates to:
  /// **'Например, 1 пачка'**
  String get purchaseUnitHint;

  /// No description provided for @purchaseUnitValue.
  ///
  /// In ru, this message translates to:
  /// **'Одна единица доли: {unit}'**
  String purchaseUnitValue(String unit);

  /// Button and screen title for annual status confirmation.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить статус'**
  String get annualStatusTitle;

  /// Annual status banner with the last local day to confirm.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите почту вуза до {date} включительно, чтобы сохранить доступ.'**
  String annualStatusDeadline(String date);

  /// Annual status confirmation screen introduction.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите статус кодом с почты вуза. Если срок истечёт, вы сможете завершить начатые взаимодействия и посмотреть историю. Создавать объявления и откликаться на новые смогут только пользователи с действующим статусом.'**
  String get annualStatusExplanation;

  /// Prompt above the linked university email choices.
  ///
  /// In ru, this message translates to:
  /// **'Выберите адрес почты вуза для получения кода.'**
  String get annualStatusChooseAddress;

  /// Annual status guidance for accounts without corporate email.
  ///
  /// In ru, this message translates to:
  /// **'Добавьте почту вуза в настройках аккаунта, чтобы подтвердить статус.'**
  String get annualStatusNoAddresses;

  /// Success notice after status confirmation.
  ///
  /// In ru, this message translates to:
  /// **'Статус подтверждён.'**
  String get annualStatusConfirmed;

  /// Status and next action on the profile of a lapsed account.
  ///
  /// In ru, this message translates to:
  /// **'Срок подтверждения статуса истёк. Вы можете завершить начатые взаимодействия и посмотреть историю. Подтвердите статус, чтобы создавать объявления и откликаться на новые.'**
  String get annualStatusRestricted;

  /// Tooltip for copying an assistant response code block
  ///
  /// In ru, this message translates to:
  /// **'Копировать код'**
  String get assistantCopyCode;

  /// Assistant listing gallery: Before
  ///
  /// In ru, this message translates to:
  /// **'Было'**
  String get assistantGalleryBefore;

  /// Assistant listing gallery: After
  ///
  /// In ru, this message translates to:
  /// **'Станет'**
  String get assistantGalleryAfter;

  /// Assistant listing gallery: Photos unavailable or changed. Ask for a new gallery preview.
  ///
  /// In ru, this message translates to:
  /// **'Фото недоступны или изменились. Запросите новый предпросмотр галереи.'**
  String get assistantGalleryUnavailable;

  /// Assistant listing gallery: Choose photos
  ///
  /// In ru, this message translates to:
  /// **'Выбрать фото'**
  String get assistantGalleryChoose;

  /// Assistant listing gallery: Apply gallery changes
  ///
  /// In ru, this message translates to:
  /// **'Применить изменения галереи'**
  String get assistantGalleryApply;

  /// Assistant listing gallery: No attached photos
  ///
  /// In ru, this message translates to:
  /// **'Нет прикреплённых фото'**
  String get assistantGalleryEmpty;

  /// Assistant listing gallery: Cover
  ///
  /// In ru, this message translates to:
  /// **'Обложка'**
  String get assistantGalleryCover;

  /// Assistant listing gallery: Choose a cover, reorder, or detach photos. Nothing changes until you confirm.
  ///
  /// In ru, this message translates to:
  /// **'Выберите обложку, измените порядок или открепите фото. Без подтверждения ничего не изменится.'**
  String get assistantGallerySelectionHelp;

  /// Assistant listing gallery: Set as cover
  ///
  /// In ru, this message translates to:
  /// **'Сделать обложкой'**
  String get assistantGallerySetCover;

  /// Assistant listing gallery: Move up
  ///
  /// In ru, this message translates to:
  /// **'Переместить вверх'**
  String get assistantGalleryMoveUp;

  /// Assistant listing gallery: Move down
  ///
  /// In ru, this message translates to:
  /// **'Переместить вниз'**
  String get assistantGalleryMoveDown;

  /// Assistant listing gallery: Detach from listing
  ///
  /// In ru, this message translates to:
  /// **'Открепить от объявления'**
  String get assistantGalleryDetach;

  /// Assistant listing gallery: Reset choices
  ///
  /// In ru, this message translates to:
  /// **'Сбросить выбор'**
  String get assistantGalleryReset;

  /// Assistant listing gallery: Review gallery changes
  ///
  /// In ru, this message translates to:
  /// **'Предпросмотр изменений'**
  String get assistantGalleryReview;

  /// Android text share draft review
  ///
  /// In ru, this message translates to:
  /// **'Проверьте текст, прежде чем добавить его в черновик.'**
  String get assistantShareReview;

  /// The current draft plus shared text exceeds the limit
  ///
  /// In ru, this message translates to:
  /// **'Два текста не помещаются вместе. Сначала сократите текущий черновик.'**
  String get assistantShareTooLong;

  /// Append the shared text to the current assistant draft
  ///
  /// In ru, this message translates to:
  /// **'Добавить в черновик'**
  String get assistantShareAdd;

  /// Discard the incoming shared text without changing the existing draft
  ///
  /// In ru, this message translates to:
  /// **'Оставить черновик как есть'**
  String get assistantShareKeep;

  /// No description provided for @assistantSharePhotoReview.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте фото перед добавлением в этот черновик.'**
  String get assistantSharePhotoReview;

  /// No description provided for @assistantSharePhotoName.
  ///
  /// In ru, this message translates to:
  /// **'Полученное фото'**
  String get assistantSharePhotoName;

  /// No description provided for @assistantShareNoPhotoSlot.
  ///
  /// In ru, this message translates to:
  /// **'В черновике нет места для этого фото.'**
  String get assistantShareNoPhotoSlot;

  /// No description provided for @assistantSharePhotoBusy.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось прочитать полученное фото. Выберите его ещё раз через «Прикрепить фото».'**
  String get assistantSharePhotoBusy;

  /// No description provided for @assistantShareDocumentUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось прочитать переданный документ. Попробуйте ещё раз через «Выбрать документ».'**
  String get assistantShareDocumentUnavailable;

  /// No description provided for @assistantPinLimit.
  ///
  /// In ru, this message translates to:
  /// **'Открепите одно сообщение в этом диалоге, чтобы закрепить другое.'**
  String get assistantPinLimit;

  /// No description provided for @assistantPinnedMessages.
  ///
  /// In ru, this message translates to:
  /// **'Закреплённые сообщения'**
  String get assistantPinnedMessages;

  /// No description provided for @assistantPinMessage.
  ///
  /// In ru, this message translates to:
  /// **'Закрепить сообщение'**
  String get assistantPinMessage;

  /// No description provided for @assistantUnpinMessage.
  ///
  /// In ru, this message translates to:
  /// **'Открепить сообщение'**
  String get assistantUnpinMessage;

  /// No description provided for @assistantPinsLatest.
  ///
  /// In ru, this message translates to:
  /// **'К последним сообщениям'**
  String get assistantPinsLatest;

  /// No description provided for @assistantPinnedPhoto.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение с фото'**
  String get assistantPinnedPhoto;

  /// No description provided for @assistantPinnedReply.
  ///
  /// In ru, this message translates to:
  /// **'Ответ ассистента'**
  String get assistantPinnedReply;

  /// No description provided for @assistantTitle.
  ///
  /// In ru, this message translates to:
  /// **'Ассистент'**
  String get assistantTitle;

  /// No description provided for @assistantOpen.
  ///
  /// In ru, this message translates to:
  /// **'Открыть ассистента'**
  String get assistantOpen;

  /// Button or title for the local photo editor
  ///
  /// In ru, this message translates to:
  /// **'Изменить фото'**
  String get assistantPhotoEdit;

  /// Photo editor error for unsupported or oversized images
  ///
  /// In ru, this message translates to:
  /// **'Не удалось изменить фото. Попробуйте файл JPG, PNG или WebP меньшего размера.'**
  String get assistantPhotoEditFailed;

  /// Instruction for selecting a crop or opaque mask
  ///
  /// In ru, this message translates to:
  /// **'Выделите нужную область на фото.'**
  String get assistantPhotoEditDrag;

  /// Photo editor crop tool
  ///
  /// In ru, this message translates to:
  /// **'Обрезать'**
  String get assistantPhotoEditCrop;

  /// Photo editor clockwise rotation tool
  ///
  /// In ru, this message translates to:
  /// **'Повернуть вправо'**
  String get assistantPhotoEditRotate;

  /// Photo editor tool that permanently covers pixels
  ///
  /// In ru, this message translates to:
  /// **'Скрыть детали'**
  String get assistantPhotoEditMask;

  /// Undo the last local edit
  ///
  /// In ru, this message translates to:
  /// **'Отменить правку'**
  String get assistantPhotoEditUndo;

  /// Apply the selected crop or opaque mask
  ///
  /// In ru, this message translates to:
  /// **'Применить выделение'**
  String get assistantPhotoEditApply;

  /// Leave the current crop or mask tool without changing the photo
  ///
  /// In ru, this message translates to:
  /// **'Снять выделение'**
  String get assistantPhotoEditClearSelection;

  /// Accept the edited photo as the draft attachment, without uploading it
  ///
  /// In ru, this message translates to:
  /// **'Использовать изменённое фото'**
  String get assistantPhotoEditUse;

  /// No description provided for @assistantPhotoAttach.
  ///
  /// In ru, this message translates to:
  /// **'Прикрепить фото'**
  String get assistantPhotoAttach;

  /// No description provided for @assistantPhoto.
  ///
  /// In ru, this message translates to:
  /// **'Прикреплённое фото'**
  String get assistantPhoto;

  /// No description provided for @assistantPhotoUploading.
  ///
  /// In ru, this message translates to:
  /// **'Загрузка фотографий'**
  String get assistantPhotoUploading;

  /// No description provided for @assistantPhotoRejected.
  ///
  /// In ru, this message translates to:
  /// **'Фотография отклонена. Уберите отмеченный файл и выберите другое фото.'**
  String get assistantPhotoRejected;

  /// No description provided for @assistantPhotoFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить фотографии. Повторите отправку или уберите файл.'**
  String get assistantPhotoFailed;

  /// No description provided for @assistantPhotoAttaching.
  ///
  /// In ru, this message translates to:
  /// **'Прикрепляем фото…'**
  String get assistantPhotoAttaching;

  /// Photo assignment to a private assistant Giveaway draft.
  ///
  /// In ru, this message translates to:
  /// **'Создать приватный черновик'**
  String get assistantPhotoCreatePrivateDraft;

  /// Photo assignment to a private assistant Giveaway draft.
  ///
  /// In ru, this message translates to:
  /// **'Открыть приватный черновик'**
  String get assistantPhotoOpenPrivateDraft;

  /// Photo assignment to a private assistant Giveaway draft.
  ///
  /// In ru, this message translates to:
  /// **'Этот приватный черновик больше недоступен.'**
  String get assistantPhotoDraftUnavailable;

  /// No description provided for @assistantPhotoCheckStatus.
  ///
  /// In ru, this message translates to:
  /// **'Проверить статус'**
  String get assistantPhotoCheckStatus;

  /// No description provided for @assistantPrompt.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение ассистенту'**
  String get assistantPrompt;

  /// No description provided for @assistantDictationStart.
  ///
  /// In ru, this message translates to:
  /// **'Диктовать на устройстве'**
  String get assistantDictationStart;

  /// No description provided for @assistantDictationStop.
  ///
  /// In ru, this message translates to:
  /// **'Остановить диктовку'**
  String get assistantDictationStop;

  /// No description provided for @assistantDictationProcessing.
  ///
  /// In ru, this message translates to:
  /// **'Обработка диктовки'**
  String get assistantDictationProcessing;

  /// No description provided for @assistantDictationUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Диктовка на устройстве недоступна. Сообщение можно набрать вручную.'**
  String get assistantDictationUnavailable;

  /// No description provided for @assistantDictationPermission.
  ///
  /// In ru, this message translates to:
  /// **'Для диктовки разрешите доступ к микрофону в настройках Android или наберите сообщение.'**
  String get assistantDictationPermission;

  /// No description provided for @assistantDictationNoSpeech.
  ///
  /// In ru, this message translates to:
  /// **'Речь не распознана. Попробуйте ещё раз или наберите сообщение.'**
  String get assistantDictationNoSpeech;

  /// No description provided for @assistantDictationTooLong.
  ///
  /// In ru, this message translates to:
  /// **'Диктовка превысит лимит сообщения. Попробуйте фразу покороче.'**
  String get assistantDictationTooLong;

  /// Assistant official campus reference mode.
  ///
  /// In ru, this message translates to:
  /// **'Спросить справочник'**
  String get assistantReferenceStarter;

  /// Assistant official campus reference mode.
  ///
  /// In ru, this message translates to:
  /// **'Справка: '**
  String get assistantReferencePrompt;

  /// Assistant context attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Спросить ассистента'**
  String get assistantAskAboutCard;

  /// Assistant context attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Загружаем карточку…'**
  String get assistantContextLoading;

  /// Assistant context attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Карточка недоступна. Уберите её, чтобы отправить сообщение.'**
  String get assistantContextUnavailable;

  /// Assistant context attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Убрать карточку'**
  String get assistantContextRemove;

  /// No description provided for @assistantQuotePick.
  ///
  /// In ru, this message translates to:
  /// **'Цитировать ответ'**
  String get assistantQuotePick;

  /// No description provided for @assistantQuoteHelp.
  ///
  /// In ru, this message translates to:
  /// **'Выделите до 400 символов в одном фрагменте. Цитата добавится только в черновик.'**
  String get assistantQuoteHelp;

  /// No description provided for @assistantQuoteAttach.
  ///
  /// In ru, this message translates to:
  /// **'Добавить цитату'**
  String get assistantQuoteAttach;

  /// No description provided for @assistantQuoteRemove.
  ///
  /// In ru, this message translates to:
  /// **'Убрать цитату'**
  String get assistantQuoteRemove;

  /// No description provided for @assistantQuoteUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'В этом ответе нет доступных фрагментов для цитирования.'**
  String get assistantQuoteUnavailable;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать документ'**
  String get assistantDocumentChoose;

  /// Native file-picker filter name for the three accepted document formats.
  ///
  /// In ru, this message translates to:
  /// **'Документы (PDF, DOCX, TXT)'**
  String get assistantDocumentTypes;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Документ слишком большой для предпросмотра.'**
  String get assistantDocumentTooLarge;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось прочитать текст. У PDF со сканами может не быть текстового слоя.'**
  String get assistantDocumentNoText;

  /// Explain server processing before opening the document file picker.
  ///
  /// In ru, this message translates to:
  /// **'Выбранный файл отправится на сервер «Кампуса» для извлечения текста. «Кампус» не сохраняет оригинал и не отправляет его ИИ-модели. Модель получит только выбранный вами текст и только после нажатия «Отправить».'**
  String get assistantDocumentUploadDisclosure;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Файл используется только для предпросмотра. При отправке ассистент получит только выбранный текст; он может появиться в ответе.'**
  String get assistantDocumentPrivacy;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Страница {number}'**
  String assistantDocumentPage(int number);

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать эту страницу'**
  String get assistantDocumentSelectPage;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Предпросмотр текста'**
  String get assistantDocumentPreview;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Использовать выделенный текст'**
  String get assistantDocumentUseSelection;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Использовать весь этот текст'**
  String get assistantDocumentUsePreview;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Текст для прикрепления'**
  String get assistantDocumentSelected;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Выбрано слишком много. Сократите отрывок.'**
  String get assistantDocumentExcerptTooLong;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Прикрепить выбранный текст'**
  String get assistantDocumentAttachSelection;

  /// Assistant document preview or attachment control.
  ///
  /// In ru, this message translates to:
  /// **'Убрать отрывок документа'**
  String get assistantDocumentRemove;

  /// No description provided for @assistantEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Задайте ассистенту вопрос, чтобы начать диалог.'**
  String get assistantEmpty;

  /// No description provided for @assistantStarterEvents.
  ///
  /// In ru, this message translates to:
  /// **'Что сегодня в кампусе?'**
  String get assistantStarterEvents;

  /// No description provided for @assistantStarterBookings.
  ///
  /// In ru, this message translates to:
  /// **'Покажи мои брони'**
  String get assistantStarterBookings;

  /// No description provided for @assistantStarterRoom.
  ///
  /// In ru, this message translates to:
  /// **'Найди свободную аудиторию'**
  String get assistantStarterRoom;

  /// No description provided for @assistantSend.
  ///
  /// In ru, this message translates to:
  /// **'Отправить сообщение'**
  String get assistantSend;

  /// No description provided for @assistantStop.
  ///
  /// In ru, this message translates to:
  /// **'Остановить ответ'**
  String get assistantStop;

  /// No description provided for @assistantResponseStopped.
  ///
  /// In ru, this message translates to:
  /// **'Ответ остановлен. Этот фрагмент виден только здесь.'**
  String get assistantResponseStopped;

  /// No description provided for @assistantEditAndRetry.
  ///
  /// In ru, this message translates to:
  /// **'Изменить и повторить'**
  String get assistantEditAndRetry;

  /// No description provided for @assistantSpeechPlay.
  ///
  /// In ru, this message translates to:
  /// **'Прочитать ответ вслух'**
  String get assistantSpeechPlay;

  /// No description provided for @assistantSpeechPause.
  ///
  /// In ru, this message translates to:
  /// **'Приостановить чтение'**
  String get assistantSpeechPause;

  /// No description provided for @assistantSpeechResume.
  ///
  /// In ru, this message translates to:
  /// **'Продолжить чтение'**
  String get assistantSpeechResume;

  /// No description provided for @assistantSpeechStop.
  ///
  /// In ru, this message translates to:
  /// **'Остановить чтение'**
  String get assistantSpeechStop;

  /// No description provided for @assistantSpeechUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Для этого языка нет доступного установленного голоса. Ответ можно прочитать на экране.'**
  String get assistantSpeechUnavailable;

  /// No description provided for @assistantSpeechTooLong.
  ///
  /// In ru, this message translates to:
  /// **'Этот ответ слишком длинный для чтения вслух.'**
  String get assistantSpeechTooLong;

  /// No description provided for @assistantSpeechFormula.
  ///
  /// In ru, this message translates to:
  /// **'Формула показана на экране.'**
  String get assistantSpeechFormula;

  /// No description provided for @assistantSpeechCode.
  ///
  /// In ru, this message translates to:
  /// **'Код показан на экране.'**
  String get assistantSpeechCode;

  /// No description provided for @assistantSpeechFraction.
  ///
  /// In ru, this message translates to:
  /// **'{numerator} делить на {denominator}'**
  String assistantSpeechFraction(String numerator, String denominator);

  /// No description provided for @assistantSpeechSquareRoot.
  ///
  /// In ru, this message translates to:
  /// **'квадратный корень из {radicand}'**
  String assistantSpeechSquareRoot(String radicand);

  /// No description provided for @assistantSpeechPlus.
  ///
  /// In ru, this message translates to:
  /// **'плюс'**
  String get assistantSpeechPlus;

  /// No description provided for @assistantSpeechMinus.
  ///
  /// In ru, this message translates to:
  /// **'минус'**
  String get assistantSpeechMinus;

  /// No description provided for @assistantSpeechEquals.
  ///
  /// In ru, this message translates to:
  /// **'равно'**
  String get assistantSpeechEquals;

  /// No description provided for @assistantSpeechDivide.
  ///
  /// In ru, this message translates to:
  /// **'делить на'**
  String get assistantSpeechDivide;

  /// No description provided for @assistantSpeechMultiply.
  ///
  /// In ru, this message translates to:
  /// **'умножить на'**
  String get assistantSpeechMultiply;

  /// No description provided for @assistantSpeechPower.
  ///
  /// In ru, this message translates to:
  /// **'в степени'**
  String get assistantSpeechPower;

  /// No description provided for @assistantExportAnswer.
  ///
  /// In ru, this message translates to:
  /// **'Экспорт ответа'**
  String get assistantExportAnswer;

  /// No description provided for @assistantExportScope.
  ///
  /// In ru, this message translates to:
  /// **'Только этот ответ или выбранная таблица. Адреса ссылок, вложения и карточки действий не включаются.'**
  String get assistantExportScope;

  /// No description provided for @assistantExportPdf.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить в PDF'**
  String get assistantExportPdf;

  /// No description provided for @assistantExportFormulaHint.
  ///
  /// In ru, this message translates to:
  /// **'Формулы сохраняются в виде читаемого исходного текста TeX.'**
  String get assistantExportFormulaHint;

  /// No description provided for @assistantExportMarkdown.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить в Markdown'**
  String get assistantExportMarkdown;

  /// No description provided for @assistantExportTable.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить таблицу {number} в CSV'**
  String assistantExportTable(int number);

  /// No description provided for @assistantExportFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось сохранить файл. Попробуйте ещё раз.'**
  String get assistantExportFailed;

  /// No description provided for @assistantExportTooLarge.
  ///
  /// In ru, this message translates to:
  /// **'Этот ответ слишком длинный для экспорта в файл.'**
  String get assistantExportTooLarge;

  /// No description provided for @assistantExportClose.
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get assistantExportClose;

  /// No description provided for @assistantExportRemovedLink.
  ///
  /// In ru, this message translates to:
  /// **'[ссылка скрыта]'**
  String get assistantExportRemovedLink;

  /// No description provided for @assistantBookmarks.
  ///
  /// In ru, this message translates to:
  /// **'Сохранённое'**
  String get assistantBookmarks;

  /// No description provided for @assistantBookmarksEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Нет сообщений в закладках'**
  String get assistantBookmarksEmpty;

  /// No description provided for @assistantBookmarkSave.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить в закладки'**
  String get assistantBookmarkSave;

  /// No description provided for @assistantBookmarkSavePrompt.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить запрос в закладки'**
  String get assistantBookmarkSavePrompt;

  /// No description provided for @assistantBookmarkSaveAnswer.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить ответ в закладки'**
  String get assistantBookmarkSaveAnswer;

  /// No description provided for @assistantBookmarkPrompt.
  ///
  /// In ru, this message translates to:
  /// **'Запрос'**
  String get assistantBookmarkPrompt;

  /// No description provided for @assistantBookmarkAnswer.
  ///
  /// In ru, this message translates to:
  /// **'Ответ ассистента'**
  String get assistantBookmarkAnswer;

  /// No description provided for @assistantBookmarkLabel.
  ///
  /// In ru, this message translates to:
  /// **'Название закладки (необязательно)'**
  String get assistantBookmarkLabel;

  /// No description provided for @assistantBookmarkRename.
  ///
  /// In ru, this message translates to:
  /// **'Переименовать закладку'**
  String get assistantBookmarkRename;

  /// No description provided for @assistantBookmarkRemove.
  ///
  /// In ru, this message translates to:
  /// **'Убрать закладку'**
  String get assistantBookmarkRemove;

  /// No description provided for @assistantBookmarkSaved.
  ///
  /// In ru, this message translates to:
  /// **'Сообщение сохранено'**
  String get assistantBookmarkSaved;

  /// No description provided for @assistantBookmarksEarlier.
  ///
  /// In ru, this message translates to:
  /// **'Более ранние закладки'**
  String get assistantBookmarksEarlier;

  /// No description provided for @assistantBranch.
  ///
  /// In ru, this message translates to:
  /// **'Создать ветку отсюда'**
  String get assistantBranch;

  /// No description provided for @assistantBranchHelp.
  ///
  /// In ru, this message translates to:
  /// **'В новый личный чат попадёт доступный текст до этого сообщения, без фото и действий. Ассистент не получит нового запроса.'**
  String get assistantBranchHelp;

  /// No description provided for @assistantBranchTitle.
  ///
  /// In ru, this message translates to:
  /// **'Название нового чата (необязательно)'**
  String get assistantBranchTitle;

  /// No description provided for @assistantBranchCreate.
  ///
  /// In ru, this message translates to:
  /// **'Создать ветку'**
  String get assistantBranchCreate;

  /// No description provided for @assistantSavedPhotos.
  ///
  /// In ru, this message translates to:
  /// **'Фото в этом диалоге'**
  String get assistantSavedPhotos;

  /// No description provided for @assistantAttachmentsEmpty.
  ///
  /// In ru, this message translates to:
  /// **'В этом диалоге нет сохранённых фото.'**
  String get assistantAttachmentsEmpty;

  /// No description provided for @assistantAttachmentReuse.
  ///
  /// In ru, this message translates to:
  /// **'Прикрепить к черновику'**
  String get assistantAttachmentReuse;

  /// No description provided for @assistantAttachmentUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Сохранённое фото больше недоступно. Удалите его и попробуйте снова.'**
  String get assistantAttachmentUnavailable;

  /// No description provided for @assistantBookmarkLatest.
  ///
  /// In ru, this message translates to:
  /// **'К последним сообщениям'**
  String get assistantBookmarkLatest;

  /// No description provided for @assistantBookmarkUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Это сохранённое сообщение больше недоступно.'**
  String get assistantBookmarkUnavailable;

  /// No description provided for @assistantEarlier.
  ///
  /// In ru, this message translates to:
  /// **'Ранние сообщения'**
  String get assistantEarlier;

  /// No description provided for @assistantClear.
  ///
  /// In ru, this message translates to:
  /// **'Очистить историю'**
  String get assistantClear;

  /// No description provided for @assistantClearPrompt.
  ///
  /// In ru, this message translates to:
  /// **'Безвозвратно удалить этот диалог на всех ваших устройствах?'**
  String get assistantClearPrompt;

  /// No description provided for @assistantYou.
  ///
  /// In ru, this message translates to:
  /// **'Вы'**
  String get assistantYou;

  /// No description provided for @assistantResponding.
  ///
  /// In ru, this message translates to:
  /// **'Ассистент отвечает'**
  String get assistantResponding;

  /// No description provided for @assistantUnavailable.
  ///
  /// In ru, this message translates to:
  /// **'Ассистент временно недоступен. Попробуйте позже.'**
  String get assistantUnavailable;

  /// No description provided for @assistantQuota.
  ///
  /// In ru, this message translates to:
  /// **'Квота ИИ исчерпана. Попробуйте снова после её обновления.'**
  String get assistantQuota;

  /// No description provided for @assistantConsentRequired.
  ///
  /// In ru, this message translates to:
  /// **'Чтобы пользоваться ассистентом, разрешите передачу запросов поставщику ИИ.'**
  String get assistantConsentRequired;

  /// No description provided for @assistantReviewConsent.
  ///
  /// In ru, this message translates to:
  /// **'Условия согласия'**
  String get assistantReviewConsent;

  /// No description provided for @assistantProviderConsent.
  ///
  /// In ru, this message translates to:
  /// **'Передача данных поставщику ИИ'**
  String get assistantProviderConsent;

  /// No description provided for @assistantConsentConfirm.
  ///
  /// In ru, this message translates to:
  /// **'Разрешить передачу поставщику ИИ'**
  String get assistantConsentConfirm;

  /// No description provided for @assistantBusy.
  ///
  /// In ru, this message translates to:
  /// **'Ассистент уже отвечает. Попробуйте чуть позже.'**
  String get assistantBusy;

  /// No description provided for @assistantCleared.
  ///
  /// In ru, this message translates to:
  /// **'История была очищена на другом устройстве.'**
  String get assistantCleared;

  /// No description provided for @assistantCrossBorderConfirm.
  ///
  /// In ru, this message translates to:
  /// **'Разрешить трансграничную передачу данных'**
  String get assistantCrossBorderConfirm;

  /// No description provided for @assistantConversations.
  ///
  /// In ru, this message translates to:
  /// **'Диалоги ассистента'**
  String get assistantConversations;

  /// No description provided for @assistantConversationNew.
  ///
  /// In ru, this message translates to:
  /// **'Новый чат'**
  String get assistantConversationNew;

  /// No description provided for @assistantConversationSearch.
  ///
  /// In ru, this message translates to:
  /// **'Поиск по диалогам'**
  String get assistantConversationSearch;

  /// No description provided for @assistantConversationEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Диалоги не найдены'**
  String get assistantConversationEmpty;

  /// No description provided for @assistantConversationDefault.
  ///
  /// In ru, this message translates to:
  /// **'Основной диалог'**
  String get assistantConversationDefault;

  /// No description provided for @assistantConversationUntitled.
  ///
  /// In ru, this message translates to:
  /// **'Диалог без названия'**
  String get assistantConversationUntitled;

  /// No description provided for @assistantConversationRename.
  ///
  /// In ru, this message translates to:
  /// **'Переименовать диалог'**
  String get assistantConversationRename;

  /// No description provided for @assistantConversationDelete.
  ///
  /// In ru, this message translates to:
  /// **'Удалить диалог'**
  String get assistantConversationDelete;

  /// No description provided for @assistantConversationDeleteConfirm.
  ///
  /// In ru, this message translates to:
  /// **'Удалить этот диалог и его сообщения? Отменить действие нельзя.'**
  String get assistantConversationDeleteConfirm;

  /// No description provided for @assistantConversationName.
  ///
  /// In ru, this message translates to:
  /// **'Название диалога'**
  String get assistantConversationName;

  /// No description provided for @assistantConversationSave.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить название'**
  String get assistantConversationSave;

  /// No description provided for @assistantConversationMore.
  ///
  /// In ru, this message translates to:
  /// **'Показать ещё диалоги'**
  String get assistantConversationMore;

  /// No description provided for @assistantConversationDiscardTitle.
  ///
  /// In ru, this message translates to:
  /// **'Удалить черновик?'**
  String get assistantConversationDiscardTitle;

  /// No description provided for @assistantConversationDiscardPrompt.
  ///
  /// In ru, this message translates to:
  /// **'Неотправленный текст и вложения в этом диалоге будут удалены.'**
  String get assistantConversationDiscardPrompt;

  /// No description provided for @assistantConversationDiscard.
  ///
  /// In ru, this message translates to:
  /// **'Удалить черновик'**
  String get assistantConversationDiscard;

  /// No description provided for @assistantTemporaryTitle.
  ///
  /// In ru, this message translates to:
  /// **'Временный чат'**
  String get assistantTemporaryTitle;

  /// No description provided for @assistantTemporaryEnd.
  ///
  /// In ru, this message translates to:
  /// **'Завершить временный чат'**
  String get assistantTemporaryEnd;

  /// No description provided for @assistantTemporaryRetryWarning.
  ///
  /// In ru, this message translates to:
  /// **'При повторной отправке квота может списаться ещё раз. Это будет новый запрос.'**
  String get assistantTemporaryRetryWarning;

  /// No description provided for @assistantTemporaryNotice.
  ///
  /// In ru, this message translates to:
  /// **'Только текст, без поиска и действий в Кампусе и без вложений. Диалог не добавляется в историю и очищается при выходе с экрана или сворачивании приложения. Провайдер ИИ обрабатывает текст и может хранить его по своим правилам. Кампус хранит данные об использовании и краткосрочные данные о повторах запросов.'**
  String get assistantTemporaryNotice;

  /// No description provided for @assistantReadCall.
  ///
  /// In ru, this message translates to:
  /// **'Функция чтения: {name}'**
  String assistantReadCall(String name);

  /// No description provided for @assistantListing.
  ///
  /// In ru, this message translates to:
  /// **'Открыть объявление'**
  String get assistantListing;

  /// Heading for the original text in a listing edit preview
  ///
  /// In ru, this message translates to:
  /// **'Было'**
  String get assistantListingEditBefore;

  /// Heading for the proposed replacement text in a listing edit preview
  ///
  /// In ru, this message translates to:
  /// **'Станет'**
  String get assistantListingEditAfter;

  /// Title field in a listing edit preview
  ///
  /// In ru, this message translates to:
  /// **'Название'**
  String get assistantListingEditTitle;

  /// Description field in a listing edit preview
  ///
  /// In ru, this message translates to:
  /// **'Описание'**
  String get assistantListingEditDescription;

  /// Button to apply the exact listing edit preview
  ///
  /// In ru, this message translates to:
  /// **'Применить изменения'**
  String get assistantListingEditApply;

  /// No description provided for @assistantActionConfirm.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить'**
  String get assistantActionConfirm;

  /// No description provided for @assistantPublishListing.
  ///
  /// In ru, this message translates to:
  /// **'Опубликовать'**
  String get assistantPublishListing;

  /// No description provided for @assistantOpenListing.
  ///
  /// In ru, this message translates to:
  /// **'Открыть объявление'**
  String get assistantOpenListing;

  /// No description provided for @assistantMeetingGroupSize.
  ///
  /// In ru, this message translates to:
  /// **'Размер группы: {size}'**
  String assistantMeetingGroupSize(int size);

  /// No description provided for @assistantMeetingEnds.
  ///
  /// In ru, this message translates to:
  /// **'Окончание: {end} ({zone})'**
  String assistantMeetingEnds(String end, String zone);

  /// No description provided for @assistantMeetingInvitation.
  ///
  /// In ru, this message translates to:
  /// **'Приглашение на встречу'**
  String get assistantMeetingInvitation;

  /// No description provided for @assistantMeetingInvitationDraft.
  ///
  /// In ru, this message translates to:
  /// **'Черновик приглашения'**
  String get assistantMeetingInvitationDraft;

  /// No description provided for @assistantMeetingInvitationCopy.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать приглашение'**
  String get assistantMeetingInvitationCopy;

  /// No description provided for @assistantMeetingInvitationCopied.
  ///
  /// In ru, this message translates to:
  /// **'Приглашение скопировано'**
  String get assistantMeetingInvitationCopied;

  /// No description provided for @assistantMeetingInvitationCopyFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось скопировать приглашение'**
  String get assistantMeetingInvitationCopyFailed;

  /// No description provided for @assistantMeetingInvitationText.
  ///
  /// In ru, this message translates to:
  /// **'Приглашаю на встречу: {room}.\nС {start} до {end}.\nРасписание комнаты для участников Кампуса: {url}'**
  String assistantMeetingInvitationText(
    String room,
    String start,
    String end,
    String url,
  );

  /// No description provided for @assistantActionEdit.
  ///
  /// In ru, this message translates to:
  /// **'Изменить'**
  String get assistantActionEdit;

  /// No description provided for @assistantActionSendDraft.
  ///
  /// In ru, this message translates to:
  /// **'Отправить черновик'**
  String get assistantActionSendDraft;

  /// No description provided for @assistantActionOpenChat.
  ///
  /// In ru, this message translates to:
  /// **'Открыть чат'**
  String get assistantActionOpenChat;

  /// No description provided for @assistantActionOpenScreen.
  ///
  /// In ru, this message translates to:
  /// **'Открыть в Кампусе'**
  String get assistantActionOpenScreen;

  /// No description provided for @assistantActionConfirmed.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждено'**
  String get assistantActionConfirmed;

  /// No description provided for @assistantActionExecuted.
  ///
  /// In ru, this message translates to:
  /// **'Выполнено'**
  String get assistantActionExecuted;

  /// No description provided for @assistantActionFailed.
  ///
  /// In ru, this message translates to:
  /// **'Действие не выполнено'**
  String get assistantActionFailed;

  /// No description provided for @assistantActionRejected.
  ///
  /// In ru, this message translates to:
  /// **'Отменено'**
  String get assistantActionRejected;

  /// No description provided for @assistantActionExpired.
  ///
  /// In ru, this message translates to:
  /// **'Срок предложения истёк'**
  String get assistantActionExpired;

  /// No description provided for @assistantActionJoinQueue.
  ///
  /// In ru, this message translates to:
  /// **'Встать в очередь, если нет мест'**
  String get assistantActionJoinQueue;

  /// No description provided for @assistantActionSkipQueue.
  ///
  /// In ru, this message translates to:
  /// **'Не вставать в очередь, если нет мест'**
  String get assistantActionSkipQueue;

  /// No description provided for @assistantActionUnits.
  ///
  /// In ru, this message translates to:
  /// **'Единиц: {units}'**
  String assistantActionUnits(int units);

  /// No description provided for @assistantActionStart.
  ///
  /// In ru, this message translates to:
  /// **'Начало: {time} ({zone})'**
  String assistantActionStart(String time, String zone);

  /// No description provided for @assistantActionInteraction.
  ///
  /// In ru, this message translates to:
  /// **'Участие: {id}'**
  String assistantActionInteraction(String id);

  /// No description provided for @assistantActionChange.
  ///
  /// In ru, this message translates to:
  /// **'Измени предложение «{action}» для {target}. Что изменить: '**
  String assistantActionChange(String action, String target);

  /// No description provided for @assistantActionChoice.
  ///
  /// In ru, this message translates to:
  /// **'Выбираю {target}. Продолжи с этим объявлением.'**
  String assistantActionChoice(String target);

  /// bookingResources
  ///
  /// In ru, this message translates to:
  /// **'Ресурсы кампуса'**
  String get bookingResources;

  /// bookingMine
  ///
  /// In ru, this message translates to:
  /// **'Мои брони ресурсов'**
  String get bookingMine;

  /// bookingNoResources
  ///
  /// In ru, this message translates to:
  /// **'В ваших областях пока нет доступных ресурсов.'**
  String get bookingNoResources;

  /// bookingNoSlots
  ///
  /// In ru, this message translates to:
  /// **'В этот день нет слотов.'**
  String get bookingNoSlots;

  /// bookingNoBookings
  ///
  /// In ru, this message translates to:
  /// **'У вас пока нет броней ресурсов.'**
  String get bookingNoBookings;

  /// bookingBook
  ///
  /// In ru, this message translates to:
  /// **'Забронировать слоты'**
  String get bookingBook;

  /// bookingAvailable
  ///
  /// In ru, this message translates to:
  /// **'Свободно'**
  String get bookingAvailable;

  /// bookingUnavailable
  ///
  /// In ru, this message translates to:
  /// **'Недоступно'**
  String get bookingUnavailable;

  /// bookingReservedByYou
  ///
  /// In ru, this message translates to:
  /// **'Забронировано вами'**
  String get bookingReservedByYou;

  /// bookingPreviousDay
  ///
  /// In ru, this message translates to:
  /// **'Предыдущий день'**
  String get bookingPreviousDay;

  /// bookingNextDay
  ///
  /// In ru, this message translates to:
  /// **'Следующий день'**
  String get bookingNextDay;

  /// bookingRefresh
  ///
  /// In ru, this message translates to:
  /// **'Обновить слоты'**
  String get bookingRefresh;

  /// bookingOneFewer
  ///
  /// In ru, this message translates to:
  /// **'На один слот меньше'**
  String get bookingOneFewer;

  /// bookingOneMore
  ///
  /// In ru, this message translates to:
  /// **'На один слот больше'**
  String get bookingOneMore;

  /// bookingBack
  ///
  /// In ru, this message translates to:
  /// **'Назад'**
  String get bookingBack;

  /// bookingConfirm
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить бронь'**
  String get bookingConfirm;

  /// bookingJoinQueue
  ///
  /// In ru, this message translates to:
  /// **'Встать в очередь'**
  String get bookingJoinQueue;

  /// bookingLeaveQueue
  ///
  /// In ru, this message translates to:
  /// **'Выйти из очереди'**
  String get bookingLeaveQueue;

  /// bookingDecline
  ///
  /// In ru, this message translates to:
  /// **'Отклонить предложение'**
  String get bookingDecline;

  /// bookingAccept
  ///
  /// In ru, this message translates to:
  /// **'Принять предложение'**
  String get bookingAccept;

  /// bookingCancel
  ///
  /// In ru, this message translates to:
  /// **'Отменить бронь'**
  String get bookingCancel;

  /// bookingCancelled
  ///
  /// In ru, this message translates to:
  /// **'Отменена'**
  String get bookingCancelled;

  /// bookingCancelConfirm
  ///
  /// In ru, this message translates to:
  /// **'Отменить бронь и освободить все её слоты?'**
  String get bookingCancelConfirm;

  /// bookingBusy
  ///
  /// In ru, this message translates to:
  /// **'Один из слотов уже недоступен. Выберите другой слот или встаньте на него в очередь.'**
  String get bookingBusy;

  /// bookingLimit
  ///
  /// In ru, this message translates to:
  /// **'Бронь превышает дневной лимит или лимит слотов подряд.'**
  String get bookingLimit;

  /// bookingInvalid
  ///
  /// In ru, this message translates to:
  /// **'Выберите свободные будущие слоты по сетке.'**
  String get bookingInvalid;

  /// bookingQueueFree
  ///
  /// In ru, this message translates to:
  /// **'Слот освободился. Его можно забронировать.'**
  String get bookingQueueFree;

  /// bookingAlreadyStarted
  ///
  /// In ru, this message translates to:
  /// **'Эта бронь уже началась.'**
  String get bookingAlreadyStarted;

  /// bookingOfferUnavailable
  ///
  /// In ru, this message translates to:
  /// **'Это предложение из очереди уже недоступно.'**
  String get bookingOfferUnavailable;

  /// bookingOfferNotification
  ///
  /// In ru, this message translates to:
  /// **'Предложения из очереди на ресурс'**
  String get bookingOfferNotification;

  /// bookingReminderNotification
  ///
  /// In ru, this message translates to:
  /// **'Напоминания о брони ресурсов'**
  String get bookingReminderNotification;

  /// bookingOpenResource
  ///
  /// In ru, this message translates to:
  /// **'Открыть ресурс'**
  String get bookingOpenResource;

  /// bookingTimeRange
  ///
  /// In ru, this message translates to:
  /// **'{start} – {end}'**
  String bookingTimeRange(String start, String end);

  /// bookingQueuePosition
  ///
  /// In ru, this message translates to:
  /// **'Место в очереди: {position}'**
  String bookingQueuePosition(int position);

  /// bookingOfferUntil
  ///
  /// In ru, this message translates to:
  /// **'Предложено вам до {time}'**
  String bookingOfferUntil(String time);

  /// bookingSlotCount
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} слот} few{{count} слота} many{{count} слотов} other{{count} слота}}'**
  String bookingSlotCount(int count);

  /// listingPanePrompt
  ///
  /// In ru, this message translates to:
  /// **'Выберите объявление, чтобы посмотреть подробности'**
  String get listingPanePrompt;

  /// chatPanePrompt
  ///
  /// In ru, this message translates to:
  /// **'Выберите чат, чтобы посмотреть сообщения'**
  String get chatPanePrompt;

  /// keyboardHelpTitle
  ///
  /// In ru, this message translates to:
  /// **'Горячие клавиши'**
  String get keyboardHelpTitle;

  /// keyboardMove
  ///
  /// In ru, this message translates to:
  /// **'Перевести фокус вперёд или назад'**
  String get keyboardMove;

  /// keyboardActivate
  ///
  /// In ru, this message translates to:
  /// **'Активировать элемент в фокусе'**
  String get keyboardActivate;

  /// keyboardActivateKeys
  ///
  /// In ru, this message translates to:
  /// **'Enter или пробел'**
  String get keyboardActivateKeys;

  /// keyboardDismiss
  ///
  /// In ru, this message translates to:
  /// **'Закрыть диалог или панель'**
  String get keyboardDismiss;

  /// keyboardSearch
  ///
  /// In ru, this message translates to:
  /// **'Поиск в ленте, каталоге или чатах'**
  String get keyboardSearch;

  /// keyboardCreateKeys
  ///
  /// In ru, this message translates to:
  /// **'Ctrl+Alt+N'**
  String get keyboardCreateKeys;

  /// No description provided for @listingKindLostAndFound.
  ///
  /// In ru, this message translates to:
  /// **'Бюро находок'**
  String get listingKindLostAndFound;

  /// No description provided for @lostFoundLost.
  ///
  /// In ru, this message translates to:
  /// **'Я потерял'**
  String get lostFoundLost;

  /// No description provided for @lostFoundFound.
  ///
  /// In ru, this message translates to:
  /// **'Я нашёл'**
  String get lostFoundFound;

  /// No description provided for @lostFoundItem.
  ///
  /// In ru, this message translates to:
  /// **'Вещь'**
  String get lostFoundItem;

  /// No description provided for @lostFoundDocument.
  ///
  /// In ru, this message translates to:
  /// **'Документ'**
  String get lostFoundDocument;

  /// No description provided for @lostFoundDocumentType.
  ///
  /// In ru, this message translates to:
  /// **'Вид документа'**
  String get lostFoundDocumentType;

  /// No description provided for @lostFoundStudentId.
  ///
  /// In ru, this message translates to:
  /// **'Студенческий билет'**
  String get lostFoundStudentId;

  /// No description provided for @lostFoundPass.
  ///
  /// In ru, this message translates to:
  /// **'Пропуск'**
  String get lostFoundPass;

  /// No description provided for @lostFoundPassport.
  ///
  /// In ru, this message translates to:
  /// **'Паспорт'**
  String get lostFoundPassport;

  /// No description provided for @lostFoundOtherDocument.
  ///
  /// In ru, this message translates to:
  /// **'Другой документ'**
  String get lostFoundOtherDocument;

  /// No description provided for @lostFoundPlace.
  ///
  /// In ru, this message translates to:
  /// **'Место'**
  String get lostFoundPlace;

  /// No description provided for @lostFoundDate.
  ///
  /// In ru, this message translates to:
  /// **'Дата потери или находки'**
  String get lostFoundDate;

  /// No description provided for @lostFoundPhotosForbidden.
  ///
  /// In ru, this message translates to:
  /// **'В объявлении о документе видны его вид и место. Фотографии запрещены.'**
  String get lostFoundPhotosForbidden;

  /// No description provided for @lostFoundClaim.
  ///
  /// In ru, this message translates to:
  /// **'Это моё'**
  String get lostFoundClaim;

  /// No description provided for @lostFoundReport.
  ///
  /// In ru, this message translates to:
  /// **'Я нашёл'**
  String get lostFoundReport;

  /// No description provided for @lostFoundClaimDescription.
  ///
  /// In ru, this message translates to:
  /// **'Опишите, что вы потеряли'**
  String get lostFoundClaimDescription;

  /// No description provided for @lostFoundClaimPrivacy.
  ///
  /// In ru, this message translates to:
  /// **'Описание увидите только вы и автор объявления.'**
  String get lostFoundClaimPrivacy;

  /// No description provided for @lostFoundResponses.
  ///
  /// In ru, this message translates to:
  /// **'Отклики'**
  String get lostFoundResponses;

  /// No description provided for @lostFoundNoResponses.
  ///
  /// In ru, this message translates to:
  /// **'Откликов пока нет'**
  String get lostFoundNoResponses;

  /// No description provided for @lostFoundSelectOwner.
  ///
  /// In ru, this message translates to:
  /// **'Выбрать владельца'**
  String get lostFoundSelectOwner;

  /// No description provided for @lostFoundAcceptFinder.
  ///
  /// In ru, this message translates to:
  /// **'Принять отклик'**
  String get lostFoundAcceptFinder;

  /// No description provided for @lostFoundSelected.
  ///
  /// In ru, this message translates to:
  /// **'Отклик выбран'**
  String get lostFoundSelected;

  /// No description provided for @lostFoundReserve.
  ///
  /// In ru, this message translates to:
  /// **'В резерве'**
  String get lostFoundReserve;

  /// No description provided for @lostFoundReject.
  ///
  /// In ru, this message translates to:
  /// **'Отклонить'**
  String get lostFoundReject;

  /// No description provided for @lostFoundConflict.
  ///
  /// In ru, this message translates to:
  /// **'Объявление или отклик изменились. Обновите и попробуйте ещё раз.'**
  String get lostFoundConflict;

  /// Title of the time bank.
  ///
  /// In ru, this message translates to:
  /// **'Тайм-банк'**
  String get pointsTitle;

  /// Label for the free or paid service terms.
  ///
  /// In ru, this message translates to:
  /// **'Условия участия'**
  String get pointsMode;

  /// Label for free service terms.
  ///
  /// In ru, this message translates to:
  /// **'Бесплатно'**
  String get pointsModeFree;

  /// Label for service terms paid in points.
  ///
  /// In ru, this message translates to:
  /// **'За баллы'**
  String get pointsModePaid;

  /// Label for the duration of a paid service.
  ///
  /// In ru, this message translates to:
  /// **'Длительность в минутах'**
  String get pointsDuration;

  /// Explains the rate and duration increment.
  ///
  /// In ru, this message translates to:
  /// **'1 балл за час, шаг 30 минут'**
  String get pointsDurationHint;

  /// Validation error for a paid service duration.
  ///
  /// In ru, this message translates to:
  /// **'Введите положительную длительность, кратную 30 минутам.'**
  String get pointsDurationInvalid;

  /// Point cost shown in the listing and preview.
  ///
  /// In ru, this message translates to:
  /// **'За баллы · {amount} б.'**
  String pointsTerms(String amount);

  /// Available point balance after reserves.
  ///
  /// In ru, this message translates to:
  /// **'Доступно · {amount} б.'**
  String pointsAvailable(String amount);

  /// Total balance and reserved points.
  ///
  /// In ru, this message translates to:
  /// **'Баланс {balance} · В резерве {reserved}'**
  String pointsBalanceSummary(String balance, String reserved);

  /// Explains the point reserve before accepting.
  ///
  /// In ru, this message translates to:
  /// **'При принятии будут зарезервированы баллы: {amount}.'**
  String pointsSelectionReserve(String amount);

  /// Explains the payment the recipient will earn.
  ///
  /// In ru, this message translates to:
  /// **'После завершения вы получите баллы: {amount}.'**
  String pointsSelectionEarn(String amount);

  /// Shown when a reservation would exceed the account limit.
  ///
  /// In ru, this message translates to:
  /// **'Для резерва недостаточно доступных баллов.'**
  String get pointsInsufficient;

  /// Title of the private point journal.
  ///
  /// In ru, this message translates to:
  /// **'Журнал баллов'**
  String get pointsJournal;

  /// Empty state for the point journal.
  ///
  /// In ru, this message translates to:
  /// **'Операций с баллами пока нет.'**
  String get pointsJournalEmpty;

  /// Loads another page of journal entries.
  ///
  /// In ru, this message translates to:
  /// **'Загрузить ещё операции'**
  String get pointsLoadMore;

  /// Journal entry for the starting balance.
  ///
  /// In ru, this message translates to:
  /// **'Стартовый баланс'**
  String get pointsEntryStart;

  /// Journal entry for a new reserve.
  ///
  /// In ru, this message translates to:
  /// **'Баллы зарезервированы'**
  String get pointsEntryReserve;

  /// Journal entry for a released reserve.
  ///
  /// In ru, this message translates to:
  /// **'Резерв снят'**
  String get pointsEntryRelease;

  /// Journal entry for points received.
  ///
  /// In ru, this message translates to:
  /// **'Баллы получены'**
  String get pointsEntryReceived;

  /// Journal entry for points paid to the other party.
  ///
  /// In ru, this message translates to:
  /// **'Баллы переведены'**
  String get pointsEntrySent;

  /// Journal entry clearing the balance on account deletion.
  ///
  /// In ru, this message translates to:
  /// **'Баланс списан при удалении'**
  String get pointsEntryDelete;

  /// Fallback title for an unknown journal entry.
  ///
  /// In ru, this message translates to:
  /// **'Операция с баллами'**
  String get pointsEntryOther;

  /// Заголовок настроек подписки на календарь.
  ///
  /// In ru, this message translates to:
  /// **'Подписка на календарь'**
  String get calendarSubscriptionTitle;

  /// Инструкция по подписке на календарь и сведения о доступе по ссылке.
  ///
  /// In ru, this message translates to:
  /// **'Добавьте ссылку в свой календарь, чтобы получать изменения расписания и отмены. Любой, у кого есть ссылка, может увидеть ваше расписание. Перевыпуск отключает прежнюю ссылку.'**
  String get calendarSubscriptionHelp;

  /// Статус активной подписки на календарь.
  ///
  /// In ru, this message translates to:
  /// **'Подписка включена'**
  String get calendarSubscriptionActive;

  /// Статус отключённой подписки на календарь.
  ///
  /// In ru, this message translates to:
  /// **'Подписка отключена'**
  String get calendarSubscriptionDisabled;

  /// Подсказка, если ссылки на активную подписку нет на устройстве.
  ///
  /// In ru, this message translates to:
  /// **'Перевыпустите ссылку, чтобы она была доступна на этом устройстве.'**
  String get calendarLinkUnavailable;

  /// Кнопка создания ссылки на календарь.
  ///
  /// In ru, this message translates to:
  /// **'Создать ссылку'**
  String get calendarCreateLink;

  /// Кнопка перевыпуска ссылки на календарь.
  ///
  /// In ru, this message translates to:
  /// **'Перевыпустить ссылку'**
  String get calendarReplaceLink;

  /// Кнопка копирования ссылки на календарь.
  ///
  /// In ru, this message translates to:
  /// **'Копировать ссылку'**
  String get calendarCopyLink;

  /// Кнопка отключения календарной подписки.
  ///
  /// In ru, this message translates to:
  /// **'Отключить подписку'**
  String get calendarDisableLink;

  /// Подтверждение копирования ссылки на календарь.
  ///
  /// In ru, this message translates to:
  /// **'Ссылка на календарь скопирована'**
  String get calendarLinkCopied;

  /// Кнопка скачивания мероприятия или занятия в формате iCalendar.
  ///
  /// In ru, this message translates to:
  /// **'Добавить в календарь'**
  String get calendarAdd;

  /// No description provided for @resourceManagementTitle.
  ///
  /// In ru, this message translates to:
  /// **'Мои ресурсы'**
  String get resourceManagementTitle;

  /// No description provided for @resourceManagementForbidden.
  ///
  /// In ru, this message translates to:
  /// **'У вас нет областей для ведения ресурсов.'**
  String get resourceManagementForbidden;

  /// No description provided for @resourceManagementCreate.
  ///
  /// In ru, this message translates to:
  /// **'Создать ресурс'**
  String get resourceManagementCreate;

  /// No description provided for @resourceManagementEdit.
  ///
  /// In ru, this message translates to:
  /// **'Изменить ресурс'**
  String get resourceManagementEdit;

  /// No description provided for @resourceManagementArchived.
  ///
  /// In ru, this message translates to:
  /// **'В архиве'**
  String get resourceManagementArchived;

  /// No description provided for @resourceManagementArchive.
  ///
  /// In ru, this message translates to:
  /// **'Архивировать ресурс'**
  String get resourceManagementArchive;

  /// No description provided for @resourceManagementArchiveHint.
  ///
  /// In ru, this message translates to:
  /// **'Действующие брони сохранятся. Очередь будет закрыта.'**
  String get resourceManagementArchiveHint;

  /// No description provided for @resourceManagementSave.
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get resourceManagementSave;

  /// No description provided for @resourceManagementNameRu.
  ///
  /// In ru, this message translates to:
  /// **'Название на русском'**
  String get resourceManagementNameRu;

  /// No description provided for @resourceManagementNameEn.
  ///
  /// In ru, this message translates to:
  /// **'Название на английском'**
  String get resourceManagementNameEn;

  /// No description provided for @resourceManagementDescription.
  ///
  /// In ru, this message translates to:
  /// **'Описание'**
  String get resourceManagementDescription;

  /// No description provided for @resourceManagementMeetingCapacity.
  ///
  /// In ru, this message translates to:
  /// **'Подтверждённое число мест в переговорной'**
  String get resourceManagementMeetingCapacity;

  /// No description provided for @resourceManagementMeetingCapacityHint.
  ///
  /// In ru, this message translates to:
  /// **'Оставьте пустым для оборудования или непроверенной комнаты.'**
  String get resourceManagementMeetingCapacityHint;

  /// No description provided for @resourceManagementMeetingCapacityInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Введите целое положительное число мест.'**
  String get resourceManagementMeetingCapacityInvalid;

  /// No description provided for @resourceManagementArea.
  ///
  /// In ru, this message translates to:
  /// **'Область'**
  String get resourceManagementArea;

  /// No description provided for @resourceManagementStep.
  ///
  /// In ru, this message translates to:
  /// **'Длительность слота в минутах'**
  String get resourceManagementStep;

  /// No description provided for @resourceManagementConsecutive.
  ///
  /// In ru, this message translates to:
  /// **'Слотов подряд на человека'**
  String get resourceManagementConsecutive;

  /// No description provided for @resourceManagementDaily.
  ///
  /// In ru, this message translates to:
  /// **'Слотов в сутки на человека'**
  String get resourceManagementDaily;

  /// No description provided for @resourceManagementHours.
  ///
  /// In ru, this message translates to:
  /// **'Часы работы'**
  String get resourceManagementHours;

  /// No description provided for @resourceManagementAddHours.
  ///
  /// In ru, this message translates to:
  /// **'Добавить период работы'**
  String get resourceManagementAddHours;

  /// No description provided for @resourceManagementRemoveHours.
  ///
  /// In ru, this message translates to:
  /// **'Удалить период работы'**
  String get resourceManagementRemoveHours;

  /// No description provided for @resourceManagementDay.
  ///
  /// In ru, this message translates to:
  /// **'День недели'**
  String get resourceManagementDay;

  /// No description provided for @resourceManagementOpens.
  ///
  /// In ru, this message translates to:
  /// **'Открытие'**
  String get resourceManagementOpens;

  /// No description provided for @resourceManagementCloses.
  ///
  /// In ru, this message translates to:
  /// **'Закрытие'**
  String get resourceManagementCloses;

  /// No description provided for @resourceManagementTimeFormat.
  ///
  /// In ru, this message translates to:
  /// **'ЧЧ:ММ'**
  String get resourceManagementTimeFormat;

  /// No description provided for @resourceManagementTime.
  ///
  /// In ru, this message translates to:
  /// **'Введите время в формате ЧЧ:ММ. Конец дня — 24:00.'**
  String get resourceManagementTime;

  /// No description provided for @resourceManagementRequired.
  ///
  /// In ru, this message translates to:
  /// **'Обязательное поле'**
  String get resourceManagementRequired;

  /// No description provided for @resourceManagementInteger.
  ///
  /// In ru, this message translates to:
  /// **'Введите целое число'**
  String get resourceManagementInteger;

  /// No description provided for @resourceManagementRetryAfter.
  ///
  /// In ru, this message translates to:
  /// **'Текущие обязательства действуют до {date}. После этого попробуйте сохранить изменения снова.'**
  String resourceManagementRetryAfter(String date);

  /// No description provided for @resourceManagementPending.
  ///
  /// In ru, this message translates to:
  /// **'Изменение расписания или области запланировано на {date}.'**
  String resourceManagementPending(String date);

  /// Subject of a time-bank dispute.
  ///
  /// In ru, this message translates to:
  /// **'Сумма баллов'**
  String get disputePoints;

  /// Button to open a time-bank dispute.
  ///
  /// In ru, this message translates to:
  /// **'Оспорить сумму'**
  String get disputeOpenPoints;

  /// Moderator reduced the original transfer.
  ///
  /// In ru, this message translates to:
  /// **'Уменьшить перевод баллов'**
  String get disputeDecisionReducePoints;

  /// Moderator cancelled the original transfer.
  ///
  /// In ru, this message translates to:
  /// **'Отменить перевод баллов'**
  String get disputeDecisionCancelPoints;

  /// Points journal entry after a dispute decision.
  ///
  /// In ru, this message translates to:
  /// **'Корректировка по спору'**
  String get pointsEntryCompensation;

  /// Interaction history event for a capped transfer.
  ///
  /// In ru, this message translates to:
  /// **'Применён месячный лимит баллов'**
  String get timelinePointsMonthlyLimit;

  /// Actual and reserved points amounts after applying the monthly limit.
  ///
  /// In ru, this message translates to:
  /// **'Переведено {credited} из {reserved} баллов'**
  String timelinePointsCredited(String credited, String reserved);

  /// Actual and requested refunds after a dispute decision.
  ///
  /// In ru, this message translates to:
  /// **'Возвращено баллов: {refunded} из {requested}'**
  String disputePointsRefunded(String refunded, String requested);

  /// Reason the refund was smaller than the decision.
  ///
  /// In ru, this message translates to:
  /// **'Доступный баланс ограничил возврат.'**
  String get disputePointsBalanceFloor;

  /// Reason a refund was not applied.
  ///
  /// In ru, this message translates to:
  /// **'Возврат не выполнен, так как один из счетов закрыт.'**
  String get disputePointsAccountClosed;

  /// No description provided for @listingKindRide.
  ///
  /// In ru, this message translates to:
  /// **'Поездка'**
  String get listingKindRide;

  /// No description provided for @rideCreate.
  ///
  /// In ru, this message translates to:
  /// **'Опубликовать поездку'**
  String get rideCreate;

  /// No description provided for @rideEdit.
  ///
  /// In ru, this message translates to:
  /// **'Изменить поездку'**
  String get rideEdit;

  /// No description provided for @rideEditorReadOnly.
  ///
  /// In ru, this message translates to:
  /// **'Название, описание и аудитория не меняются. Участники получат уведомление, если изменятся условия поездки.'**
  String get rideEditorReadOnly;

  /// No description provided for @rideDepartureTime.
  ///
  /// In ru, this message translates to:
  /// **'Время отправления'**
  String get rideDepartureTime;

  /// No description provided for @rideDeparturePlace.
  ///
  /// In ru, this message translates to:
  /// **'Место отправления'**
  String get rideDeparturePlace;

  /// No description provided for @rideDestination.
  ///
  /// In ru, this message translates to:
  /// **'Место назначения'**
  String get rideDestination;

  /// No description provided for @rideDepartureValue.
  ///
  /// In ru, this message translates to:
  /// **'Отправление: {value}'**
  String rideDepartureValue(String value);

  /// No description provided for @rideDeparturePlaceValue.
  ///
  /// In ru, this message translates to:
  /// **'Место сбора: {value}'**
  String rideDeparturePlaceValue(String value);

  /// No description provided for @rideDestinationValue.
  ///
  /// In ru, this message translates to:
  /// **'Место назначения: {value}'**
  String rideDestinationValue(String value);

  /// No description provided for @rideTimeInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Время отправления должно быть в будущем.'**
  String get rideTimeInvalid;

  /// No description provided for @rideCostNotice.
  ///
  /// In ru, this message translates to:
  /// **'Стоимость сервис не делит.'**
  String get rideCostNotice;

  /// No description provided for @rideAttendanceTitle.
  ///
  /// In ru, this message translates to:
  /// **'Отметка на поездке'**
  String get rideAttendanceTitle;

  /// No description provided for @chatRideGroup.
  ///
  /// In ru, this message translates to:
  /// **'Чат поездки'**
  String get chatRideGroup;

  /// No description provided for @rideNoShowAction.
  ///
  /// In ru, this message translates to:
  /// **'Поездка не состоялась'**
  String get rideNoShowAction;

  /// No description provided for @rideNoShowResultAction.
  ///
  /// In ru, this message translates to:
  /// **'Итог поездки'**
  String get rideNoShowResultAction;

  /// Saved searches
  ///
  /// In ru, this message translates to:
  /// **'Сохранённые поиски'**
  String get savedSearchesTitle;

  /// Save search
  ///
  /// In ru, this message translates to:
  /// **'Сохранить поиск'**
  String get savedSearchSave;

  /// Search name
  ///
  /// In ru, this message translates to:
  /// **'Название поиска'**
  String get savedSearchName;

  /// Rename search
  ///
  /// In ru, this message translates to:
  /// **'Переименовать поиск'**
  String get savedSearchRename;

  /// Delete search
  ///
  /// In ru, this message translates to:
  /// **'Удалить поиск'**
  String get savedSearchDelete;

  /// Delete this saved search?
  ///
  /// In ru, this message translates to:
  /// **'Удалить этот сохранённый поиск?'**
  String get savedSearchDeleteConfirm;

  /// Save a search from the feed to find it here.
  ///
  /// In ru, this message translates to:
  /// **'Сохраните поиск в ленте, и он появится здесь.'**
  String get savedSearchEmpty;

  /// Search saved
  ///
  /// In ru, this message translates to:
  /// **'Поиск сохранён'**
  String get savedSearchSaved;

  /// Delete a saved search before adding another.
  ///
  /// In ru, this message translates to:
  /// **'Удалите сохранённый поиск, чтобы добавить новый.'**
  String get savedSearchLimit;

  /// New listings for saved searches
  ///
  /// In ru, this message translates to:
  /// **'Новые объявления по сохранённым поискам'**
  String get notificationTypeSavedSearch;

  /// Open search
  ///
  /// In ru, this message translates to:
  /// **'Открыть поиск'**
  String get savedSearchOpen;

  /// Option on the e-mail code and registration screens.
  ///
  /// In ru, this message translates to:
  /// **'Привязать Telegram для следующих входов'**
  String get telegramLinkAtSignIn;

  /// Account profile label for the Telegram link.
  ///
  /// In ru, this message translates to:
  /// **'Вход через Telegram'**
  String get telegramProfileTitle;

  /// State of the Telegram link in the profile.
  ///
  /// In ru, this message translates to:
  /// **'Аккаунт Telegram привязан'**
  String get telegramProfileLinked;

  /// Description of linking from the profile.
  ///
  /// In ru, this message translates to:
  /// **'В следующий раз можно войти через этот аккаунт Telegram'**
  String get telegramProfileUnlinked;

  /// Button to link Telegram to the current account.
  ///
  /// In ru, this message translates to:
  /// **'Привязать'**
  String get telegramLink;

  /// Button to remove a Telegram sign-in link.
  ///
  /// In ru, this message translates to:
  /// **'Отвязать'**
  String get telegramUnlink;

  /// Error when either account already has a different Telegram link.
  ///
  /// In ru, this message translates to:
  /// **'Этот аккаунт Telegram или Кампуса уже привязан. Можно войти только по коду из письма.'**
  String get telegramLinkConflict;

  /// Error when a fresh Telegram launch is needed.
  ///
  /// In ru, this message translates to:
  /// **'Чтобы привязать аккаунт, откройте Кампус заново из Telegram.'**
  String get telegramLaunchInvalid;

  /// Error when Telegram sign-in is disabled.
  ///
  /// In ru, this message translates to:
  /// **'Вход через Telegram недоступен. Используйте код из письма.'**
  String get telegramSignInUnavailable;

  /// No description provided for @foodReplacementLifetime.
  ///
  /// In ru, this message translates to:
  /// **'Новый срок актуальности еды (минуты)'**
  String get foodReplacementLifetime;

  /// No description provided for @foodLifetime.
  ///
  /// In ru, this message translates to:
  /// **'Срок актуальности еды (минуты)'**
  String get foodLifetime;

  /// No description provided for @foodLifetimeLimit.
  ///
  /// In ru, this message translates to:
  /// **'По умолчанию и максимум: {minutes} мин'**
  String foodLifetimeLimit(int minutes);

  /// No description provided for @foodLifetimeInvalid.
  ///
  /// In ru, this message translates to:
  /// **'Введите целое число от 1 до {minutes}.'**
  String foodLifetimeInvalid(int minutes);

  /// No description provided for @foodWarning.
  ///
  /// In ru, this message translates to:
  /// **'Я понимаю, что Кампус не проверяет качество еды, а алкоголь, табак и лекарства запрещены.'**
  String get foodWarning;

  /// No description provided for @foodWarningRequired.
  ///
  /// In ru, this message translates to:
  /// **'Подтвердите предупреждение о фудшеринге, чтобы опубликовать объявление.'**
  String get foodWarningRequired;

  /// No description provided for @foodTimeEnded.
  ///
  /// In ru, this message translates to:
  /// **'Срок актуальности еды истёк'**
  String get foodTimeEnded;

  /// No description provided for @foodTimeLeftMinutes.
  ///
  /// In ru, this message translates to:
  /// **'Еда доступна ещё {minutes} мин'**
  String foodTimeLeftMinutes(int minutes);

  /// No description provided for @foodTimeLeftHours.
  ///
  /// In ru, this message translates to:
  /// **'Еда доступна ещё {hours} ч {minutes} мин'**
  String foodTimeLeftHours(int hours, int minutes);

  /// Heading of the skill matches section in the feed.
  ///
  /// In ru, this message translates to:
  /// **'Подходящие пары'**
  String get skillMatchesTitle;

  /// Opens the full list of skill matches and titles that screen.
  ///
  /// In ru, this message translates to:
  /// **'Все пары'**
  String get skillMatchesAll;

  /// Empty state on the full list of skill matches.
  ///
  /// In ru, this message translates to:
  /// **'Пока нет подходящих пар'**
  String get skillMatchesEmpty;

  /// Dismisses a skill match for the current user.
  ///
  /// In ru, this message translates to:
  /// **'Не показывать'**
  String get skillMatchesHide;

  /// Близкий по смыслу тег
  ///
  /// In ru, this message translates to:
  /// **'{skill} ≈ {viewerSkill}'**
  String skillMatchesSimilar(String skill, String viewerSkill);

  /// Skills the suggested member can teach.
  ///
  /// In ru, this message translates to:
  /// **'Умеет: {skills}'**
  String skillMatchesCan(String skills);

  /// Skills the suggested member wants to learn.
  ///
  /// In ru, this message translates to:
  /// **'Хочет научиться: {skills}'**
  String skillMatchesWants(String skills);

  /// Heading of the badge section of a profile.
  ///
  /// In ru, this message translates to:
  /// **'Бейджи'**
  String get profileBadges;

  /// Label that expands progress toward badge awards.
  ///
  /// In ru, this message translates to:
  /// **'Прогресс по другим бейджам'**
  String get profileBadgeProgress;

  /// Number of completed activities toward a badge.
  ///
  /// In ru, this message translates to:
  /// **'{current} из {target}'**
  String profileBadgeCount(int current, int target);

  /// Reason why the Reliable badge is unavailable.
  ///
  /// In ru, this message translates to:
  /// **'Засчитанная неявка мешает получить бейдж.'**
  String get profileBadgeBlockedByNoShows;

  /// Label of the badge award notification type.
  ///
  /// In ru, this message translates to:
  /// **'Получение бейджа'**
  String get notificationTypeBadgeAwarded;

  /// Action to translate user-written text.
  ///
  /// In ru, this message translates to:
  /// **'Перевести'**
  String get translateText;

  /// Action to return to the original user-written text.
  ///
  /// In ru, this message translates to:
  /// **'Показать оригинал'**
  String get showOriginalText;

  /// Translation rejected because AI provider consent is missing.
  ///
  /// In ru, this message translates to:
  /// **'Для перевода нужно согласие на передачу запросов ИИ-провайдеру.'**
  String get translationConsentRequired;

  /// Translation rejected because the shared AI quota is exhausted.
  ///
  /// In ru, this message translates to:
  /// **'Квота ИИ исчерпана.'**
  String get translationQuotaExceeded;

  /// Translation rejected because the service or provider is unavailable.
  ///
  /// In ru, this message translates to:
  /// **'Перевод временно недоступен.'**
  String get translationUnavailable;

  /// clubCatalogTitle
  ///
  /// In ru, this message translates to:
  /// **'Клубы'**
  String get clubCatalogTitle;

  /// clubCatalogSearch
  ///
  /// In ru, this message translates to:
  /// **'Поиск по названию или описанию'**
  String get clubCatalogSearch;

  /// clubCatalogSort
  ///
  /// In ru, this message translates to:
  /// **'Сортировка'**
  String get clubCatalogSort;

  /// clubCatalogByActivity
  ///
  /// In ru, this message translates to:
  /// **'Последняя публикация'**
  String get clubCatalogByActivity;

  /// clubCatalogByName
  ///
  /// In ru, this message translates to:
  /// **'Название'**
  String get clubCatalogByName;

  /// clubCatalogEmpty
  ///
  /// In ru, this message translates to:
  /// **'Клубы не найдены.'**
  String get clubCatalogEmpty;

  /// clubCatalogLoadMore
  ///
  /// In ru, this message translates to:
  /// **'Загрузить ещё клубы'**
  String get clubCatalogLoadMore;

  /// Number of published posts on a club card.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} публикация} few{{count} публикации} many{{count} публикаций} other{{count} публикации}}'**
  String clubCatalogPostCount(int count);

  /// clubCatalogInactive
  ///
  /// In ru, this message translates to:
  /// **'Неактивен'**
  String get clubCatalogInactive;

  /// clubCatalogSimilar
  ///
  /// In ru, this message translates to:
  /// **'Клубы с похожими названиями'**
  String get clubCatalogSimilar;

  /// communitiesTitle
  ///
  /// In ru, this message translates to:
  /// **'Страницы сообществ'**
  String get communitiesTitle;

  /// communitiesEmpty
  ///
  /// In ru, this message translates to:
  /// **'Страниц пока нет'**
  String get communitiesEmpty;

  /// communityClub
  ///
  /// In ru, this message translates to:
  /// **'Клуб'**
  String get communityClub;

  /// communityDormitory
  ///
  /// In ru, this message translates to:
  /// **'Общежитие'**
  String get communityDormitory;

  /// communityFaculty
  ///
  /// In ru, this message translates to:
  /// **'Факультет'**
  String get communityFaculty;

  /// communityFrozen
  ///
  /// In ru, this message translates to:
  /// **'Заморожен'**
  String get communityFrozen;

  /// Subscribe to a page
  ///
  /// In ru, this message translates to:
  /// **'Подписаться'**
  String get pageSubscribe;

  /// Active subscription; pressing the button unsubscribes
  ///
  /// In ru, this message translates to:
  /// **'Вы подписаны'**
  String get pageSubscribed;

  /// Number of subscribers to a page
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} подписчик} few{{count} подписчика} many{{count} подписчиков} other{{count} подписчика}}'**
  String pageSubscriberCount(int count);

  /// Subscription timeline control or state: subscriptionFeedTitle.
  ///
  /// In ru, this message translates to:
  /// **'Лента подписок'**
  String get subscriptionFeedTitle;

  /// Subscription timeline control or state: subscriptionFeedEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Нет новых записей или объявлений'**
  String get subscriptionFeedEmpty;

  /// Subscription timeline control or state: subscriptionFeedReload.
  ///
  /// In ru, this message translates to:
  /// **'Обновить ленту'**
  String get subscriptionFeedReload;

  /// Subscription timeline control or state: subscriptionFeedMore.
  ///
  /// In ru, this message translates to:
  /// **'Показать ещё'**
  String get subscriptionFeedMore;

  /// Subscription timeline control or state: subscriptionFeedLoadFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить ленту'**
  String get subscriptionFeedLoadFailed;

  /// Subscription timeline control or state: subscriptionFeedOpenListing.
  ///
  /// In ru, this message translates to:
  /// **'Открыть объявление'**
  String get subscriptionFeedOpenListing;

  /// Subscription timeline control or state: subscriptionFeedOpenPage.
  ///
  /// In ru, this message translates to:
  /// **'Открыть страницу'**
  String get subscriptionFeedOpenPage;

  /// Subscription timeline control or state: subscriptionFeedWindow.
  ///
  /// In ru, this message translates to:
  /// **'Обновите ленту, чтобы начать просмотр заново.'**
  String get subscriptionFeedWindow;

  /// Title of the signed-in user's page subscription list
  ///
  /// In ru, this message translates to:
  /// **'Мои подписки'**
  String get pageSubscriptionsTitle;

  /// Empty state for the page subscription list
  ///
  /// In ru, this message translates to:
  /// **'У вас пока нет подписок на страницы.'**
  String get pageSubscriptionsEmpty;

  /// Navigate to the previous page of subscriptions
  ///
  /// In ru, this message translates to:
  /// **'Предыдущая страница'**
  String get pageSubscriptionsPrevious;

  /// Navigate to the next page of subscriptions
  ///
  /// In ru, this message translates to:
  /// **'Следующая страница'**
  String get pageSubscriptionsNext;

  /// Notification category for new posts from followed pages
  ///
  /// In ru, this message translates to:
  /// **'Новые публикации на страницах ваших подписок'**
  String get notificationTypePagePublication;

  /// Open the page from the publication notification
  ///
  /// In ru, this message translates to:
  /// **'Открыть страницу'**
  String get notificationOpenPage;

  /// communityCreateClub
  ///
  /// In ru, this message translates to:
  /// **'Создать клуб'**
  String get communityCreateClub;

  /// communityName
  ///
  /// In ru, this message translates to:
  /// **'Название'**
  String get communityName;

  /// communityDescription
  ///
  /// In ru, this message translates to:
  /// **'Описание'**
  String get communityDescription;

  /// communityCover
  ///
  /// In ru, this message translates to:
  /// **'Выбрать обложку'**
  String get communityCover;

  /// communityReplaceCover
  ///
  /// In ru, this message translates to:
  /// **'Заменить обложку'**
  String get communityReplaceCover;

  /// communityPosts
  ///
  /// In ru, this message translates to:
  /// **'Публикации'**
  String get communityPosts;

  /// Personal page: personalPageTitle
  ///
  /// In ru, this message translates to:
  /// **'Личная страница'**
  String get personalPageTitle;

  /// Personal page: pageCommentPolicy
  ///
  /// In ru, this message translates to:
  /// **'Кто может комментировать'**
  String get pageCommentPolicy;

  /// Load the next page of posts
  ///
  /// In ru, this message translates to:
  /// **'Показать ещё публикации'**
  String get pageMorePosts;

  /// Personal page: pageEveryone
  ///
  /// In ru, this message translates to:
  /// **'Все'**
  String get pageEveryone;

  /// Personal page: pageSubscribers
  ///
  /// In ru, this message translates to:
  /// **'Подписчики'**
  String get pageSubscribers;

  /// Personal page: pageNobody
  ///
  /// In ru, this message translates to:
  /// **'Никто'**
  String get pageNobody;

  /// Personal page: pageCloseComments
  ///
  /// In ru, this message translates to:
  /// **'Закрыть комментарии'**
  String get pageCloseComments;

  /// Personal page: pageOpenComments
  ///
  /// In ru, this message translates to:
  /// **'Открыть комментарии'**
  String get pageOpenComments;

  /// Personal page: pageUnavailable
  ///
  /// In ru, this message translates to:
  /// **'Страница недоступна.'**
  String get pageUnavailable;

  /// communityNoPosts
  ///
  /// In ru, this message translates to:
  /// **'Публикаций пока нет'**
  String get communityNoPosts;

  /// communityListings
  ///
  /// In ru, this message translates to:
  /// **'Объявления клуба'**
  String get communityListings;

  /// communityNoListings
  ///
  /// In ru, this message translates to:
  /// **'Нет активных объявлений клуба'**
  String get communityNoListings;

  /// communityNewPost
  ///
  /// In ru, this message translates to:
  /// **'Новая публикация'**
  String get communityNewPost;

  /// communityAddEditor
  ///
  /// In ru, this message translates to:
  /// **'Назначить соредактора'**
  String get communityAddEditor;

  /// communityRemoveEditor
  ///
  /// In ru, this message translates to:
  /// **'Снять соредактора'**
  String get communityRemoveEditor;

  /// communityOfferTransfer
  ///
  /// In ru, this message translates to:
  /// **'Предложить передачу клуба'**
  String get communityOfferTransfer;

  /// communityTransferPending
  ///
  /// In ru, this message translates to:
  /// **'Ожидается принятие передачи клуба'**
  String get communityTransferPending;

  /// communityUserId
  ///
  /// In ru, this message translates to:
  /// **'ID пользователя'**
  String get communityUserId;

  /// communityAccept
  ///
  /// In ru, this message translates to:
  /// **'Принять передачу'**
  String get communityAccept;

  /// communityCancel
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get communityCancel;

  /// communitySave
  ///
  /// In ru, this message translates to:
  /// **'Сохранить'**
  String get communitySave;

  /// communityEdit
  ///
  /// In ru, this message translates to:
  /// **'Изменить публикацию'**
  String get communityEdit;

  /// communityDelete
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get communityDelete;

  /// communityDeletePost
  ///
  /// In ru, this message translates to:
  /// **'Удалить публикацию?'**
  String get communityDeletePost;

  /// communityDeleteClub
  ///
  /// In ru, this message translates to:
  /// **'Удалить клуб'**
  String get communityDeleteClub;

  /// communityRetry
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get communityRetry;

  /// communityHidden
  ///
  /// In ru, this message translates to:
  /// **'Скрыто модерацией'**
  String get communityHidden;

  /// communityHide
  ///
  /// In ru, this message translates to:
  /// **'Временно скрыть'**
  String get communityHide;

  /// communityHideReason
  ///
  /// In ru, this message translates to:
  /// **'Причина скрытия'**
  String get communityHideReason;

  /// communityEdited
  ///
  /// In ru, this message translates to:
  /// **'Изменено'**
  String get communityEdited;

  /// communityPinned
  ///
  /// In ru, this message translates to:
  /// **'Закреплено'**
  String get communityPinned;

  /// communityClosed
  ///
  /// In ru, this message translates to:
  /// **'Комментарии закрыты'**
  String get communityClosed;

  /// communityPinUntil
  ///
  /// In ru, this message translates to:
  /// **'Закрепить до'**
  String get communityPinUntil;

  /// communityUnpin
  ///
  /// In ru, this message translates to:
  /// **'Снять закрепление'**
  String get communityUnpin;

  /// communityPostBody
  ///
  /// In ru, this message translates to:
  /// **'Текст публикации'**
  String get communityPostBody;

  /// communityClubTag
  ///
  /// In ru, this message translates to:
  /// **'Отметка клуба'**
  String get communityClubTag;

  /// communityNoClubTag
  ///
  /// In ru, this message translates to:
  /// **'Без отметки клуба'**
  String get communityNoClubTag;

  /// complaintTargetPublication
  ///
  /// In ru, this message translates to:
  /// **'Публикация сообщества'**
  String get complaintTargetPublication;

  /// Create a tagged club event.
  ///
  /// In ru, this message translates to:
  /// **'Опубликовать мероприятие клуба'**
  String get communityClubEvent;

  /// Empty editable club list.
  ///
  /// In ru, this message translates to:
  /// **'У вас нет клубов, где вы можете редактировать публикации.'**
  String get communityNoEditableClubs;

  /// telegramBotTitle
  ///
  /// In ru, this message translates to:
  /// **'Уведомления в Telegram'**
  String get telegramBotTitle;

  /// telegramBotConnected
  ///
  /// In ru, this message translates to:
  /// **'Подключены'**
  String get telegramBotConnected;

  /// telegramBotDisconnected
  ///
  /// In ru, this message translates to:
  /// **'Подключите бота, чтобы получать уведомления в Telegram.'**
  String get telegramBotDisconnected;

  /// telegramBotPaused
  ///
  /// In ru, this message translates to:
  /// **'Доставка приостановлена'**
  String get telegramBotPaused;

  /// telegramBotConsentRequired
  ///
  /// In ru, this message translates to:
  /// **'Разрешите трансграничную передачу данных, чтобы подключить бота.'**
  String get telegramBotConsentRequired;

  /// telegramBotConnect
  ///
  /// In ru, this message translates to:
  /// **'Подключить Telegram-бота'**
  String get telegramBotConnect;

  /// telegramBotDisconnect
  ///
  /// In ru, this message translates to:
  /// **'Отключить бота'**
  String get telegramBotDisconnect;

  /// telegramBotNewLink
  ///
  /// In ru, this message translates to:
  /// **'Получить новую ссылку'**
  String get telegramBotNewLink;

  /// telegramBotConsentSettings
  ///
  /// In ru, this message translates to:
  /// **'Настройки согласий'**
  String get telegramBotConsentSettings;

  /// telegramBotOpen
  ///
  /// In ru, this message translates to:
  /// **'Открыть в Telegram'**
  String get telegramBotOpen;

  /// telegramBotOpenFailed
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть Telegram. Попробуйте ещё раз.'**
  String get telegramBotOpenFailed;

  /// telegramBotRefresh
  ///
  /// In ru, this message translates to:
  /// **'Проверить подключение'**
  String get telegramBotRefresh;

  /// telegramBotCode
  ///
  /// In ru, this message translates to:
  /// **'Код от бота'**
  String get telegramBotCode;

  /// telegramBotConfirm
  ///
  /// In ru, this message translates to:
  /// **'Подтвердить подключение'**
  String get telegramBotConfirm;

  /// telegramBotInvalidCode
  ///
  /// In ru, this message translates to:
  /// **'Код подключения неверен или просрочен.'**
  String get telegramBotInvalidCode;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Форум'**
  String get forumTitle;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Поиск по обсуждениям'**
  String get forumSearch;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Нет доступных разделов'**
  String get forumEmptySections;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Темы не найдены'**
  String get forumEmptyTopics;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Пока нет ответов'**
  String get forumEmptyReplies;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Новая тема'**
  String get forumNewTopic;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Изменить тему'**
  String get forumEditTopic;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Заголовок темы'**
  String get forumTopicTitle;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Текст'**
  String get forumText;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Ответы'**
  String get forumReplies;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Ответить'**
  String get forumReply;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Изменить ответ'**
  String get forumEditReply;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Вопрос решён'**
  String get forumSolved;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Отметить как решённый'**
  String get forumSolve;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Снять отметку о решении'**
  String get forumUnsolve;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Закрыта'**
  String get forumClosed;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Закрыть тему'**
  String get forumClose;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Открыть тему'**
  String get forumReopen;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Скрыто модерацией'**
  String get forumHidden;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Закрепить тему'**
  String get forumPin;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Открепить тему'**
  String get forumUnpin;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Закрепить до конца дня'**
  String get forumPinUntil;

  /// No description provided for @forumPinUntilDate.
  ///
  /// In ru, this message translates to:
  /// **'Закреплено до {date}'**
  String forumPinUntilDate(String date);

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Пожаловаться'**
  String get forumReport;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Удалить эту запись?'**
  String get forumConfirmDelete;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Комментарий удалён'**
  String get forumDeletedReply;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Комментарий недоступен'**
  String get forumQuoteUnavailable;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Предыдущая страница'**
  String get forumPreviousPage;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Следующая страница'**
  String get forumNextPage;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Ответы на ваши темы форума'**
  String get forumTopicReplyNotification;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Ответы на ваши комментарии на форуме'**
  String get forumCommentReplyNotification;

  /// Forum interface text.
  ///
  /// In ru, this message translates to:
  /// **'Комментарий'**
  String get complaintTargetComment;

  /// campusReferenceTitle
  ///
  /// In ru, this message translates to:
  /// **'Справочник по кампусу'**
  String get campusReferenceTitle;

  /// campusReferenceQuestion
  ///
  /// In ru, this message translates to:
  /// **'Ваш вопрос'**
  String get campusReferenceQuestion;

  /// campusReferenceAsk
  ///
  /// In ru, this message translates to:
  /// **'Спросить'**
  String get campusReferenceAsk;

  /// campusReferenceTextResults
  ///
  /// In ru, this message translates to:
  /// **'Результаты полнотекстового поиска'**
  String get campusReferenceTextResults;

  /// campusReferenceNoAnswer
  ///
  /// In ru, this message translates to:
  /// **'В правилах и на форуме ответа нет.'**
  String get campusReferenceNoAnswer;

  /// campusReferenceAskForum
  ///
  /// In ru, this message translates to:
  /// **'Спросить на форуме'**
  String get campusReferenceAskForum;

  /// campusReferenceOfficial
  ///
  /// In ru, this message translates to:
  /// **'Официальный источник'**
  String get campusReferenceOfficial;

  /// campusReferenceCommunity
  ///
  /// In ru, this message translates to:
  /// **'Ответ сообщества'**
  String get campusReferenceCommunity;

  /// campusReferenceChooseSection
  ///
  /// In ru, this message translates to:
  /// **'Выберите раздел форума'**
  String get campusReferenceChooseSection;

  /// Version of the official document
  ///
  /// In ru, this message translates to:
  /// **'Версия {version}'**
  String campusReferenceVersion(int version);

  /// forumAcceptedReply
  ///
  /// In ru, this message translates to:
  /// **'Принятый ответ'**
  String get forumAcceptedReply;

  /// forumAcceptReply
  ///
  /// In ru, this message translates to:
  /// **'Принять ответ'**
  String get forumAcceptReply;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Еженедельный дайджест'**
  String get weeklyDigestTitle;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Дайджест в приложении'**
  String get weeklyDigestInApp;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Дайджест по почте'**
  String get weeklyDigestEmail;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Язык письма с дайджестом'**
  String get weeklyDigestEmailLanguage;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Ближайшие мероприятия'**
  String get weeklyDigestEvents;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Открытые совместные закупки'**
  String get weeklyDigestPurchases;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Популярные обсуждения общежития'**
  String get weeklyDigestTopics;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Нет записей'**
  String get weeklyDigestEmptySection;

  /// Weekly digest interface text.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось открыть дайджест'**
  String get weeklyDigestLoadFailed;

  /// No description provided for @weeklyDigestReplies.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} ответ} few{{count} ответа} many{{count} ответов} other{{count} ответа}}'**
  String weeklyDigestReplies(int count);

  /// Действие и заголовок окна краткого пересказа.
  ///
  /// In ru, this message translates to:
  /// **'Кратко о главном'**
  String get discussionSummary;

  /// Закрывает окно краткого пересказа.
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get discussionSummaryClose;

  /// Нет согласия на передачу запроса провайдеру.
  ///
  /// In ru, this message translates to:
  /// **'Разрешите передачу запросов ИИ-провайдеру, чтобы получить пересказ.'**
  String get discussionSummaryConsent;

  /// Лимит запросов на пересказ исчерпан.
  ///
  /// In ru, this message translates to:
  /// **'Лимит запросов к ИИ исчерпан. Попробуйте позже.'**
  String get discussionSummaryQuota;

  /// Пересказ недоступен в этом чате или у провайдера.
  ///
  /// In ru, this message translates to:
  /// **'ИИ-пересказ недоступен.'**
  String get discussionSummaryUnavailable;

  /// Название настроек пересказа группового чата.
  ///
  /// In ru, this message translates to:
  /// **'Настройки ИИ-пересказа чата'**
  String get chatSummarySettings;

  /// Переключатель пересказа для создателя чата.
  ///
  /// In ru, this message translates to:
  /// **'Включить ИИ-пересказ'**
  String get chatSummarySwitch;

  /// Пояснение о передаче последних сообщений провайдеру.
  ///
  /// In ru, this message translates to:
  /// **'Когда участник запрашивает пересказ, последние сообщения отправляются ИИ-провайдеру с заменой имён участников.'**
  String get chatSummarySharing;

  /// Метка в шапке группового чата при включённом пересказе.
  ///
  /// In ru, this message translates to:
  /// **'В чате доступен ИИ-пересказ'**
  String get chatSummaryAvailable;

  /// Событие включения пересказа в чате.
  ///
  /// In ru, this message translates to:
  /// **'В чате включили ИИ-пересказ'**
  String get chatSummaryEnabledEvent;

  /// Событие выключения пересказа в чате.
  ///
  /// In ru, this message translates to:
  /// **'В чате выключили ИИ-пересказ'**
  String get chatSummaryDisabledEvent;

  /// Label of the campus-wide search field.
  ///
  /// In ru, this message translates to:
  /// **'Поиск по кампусу'**
  String get campusSearchField;

  /// Listings scope in general search.
  ///
  /// In ru, this message translates to:
  /// **'Объявления'**
  String get campusSearchListings;

  /// Empty result heading in campus-wide search.
  ///
  /// In ru, this message translates to:
  /// **'Ничего не найдено'**
  String get campusSearchEmpty;

  /// New poll
  ///
  /// In ru, this message translates to:
  /// **'Новый опрос'**
  String get communityNewPoll;

  /// Question
  ///
  /// In ru, this message translates to:
  /// **'Вопрос'**
  String get pollQuestion;

  /// Option
  ///
  /// In ru, this message translates to:
  /// **'Вариант {number}'**
  String pollOption(int number);

  /// Add option
  ///
  /// In ru, this message translates to:
  /// **'Добавить вариант'**
  String get pollAddOption;

  /// Remove option
  ///
  /// In ru, this message translates to:
  /// **'Удалить вариант'**
  String get pollRemoveOption;

  /// Anonymous poll
  ///
  /// In ru, this message translates to:
  /// **'Анонимный опрос'**
  String get pollAnonymous;

  /// Open poll
  ///
  /// In ru, this message translates to:
  /// **'Открытый опрос'**
  String get pollOpen;

  /// Allow multiple options
  ///
  /// In ru, this message translates to:
  /// **'Разрешить несколько вариантов'**
  String get pollMultiple;

  /// Allow vote changes
  ///
  /// In ru, this message translates to:
  /// **'Разрешить смену голоса'**
  String get pollAllowChanges;

  /// Set deadline
  ///
  /// In ru, this message translates to:
  /// **'Установить срок'**
  String get pollDeadline;

  /// Remove deadline
  ///
  /// In ru, this message translates to:
  /// **'Убрать срок'**
  String get pollClearDeadline;

  /// Choose a deadline in the future.
  ///
  /// In ru, this message translates to:
  /// **'Выберите срок в будущем.'**
  String get pollFutureDeadline;

  /// Ends at
  ///
  /// In ru, this message translates to:
  /// **'До {date}'**
  String pollEndsAt(String date);

  /// Voting ended
  ///
  /// In ru, this message translates to:
  /// **'Голосование завершено'**
  String get pollEnded;

  /// Choose one option.
  ///
  /// In ru, this message translates to:
  /// **'Выберите один вариант.'**
  String get pollChooseSingle;

  /// Choose one or more options.
  ///
  /// In ru, this message translates to:
  /// **'Выберите один или несколько вариантов.'**
  String get pollChooseMultiple;

  /// Votes:
  ///
  /// In ru, this message translates to:
  /// **'Голосов: {count}'**
  String pollOptionVotes(int count);

  /// Your choice · Votes:
  ///
  /// In ru, this message translates to:
  /// **'Ваш выбор · Голосов: {count}'**
  String pollYourChoice(int count);

  /// Total voters:
  ///
  /// In ru, this message translates to:
  /// **'Всего проголосовало: {count}'**
  String pollTotalVotes(int count);

  /// You voted
  ///
  /// In ru, this message translates to:
  /// **'Вы голосовали'**
  String get pollYouVoted;

  /// Vote
  ///
  /// In ru, this message translates to:
  /// **'Голосовать'**
  String get pollVote;

  /// Change vote
  ///
  /// In ru, this message translates to:
  /// **'Изменить голос'**
  String get pollChangeVote;

  /// Voters for
  ///
  /// In ru, this message translates to:
  /// **'Кто выбрал «{option}»'**
  String pollVoters(String option);

  /// No voters to show
  ///
  /// In ru, this message translates to:
  /// **'Нет участников для показа'**
  String get pollNoVoters;

  /// Previous page
  ///
  /// In ru, this message translates to:
  /// **'Предыдущая страница'**
  String get pollPreviousVoters;

  /// Next page
  ///
  /// In ru, this message translates to:
  /// **'Следующая страница'**
  String get pollNextVoters;

  /// Close
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get pollCloseVoters;

  /// Accessible label for an ordinary chat message reaction.
  ///
  /// In ru, this message translates to:
  /// **'Поставить реакцию'**
  String get chatReact;

  /// Accessible label for an ordinary chat message reaction.
  ///
  /// In ru, this message translates to:
  /// **'Нравится'**
  String get chatReactionLike;

  /// Accessible label for an ordinary chat message reaction.
  ///
  /// In ru, this message translates to:
  /// **'Люблю'**
  String get chatReactionLove;

  /// Accessible label for an ordinary chat message reaction.
  ///
  /// In ru, this message translates to:
  /// **'Смешно'**
  String get chatReactionLaugh;

  /// Accessible label for an ordinary chat message reaction.
  ///
  /// In ru, this message translates to:
  /// **'Удивление'**
  String get chatReactionWow;

  /// Accessible label for an ordinary chat message reaction.
  ///
  /// In ru, this message translates to:
  /// **'Грустно'**
  String get chatReactionSad;

  /// Accessible label for an ordinary chat message reaction.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось обновить реакцию. Попробуйте ещё раз.'**
  String get chatReactionFailed;

  /// Accessible label for an ordinary chat message reaction.
  ///
  /// In ru, this message translates to:
  /// **'{reaction}: {count}'**
  String chatReactionCountLabel(String reaction, int count);

  /// Shared ordinary chat message pins
  ///
  /// In ru, this message translates to:
  /// **'Закреплённые сообщения'**
  String get chatPinsTitle;

  /// Shared ordinary chat message pins
  ///
  /// In ru, this message translates to:
  /// **'Нет закреплённых сообщений'**
  String get chatPinsEmpty;

  /// Shared ordinary chat message pins
  ///
  /// In ru, this message translates to:
  /// **'Закреплённые сообщения недоступны.'**
  String get chatPinsUnavailable;

  /// Shared ordinary chat message pins
  ///
  /// In ru, this message translates to:
  /// **'Сообщение {sequence}'**
  String chatPinnedMessage(int sequence);

  /// Shared ordinary chat message pins
  ///
  /// In ru, this message translates to:
  /// **'Закрепить сообщение'**
  String get chatPinMessage;

  /// Shared ordinary chat message pins
  ///
  /// In ru, this message translates to:
  /// **'Открепить сообщение'**
  String get chatUnpinMessage;

  /// Shared ordinary chat message pins
  ///
  /// In ru, this message translates to:
  /// **'Открепите одно сообщение, прежде чем закрепить другое.'**
  String get chatPinLimit;

  /// Forward an ordinary chat message
  ///
  /// In ru, this message translates to:
  /// **'Переслать'**
  String get chatForwardAction;

  /// Chat forwarding dialog title
  ///
  /// In ru, this message translates to:
  /// **'Пересылка сообщения'**
  String get chatForwardTitle;

  /// Change the selected forward destination
  ///
  /// In ru, this message translates to:
  /// **'Выбрать другой чат'**
  String get chatForwardChange;

  /// Forward destination picker has no chats on the current page
  ///
  /// In ru, this message translates to:
  /// **'На этой странице нет доступных чатов.'**
  String get chatForwardEmpty;

  /// Neutral forwarding access or preview error
  ///
  /// In ru, this message translates to:
  /// **'Сообщение или чат недоступны.'**
  String get chatForwardUnavailable;

  /// Only a supported complete plain text message can be forwarded
  ///
  /// In ru, this message translates to:
  /// **'Можно переслать только текст без ссылок, цитат и вложений.'**
  String get chatForwardUnsupported;

  /// Forwarding preview became stale before a known successful send
  ///
  /// In ru, this message translates to:
  /// **'Предпросмотр устарел. Выберите чат снова и проверьте новый предпросмотр.'**
  String get chatForwardStale;

  /// Warning after a possibly committed forward with an unavailable receipt
  ///
  /// In ru, this message translates to:
  /// **'Возможно, сообщение уже переслано. Проверьте чат получателя, прежде чем начать заново.'**
  String get chatForwardUncertain;

  /// Destination bubble marker identifying forwarded content without source attribution
  ///
  /// In ru, this message translates to:
  /// **'Переслано'**
  String get chatForwardBadge;

  /// Page discussion label: Comments
  ///
  /// In ru, this message translates to:
  /// **'Комментарии'**
  String get pageThreadTitle;

  /// Page discussion label: Close
  ///
  /// In ru, this message translates to:
  /// **'Закрыть'**
  String get pageThreadClose;

  /// Page discussion label: No comments yet.
  ///
  /// In ru, this message translates to:
  /// **'Комментариев пока нет.'**
  String get pageThreadEmpty;

  /// Page discussion label: More comments
  ///
  /// In ru, this message translates to:
  /// **'Ещё комментарии'**
  String get pageThreadMore;

  /// Page discussion label: Refresh
  ///
  /// In ru, this message translates to:
  /// **'Обновить'**
  String get pageThreadRefresh;

  /// Page discussion label: Write a comment
  ///
  /// In ru, this message translates to:
  /// **'Написать комментарий'**
  String get pageThreadDraft;

  /// Page discussion label: Cancel reply
  ///
  /// In ru, this message translates to:
  /// **'Отменить ответ'**
  String get pageThreadClearReply;

  /// Page discussion label: Comment deleted.
  ///
  /// In ru, this message translates to:
  /// **'Комментарий удалён.'**
  String get pageThreadDeleted;

  /// Page discussion label: You can read comments but can’t post here.
  ///
  /// In ru, this message translates to:
  /// **'Здесь можно читать комментарии, но нельзя писать.'**
  String get pageThreadReadOnly;

  /// Page discussion label: Couldn’t load comments.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить комментарии.'**
  String get pageThreadLoadFailed;

  /// Page discussion label: Comments are unavailable.
  ///
  /// In ru, this message translates to:
  /// **'Комментарии недоступны.'**
  String get pageThreadUnavailable;

  /// Page discussion label: Couldn’t post the comment.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось добавить комментарий.'**
  String get pageThreadWriteFailed;

  /// Page discussion label: The comment may already be posted. Check the thread before starting again.
  ///
  /// In ru, this message translates to:
  /// **'Возможно, комментарий уже опубликован. Проверьте ветку, прежде чем отправлять его снова.'**
  String get pageThreadUncertain;

  /// Page discussion label: Comment posted.
  ///
  /// In ru, this message translates to:
  /// **'Комментарий опубликован.'**
  String get pageThreadPosted;

  /// Publication reaction: publicationReactionsTitle
  ///
  /// In ru, this message translates to:
  /// **'Реакции'**
  String get publicationReactionsTitle;

  /// Publication reaction: publicationReactionsLoad
  ///
  /// In ru, this message translates to:
  /// **'Загрузить реакции'**
  String get publicationReactionsLoad;

  /// Publication reaction: publicationReactionsError
  ///
  /// In ru, this message translates to:
  /// **'Не удалось обновить реакции.'**
  String get publicationReactionsError;

  /// Publication reaction: publicationReactionsUncertain
  ///
  /// In ru, this message translates to:
  /// **'Возможно, реакция уже сохранена. Проверьте перед новым изменением.'**
  String get publicationReactionsUncertain;

  /// Publication reaction: publicationReactionLike
  ///
  /// In ru, this message translates to:
  /// **'Нравится'**
  String get publicationReactionLike;

  /// Publication reaction: publicationReactionLove
  ///
  /// In ru, this message translates to:
  /// **'Обожаю'**
  String get publicationReactionLove;

  /// Publication reaction: publicationReactionLaugh
  ///
  /// In ru, this message translates to:
  /// **'Смешно'**
  String get publicationReactionLaugh;

  /// Publication reaction: publicationReactionWow
  ///
  /// In ru, this message translates to:
  /// **'Удивляет'**
  String get publicationReactionWow;

  /// Publication reaction: publicationReactionSad
  ///
  /// In ru, this message translates to:
  /// **'Грустно'**
  String get publicationReactionSad;

  /// Publication reaction: publicationReactionCount
  ///
  /// In ru, this message translates to:
  /// **'{label}: {count}'**
  String publicationReactionCount(String label, int count);

  /// Publication reaction: publicationReactionsRefreshFailed
  ///
  /// In ru, this message translates to:
  /// **'Реакция сохранена, но не удалось обновить счётчики.'**
  String get publicationReactionsRefreshFailed;

  /// Publication reaction: publicationReactionsUnavailable
  ///
  /// In ru, this message translates to:
  /// **'Реакции недоступны.'**
  String get publicationReactionsUnavailable;

  /// Page comment management: pageManageCommentEdit
  ///
  /// In ru, this message translates to:
  /// **'Править комментарий'**
  String get pageManageCommentEdit;

  /// Page comment management: pageManageCommentDelete
  ///
  /// In ru, this message translates to:
  /// **'Удалить комментарий'**
  String get pageManageCommentDelete;

  /// Page comment management: pageManageCommentHide
  ///
  /// In ru, this message translates to:
  /// **'Скрыть комментарий'**
  String get pageManageCommentHide;

  /// Page comment management: pageManageCommentConfirmDelete
  ///
  /// In ru, this message translates to:
  /// **'Удалить ваш комментарий?'**
  String get pageManageCommentConfirmDelete;

  /// Page comment management: pageManageCommentConfirmHide
  ///
  /// In ru, this message translates to:
  /// **'Скрыть комментарий от других читателей? Отменить это здесь нельзя.'**
  String get pageManageCommentConfirmHide;

  /// Page comment management: pageManageCommentFailed
  ///
  /// In ru, this message translates to:
  /// **'Не удалось изменить комментарий.'**
  String get pageManageCommentFailed;

  /// Page comment management: pageManageCommentUncertain
  ///
  /// In ru, this message translates to:
  /// **'Возможно, изменение уже сохранено. Обновите ветку, чтобы проверить.'**
  String get pageManageCommentUncertain;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
