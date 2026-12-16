// Ссылка-конфигурация провайдера на телефоне: разбор и сборка (Atlas #8550).
//
// ЧЕГО ЗДЕСЬ НЕТ. Разбора ссылки и решения «какая модель годится». Формат
// speech-provider://v1/…, прежнюю dictation://provider?…, «адрес только https»,
// «это не ссылка провайдера» разбирает ядро (internal/providercfg) — на
// телефоне действием `link-parse` (mobile/link.go), на Windows службой
// (POST /provider/link). Список моделей — тоже ядро (`models`, GET
// <адрес>/models, только распознавание): экран ничего не фильтрует.
//
// Здесь только его слова и его ответы: фразу отказа пишет Go, и окно её не
// переводит.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kits_ui/kits_ui.dart';

import 'core.dart';
import 'service_detail.dart';

/// Помечен ли провайдер проверенным по-настоящему.
///
/// Телефон держит отметку provider_saved в voice.json (просьба ядру
/// «set provider-saved on» или «off»). Зачем она: ссылка-конфиг и «Свой
/// провайдер» в настройках дозаполняют адрес и модель ДО проверки, и первый
/// запуск без отметки показал бы провайдера настроенным — ни проверки ключа,
/// ни списка моделей, и негодная модель всплыла бы посреди диктовки. Отметка
/// снимается при новом сохранении провайдера и при удалении ключа. Сами поля
/// voice.json она не трогает.
const String providerSavedKey = 'provider_saved';

/// Проверен ли настроенный провайдер: отметка из состояния ядра.
bool providerChecked(Map<String, dynamic> state) =>
    state[providerSavedKey] == 'on';

/// Install from before the mark (#8550): no mark at all, but a provider with
/// a stored key — it was checked when it was saved. Read once at start, so an
/// update does not send the person back to the first run.
bool providerFromBeforeMark(Map<String, dynamic> state) {
  final mark = (state[providerSavedKey] as String?) ?? '';
  if (mark.isNotEmpty) return false;
  return state['speech_key_set'] == true || state['groq_key_set'] == true;
}

/// Что уже стоит в настройках: адрес и модель проверенного провайдера.
///
/// Нужно настройкам: там «Свой провайдер» — не первый запуск, и человек
/// меняет модель или ключ у того, что работает. Без этого экран открывался бы
/// с пустой ссылкой и с нуля.
class ProviderSetup {
  const ProviderSetup({this.name = '', this.url = '', this.model = ''});

  final String name;
  final String url;
  final String model;

  bool get empty => url.trim().isEmpty;
}

/// «Свой провайдер»: сперва готовая ссылка-конфиг или адрес с ключом, потом
/// модель — из списка, который сервис назвал сам.
class _OwnProvider extends StatefulWidget {
  const _OwnProvider({
    required this.core,
    required this.install,
    required this.linkField,
    this.initial = const ProviderSetup(),
    this.onDone,
    this.saved = false,
    this.onSaved,
  });

  /// Что уже стоит в настройках (пусто — первый запуск).
  final ProviderSetup initial;

  /// Поле ссылки держит держатель экрана: вставить из буфера — это его
  /// значение, а у поля кита свой контроллер, которого снаружи не видно.
  final TextEditingController linkField;

  final DictationCore core;
  final Future<ProviderAnswer?> Function(ProviderRequest one) install;
  final VoidCallback? onDone;

  /// У провайдера в настройках есть отметка «проверен».
  final bool saved;

  /// Отметку поставили (true) или сняли (false) — ядру.
  final Future<void> Function(bool saved)? onSaved;

  @override
  State<_OwnProvider> createState() => _OwnProviderState();
}

class _OwnProviderState extends State<_OwnProvider> {
  static const String _groqModel = 'whisper-large-v3-turbo';

  /// Шаг: 0 — ссылка или адрес и ключ, 1 — модель.
  int step = 0;

  /// Как настраивают: groq, link (ссылка-конфиг) или manual (адрес и ключ).
  String mode = 'link';

  /// Что вписано. Строки, а не TextEditingController: поля кита хранят текст
  /// сами и отдают его onChanged, а экрану он нужен в нескольких местах —
  /// разбору, проверке, шагу модели. Ссылку в поле кладёт вставка из буфера:
  /// текст поля задаётся его состоянием формы (KitsFieldState).
  String linkText = '';
  String urlText = '';
  String keyText = '';
  String manualText = '';

  /// Разобранная ядром ссылка; null — ещё не разбирали.
  ProviderLink? parsed;

