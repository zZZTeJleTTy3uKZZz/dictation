// Один интерфейс платформы на всю Диктовку — любая система.
//
// Экраны и виджет записи — одни. Но собрать микрофон, удержать службу в фоне,
// показать плитку, попросить сочетание клавиш и вставить текст в чужое окно —
// это умения системы, и у Windows и Android они разные. Они собраны за одной
// дверью: DictationPlatform.
//
// ГДЕ ЖИВЁТ ИНТЕРФЕЙС. Здесь, в одном месте, и только он: реализация телефона
// импортирует его и уточняет (DictationPlatformAndroid, плагин
// packages/dictation_platform_android), реализация Windows — тоже (платформа.dart).
// Окон Android не тянет ни этот файл, ни экраны: поэтому окно Windows
// собирается без пакета, который знает про микрофон телефона, а проверки окон
// не поднимают Android.
//
// ПРАВИЛО (AGENTS.md, «Схема модулей»): правило — в Go, экран — во flutter/,
// системное — в плагине своей ОС. Поэтому в экранах нет `Platform.isWindows`,
// есть только вопрос «есть ли у этой системы горячие клавиши» и, если нет,
// явные кнопки «Готово» и «Отмена».
library;

/// Что человек уже разрешил (и чего не хватает для диктовки в любое поле).
class DictationPermissions {
  const DictationPermissions({
    this.microphone = false,
    this.overlay = false,
    this.accessibility = false,
    this.notifications = false,
    this.keyboard = false,
  });

  final bool microphone;
  final bool overlay;
  final bool accessibility;
  final bool notifications;

  /// Голосовая клавиатура «Диктовка (голос)» выбрана в системе (#8550).
  ///
  /// Не разрешение, а устройство ввода: включить её человек может только на
  /// системном экране клавиатур. Пока этого поля нет в ответе (старая
  /// платформа), оно остаётся false — и окно всё равно показывает строку с
  /// кнопкой «Включить».
  final bool keyboard;

  /// allDone — всё, что нужно для полного сценария: плитка → плашка → поле.
  bool get allDone => microphone && overlay && accessibility && notifications;

  /// Хоть что-то выдано: без микрофона диктовки нет вовсе.
  bool get microphoneOnly => microphone;

  @override
  bool operator ==(Object other) =>
      other is DictationPermissions &&
      other.microphone == microphone &&
      other.overlay == overlay &&
      other.accessibility == accessibility &&
      other.notifications == notifications &&
      other.keyboard == keyboard;

  @override
  int get hashCode =>
      Object.hash(microphone, overlay, accessibility, notifications, keyboard);

  @override
  String toString() =>
      'DictationPermissions(microphone: $microphone, overlay: $overlay, '
      'accessibility: $accessibility, notifications: $notifications, '
      'keyboard: $keyboard)';
}

/// Куда текст после диктовки: в поле или в буфер.
enum DictationInsert { insert, clipboard }

/// Где текст после диктовки (итог вставки).
enum InsertDestination { inserted, clipboard }

/// Итог вставки.
class InsertResult {
  const InsertResult({required this.inserted, required this.destination});

  final bool inserted;
  final InsertDestination destination;

  @override
  bool operator ==(Object other) =>
      other is InsertResult &&
      other.inserted == inserted &&
      other.destination == destination;

  @override
  int get hashCode => Object.hash(inserted, destination);
}

/// Решение приложения: куда идёт звук и куда — текст.
///
/// `local` — расшифруй сам (запасной клиент Android-половины) полями ниже;
/// `host` — отдай запись событием `audio`, ответ придёт [DictationPlatform.verdict];
/// `error` — расшифровывать нечем, причина в [trouble].
enum DictationMode { local, host, error }

/// Решение на очередную диктовку.
class DictationDecision {
  const DictationDecision({
    required this.mode,
    this.url = '',
    this.key = '',
    this.model = '',
    this.language = '',
    this.insert = DictationInsert.insert,
    this.trouble = '',
  });

  /// Никуда: причину называет приложение.
  const DictationDecision.error([String trouble = ''])
    : this(mode: DictationMode.error, trouble: trouble);

  /// Отдать запись приложению.
  const DictationDecision.host({this.insert = DictationInsert.insert})
    : mode = DictationMode.host,
      url = '',
      key = '',
      model = '',
      language = '',
      trouble = '';

  /// Расшифровать запасным клиентом платформы.
  const DictationDecision.local({
    required this.url,
    required this.key,
    this.model = '',
    this.language = '',
    this.insert = DictationInsert.insert,
  }) : mode = DictationMode.local,
       trouble = '';

  final DictationMode mode;
  final String url;
  final String key;
  final String model;
  final String language;
  final DictationInsert insert;
  final String trouble;

  /// toJson — то, что уходит в Android строкой (ключ тоже: он нужен запасному
  /// клиенту, а строка живёт только в процессе).
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.name,
    'url': url,
    'key': key,
    'model': model,
    'language': language,
    'insert': insert.name,
    'trouble': trouble,
  };

  @override
  String toString() =>
      'DictationDecision(${mode.name}, insert: ${insert.name})';
}

/// Вердикт приложения на событие `audio`.
class DictationVerdict {
  const DictationVerdict({
    required this.ok,
    this.text = '',
    this.by = '',
    this.note = '',
  });

  final bool ok;
  final String text;
  final String by;
  final String note;

  /// toJson — то, что приложение передаёт в [DictationPlatform.verdict].
  Map<String, Object?> toJson() => <String, Object?>{
    'ok': ok,
    'text': text,
    'by': by,
    'note': note,
  };
}

