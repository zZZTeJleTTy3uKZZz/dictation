// Разговор с ядром на Go.
//
// ПОЧЕМУ ТАК. Правила настроек — какие бывают режимы, что значит «всегда» для
// браузера, какую папку нельзя добавить дважды — живут в Go. Повтори их здесь, в
// Dart, и они разойдутся: в одном месте поправят, в другом забудут, и человек
// увидит в двух окнах разное.
//
// Поэтому окно не решает ничего. Оно спрашивает состояние («show») и присылает
// просьбы («set <действие> <значение>»). Канал — запуск процесса и его вывод: ни
// портов, ни служб, ни токенов, нечему сломаться и нечего настраивать.
import 'dart:convert';
import 'dart:io';

/// Ошибка ядра: человеку показываем её словами, а не «что-то пошло не так».
class CoreError implements Exception {
  CoreError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Транспорт ядра: как окно разговаривает с правилами на Go.
///
/// Окно одно на две системы, а разговор с ядром у них разный: на Windows окно
/// запускает meetdigest-core.exe и читает его вывод, на телефоне ядро лежит в
/// той же программе (AAR из mobile/) и зовётся через плагин. Присылают они одно
/// и то же — состояние тем же JSON с теми же именами полей.
///
/// Поэтому окно знает только этот договор, а чем он выполнен, решает запуск
/// программы (root.dart), а не каждый экран.
abstract class DictationCore {
  /// Состояние настроек целиком (`show`).
  Future<Map<String, dynamic>> show();

  /// Применить просьбу (`set <действие> <значение>`) и получить НОВОЕ состояние.
  Future<Map<String, dynamic>> set(String action, [String value = '']);

  /// Просьбы, которым нужен ответ, а не состояние: `notes`, `note`.
  Future<Map<String, dynamic>> ask(String action, [String value = '']);

  /// Спросить папку системным диалогом. Пусто — человек отказался.
  Future<String> folder(String title);

  /// Первый запуск: проверить провайдера настоящим запросом и, если он годен,
  /// сохранить его.
  ///
  /// На Windows это делает служба диктовки, и окно туда не зовёт — ответ null.
  /// На телефоне службы нет, и работу делает ядро (mobile.Prepare).
  Future<ProviderAnswer?> installProvider(ProviderRequest one);

  /// Удалить ключ провайдера: «groq» или «api». Ответ — новое состояние.
  ///
  /// На Windows это делает служба (POST /provider/forget), и ядро настроек
  /// туда не зовёт — NotImplementedError с пояснением.
  Future<Map<String, dynamic>> forgetProvider(String speech);

  /// Разобрать ссылку-конфигурацию провайдера и вставить её в настройки.
  ///
  /// Разбор — ядра (`internal/providercfg`): формат speech-provider://v1/…,
  /// прежняя dictation://provider?…, «адрес только https», «это не ссылка
  /// провайдера». Своего разбора в экране нет. Годная ссылка сразу ложится в
  /// настройки: адрес и модель — оттуда, ключ — в хранилище ядра.
  ///
  /// На Windows это делает служба (POST /provider/link), и ядро телефона
  /// туда не зовёт — отказ словами.
  Future<ProviderLink> parseProviderLink(String link);

  /// Собрать ссылку-конфигурацию из настроек провайдера.
  ///
  /// По умолчанию (withKey=false) — без ключа: её показывают, пересылают и
  /// кладут в журнал. С ключом — осознанное решение человека и
  /// предупреждение на экране.
  Future<ProviderLink> shareProviderLink({bool withKey = false});
}

/// Ядро телефона — без Android: подставное, честно отказывает.
///
/// Живёт в core.dart, а не в экране телефона: экран телефона (`phone.dart`)
/// собирается и без Android, а ядро, которого нет, обязано назвать себя
/// словами, а не пустым окном. Проверки подставляют своё, настоящее — в
/// core_android.dart.
class MissingCore implements DictationCore {
  const MissingCore();

  @override
  Future<Map<String, dynamic>> ask(String action, [String value = '']) async =>
      throw CoreError('ядро телефона не подключено');

  @override
  Future<Map<String, dynamic>> show() => ask('show');

  @override
  Future<Map<String, dynamic>> set(String action, [String value = '']) =>
      ask('set', value.isEmpty ? action : '$action $value');

  @override
  Future<String> folder(String title) async =>
      throw CoreError('выбор папки на телефоне делает плагин системы');