  /// Список моделей от ядра и адрес, у которого его спросили.
  ProviderModels? models;
  String modelsFor = '';

  /// Модель, выбранная из списка.
  String? selected;
  bool asking = false;
  String? modelsTrouble;
  ProviderAnswer? answer;
  String? error;

  /// Идёт «Проверить и сохранить»: кнопка показывает ожидание, а не даёт
  /// нажать дважды (первый запуск вдруг ещё не закрыт — стал бы второй запрос).
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final current = widget.initial;
    if (current.empty) return;
    // Проверенный провайдер открывается на шаге модели с тем адресом и
    // моделью, какие стоят, — а не с пустой ссылкой и с нуля. К адресу и
    // ключу — кнопкой «Назад».
    step = 1;
    mode = 'manual';
    urlText = current.url;
    parsed = ProviderLink(
      name: current.name,
      url: current.url,
      model: current.model,
    );
    selected = current.model.trim().isEmpty ? null : current.model.trim();
    models = const ProviderModels();
  }

  bool get _own => mode != 'groq';

  /// Годится ли шаг 1.
  bool get _ready1 => switch (mode) {
    'groq' => keyText.trim().isNotEmpty,
    'link' => parsed?.ok == true,
    _ => urlText.trim().isNotEmpty && keyText.trim().isNotEmpty,
  };

  /// Вписанная руками модель, иначе выбранная из списка.
  String get _model =>
      manualText.trim().isNotEmpty ? manualText.trim() : (selected ?? '');

  /// Список моделей спрашивали у ТЕКУЩЕГО адреса (шаг назад и другой адрес —
  /// другой сервис).
  bool get _modelsCurrent =>
      models != null && modelsFor == (parsed?.url ?? urlText).trim();

  /// Модели, которые предлагает ядро (пусто, если список от другого адреса).
  List<String> get _offered =>
      _modelsCurrent ? (models?.offered ?? const <String>[]) : const <String>[];

  /// Модель руками — только если списка нет (с причиной) и ссылка модель не
  /// принесла.
  bool get _manualNeeded => _offered.isEmpty && selected == null;

  bool get _ready2 => _model.isNotEmpty;

  /// Шаг 1 → шаг 2: спросить у ядра список моделей этого адреса.
  Future<void> _next() async {
    final address = (parsed?.url ?? urlText).trim();
    setState(() {
      error = null;
      answer = null;
      step = 1;
      // Ссылка принесла модель — она выбрана заранее.
      final fromLink = (parsed?.model ?? '').trim();
      selected = fromLink.isEmpty ? null : fromLink;
      manualText = '';
    });
    await _askModels(address);
  }

  Future<void> _pasteLink() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = (data?.text ?? '').trim();
    if (!mounted) return;
    if (text.isEmpty) {
      setState(() => error = 'В буфере нет текста: скопируйте ссылку-конфиг.');
      return;
    }
    widget.linkField.text = text;
    linkText = text;
    await _parse();
  }

  Future<void> _parse() async {
    final raw = linkText.trim();
    if (raw.isEmpty) {
      setState(
        () => error = 'Пришлите ссылку-конфиг: её вставляют одной строкой.',
      );
      return;
    }
    setState(() {
      asking = true;
      error = null;
      answer = null;
    });
    try {
      final read = await widget.core.parseProviderLink(raw);
      if (!mounted) return;
      setState(() {
        parsed = read;
        error = read.ok ? null : read.note;
      });
      // The core has put the link's address and key into settings: an
      // explicit «off» tells this apart from an install made before the mark
      // (providerFromBeforeMark), which counts as checked.
      if (read.ok) await widget.core.set('provider-saved', 'off');
    } on CoreError catch (failure) {
      if (mounted) setState(() => error = failure.message);
    } finally {
      if (mounted) setState(() => asking = false);
    }
  }

  Future<void> _askModels(String address) async {
    setState(() {
      asking = true;
      modelsTrouble = null;
    });
    try {
      final found = ProviderModels.of(await widget.core.ask('models', address));
      if (!mounted) return;
      setState(() {
        models = found;
        modelsFor = address;
      });
    } on CoreError catch (failure) {
      if (mounted) setState(() => modelsTrouble = failure.message);
    } catch (_) {
      if (mounted) {
        setState(() => modelsTrouble = 'Список моделей получить не удалось.');
      }
    } finally {
      if (mounted) setState(() => asking = false);
    }
  }

  /// Почему модели нет в списке. Пусто — нужен выбор из списка.
  String get _modelsWhy {
    if (asking) return 'Спрашиваю у сервиса, какие модели он предлагает…';
    final trouble = modelsTrouble ?? '';
    if (trouble.isNotEmpty) return '$trouble Модель можно вписать вручную.';
    final note = _modelsCurrent ? (models?.note ?? '') : '';
    if (note.isNotEmpty) return '$note Модель можно вписать вручную.';
    if (_offered.isEmpty && selected == null) {
      return 'Сервис не назвал моделей распознавания. Модель можно вписать '
          'вручную: например $_groqModel.';
    }
    return '';
  }

  Future<void> _save() async {
    setState(() {
      error = null;
      answer = null;
    });
    try {
      // Ссылка уже лежит в настройках (разбор ядром вставил адрес и модель):
      // отсюда уходят только ключ и модель. Адрес и ключ — те, что вписали.
      final saved = await widget.install(
        ProviderRequest(
          speech: _own ? 'api' : 'groq',
          url: mode == 'manual' ? urlText.trim() : '',
          model: _own ? _model : '',
          key: keyText.trim(),
        ),
      );
      if (!mounted) return;
      setState(() => answer = saved);
      if (saved != null && saved.ok) {
        // Проверено настоящим запросом: отметка — ядру, и только после успеха.
        await widget.onSaved?.call(true);
        widget.onDone?.call();
      }
    } on CoreError catch (failure) {
      if (mounted) setState(() => error = failure.message);
    }
  }

  Future<void> _back() async {
    // Шаг назад — и отметка снята: провайдер в настройках стоит, но не
    // проверен, и «Проверить и сохранить» снова обязателен.
    await widget.onSaved?.call(false);
    if (mounted) setState(() => step = 0);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Чем разбирать речь. Ключ уходит только в сервис, который вы '
        'выберете: на телефон он не сохраняется в открытом виде.',
      ),
      const SizedBox(height: 12),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'groq', label: Text('Groq')),
          ButtonSegment(value: 'link', label: Text('Свой провайдер')),
        ],
        selected: {mode == 'groq' ? 'groq' : 'link'},
        onSelectionChanged: (chosen) => setState(() {
          mode = chosen.first;
          step = 0;
          answer = null;
          error = null;
        }),
      ),
      const SizedBox(height: 12),
      if (step == 0) ..._firstStep() else ..._secondStep(),
    ],
  );

  List<Widget> _firstStep() {
    if (mode == 'groq') {
      return <Widget>[
        KitsTextField(
          label: 'Ключ Groq',
          placeholder: 'ключ…',
          onChanged: (value) => setState(() {
            keyText = value;
            answer = null;
          }),
        ),
        const SizedBox(height: 16),
        KitsButton(
          label: 'Проверить и сохранить',
          variant: KitsButtonVariant.primary,
          block: true,
          loading: busy,
          disabled: !_ready1,
          onClick: _save,
        ),
        ..._said(),
      ];
    }
    final own = parsed;
    return <Widget>[
      KitsTextField(
        label: 'Ссылка-конфиг',
        hint: own?.format.isNotEmpty == true
            ? own!.format
            : 'speech-provider://v1/…',
        disabled: asking,
        onChanged: (value) => setState(() {
          linkText = value;
          parsed = null;
          answer = null;
          error = null;
        }),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          KitsButton(
            label: 'Вставить из буфера',
            variant: KitsButtonVariant.secondary,
            size: KitsButtonSize.sm,
            disabled: asking,
            onClick: _pasteLink,
          ),
          if (own == null || !own.ok)
            KitsButton(
              label: 'Разобрать ссылку',
              variant: KitsButtonVariant.secondary,
              size: KitsButtonSize.sm,
              loading: asking,
              onClick: _parse,
            ),
        ],
      ),
      if (own != null && own.ok) ...[
        const SizedBox(height: 10),
        _LinkCard(link: own),
      ],
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: Text(
              mode == 'manual' ? 'Адрес и ключ' : 'Или адрес и ключ',
              style: KitsType.of(context, weight: FontWeight.w600),
            ),
          ),
          if (mode != 'manual')
            KitsButton(
              label: 'Вписать',
              variant: KitsButtonVariant.quiet,
              size: KitsButtonSize.sm,
              onClick: () => setState(() {
                mode = 'manual';
                answer = null;
              }),
            ),
        ],
      ),
      if (mode == 'manual') ...[
        const SizedBox(height: 6),
        KitsTextField(
          label: 'Адрес API',
          hint: 'https://существующий-сервис/v1',
          onChanged: (value) => setState(() {
            urlText = value;
            answer = null;
          }),
        ),
        const SizedBox(height: 10),
        KitsTextField(
          label: 'Ключ',
          onChanged: (value) => setState(() {
            keyText = value;
            answer = null;
          }),
        ),
      ],
      const SizedBox(height: 16),
      KitsButton(
        label: mode == 'manual' ? 'Далее' : 'Разобрать и выбрать модель',
        variant: KitsButtonVariant.primary,
        block: true,
        loading: busy || asking,
        disabled: !_ready1 || asking,
        onClick: _next,
      ),
      ..._said(),
    ];
  }

  List<Widget> _secondStep() {
    final offered = _offered;
    final why = _modelsWhy;
    return <Widget>[
      if (parsed != null && parsed!.ok) _LinkCard(link: parsed!),
      if (mode == 'manual' && urlText.trim().isNotEmpty)
        SelectableText(urlText.trim()),
      const SizedBox(height: 12),
      KitsTextField(
        label: 'Ключ',
        // Ссылка с ключом — ключ уже в хранилище ядра; пустое поле его не
        // трогает (так же, как у окна Windows).
        hint: parsed?.hasKey == true ? 'ключ из ссылки уже сохранён' : '',
        onChanged: (value) => setState(() {
          keyText = value;
          answer = null;
        }),
      ),
      const SizedBox(height: 12),
      Text('Модель', style: KitsType.of(context, weight: FontWeight.w600)),
      const SizedBox(height: 6),
      if (asking) const LinearProgressIndicator(minHeight: 2),
      if (!asking && offered.isNotEmpty)
        KitsSelect(
          key: const Key('own-model'),
          sections: <KitsSelectSection>[
            KitsSelectSection(
              options: <KitsSelectOption>[
                for (final one in offered)
                  KitsSelectOption(id: one, label: one),
              ],
            ),
          ],
          value: selected,
          placeholder: 'Выберите модель',
          onChanged: (chosen) => setState(() {
            selected = chosen;
            manualText = '';
            answer = null;
          }),
        ),
      // The service list may miss a working model (the router does not list
      // groq/whisper-large-v3-turbo): typing a model is always possible.
      if (!asking) ...[
        KitsTextField(
          label: _manualNeeded ? 'Модель' : 'Или впишите модель',
          hint: 'например groq/$_groqModel',
          onChanged: (value) => setState(() {
            manualText = value;
            answer = null;
          }),
        ),
        const SizedBox(height: 8),
      ],
      if (why.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          why,
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
      const SizedBox(height: 16),
      KitsButton(
        label: 'Проверить и сохранить',
        variant: KitsButtonVariant.primary,
        block: true,
        loading: busy,
        disabled: !_ready2,
        onClick: _save,
      ),
      const SizedBox(height: 8),
      KitsButton(
        label: 'Назад',
        variant: KitsButtonVariant.quiet,
        size: KitsButtonSize.sm,
        onClick: _back,
      ),
      ..._said(),
    ];
  }

  List<Widget> _said() => <Widget>[
    if (error != null) ...[
      const SizedBox(height: 12),
      Text(
        error!,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ],
    if (answer != null && !answer!.ok) ...[
      const SizedBox(height: 12),
      // Наши слова (что это значит и что делать) и следом настоящая причина
      // из тела ответа сервиса — «model … is not granted to …». Тело приходит
      // полем detail уже коротким и без ключа (#8539); нет его — только наши
      // слова.
      Text(answer!.note),
      if (serviceDetailLine(answer!.detail).isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          serviceDetailLine(answer!.detail),
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ],
  ];
}

/// Ссылка разобрана: что в ней пришло — словами, без ключа.
class _LinkCard extends StatelessWidget {
  const _LinkCard({required this.link});

  final ProviderLink link;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (link.name.isNotEmpty) Text(link.name),
          if (link.url.isNotEmpty) SelectableText(link.url),
          if (link.model.isNotEmpty) Text('Модель: ${link.model}'),
          Text(link.hasKey ? 'Ключ: в ссылке' : 'Ключ: не в ссылке'),
        ],
      ),
    ),
  );
}

