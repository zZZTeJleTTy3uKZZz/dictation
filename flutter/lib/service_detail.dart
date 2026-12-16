// Настоящая причина отказа сервиса — тело его ответа, по-человечески.
//
// ЗАЧЕМ. Наши слова (поля `note`) объясняют, ЧТО значит отказ и что делать:
// «ключ не принят», «модель недоступна», «сервис отказал». Тело ответа
// объясняет, ПОЧЕМУ: «model whisper-large-x is not granted to project …».
// Человеку часто нужна именно она — по ней он узнаёт, какую модель править или
// какой документ смотреть у своего сервиса. Показывается ПОД нашими словами, а
// не вместо них: и в «Своём провайдере» (dialog/onboarding), и в первом запуске
// телефона.
//
// ОТКУДА. Только из поля `detail` отказа, которое заполняет Go: тело уже
// коротко (до 400 байт), с замаскированным ключом и ОДНОЙ строкой — обозначение
// отказа сверху («HTTP 502 Bad Gateway»), следом сообщение сервиса. Одна строка
// нарочно: на экране стоит рядом с нашими словами, и многострочное тело там
// заняло бы весь экран. Другие поля (`note`, `error`) сюда не ходят: в них слова
// службы, и по ним видно ложный след (кнопка телефона однажды читала `note` как
// текст ошибки и писала «Ошибка: …»).
//
// ЧТО ДЕЛАЕТСЯ. Снимается обёртка кавычек (««…»» или "…"): у 5xx письменная
// причина приходит цитатой. JSON-тело сводится к полю error.message / message —
// человеку нужна фраза, а не фигурные скобки. Правил настроек здесь нет: что
// значит отказ, решает Go.
library;

import 'dart:convert';

/// Максимум знаков: причина — фраза рядом с нашими словами, а не полотно.
const int serviceDetailLimit = 240;

/// Текст причины из тела ответа; пусто — показывать нечего.
String serviceDetailText(Object? raw) {
  // Не строка — не тело ответа: у ошибок службы и ядра своих полей довольно.
  if (raw is! String) return '';
  var text = raw.trim();
  if (text.isEmpty) return '';
  // Обозначение отказа (HTTP 502…) — свойство ответа: остаётся над причиной,
  // из чего бы та ни пришла (цитата, JSON, строка).
  text = _unwrap(text);
  final label = _label(text);
  final rest = _unwrapDetail(_dropLabel(text));
  final inner = _message(rest);
  final reason = inner.isNotEmpty ? inner : rest;
  text = (label.isEmpty || reason.isEmpty)
      ? '$label$reason'
      : '$label: $reason';
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length > serviceDetailLimit) {
    text = '${text.substring(0, serviceDetailLimit).trimRight()}…';
  }
  return text;
}

/// Снять обёртку: сервисы пишут причину и как есть, и как цитату («…»).
String _unwrap(String text) {
  const pairs = <(String, String)>[
    ('«', '»'),
    ('"', '"'),
    ("'", "'"),
    ('`', '`'),
  ];
  for (final (open, close) in pairs) {
    if (text.length > 1 && text.startsWith(open) && text.endsWith(close)) {
      final inside = text.substring(1, text.length - 1).trim();
      // «Модель «своя»» — обёртка снаружи кавычек первого вида; вторые кавычки
      // внутри не трогаем, если после снятия осталось что-то осмысленное.
      return inside.isEmpty ? text : inside;
    }
  }
  return text;
}

/// Строка «Ответ сервиса: …» для экрана; пусто — показывать нечего.
///
/// Уже собрано и без ключа: [text] из поля `detail` отказа. Ошибку самого
/// ядра (`ProcessException`) за тело ответа не выдаём: это «программа не
/// нашлась», а не слова сервиса.
String serviceDetailLine(Object? raw) {
  if (raw is Error) return '';
  final text = serviceDetailText(raw);
  return text.isEmpty ? '' : 'Ответ сервиса: $text';
}

/// Обозначение отказа в начале тела: «HTTP 502 Bad Gateway», «HTTP 429 Bad
/// Request». Пусто — тело начинается с причины.
String _label(String text) {
  final found = RegExp(r'^HTTP \d{3}( [A-Za-z][A-Za-z ]*)?(?=$|[.:«"])')
      .firstMatch(text);
  return (found?.group(0) ?? '').trim();
}

/// Убрать обозначение, оставив причину (двоеточие, точка и кавычки снимаются).
String _dropLabel(String text) {
  final label = _label(text);
  if (label.isEmpty) return text;
  return text
      .substring(label.length)
      .replaceFirst(RegExp(r'^\s*[.:]\s*'), '')
      .trim()
      .replaceFirst(RegExp(r'^[«"]'), '')
      .replaceFirst(RegExp(r'[»"]$'), '')
      .trim();
}

/// Снять «Detail:» — так обозначение отказа и сообщение разделяет Go.
String _unwrapDetail(String text) {
  final said = text.toLowerCase();
  for (final prefix in const <String>['detail:', 'подробности:']) {
    if (said.startsWith(prefix)) {
      return text.substring(prefix.length).trim();
    }
  }
  return text;
}

/// Поле сообщения из JSON-тела; пусто — JSON не разобрался или поля нет.
///
/// JSON бывает и целым телом, и хвостом после обозначения отказа
/// («HTTP 429 Too Many Requests: {"message":"…"}») — у 5xx причина приходит
/// из подставного посредника неразобранной строка в строку. Поэтому берётся
/// кусок от первой «{» до последней «}»: обёртку вокруг JSON декодеру принести
/// нельзя, а сам JSON внутри — законный.
String _message(String text) {
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return '';
  final Object? decoded;
  try {
    decoded = jsonDecode(text.substring(start, end + 1));
  } on FormatException {
    return '';
  }
  return _findMessage(decoded);
}

/// error.message → message → error (строкой) → model/param как описка сервиса.
String _findMessage(Object? node) {
  if (node is String) return node.trim();
  if (node is! Map) return '';
  for (final key in const <String>['error', 'message', 'detail']) {
    final found = _findMessage(node[key]);
    if (found.isNotEmpty) return found;
  }
  return '';
}
