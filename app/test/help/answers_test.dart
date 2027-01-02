import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/finding/app_settings.dart';
import 'package:null9/help/answers.dart';
import 'package:null9/help/help_text.dart';
import 'package:null9/help/help_view.dart';

String _read(String path) => File(path).readAsStringSync();

/// What GitHub calls the heading [title] in a link.
String _anchor(String title) => title
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N} _-]', unicode: true), '')
    .replaceAll(' ', '-');

/// Every link in the headings of a file in docs/.
Set<String> _anchorsIn(String path) => {
  for (final match in RegExp(
    r'^#+ (.*)$',
    multiLine: true,
  ).allMatches(_read(path)))
    _anchor(match[1]!),
};

void main() {
  final all = [for (final group in helpGroups) ...group.answers];

  test(
    'each answer stands in the file of its group, and the other way round',
    () {
      for (final group in helpGroups) {
        final text = _read('help/${group.file}');
        expect(text, startsWith('# ${group.title}\n'));
        expect(readHelp(text).keys, [
          for (final one in group.answers) one.name,
        ]);
      }
      expect(all.map((one) => one.name).toSet(), hasLength(all.length));
      expect(
        Directory('help').listSync().map((one) => one.uri.pathSegments.last),
        unorderedEquals([for (final group in helpGroups) group.file]),
      );
    },
  );

  test('no answer is longer than six lines', () {
    for (final group in helpGroups) {
      final answers = _read('help/${group.file}').split('\n## ').skip(1);
      for (final answer in answers) {
        final lines = answer.split('\n').skip(1).where((one) => one.isNotEmpty);
        expect(lines, hasLength(inInclusiveRange(1, 6)), reason: answer);
      }
    }
  });

  test('what an answer has in bold is in the app', () {
    // As the words of one text, also where the code breaks it.
    final code = StringBuffer();
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      if (file.path.startsWith('lib/help/answers')) continue;
      code.write(
        file
            .readAsStringSync()
            .replaceAll(RegExp(r"'\s*\n\s*'"), '')
            .replaceAll(r"\'", "'"),
      );
    }
    final words = '$code';
    final unknown = <String>[];
    for (final group in helpGroups) {
      for (final MapEntry(:key, :value) in readHelp(
        _read('help/${group.file}'),
      ).entries) {
        for (final part in value) {
          for (final bold in RegExp(
            r'\*\*(.+?)\*\*',
          ).allMatches(part.text.replaceAll(RegExp(r'``.+?``|`[^`]+`'), ''))) {
            final name = bold[1]!;
            if (!words.contains("'$name") && !words.contains('"$name')) {
              unknown.add('$key: $name');
            }
          }
        }
      }
    }
    expect(unknown, isEmpty, reason: 'Nothing in the app is called that.');
  });

  test('each answer leads to others that are there', () {
    for (final answer in all) {
      expect(answer.closeTo.length, lessThanOrEqualTo(3), reason: answer.name);
      for (final title in answer.closeTo) {
        expect(title, isNot(answer.name));
        expect(all.map((one) => one.name), contains(title));
      }
    }
  });

  test('each button leads to a setting or a guide that exists', () {
    final ways = [
      tellUs,
      for (final answer in all) ...answer.buttons.map((one) => one.way),
    ];
    for (final way in ways) {
      switch (way) {
        case ToSetting(:final page, :final setting):
          final known = appPages.singleWhere((one) => one.page == page());
          if (setting.isEmpty) continue;
          expect(known.settings.map((one) => one.name), contains(setting));
        case ToGuide(:final path):
          final [file, ...anchor] = path.split('#');
          expect(File('../docs/$file').existsSync(), isTrue, reason: path);
          if (anchor.isNotEmpty) {
            expect(_anchorsIn('../docs/$file'), contains(anchor.single));
          }
        case ToServerPart() || ToPlace():
      }
    }
  });

  test('the guide for testers links to every group', () {
    final guide = _read('../docs/getting-started.md');
    for (final group in helpGroups) {
      expect(guide, contains('(../app/help/${group.file})'));
    }
    for (final link in RegExp(
      r'\(\.\./app/help/(\w+\.md)#([^)]+)\)',
    ).allMatches(guide)) {
      expect(_anchorsIn('help/${link[1]}'), contains(link[2]));
    }
  });

  test('reads paragraphs, steps, bold words and code', () {
    final parts = readHelp('''
# Group

## One

A line
that goes on.

1. Press **Go**.
2. Type `a`,
then wait.

- Dot
''')['One']!;
    expect(
      [for (final part in parts) (part.sign, part.text)],
      [
        (null, 'A line that goes on.'),
        ('1.', 'Press **Go**.'),
        ('2.', 'Type `a`, then wait.'),
        ('•', 'Dot'),
      ],
    );
  });
}