/// Экран «Свой провайдер» снаружи — для проверок окна и настроек.
@visibleForTesting
class PhoneOwnProviderProbe extends StatelessWidget {
  const PhoneOwnProviderProbe({
    super.key,
    required this.core,
    required this.install,
    this.onDone,
    this.saved = false,
  });

  final DictationCore core;
  final Future<ProviderAnswer?> Function(ProviderRequest one) install;
  final VoidCallback? onDone;
  final bool saved;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: OwnProviderScreen(
          core: core,
          install: install,
          onDone: onDone,
          saved: saved,
        ),
      ),
    ),
  );
}

/// «Свой провайдер» — тот же экран для держателя (phone.dart): у первого
/// запуска и у настроек он один, а второй такой разошёлся бы с первым на
/// первой правке пути.
///
/// Значение поля ссылки держит держатель ([OwnProviderScreen.linkField]), а
/// экран читает его при разборе и вставке.
class OwnProviderScreen extends StatelessWidget {
  OwnProviderScreen({
    super.key,
    required this.core,
    required this.install,
    this.initial = const ProviderSetup(),
    this.onDone,
    this.saved = false,
    this.onSaved,
  });

  final DictationCore core;
  final Future<ProviderAnswer?> Function(ProviderRequest one) install;
  final ProviderSetup initial;
  final VoidCallback? onDone;
  final bool saved;
  final Future<void> Function(bool saved)? onSaved;