  @override
  Future<ProviderAnswer?> installProvider(ProviderRequest one) async =>
      throw CoreError('ядро телефона не подключено');

  @override
  Future<Map<String, dynamic>> forgetProvider(String speech) async =>
      throw CoreError('ядро телефона не подключено');

  @override
  Future<ProviderLink> parseProviderLink(String link) async =>
      throw CoreError('ядро телефона не подключено');

  @override
  Future<ProviderLink> shareProviderLink({bool withKey = false}) async =>
      throw CoreError('ядро телефона не подключено');
}

/// Что человек вписал на первом запуске.
class ProviderRequest {
  const ProviderRequest({
    required this.speech,
    this.url = '',
    this.model = '',
    this.key = '',
  });

  /// Путь: groq или api — те же слова, что у ядра.
  final String speech;
  final String url;
  final String model;
  final String key;

  Map<String, String> toJson() => <String, String>{
    'speech': speech,
    if (url.isNotEmpty) 'url': url,
    if (model.isNotEmpty) 'model': model,
    if (key.isNotEmpty) 'key': key,
  };
}

/// Список моделей провайдера — как его отдало правило в Go.
///
/// Поле «Модель» в «Своём провайдере» предлагает эти модели: их сервис назвал
/// сам в GET <адрес>/models, и ключу они выданы (иначе тот же запрос вернул бы
/// отказ). Что здесь модель распознавания — решено в Go
/// (internal/providercfg, ModelList): экран ничего не фильтрует и не
/// переименовывает, иначе правило распознавания разошлось бы с ядром.
class ProviderModels {
  const ProviderModels({
    this.address = '',
    this.recognizers = const <String>[],
    this.others = const <String>[],
    this.unfiltered = false,
    this.note = '',
  });

  /// Разбор ответа ядра. Чужие поля не роняют экран: список — подсказка.
  factory ProviderModels.of(Object? raw) {
    final map = raw is Map ? raw : const <String, dynamic>{};
    List<String> names(String key) => <String>[
      for (final one in (map[key] as List? ?? const <Object?>[]))
        if (one is String && one.trim().isNotEmpty) one.trim(),
    ];
    return ProviderModels(
      address: map['address'] as String? ?? '',
      recognizers: names('recognizers'),
      others: names('others'),
      unfiltered: map['unfiltered'] == true,
      note: map['note'] as String? ?? '',
    );
  }

  /// Адрес, у которого спрашивали (хвост /audio/transcriptions отрезан).
  final String address;

  /// Модели распознавания, как их назвал сервис; порядок — совет ядра.
  final List<String> recognizers;

  /// Остальные модели: их не предлагаем, но человек может вписать любую.
  final List<String> others;

  /// Сервис назвал модели, но ни одна не похожа на распознавание: предлагаем
  /// весь список (он в [others]).
  final bool unfiltered;

  /// Почему предлагать нечего. Пусто — есть что.
  final String note;

  /// Модели, которые показываем в списке выбора.
  List<String> get offered => unfiltered ? others : recognizers;

  /// Есть ли что предлагать.
  bool get empty => offered.isEmpty;
}

/// Ссылка-конфигурация провайдера — как её разобрало или собрало ядро.
///
/// Поля те же, что у mobile.LinkAnswer: имя, адрес, модель, ключ (может
/// отсутствовать), собранная ссылка, подсказка формата и причина отказа.
/// Отказ приходит полем note — фразой ядра, и окно её не переводит.
class ProviderLink {
  const ProviderLink({
    this.name = '',
    this.url = '',
    this.model = '',
    this.key = '',
    this.hasKey = false,
    this.link = '',
    this.format = '',
    this.note = '',
  });

  factory ProviderLink.of(Map<String, dynamic> raw) => ProviderLink(
    name: raw['name'] as String? ?? '',
    url: raw['url'] as String? ?? '',
    model: raw['model'] as String? ?? '',
    key: raw['key'] as String? ?? '',
    // Ядро телефона шлёт "true" или true: понимаем оба, как и у итога.
    hasKey: raw['has_key'] == true || raw['has_key'] == 'true',
    link: raw['link'] as String? ?? '',
    format: raw['format'] as String? ?? '',
    note: raw['note'] as String? ?? '',
  );

  /// Как провайдер называется для человека.
  final String name;

  /// Адрес API (хвост /audio/transcriptions отрезан).
  final String url;

  /// Модель распознавания; в ссылке она обязательна и выбрана заранее.
  final String model;

