// Какая платформа под окном — и что умеет Windows.
//
// Интерфейс один и живёт в platform_contract.dart. Здесь две вещи: та самая
// дверь, через которую окно спрашивает «что умеет эта система»
// ([DictationPlatformScope], [platformFor]), и реализация Windows. Телефон
// подключается файлом platform_android.dart — только на Android.
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'platform_contract.dart';

export 'platform_contract.dart';

/// Окно Windows: системное умение держит Go-значок и служба, окну звать нечего.
///
/// Микрофон, сочетание клавиш и вставка текста — у значка (`cmd/tray`) и службы
/// (`internal/dictpaster`). Окно только показывает состояние: поэтому запись
/// отсюда не начинается — её начинает значок по сочетанию.
class WindowsDictationPlatform implements DictationPlatform {
  const WindowsDictationPlatform();

  @override
  String get name => 'Windows';

  /// Ядро Windows — программа рядом с окном (`meetdigest-core models`): она
  /// умеет список моделей. Нет программы — список не придёт, и окно впишет
  /// модель руками.
  @override
  bool get hasModels => true;

  @override
  bool get hasHotkeys => true;

  @override
  Future<bool> microphoneAllowed() async => true;

  @override
  Future<void> start() async =>
      throw StateError('запись начинает значок диктовки');

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {}

  @override
  Future<double> level() async => 0;

  @override
  Stream<DictationEvent> get events => const Stream<DictationEvent>.empty();

  @override
  Future<void> attach(DictationDecision Function() decide) async {}

  @override
  Future<void> verdict(DictationVerdict verdict) async {}

  @override
  Future<DictationPermissions> permissions() async =>
      const DictationPermissions(microphone: true);

  @override
  Future<bool> ask(String what) async => true;

  @override
  Future<void> openSettings(String what) async {}

  /// Голосовой клавиатуры «Диктовки» на Windows нет: там диктовка — сочетание
  /// клавиш (#8550-B). Просьба молчит, как и остальные неведомые шаги, а экран
  /// раздела «Клавиатура» ставит только телефон.
  @override
  Future<void> openImeSettings() async {}

  @override
  Future<InsertResult> insertText(
    String text, {
    DictationInsert mode = DictationInsert.insert,
  }) async => throw DictationPlatformNotSupported('вставка текста на Windows');
}

/// Как завести платформу Android. null — файл не подключён.
DictationPlatform Function()? _android;

/// Подключить платформу телефона (main.dart, только на Android).
///
/// Почему не import прямо здесь: пакет плагина знает про Android, и импорт
/// втянул бы его в окно Windows — в сборку, которой он не нужен и которую
/// проверяет свой CI. Поэтому подключают один раз при запуске.
void installAndroid(DictationPlatform Function() make) => _android = make;

/// Отключить — для проверок, чтобы соседняя проверка не увидела Android.
void uninstallAndroid() => _android = null;

/// Выбрать платформу по системе.
DictationPlatform platformFor() {
  if (Platform.isAndroid) {
    final made = _android;
    if (made == null) {
      throw StateError('платформа Android не подключена: позови installAndroid');
    }
    return made();
  }
  return const WindowsDictationPlatform();
}

/// Платформа системы — для экранов.
///
/// Внутри `MaterialApp` лежит `DictationRoot`, и он кладёт сюда то, что окно
/// просит у системы (микрофон, запись, сочетания). Экраны спрашивают через
/// `DictationPlatformScope.of(context)` и не знают, Windows под ними или телефон.
class DictationPlatformScope extends InheritedWidget {
  const DictationPlatformScope({
    super.key,
    required this.platform,
    required super.child,
  });

  final DictationPlatform platform;

  /// Платформа этой системы. Нет её под рукой — берём по системе: экран
  /// проверяется отдельно и дерева с корнем не строит.
  static DictationPlatform of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<DictationPlatformScope>()
          ?.platform ??
      platformFor();

  @override
  bool updateShouldNotify(DictationPlatformScope oldWidget) =>
      platform != oldWidget.platform;
}
