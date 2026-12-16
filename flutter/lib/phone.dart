// Окно «Диктовки» на телефоне: кнопки, онбординг, настройки, история.
//
// ЧТО РЕШАЕТ ЭТОТ ФАЙЛ, А ЧТО НЕ ОН. Экраны одни с Windows, но у телефона нет
// ни значка, ни сочетания клавиш: запись начинают кнопки и плитка в шторке, а
// разбирает звук общее ядро на Go. Поэтому здесь нет ни `Platform.isWindows`, ни
// решения «чем разбирать»: настройки — у ядра (`show`, `set …`), системное —
// у плагина (микрофон, плитка, плашка, вставка).
//
// ПОЧЕМУ ОТДЕЛЬНО ОТ dictation.dart. Окно Windows говорит со службой по HTTP на
// 127.0.0.1 (endpoint.json); на телефоне такой службы нет — сценарий тот же, но
// дорога другая: события плагина вместо потока /events и ядро вместо /settings.
// Общими остаются договор ядра (core.dart), платформа (platform_contract.dart)
// и кит интерфейса — их* и берём.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:kits_ui/kits_ui.dart';

import 'core.dart';
import 'core_android.dart';
import 'own_provider.dart';
import 'platform.dart';

/// Окно диктовки телефона.
class PhoneApp extends StatefulWidget {
  const PhoneApp({super.key, this.core, this.platform});

  final DictationCore? core;
  final DictationPlatform? platform;

  @override
  State<PhoneApp> createState() => _PhoneAppState();
}

class _PhoneAppState extends State<PhoneApp> {
  late final DictationCore core = widget.core ?? phoneCore();
  late final DictationPlatform platform =
      widget.platform ?? DictationPlatformScope.of(context);

  ThemeData _theme(Brightness brightness) => kitsTheme(brightness: brightness);

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Диктовка',
    debugShowCheckedModeBanner: false,
    // Русский интерфейс: так окно определит язык разметки и для системных
    // подписей кита, а не только по умолчанию движка.
    locale: const Locale('ru'),
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    themeMode: ThemeMode.system,
    home: PhoneHome(core: core, platform: platform),
  );
}

/// Ядро телефона: AndroidCore над каналом `dictation/core`.
///
/// Отдельного «заглушечного» ядра нет: AndroidCore и есть транспорт телефона, а
/// канал заводит запуск (main.dart). Если канал не заведён, просьба честно
/// завершится ошибкой канала — её и покажет окно.
DictationCore phoneCore() => AndroidCore();

/// Окно телефона: онбординг, история, настройки — на одной странице.
class PhoneHome extends StatefulWidget {
  const PhoneHome({super.key, required this.core, required this.platform});

  final DictationCore core;
  final DictationPlatform platform;

  @override
  State<PhoneHome> createState() => _PhoneHomeState();
}

class _PhoneHomeState extends State<PhoneHome> {
  Map<String, dynamic>? settings;
  String? error;
  bool busy = false;
  StreamSubscription<DictationEvent>? events;

  /// Что сказала платформа о себе: состояние записи — из событий, громкость —
  /// тем же полем.
  DictationEvent? last;
  DictationPermissions permissions = const DictationPermissions();

  /// Итог последней операции словами для человека.
  String? said;

  /// Настройки закрывают первый запуск: «Проверить и сохранить» принято
  /// ядром (ok=true), и главный экран открывается сразу — не дожидаясь
  /// перечитывания, не мигая первым запуском ещё раз.
  bool _onboarded = false;

  /// Ссылка-конфиг в настройках: «выдать ссылку-конфиг» открывает сборку.
  bool _sharing = false;

  DictationCore get core => widget.core;
  DictationPlatform get platform => widget.platform;

  @override
  void initState() {
    super.initState();
    events = platform.events.listen(_onEvent);
    // The recording service transcribes through the host: without attach it
    // stopped every dictation with «приложение не подключило ядро расшифровки»
    // (#8550, seen on the emulator). On the phone the Go core is the host.
    unawaited(
      platform
          .attach(() => const DictationDecision.host())
          .catchError((Object _) {}),
    );
    _reload();
    _permissions();
  }