  /// Ключ из ссылки. Пустая — делились без ключа.
  final String key;

  /// Есть ли ключ в ссылке (ядро могло его и не отдать).
  final bool hasKey;

  /// Собранная ссылка (у сборки).
  final String link;

  /// Подсказка формата для поля ввода: speech-provider://v1/….
  final String format;

  /// Почему не вышло. Пусто — вышло.
  final String note;

  /// Разбор удался: есть адрес (и ссылка, если её собирали).
  bool get ok => note.isEmpty && url.isNotEmpty;

  /// Сборка удалась.
  bool get made => ok && link.isNotEmpty;
}

/// Итог проверки — словами, как его отдаёт правило в Go.
class ProviderAnswer {
  const ProviderAnswer({
    required this.ok,
    this.kind = '',
    this.note = '',
    this.detail = '',
    this.proxy = false,
  });

  factory ProviderAnswer.of(Map<String, dynamic> raw) => ProviderAnswer(
    // The phone bridge sent ok as the string "true" before #8546: accept both.
    ok: raw['ok'] == true || raw['ok'] == 'true',
    kind: raw['kind'] as String? ?? '',
    note: raw['note'] as String? ?? '',
    detail: raw['detail'] as String? ?? '',
    // Служба Windows шлёт bool, мост телефона — строкой "true": понимаем оба.
    proxy: raw['proxy'] == true || raw['proxy'] == 'true',
  );

  final bool ok;
  final String kind;
  final String note;
  final String detail;
  final bool proxy;
}

/// Ядро на Windows: одна команда — один запуск meetdigest-core.exe.
class Core implements DictationCore {
  Core(this.executable, {this.environment});

  /// Путь к meetdigest-core.exe.
  final String executable;

  /// Окружение для ядра. В работе пустое (ядро берёт настройки из дома
  /// человека), в сквозных проверках сюда подставляют временный дом — иначе
  /// проверка правила бы живые настройки.
  final Map<String, String>? environment;

  /// Рядом с окном — так собирается и так ставится; искать в PATH было бы
  /// гаданием, а ошибку человек увидел бы в виде пустого окна.
  static Core beside() {
    final folder = File(Platform.resolvedExecutable).parent.path;
    return Core('$folder${Platform.pathSeparator}meetdigest-core.exe');
  }

  /// Состояние настроек целиком.
  @override
  Future<Map<String, dynamic>> show() => _ask(['show']);

  /// Применить просьбу и получить НОВОЕ состояние.
  ///
  /// Состояние приходит в том же ответе: окну не надо ни угадывать результат, ни
  /// спрашивать второй раз — показать он может только то, что записалось.
  @override
  Future<Map<String, dynamic>> set(String action, [String value = '']) =>
      _ask(['set', action, value]);

  @override
  Future<Map<String, dynamic>> ask(String action, [String value = '']) =>
      _ask(value.isEmpty ? [action] : [action, value]);

  /// Первый запуск на Windows ведёт служба диктовки (onboarding.dart), а не
  /// ядро настроек: здесь отвечаем «не моё дело».
  @override
  Future<ProviderAnswer?> installProvider(ProviderRequest one) async => null;

  /// Удаление ключа на Windows — тоже служба (POST /provider/forget).
  @override
  Future<Map<String, dynamic>> forgetProvider(String speech) async =>
      throw CoreError('удаление ключа на Windows делает служба диктовки');

  /// Ссылку на Windows разбирает служба (POST /provider/link).
  @override
  Future<ProviderLink> parseProviderLink(String link) async =>
      throw CoreError('ссылки-конфиг на Windows разбирает служба диктовки');

  /// Ссылку на Windows собирает служба (POST /provider/share).
  @override
  Future<ProviderLink> shareProviderLink({bool withKey = false}) async =>
      throw CoreError('ссылки-конфиг на Windows собирает служба диктовки');

  /// Спросить папку системным диалогом.
  ///
  /// Диалог поднимает Go, а не Flutter: в Dart для этого понадобился бы ещё один
  /// пакет со своим кодом под Windows, а системный диалог у нас уже есть.
  @override
  Future<String> folder(String title) async {
    final done = await Process.run(
      executable,
      ['folder', title],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      environment: environment,
    );
    if (done.exitCode != 0) {
      throw CoreError(_reason(done));
    }
    return (done.stdout as String).trim();
  }

