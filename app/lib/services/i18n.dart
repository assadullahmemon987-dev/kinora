import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';
import 'ur.dart';

/// The language of the whole app: 'en' or 'ur'. The app redraws when it changes.
final appLanguage = ValueNotifier<String>('en');

bool get isUrdu => appLanguage.value == 'ur';

Future<void> loadLanguage() async {
  final prefs = await SharedPreferences.getInstance();
  // First start: follow the phone or PC.
  final device = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  appLanguage.value = prefs.getString('language') ?? (device == 'ur' ? 'ur' : 'en');
}

Future<void> setLanguage(String code) async {
  appLanguage.value = code;
  await (await SharedPreferences.getInstance()).setString('language', code);
}

/// The text in the chosen language. English text is the key, with {0}, {1}... for values:
/// tr('{0} students', [12]). Text without a translation stays in English.
String tr(String en, [List<Object?> values = const []]) {
  var text = isUrdu ? urdu[en] ?? en : en;
  for (var i = 0; i < values.length; i++) {
    text = text.replaceAll('{$i}', '${values[i]}');
  }
  return text;
}

final _number = RegExp(r'\d+');

/// Translates a finished message from the server, e.g. "Try again in 12 minutes".
String trMessage(String en) {
  if (!isUrdu || urdu.containsKey(en)) return tr(en);
  final values = <String>[];
  final key = en.replaceAllMapped(_number, (m) {
    values.add(m[0]!);
    return '{${values.length - 1}}';
  });
  return urdu.containsKey(key) ? tr(key, values) : en;
}

String get _locale => isUrdu ? 'ur' : 'en';
String formatDay(DateTime d) => DateFormat('EEE d MMM', _locale).format(d);
String formatTime(DateTime d) {
  if (!isUrdu) return DateFormat('h:mm a').format(d);
  // Urdu names the part of the day instead of AM and PM.
  final part = switch (d.hour) { < 4 || >= 20 => 'رات', < 12 => 'صبح', < 16 => 'دوپہر', _ => 'شام' };
  return '$part ${DateFormat('h:mm', 'ur').format(d)}';
}
String formatDayTime(DateTime d) => '${formatDay(d)}${isUrdu ? '، ' : ', '}${formatTime(d)}';

/// Short weekday name, 1 = Monday.
String weekdayName(int day) => DateFormat('EEE', _locale).format(DateTime(2024, 1, day)); // 1 January 2024 was a Monday

/// Switches between English and Urdu.
class LanguageButton extends StatelessWidget {
  const LanguageButton({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: appLanguage,
        builder: (_, __, ___) => TextButton.icon(
          icon: const Icon(Icons.translate),
          label: Text(isUrdu ? 'English' : 'اردو'),
          onPressed: () => setLanguage(isUrdu ? 'en' : 'ur'),
        ),
      );
}