  @override
  void dispose() {
    events?.cancel();
    super.dispose();
  }

  void _onEvent(DictationEvent event) {
    if (!mounted) return;
    setState(() => last = event);
  }

  Future<void> _reload() async {
    try {
      var fresh = await core.show();
      if (providerFromBeforeMark(fresh)) {
        // Best effort: a core without the mark must not hang the start.
        try {
          fresh = await core.set('provider-saved', 'on');
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        settings = fresh;
        error = null;
      });
    } on CoreError catch (failure) {
      if (mounted) setState(() => error = failure.message);
    }
  }

  Future<void> _permissions() async {
    try {
      final now = await platform.permissions();
      if (mounted) setState(() => permissions = now);
    } catch (_) {
      // Система без разрешений (Windows) — не ошибка окна.
    }
  }

  /// ask — разрешение через плагин и перечитать, что вышло.
  Future<void> _ask(String what) async {
    try {
      await platform.ask(what);
    } catch (failure) {
      _trouble('$failure');
    }
    await _permissions();
  }

  /// openKeyboards — экран «Клавиатуры»: там человек включает «Диктовку
  /// (голос)» и возвращается к Gboard её же глобусом (#8550).
  Future<void> _openKeyboards() async {
    try {
      await platform.openImeSettings();
    } catch (failure) {
      _trouble('$failure');
    }
  }