/// Одна платформа диктовки: то, что окно просит у системы.
///
/// Умения, которых у системы нет, отвечают честной ошибкой
/// [DictationPlatformNotSupported], а не пустотой: пустое окно приняло бы её за
/// «человек отказался».
abstract class DictationPlatform {
  /// Как система называется в журнале и в подсказках.
  String get name;

  /// Есть ли сочетания клавиш, которые держит сама программа.
  ///
  /// На Windows есть (значок), на Android нет: сочетание занимает чужое
  /// приложение, а наши — кнопки плагина и плитка.
  bool get hasHotkeys;

  /// Есть ли у микрофона разрешение.
  Future<bool> microphoneAllowed();

  /// start — начать запись. Платформа спросит у окна решение (attach) и
  /// покажет плашку, если разрешено «поверх других приложений».
  Future<void> start();

  /// stop — закончить запись и отправить её по решению.
  Future<void> stop();

  /// cancel — оборвать запись и ничего не сохранять.
  Future<void> cancel();

  /// level — громкость идущей записи, 0…1; вне записи — 0.
  Future<double> level() async => 0;

  /// events — события платформы (состояние записи, готовая запись, вставка).
  /// У системы без событий — пустой поток; это обязательное умение интерфейса.
  Stream<DictationEvent> get events;

  /// attach — сказать платформе, как расшифровывать и куда класть текст.
  ///
  /// Решение считается в момент записи: оно может зависеть от сети, выбранного
  /// провайдера и того, кому доверен звук сегодня.
  Future<void> attach(DictationDecision Function() decide);

  /// verdict — ответ на событие `audio`, когда запись разбирает хозяин.
  Future<void> verdict(DictationVerdict verdict);

  /// insertText — набрать текст в сфокусированное поле; нельзя — в буфер.
  Future<InsertResult> insertText(
    String text, {
    DictationInsert mode = DictationInsert.insert,
  });

  /// permissions — что уже разрешено.
  Future<DictationPermissions> permissions() async =>
      const DictationPermissions(microphone: true);

  /// ask — попросить разрешение (microphone, overlay, accessibility,
  /// notifications). true — уже выдано, иначе открыт системный экран.
  Future<bool> ask(String what) async => true;

  /// openSettings — открыть системный экран разрешения или плитки.
  Future<void> openSettings(String what) async {}

  /// openImeSettings — системный экран «Клавиатуры» (включить голосовую
  /// клавиатуру «Диктовка (голос)», #8550).
  ///
  /// Отдельно от [openSettings], потому что включение клавиатуры — не
  /// разрешение, а выбор устройства ввода: у Android для него свой экран
  /// (`Settings.ACTION_INPUT_METHOD_SETTINGS`), и на Windows такого нет.
  /// Пусто — у системы клавиатур плагина не бывает.
  Future<void> openImeSettings() async {}

  /// Умеет ли эта система список моделей провайдера (действие `models`).
  ///
  /// У телефона его ведёт ядро в той же программе (AAR), у Windows — программа
  /// meetdigest-core.exe рядом с окном; какое именно ядро звать, знает
  /// приложение (flutter/lib/dictation.dart). false — у системы ядра нет, и
  /// поле модели правится руками, как раньше.
  bool get hasModels => false;
}

/// Умение, которого у этой системы нет.
class DictationPlatformNotSupported implements Exception {
  DictationPlatformNotSupported(this.what);
  final String what;
  @override
  String toString() => 'у системы нет умения: $what';
}

/// Событие платформы — то, что система говорит окну.
///
/// ОДИН ТИП НА ВСЕ СОБЫТИЯ: `name` (имя) и поля. Так новые события не
/// заставляют менять сигнатуру `events`.
class DictationEvent {
  const DictationEvent({
    required this.name,
    this.session = 0,
    this.level = 0,
    this.stage = DictationEventStage.idle,
    this.seconds = 0,
    this.text = '',
    this.trouble = '',
    this.note = '',
    this.destination,
    this.path = '',
    this.mime = '',
    this.by = '',
  });

  /// Имя события: level, status, stop, cancel, audio, inserted, interrupted.
  final String name;

  /// Номер диктовки: по нему отличают «эту» запись от следующей.
  final int session;

  /// Громкость 0…1 — у `level`.
  final double level;

  /// Стадия — у `status` и `inserted`.
  final DictationEventStage stage;

  /// Сколько длится запись, секунды.
  final double seconds;

  /// Распознанный текст — у `inserted`.
  final String text;

  /// Причина отказа — у `status` (stage=failed).
  final String trouble;

  /// Что сказать вдогонку, не ошибкой.
  final String note;

  /// Куда ушёл текст — у `status`/`inserted`.
  final InsertDestination? destination;

  /// Файл готовой записи — у `audio`.
  final String path;

  /// Его тип — у `audio`.
  final String mime;

  /// Чем расшифровано — у `inserted` (go, local, host): видно, чья это работа.
  final String by;

  static const String levelName = 'level';
  static const String statusName = 'status';
  static const String stopName = 'stop';
  static const String cancelName = 'cancel';
  static const String audioName = 'audio';
  static const String insertedName = 'inserted';
  static const String interruptedName = 'interrupted';

  static DictationEventStage stageOf(String? wire) =>
      DictationEventStage.values.firstWhere(
        (value) => value.name == wire,
        orElse: () => DictationEventStage.idle,
      );

  static InsertDestination? destinationOf(String? wire) =>
      InsertDestination.values.where((value) => value.name == wire).firstOrNull;
}

/// Стадия диктовки на системе.
enum DictationEventStage {
  idle,
  recording,
  transcribing,
  done,
  failed,
  cancelled,
}
