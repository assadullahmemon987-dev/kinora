import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinora/services/i18n.dart';
import 'package:kinora/services/ur.dart';

void main() {
  tearDown(() => appLanguage.value = 'en');

  test('every tr() text in the app has an Urdu translation', () {
    final call = RegExp(r"""\btr\(\s*('(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*")((?:\s*'(?:[^'\\]|\\.)*')*)""");
    final part = RegExp(r"""'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)["]""");
    final missing = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in call.allMatches(f.readAsStringSync())) {
        final text = part
            .allMatches('${m[1]}${m[2]}')
            .map((p) => p[1] ?? p[2]!)
            .join()
            .replaceAll(r'\n', '\n')
            .replaceAll(r"\'", "'")
            .replaceAll(r'\"', '"');
        if (!urdu.containsKey(text)) missing.add('${f.path}: $text');
      }
    }
    expect(missing, isEmpty);
  });

  test('translations keep their values', () {
    final value = RegExp(r'\{\d\}');
    for (final e in urdu.entries) {
      List<String> found(String s) => value.allMatches(s).map((m) => m[0]!).toList()..sort();
      expect(found(e.value), found(e.key), reason: e.key);
    }
  });

  test('server messages with numbers are translated', () {
    const en = 'Too many wrong passwords. Try again in 12 minutes, or ask your teacher.';
    expect(trMessage(en), en);
    appLanguage.value = 'ur';
    expect(trMessage(en), contains('12 منٹ'));
    expect(trMessage('Something new from the server.'), 'Something new from the server.');
    expect(tr('{0} of {1} present', [3, 9]), '9 میں سے 3 حاضر');
  });
}