  /// Поле «Ссылка-конфиг».
  final TextEditingController linkField = TextEditingController();

  @override
  Widget build(BuildContext context) => _OwnProvider(
    core: core,
    install: install,
    linkField: linkField,
    initial: initial,
    onDone: onDone,
    saved: saved,
    onSaved: onSaved,
  );
}

/// Ссылка-конфигурация на телефоне: собрать и положить в буфер обмена.
///
/// Собирает ядро (`link-share`): провайдер — тот, каким дышит диктовка, ключ —
/// только если человек переключил тумблер. По умолчанию ссылка без ключа: её
/// показывают, пересылают и кладут в журнал, и переключатель стоит рядом с
/// предупреждением, а не прячется.
class LinkShareCard extends StatefulWidget {
  const LinkShareCard({super.key, required this.core});

  /// «Ссылка скопирована» — эти слова ищет и проверка экрана.
  static const String copiedNote = 'Ссылка-конфиг скопирована';

  final DictationCore core;

  @override
  State<LinkShareCard> createState() => _LinkShareCardState();
}

/// «Ссылка скопирована вместе с ключом» — и предупреждение следом.
const String copiedSecretNote =
    'Ссылка-конфиг скопирована — вместе с ключом: не пересылайте её '
    'никому, кроме того, кому доверяете ключ.';

