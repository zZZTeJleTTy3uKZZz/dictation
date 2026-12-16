// Публичный выпуск «Диктовки» — только Windows. Это заглушка телефонной
// платформы: сборщик публичного дерева заменяет этот файл целиком.
//
// Пакет системных умений телефона не входит в выпуск: его pubspec объявляет
// приватный package-идентификатор, а Windows-сборка плагин не использует.
// Подписи сохранены, чтобы общие main.dart и dictation.dart собирались без
// правки. На телефоне публичная сборка не запускается.
import 'package:flutter/widgets.dart';

import 'core.dart';
import 'phone.dart';
import 'platform.dart';

/// Тип нужен общим экранам (диалог моделей различает ядро телефона), но в
/// публичной сборке платформа телефона не работает.
class PhoneDictationPlatform extends WindowsDictationPlatform {
  const PhoneDictationPlatform();

  @override
  String get name => 'Android';
}

/// Платформа телефона-заглушки: Windows её не вызывает.
DictationPlatform phonePlatform() => const PhoneDictationPlatform();

/// Корень программы телефона-заглушки: Windows его не вызывает.
Widget phoneApp({
  DictationCore? core,
  DictationPlatform? platform,
  DictationCore Function() makeCore = phoneCore,
}) => PhoneApp(
  core: core ?? makeCore(),
  platform: platform ?? phonePlatform(),
);

/// Отвязывать нечего: экземпляров платформы в публичной сборке нет.
void resetPhonePlatform() {}