  /// set — просьба ядру; ответ — уже новое состояние.
  Future<void> _set(String action, [String value = '']) async {
    setState(() {
      busy = true;
      said = null;
    });
    try {
      final fresh = await core.set(action, value);
      if (mounted) setState(() => settings = fresh);
    } on CoreError catch (failure) {
      _trouble(failure.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _markSaved(bool saved) async {
    try {
      final fresh = await core.set('provider-saved', saved ? 'on' : 'off');
      if (mounted) setState(() => settings = fresh);
    } on CoreError catch (failure) {
      _trouble(failure.message);
    }
  }

  /// Провайдер: проверка ядром и сохранение — одна просьба (mobile.Prepare).
  Future<ProviderAnswer?> _install(ProviderRequest one) async {
    setState(() {
      busy = true;
      said = null;
    });
    try {
      final answer = await core.installProvider(one);
      if (answer != null && answer.ok) {
        // Проверен настоящим запросом: отметка ядру и НОВОЕ состояние, чтобы
        // первый запуск закрылся сразу (ok=true).
        final fresh = await core.set('provider-saved', 'on');
        if (mounted) setState(() => settings = fresh);
      }
      return answer;
    } on CoreError catch (failure) {
      _trouble(failure.message);
      return null;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Удалить ключ провайдера — ядро (mobile.Forget) и новое состояние.
  Future<void> _forget(String speech) async {
    setState(() {
      busy = true;
      said = null;
    });
    try {
      await core.set('provider-saved', 'off');
      final fresh = await core.forgetProvider(speech);
      if (mounted) setState(() => settings = fresh);
    } on CoreError catch (failure) {
      _trouble(failure.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _trouble(String text) {
    if (!mounted) return;
    setState(() => error = text);
  }

  /// Запись: кнопка. Сочетаний у телефона нет, поэтому это единственный путь
  /// из окна (и плитка в шторке — она зовёт то же самое).
  Future<void> _record() async {
    try {
      if (recording) {
        await platform.stop();
      } else {
        await platform.start();
      }
    } catch (failure) {
      _trouble('$failure');
    }
  }

  Future<void> _cancel() async {
    try {
      await platform.cancel();
    } catch (failure) {
      _trouble('$failure');
    }
  }

  bool get recording => last?.stage == DictationEventStage.recording;
  bool get transcribing => last?.stage == DictationEventStage.transcribing;

  Map<String, dynamic> get view => settings ?? const <String, dynamic>{};

  /// Провайдер выбран? Так же, как это видит ядро: ключ Groq или свой адрес.
  bool get stored {
    final groq = view['groq_key_set'] == true;
    final api = ((view['speech_url'] as String?) ?? '').trim().isNotEmpty;
    return groq || api;
  }

  /// Провайдер настроен по-настоящему: выбран и проверен запросом.
  ///
  /// Ссылка-конфиг и «Свой провайдер» в настройках дозаполняют адрес и модель
  /// ДО проверки — без отметки первый запуск показал бы их как готового
  /// провайдера, и ни ключ, ни модель никто бы не проверил.
  bool get configured => stored && providerChecked(view);

  @override
  Widget build(BuildContext context) {
    final now = settings;
    // Программа уже подписей дала (тема, язык, навигатор). Экран телефона
    // проверяют и прямо, без программы (service_detail_test): тогда эти
    // обёртки даём сами — без них первый кадр падал бы вместо списка.
    if (Localizations.of<MaterialLocalizations>(
          context,
          MaterialLocalizations,
        ) ==
        null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ru'),
        home: _body(context, now),
      );
    }
    return _body(context, now);
  }

  /// _body — сам экран (без своих обёрток: их дала программа или MaterialApp
  /// выше).
  Widget _body(BuildContext context, Map<String, dynamic>? now) =>
      _scaffold(now);

  Widget _scaffold(Map<String, dynamic>? now) => Scaffold(
    appBar: AppBar(
      title: const Text('Диктовка'),
      actions: [
        if (transcribing)
          const Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(child: Text('Расшифровываю…')),
          ),
      ],
    ),
    body: switch ((now, error)) {
      (_, final String trouble) when trouble.isNotEmpty => _Trouble(
        said: trouble,
        again: _reload,
      ),
      (null, _) => const Center(child: CircularProgressIndicator()),
      (final Map<String, dynamic> state, _) => ListView(
        // A new list when the first run closes: the main screen opens at the
        // top, not scrolled to where «Проверить и сохранить» was.
        key: ValueKey<bool>(configured || _onboarded),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (!configured && !_onboarded)
            _FirstRun(
              core: core,
              busy: busy,
              install: _install,
              onDone: () {
                if (mounted) setState(() => _onboarded = true);
              },
            )
          else ...[
            _RecordCard(
              recording: recording,
              transcribing: transcribing,
              last: last,
              record: _record,
              cancel: _cancel,
            ),
            _Permissions(
              state: permissions,
              ask: _ask,
              keyboards: _openKeyboards,
            ),
            _Settings(
              state: state,
              busy: busy,
              set: _set,
              forget: _forget,
              reinstall: _install,
              markSaved: _markSaved,
              sharing: _sharing,
              toggleShare: () => setState(() => _sharing = !_sharing),
              share: LinkShareCard(core: core),
              core: core,
            ),
            _History(core: core),
          ],
        ],
      ),
    },
  );
}

/// Отказ ядра во весь экран.
class _Trouble extends StatelessWidget {
  const _Trouble({required this.said, required this.again});
  final String said;
  final VoidCallback again;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 40),
          const SizedBox(height: 12),
          Text(said, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          OutlinedButton(onPressed: again, child: const Text('Ещё раз')),
        ],
      ),
    ),
  );
}

// ── разделы ────────────────────────────────────────────────────────────────

/// Подпись раздела — та же, что в окне Windows.
class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 22, 16, 6),
    child: Text(
      text,
      style: KitsType.of(
        context,
        weight: FontWeight.w600,
      ).copyWith(letterSpacing: 0.6),
    ),
  );
}

/// Первый запуск: чем разбирать — ключом Groq или своим провайдером.
///
/// Сам «Свой провайдер» — в own_provider.dart: тот же экран стоит в настройках,
/// и второй такой разошёлся бы с первым. Проверка и сохранение — одна просьба
/// ядру (mobile.Prepare): сервис отвечает принять или отказать, и отказанный
/// провайдер в настройки не попадает. Фразу для человека пишет ядро, окно её
/// показывает. Принято — первый запуск закрывается сразу (ok=true).
class _FirstRun extends StatelessWidget {
  const _FirstRun({
    required this.core,
    required this.busy,
    required this.install,
    required this.onDone,
  });