  /// ask — позвать ядро одной командой. Внутренняя, но видна расширениям в
  /// этом же файле: заметки — та же связь, что настройки, и второй канал ради
  /// них заводить незачем.
  Future<Map<String, dynamic>> _ask(List<String> args) async {
    final ProcessResult done;
    try {
      done = await Process.run(
        executable,
        args,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
        environment: environment,
      );
    } on ProcessException catch (error) {
      // Ядра нет рядом — это сборка, а не настройки: так и говорим.
      throw CoreError('не найдено ядро: ${error.executable}');
    }
    if (done.exitCode != 0) {
      throw CoreError(_reason(done));
    }
    return jsonDecode(done.stdout as String) as Map<String, dynamic>;
  }

  String _reason(ProcessResult done) {
    final said = (done.stderr as String).trim();
    return said.isEmpty ? 'ядро ответило кодом ${done.exitCode}' : said;
  }
}

/// Пункт выбора, как его отдаёт ядро.
class Choice {
  Choice(this.key, this.title, this.note);
  factory Choice.from(Map<String, dynamic> raw) => Choice(
    raw['key'] as String,
    raw['title'] as String,
    (raw['note'] as String?) ?? '',
  );

  final String key;
  final String title;
  final String note;

  static List<Choice> all(dynamic raw) => ((raw as List?) ?? const [])
      .map((one) => Choice.from(one as Map<String, dynamic>))
      .toList();

  /// Пояснение к выбранному пункту — его показываем под названием настройки.
  static String noteOf(List<Choice> among, String key) =>
      among.where((one) => one.key == key).map((one) => one.note).firstOrNull ??
      '';
}

extension _First<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

/// Папка под наблюдением.
class Folder {
  Folder(this.title, this.path, this.provider);
  factory Folder.from(Map<String, dynamic> raw) => Folder(
    raw['title'] as String,
    raw['path'] as String,
    raw['provider'] as bool,
  );

  final String title;
  final String path;

  /// Папку дал провайдер (Телемост), а не человек. Убрать её можно только
  /// выключив провайдера — иначе она вернётся сама, и кнопка «убрать» врала бы.
  final bool provider;

  static List<Folder> all(dynamic raw) => ((raw as List?) ?? const [])
      .map((one) => Folder.from(one as Map<String, dynamic>))
      .toList();
}

/// Решение, принятое по программе.
class App {
  App(this.program, this.title, this.decision);
  factory App.from(Map<String, dynamic> raw) => App(
    raw['program'] as String,
    raw['title'] as String,
    raw['decision'] as String,
  );

  final String program;
  final String title;
  final String decision;

  static List<App> all(dynamic raw) => ((raw as List?) ?? const [])
      .map((one) => App.from(one as Map<String, dynamic>))
      .toList();
}

/// Заметка, как её отдаёт ядро.
class Note {
  Note({
    required this.id,
    required this.at,
    required this.when,
    required this.length,
    required this.device,
    required this.text,
    required this.speech,
    required this.trouble,
    required this.hasAudio,
  });

  factory Note.from(Map<String, dynamic> raw) => Note(
    id: (raw['id'] as String?) ?? '',
    at: (raw['at'] as String?) ?? '',
    when: (raw['when'] as String?) ?? '',
    length: (raw['length'] as String?) ?? '',
    device: (raw['device'] as String?) ?? '',
    text: (raw['text'] as String?) ?? '',
    speech: (raw['speech'] as String?) ?? '',
    trouble: (raw['trouble'] as String?) ?? '',
    hasAudio: (raw['has_audio'] as bool?) ?? false,
  );

  final String id;
  final String at;
  final String when;
  final String length;
  final String device;
  final String text;
  final String speech;
  final String trouble;
  final bool hasAudio;
}

extension Notes on DictationCore {
  /// История заметок; пустой поиск — вся.
  Future<List<Note>> notes([String search = '']) async {
    final answer = await ask('notes', search);
    return ((answer['items'] as List?) ?? const [])
        .map((one) => Note.from(one as Map<String, dynamic>))
        .toList();
  }

  /// Послушать заметку тем, чем человек слушает музыку.
  ///
  /// На телефоне это делает сам телефон (ядро открывает звук через плагин);
  /// на Windows — ядро запуском проигрывателя. Просьба у обеих одна.
  Future<void> playNote(String id) async {
    await ask('note-play', id);
  }

  /// Убрать заметку вместе со звуком.
  Future<void> forgetNote(String id) async {
    await ask('note-forget', id);
  }
}
