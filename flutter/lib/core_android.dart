// Ядро на телефоне: тот же договор, что у meetdigest-core.exe, только в процессе.
//
// На Windows окно запускает программу и читает её вывод; на телефоне отдельной
// программы нет — ядро на Go лежит в AAR (пакет mobile), и плагин системы зовёт
// его методом канала «call» с тем же аргументом, что стоит в командной строке
// ядра: «set speech api», «show», «notes». Одна форма вызова на обе системы —
// и правила, как и раньше, только в Go.
import 'dart:convert';

import 'package:flutter/services.dart';

import 'core.dart';

/// Имя канала ядра: тем же именем его заводит сторона Android
/// (MainActivity или плагин системы).
const String coreChannelName = 'dictation/core';

/// Ядро телефона: один вызов канала — один ответ ядра.
class AndroidCore implements DictationCore {
  AndroidCore({AskChannel? channel}) : _ask = channel ?? askThroughChannel;

  /// Чем спрашивать. В работе — канал; в проверках подставляется поддельный,
  /// чтобы видеть форму вызова и разбор ответа.
  final AskChannel _ask;

  @override
  Future<Map<String, dynamic>> show() => _parse(_ask('show'));

  @override
  Future<Map<String, dynamic>> set(String action, [String value = '']) =>
      _parse(_ask(value.isEmpty ? 'set $action' : 'set $action $value'));

  @override
  Future<Map<String, dynamic>> ask(String action, [String value = '']) =>
      _parse(_ask(value.isEmpty ? action : '$action $value'));

  /// Первый запуск: проверка ключа и сохранение провайдера — в ядре телефона
  /// (mobile.Prepare): службы диктовки там нет, и правило «что значит 403»
  /// остаётся в Go.
  ///
  /// Ответ ядра — объект ProviderResult (поля ok, kind, note, detail, proxy).
  /// Ошибка канала (пустой ключ, кривой адрес) — CoreError словами ядра: их
  /// писал Go, и окно их не переводит.
  @override
  Future<ProviderAnswer?> installProvider(ProviderRequest one) async {
    final String? answer;
    try {
      answer = await coreChannel.invokeMethod<String>(
        'prepare',
        jsonEncode(one.toJson()),
      );
    } on PlatformException catch (error) {
      throw CoreError(error.message ?? 'подготовка провайдера не удалась');
    }
    final text = (answer ?? '').trim();
    if (text.isEmpty) return null;
    final raw = jsonDecode(text);
    return raw is Map ? ProviderAnswer.of(raw.cast<String, dynamic>()) : null;
  }

  /// Удалить ключ провайдера (mobile.Forget): «groq» или «api».
  ///
  /// У Groq стираются ключ и запись провайдера, у своего — ключ по его адресу
  /// (или только адрес и модель, если адреса нет). Возвращает новое состояние.
  @override
  Future<Map<String, dynamic>> forgetProvider(String speech) async {
    final String? answer;
    try {
      answer = await coreChannel.invokeMethod<String>('forget', speech);
    } on PlatformException catch (error) {
      throw CoreError(error.message ?? 'удаление не удалось');
    }
    return decodeCoreAnswer(answer ?? '');
  }

  /// Разобрать ссылку-конфигурацию ядром телефона (mobile/link.go) и вставить
  /// её в настройки. Разбор — в Go: формат ссылки, «адрес только https»,
  /// «это не ссылка провайдера»; экран показывает фразу ядра как есть.
  @override
  Future<ProviderLink> parseProviderLink(String link) async =>
      ProviderLink.of(await _request(requestLinkParse, link));

  /// Собрать ссылку-конфигурацию из настроек ядром телефона. По умолчанию —
  /// без ключа: тумблер «с ключом» присылает отдельным словом.
  @override
  Future<ProviderLink> shareProviderLink({bool withKey = false}) async =>
      ProviderLink.of(
        await _request(requestLinkShare, withKey ? 'with-key' : ''),
      );

  /// _request — просьба, которая возвращает не состояние, а свой ответ
  /// (prepare, forget, link-parse, link-share): имя просьбы и аргумент.
  Future<Map<String, dynamic>> _request(String method, String argument) async {
    final String? answer;
    try {
      answer = await coreChannel.invokeMethod<String>(method, argument);
    } on PlatformException catch (error) {
      throw CoreError(error.message ?? 'ядро телефона не ответило');
    }
    return decodeCoreAnswer(answer ?? '');
  }

  /// Папки на телефоне выбирает системный диалог, и его показывает плагин.
  ///
  /// Пока выбора нет — честная ошибка, а не пустой ответ: пустое окно приняло
  /// бы её за «человек отказался».
  @override
  Future<String> folder(String title) async {
    throw CoreError('выбор папки на телефоне делает плагин системы');
  }

  Future<Map<String, dynamic>> _parse(Future<String> answer) async =>
      decodeCoreAnswer(await answer);
}

/// Имена просьб о ссылке-конфигурации: те же, что разбирает мост Android
/// (GoCore.kt) и сверяет mobile/transport_test.go.
const String requestLinkParse = 'linkParse';
const String requestLinkShare = 'linkShare';

/// Как окно спрашивает ядро телефона: команда — ответ ядра.
typedef AskChannel = Future<String> Function(String action);

/// Канал ядра. Заводится при запуске (root.dart) — и только на телефоне.
late MethodChannel coreChannel;

/// askThroughChannel — настоящий вызов: канал → «call» → ответ ядра.
Future<String> askThroughChannel(String action) async =>
    await coreChannel.invokeMethod<String>('call', action) ?? '';

/// decodeCoreAnswer — ответ ядра: строка JSON с состоянием.
Map<String, dynamic> decodeCoreAnswer(String answer) {
  final text = answer.trim();
  if (text.isEmpty) {
    throw CoreError('ядро ответило пустотой');
  }
  final Object? raw;
  try {
    raw = jsonDecode(text);
  } on FormatException {
    throw CoreError('ответ ядра не разобрать: $text');
  }
  if (raw is! Map) {
    throw CoreError('ответ ядра — не состояние: $text');
  }
  return raw.cast<String, dynamic>();
}