  final DictationCore core;
  final bool busy;
  final Future<ProviderAnswer?> Function(ProviderRequest one) install;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Heading('Первый запуск'),
        OwnProviderScreen(core: core, install: install, onDone: onDone),
      ],
    ),
  );
}

/// Запись и итог последней диктовки — кнопками, без сочетаний.
class _RecordCard extends StatelessWidget {
  const _RecordCard({
    required this.recording,
    required this.transcribing,
    required this.last,
    required this.record,
    required this.cancel,
  });

  final bool recording;
  final bool transcribing;
  final DictationEvent? last;
  final VoidCallback record;
  final VoidCallback cancel;

  /// Текст последней диктовки: он же уже вставлен в поле или в буфер.
  String get _text {
    final now = last;
    if (now == null) return '';
    if (now.name == DictationEvent.insertedName) return now.text;
    if (now.stage == DictationEventStage.done) return now.text;
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final stability = last;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: KitsButton(
                  label: recording
                      ? 'Готово'
                      : transcribing
                      ? 'Расшифровываю…'
                      : 'Записать',
                  iconContent: Icon(
                    recording ? Icons.stop_rounded : Icons.mic_rounded,
                  ),
                  variant: recording
                      ? KitsButtonVariant.primary
                      : KitsButtonVariant.secondary,
                  block: true,
                  disabled: transcribing,
                  onClick: record,
                ),
              ),
              if (recording) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: KitsButton(
                    label: 'Отмена',
                    variant: KitsButtonVariant.danger,
                    block: true,
                    onClick: cancel,
                  ),
                ),
              ],
            ],
          ),
          if (recording && stability != null) ...[
            const SizedBox(height: 8),
            Text(
              'Записываю · ${_clock(stability.seconds)}',
              textAlign: TextAlign.center,
            ),
          ],
          if (stability != null &&
              stability.stage == DictationEventStage.failed) ...[
            const SizedBox(height: 8),
            Text(
              stability.trouble.isEmpty ? 'Не вышло' : stability.trouble,
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_text.isNotEmpty) ...[
            const SizedBox(height: 12),
            SelectableText(_text, key: const Key('phone-last-text')),
          ],
        ],
      ),
    );
  }
}

/// Время записи «0:07» — как на плашке Windows.
String _clock(double seconds) {
  final whole = seconds.round();
  return '${whole ~/ 60}:${(whole % 60).toString().padLeft(2, '0')}';
}

/// Разрешения: микрофон обязателен, остальные — для удобства.
class _Permissions extends StatelessWidget {
  const _Permissions({
    required this.state,
    required this.ask,
    required this.keyboards,
  });

  final DictationPermissions state;
  final Future<void> Function(String what) ask;

  /// Экран «Клавиатуры» — для голосовой клавиатуры (#8550).
  final Future<void> Function() keyboards;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const _Heading('Разрешения'),
      _permission(
        context,
        'Микрофон',
        'без него записи нет',
        state.microphone,
        'microphone',
      ),
      _permission(
        context,
        'Поверх других приложений',
        'плашка «Стоп» во время записи',
        state.overlay,
        'overlay',
      ),
      _permission(
        context,
        'Вставка текста',
        'набор в чужом поле через «Специальные возможности»',
        state.accessibility,
        'accessibility',
      ),
      _permission(
        context,
        'Уведомления',
        'служба записи и «Скопировано»',
        state.notifications,
        'notifications',
      ),
      // Клавиатура — здесь же, у экранов разрешений, а не своим разделом:
      // своя раскладка под каждым разрешением вытесняла из поля зрения
      // настройки у низа окна телефона.
      _permission(
        context,
        'Голосовая клавиатура',
        'Диктовка (голос): в Gboard глобус или долгий пробел → Диктовка (голос)',
        state.keyboard,
        'ime',
      ),
    ],
  );

  Widget _permission(
    BuildContext context,
    String title,
    String note,
    bool granted,
    String what,
  ) => ListTile(
    title: Text(title),
    subtitle: Text(note),
    // Клавиатура — не разрешение: включена она или нет, система окну не
    // говорит, а включить её можно только на своём экране. Поэтому у неё
    // кнопка «Включить» вместо галочки.
    trailing: what == 'ime'
        ? TextButton(
            onPressed: () => keyboards(),
            child: const Text('Включить'),
          )
        : granted
        ? const Icon(Icons.check_circle_outline)
        : TextButton(
            onPressed: () => ask(what),
            child: const Text('Разрешить'),
          ),
  );
}

