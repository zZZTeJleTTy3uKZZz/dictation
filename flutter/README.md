# flutter — окно «Диктовки», одно на Windows и Android

Это единственное окно диктовки: история заметок и настройки. Оно одно на обе
системы — правила живут в Go (`../internal/settingsapi`), системное (микрофон,
служба, плитка, виджет, вставка) — в плагине своей ОС.

## Как это устроено

| Слой | Файлы |
| --- | --- |
| транспорт ядра (`DictationCore`) | `lib/core.dart` (Windows: `meetdigest-core.exe`), `lib/core_android.dart` (телефон: канал `dictation/core` → AAR из `../mobile`) |
| что умеет система (`DictationPlatform`) | интерфейс — `lib/platform_contract.dart` (один на обе системы); Windows — `lib/platform.dart`; телефон — `lib/platform_android.dart` поверх плагина `packages/dictation_platform_android` |
| корень и выбор экрана | `lib/root.dart`, `lib/main.dart` |
| экраны Windows | `lib/dictation.dart` (служба по HTTP), `lib/notes_page.dart`, `lib/shell.dart`, `lib/onboarding.dart` |
| экраны телефона | `lib/phone.dart`: онбординг (разрешения через плагин, провайдер — через ядро), запись кнопками, история из ядра |

Просьба к ядру у обеих систем одна и та же — строка командной строки ядра
(`show`, `set speech api`, `notes`, `note <id>`), а ответ — состояние одним JSON
с одинаковыми именами полей. Поэтому экраны не знают, где они работают.

Правило из `AGENTS.md`: **правило — в Go, экран — здесь, системное — в плагине
своей ОС**. Правило настроек в Dart не пишется.

## Проверки

```bash
flutter analyze
flutter test                      # окно
cd packages/dictation_platform_android && flutter test
```

## Сборка

### Windows

`flutter build windows --release` — окно кладётся в установщик
`scripts/build-dictation.ps1`.

### Android: рабочая APK

APK собирает CI сам на каждом MR — задание `android-apk` (раннер `home-heavy`,
артефакт `dist/dictation-android-arm64.apk`, хранится 30 дней). Ставить:

```bash
adb install -r dictation-android-arm64.apk     # телефон по USB, отладка по ADB
```

или скопировать APK на телефон и открыть (разрешить установку из этого
источника). Первая ручная проверка — по чек-листу
`packages/dictation_platform_android/docs/RULES.md`.

Вручную — то же, что делает CI:

```bash
# 1. ядро на Go → библиотека для Android (только arm64, API 26)
go install golang.org/x/mobile/cmd/gomobile
gomobile init
mkdir -p flutter/android/app/libs
gomobile bind -target=android/arm64 -androidapi 26 \
  -o flutter/android/app/libs/mobile.aar ./mobile

# 2. APK: Android SDK и NDK — те, что требует движок Flutter
#    (flutter compileSdkVersion, flutter ndkVersion); их поставит
#    `flutter doctor --android-licenses` / Android Studio. Версия Flutter — та же,
#    что в образе ci-flutter: её берёт задание android-apk.
cd flutter
flutter pub get
flutter build apk --release --target-platform android-arm64
# build/app/outputs/flutter-apk/app-release.apk
```

Без `mobile.aar` окно собирается, но честно скажет «ядро телефона не
подключено»: исходник моста (`android/app/src/go`) входит в сборку только вместе
с AAR. APK — только arm64, `isMinifyEnabled` + `isShrinkResources`, правила
ProGuard — `android/app/proguard-rules.pro` (службы, плитка, специальные
возможности и `go.*` от gomobile); родные библиотеки сжаты
(`packaging.jniLibs.useLegacyPackaging = true`). Предел — 12 МиБ; размер
печатается в `dist/APK.txt` задания.

Плагин (`packages/dictation_platform_android`) приехал копией из репозитория
`dictation-android` (#8518); после слияния правки идут только здесь.
