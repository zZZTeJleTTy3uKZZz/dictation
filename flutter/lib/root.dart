// С чего начинается программа на каждой системе — и почему она одна.
//
// ОДИН ПРОЕКТ, ДВЕ СИСТЕМЫ. Окно диктовки, настройки и заметки — одни и те же
// виджеты на Windows и Android. Разное только то, что у системы своё: на
// Windows программа открывается окном клиента (или окном диктовки по
// `--dictation`), на телефоне — окном диктовки, потому что другого окна у
// телефона нет.
//
// Выложено отдельно от main.dart: главная функция не работает под flutter_test,
// а проверка должна видеть именно выбор экрана.
import 'dart:io';

import 'package:flutter/material.dart';

import 'core.dart';
import 'core_android.dart';
import 'dictation.dart';
import 'main.dart';
import 'platform.dart';

/// Что показать при запуске.
enum StartScreen {
  /// Окно диктовки: история и настройки.
  dictation,

  /// Окно клиента: встречи и заметки (только Windows, только по просьбе).
  client,
}

/// Выбрать экран запуска по системе и аргументам командной строки.
///
/// На телефоне аргументов нет и быть не может: приложение запускает система.
StartScreen startScreenFor({required bool isAndroid, List<String> args = const []}) {
  if (isAndroid) return StartScreen.dictation;
  if (args.contains('--dictation')) return StartScreen.dictation;
  return StartScreen.client;
}

/// Ядро настроек на этой системе.
///
/// Windows запускает meetdigest-core.exe рядом с собой; Android зовёт ядро в той
/// же программе через плагин. Выбор один раз — здесь; экраны знают только
/// договор DictationCore.
///
/// Дом телефона у каждой программы свой, и передать его может только запуск:
/// поэтому Init зовётся здесь и не ждёт ответа — первый же взгляд в настройки
/// всё равно идёт в ядро, и ошибку Init оно назовёт на нём же.
DictationCore beginCore({bool? isAndroid, String? homeDir}) {
  final made = coreFor(isAndroid: isAndroid, homeDir: homeDir);
  if (made != null) return made;
  return Core.beside();
}

/// Ядро телефона или null, если это Windows.
///
/// Windows зовёт beginCore, а телефон — coreFor: окно Windows никогда не
/// создаёт AndroidCore, и в сборку Windows не попадает ни канала, ни AAR.
DictationCore? coreFor({bool? isAndroid, String? homeDir}) {
  if (!(isAndroid ?? Platform.isAndroid)) return null;
  final home = homeDir ?? '';
  if (home.isNotEmpty) {
    coreChannel.invokeMethod<String>('init', home).catchError((Object _) => '');
  }
  return AndroidCore();
}

/// Корень программы: выбранный экран, ядро по системе.
class DictationRoot extends StatelessWidget {
  const DictationRoot({
    super.key,
    required this.screen,
    this.client,
    this.core,
    this.startAt = 1,
    this.platform,
  });

  /// Какой экран показать — решено до build (startScreenFor).
  final StartScreen screen;

  /// Служба диктовки для окна диктовки: в работе null — найдётся сама.
  final DictationClient? client;

  /// Ядро настроек: в работе null — выберется по системе.
  final DictationCore? core;

  /// С какого раздела открыть окно клиента.
  final int startAt;

  /// Платформа системы: в работе null — выберется по системе.
  final DictationPlatform? platform;

  @override
  Widget build(BuildContext context) => DictationPlatformScope(
    platform: platform ?? platformFor(),
    child: switch (screen) {
      StartScreen.dictation => DictationApp(client: client, core: core),
      StartScreen.client => ClientApp(core: core, startAt: startAt),
    },
  );
}