/// Настройки: язык, чем разбирать, ключ Groq, удаление.
class _Settings extends StatelessWidget {
  const _Settings({
    required this.state,
    required this.busy,
    required this.set,
    required this.forget,
    required this.reinstall,
    required this.markSaved,
    required this.sharing,
    required this.toggleShare,
    required this.share,
    required this.core,
  });

  final Map<String, dynamic> state;
  final bool busy;
  final Future<void> Function(String action, [String value]) set;
  final Future<void> Function(String speech) forget;
  final Future<ProviderAnswer?> Function(ProviderRequest one) reinstall;

  /// Поставить или снять отметку «провайдер проверен».
  final Future<void> Function(bool saved) markSaved;

  /// Сборка ссылки-конфига открыта.
  final bool sharing;
  final VoidCallback toggleShare;

  /// Кнопка «Скопировать ссылку-конфиг» и тумблер «с ключом».
  final Widget share;

  /// Ядро: экран «Своего провайдера» в настройках говорит с ним сам.
  final DictationCore core;

  /// Язык: пустой в настройках значит русский (так решено в Go).
  String get language {
    final value = (state['speech_language'] as String? ?? '').trim();
    return value.isEmpty ? 'ru' : value;
  }

  String get speech => (state['speech'] as String? ?? '').trim();

  bool get groqSet => state['groq_key_set'] == true;

  @override
  Widget build(BuildContext context) {
    final codes = <String>[
      'ru',
      'en',
      if (language != 'ru' && language != 'en') language,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Heading('Распознавание'),
        ListTile(
          title: const Text('Язык'),
          subtitle: Text(language == 'ru' ? 'Русский' : 'English'),
          trailing: DropdownButton<String>(
            value: language,
            onChanged: busy
                ? null
                : (chosen) {
                    if (chosen != null && chosen != language) {
                      set('speech-language', chosen);
                    }
                  },
            items: [
              for (final code in codes)
                DropdownMenuItem(
                  value: code,
                  child: Text(code == 'ru' ? 'Русский' : 'English'),
                ),
            ],
          ),
        ),
        ListTile(
          title: const Text('Ключ Groq'),
          subtitle: Text(groqSet ? 'сохранён' : 'не задан'),
          trailing: KitsButton(
            label: groqSet ? 'Удалить' : 'Вписать',
            variant: groqSet
                ? KitsButtonVariant.danger
                : KitsButtonVariant.secondary,
            disabled: busy,
            onClick: groqSet ? () => forget('groq') : () => _askGroq(context),
          ),
        ),
        ListTile(
          title: const Text('Свой провайдер'),
          subtitle: Text(_ownNote),
          trailing: KitsButton(
            label: _ownHasKey ? 'Удалить' : 'Вписать',
            variant: _ownHasKey
                ? KitsButtonVariant.danger
                : KitsButtonVariant.secondary,
            disabled: busy,
            onClick: _ownHasKey ? () => forget('api') : () => _askOwn(context),
          ),
        ),
        // Ссылка-конфиг: отдать настройку другому человеку одной строкой.
        // Собирает ядро, ключ — только если человек тумблер включил.
        ListTile(
          title: const Text('Передать настройку'),
          subtitle: const Text('ссылка-конфиг: настройка одной строкой'),
          trailing: KitsButton(
            label: sharing ? 'Свернуть' : 'Ссылка-конфиг',
            variant: KitsButtonVariant.secondary,
            disabled: busy || !(providerChecked(state) || speech.isNotEmpty),
            onClick: toggleShare,
          ),
        ),
        if (sharing)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: share,
          ),
        if (speech.isNotEmpty)
          ListTile(
            title: const Text('Чем разбирать'),
            subtitle: Text(state['speech_note'] as String? ?? speech),
          ),
      ],
    );
  }

  /// Есть ли у своего провайдера ключ по его адресу: адрес и модель после
  /// ссылки-конфига стоят, а ключа может и не быть.
  bool get _ownHasKey => state['speech_key_set'] == true;

  String get _ownNote {
    final url = (state['speech_url'] as String? ?? '').trim();
    if (url.isEmpty) return 'не задан';
    return url;
  }

  /// Ключ Groq: одно поле, проверка ядром и сохранение.
  Future<void> _askGroq(BuildContext context) async {
    final typed = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ключ Groq'),
        content: KitsTextField(
          label: 'Ключ',
          controller: typed,
          placeholder: 'ключ…',
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, typed.text.trim()),
            child: const Text('Проверить'),
          ),
        ],
      ),
    );
    if (entered == null || entered.isEmpty) return;
    await markSaved(false);
    await reinstall(ProviderRequest(speech: 'groq', key: entered));
  }

  /// Свой провайдер — тот же экран, что у первого запуска: ссылка-конфиг или
  /// адрес и ключ, потом модель из списка сервиса (own_provider.dart).
  Future<void> _askOwn(BuildContext context) async {
    final fresh = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Свой провайдер'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: OwnProviderScreen(
              core: core,
              install: reinstall,
              initial: ProviderSetup(
                name: _ownNote,
                url: (state['speech_url'] as String? ?? '').trim(),
                model: (state['speech_model'] as String? ?? '').trim(),
              ),
              saved: providerChecked(state),
              onSaved: markSaved,
              onDone: () => Navigator.pop(context, true),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
    if (fresh != true) return;
  }
}