class _LinkShareCardState extends State<LinkShareCard> {
  /// Тумблер «с ключом»: по умолчанию выключен.
  bool withKey = false;
  bool busy = false;
  String? said;
  String? trouble;

  Future<void> _copy() async {
    setState(() {
      busy = true;
      said = null;
      trouble = null;
    });
    try {
      final made = await widget.core.shareProviderLink(withKey: withKey);
      if (!mounted) return;
      if (!made.made) {
        setState(
          () =>
              trouble = made.note.isEmpty ? 'Ссылка не собралась.' : made.note,
        );
        return;
      }
      await Clipboard.setData(ClipboardData(text: made.link));
      if (!mounted) return;
      setState(
        () => said = withKey ? copiedSecretNote : LinkShareCard.copiedNote,
      );
    } on CoreError catch (failure) {
      if (mounted) setState(() => trouble = failure.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          // Выключатель не сжимается: у него внутри ряд с подписью, и в
          // ужимающемся месте он остался бы без размера.
          SizedBox(
            width: 132,
            child: KitsSwitch(
              key: const Key('link-with-key'),
              label: 'С ключом',
              value: withKey,
              disabled: busy,
              onChanged: (chosen) => setState(() {
                withKey = chosen;
                said = null;
              }),
            ),
          ),
          const SizedBox(width: 8),
          // Предупреждение рядом с выключателем и само уступает место: в узком
          // окне длинная строка иначе выпихивает ряд за край.
          Expanded(
            child: Text(
              withKey
                  ? 'В ссылке будет ключ: кто её получит, тот сможет тратить '
                        'ваш ключ. Пересылайте только тому, кому доверяете ключ.'
                  : 'Ключ в ссылку не попадёт: получатель впишет свой.',
              style: TextStyle(
                fontSize: 12,
                color: withKey
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      KitsButton(
        label: 'Скопировать ссылку-конфиг',
        variant: KitsButtonVariant.secondary,
        block: true,
        loading: busy,
        disabled: busy,
        onClick: _copy,
      ),
      if (said != null) ...[const SizedBox(height: 8), Text(said!)],
      if (trouble != null) ...[
        const SizedBox(height: 8),
        Text(
          trouble!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ],
    ],
  );
}