/// Экран первого запуска телефона, открытый снаружи.
///
/// Живёт для проверок окна (test/service_detail_test.dart): сам `_FirstRun`
/// частичен — его зовёт `PhoneHome`, — а проверять надо ровно то, что человек
/// видит при отказе провайдера. Правил здесь нет: `install` — тот же мост к
/// ядру, что в работе.
@visibleForTesting
class PhoneFirstRunProbe extends StatelessWidget {
  const PhoneFirstRunProbe({
    super.key,
    required this.install,
    this.onDone,
    this.core,
  });

  final Future<ProviderAnswer?> Function(ProviderRequest one) install;
  final VoidCallback? onDone;

  /// Ядро для ссылки и списка моделей. Не задано — ядро, которого нет: это
  /// честная ошибка словами, а не пустое окно.
  final DictationCore? core;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      // Раскладка как в работе (PhoneHome) — список на высоту окна: в
      // прокрутке без границ разделы делят бесконечную высоту, и большому
      // полю достаётся огромная высота, а нажатие уходит не туда.
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: <Widget>[
          _FirstRun(
            core: core ?? const MissingCore(),
            busy: false,
            install: install,
            onDone: onDone ?? () {},
          ),
        ],
      ),
    ),
  );
}

/// История заметок — из ядра (`notes`), свежие впереди.
class _History extends StatefulWidget {
  const _History({required this.core});
  final DictationCore core;

  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  List<Note>? notes;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final found = await widget.core.notes();
      if (!mounted) return;
      setState(() {
        notes = found;
        error = null;
      });
    } on CoreError catch (failure) {
      if (mounted) setState(() => error = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = notes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading('История'),
        if (error != null)
          ListTile(title: Text(error!), onTap: _load)
        else if (now == null)
          const ListTile(title: Text('Читаю…'))
        else if (now.isEmpty)
          const ListTile(
            title: Text('Пока пусто'),
            subtitle: Text('записанное появится здесь'),
          )
        else
          for (final note in now)
            ListTile(
              title: Text(
                note.text.isEmpty
                    ? (note.trouble.isEmpty ? 'не распознано' : note.trouble)
                    : note.text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  note.when,
                  if (note.length.isNotEmpty) note.length,
                  if (note.trouble.isNotEmpty && note.text.isNotEmpty)
                    note.trouble,
                ].join(' · '),
              ),
            ),
      ],
    );
  }
}
