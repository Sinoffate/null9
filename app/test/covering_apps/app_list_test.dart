import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/covering_app.dart';
import 'package:null9/covering_apps/app_list.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';
import 'fake_app_finder.dart';

void main() {
  late FakeSettingsStore store;
  late Settings settings;

  setUp(() => settings = Settings(store = FakeSettingsStore()));

  test('starts empty and keeps what the person adds', () async {
    expect(AppList.of(settings), isEmpty);
    expect(AppList.add(settings, mail), isTrue);
    expect(AppList.add(settings, bank), isTrue);
    await pumpEventQueue();
    final later = Settings(FakeSettingsStore(store.saved));
    await later.load();
    expect(AppList.of(later), [mail, bank]);
    AppList.remove(later, mail);
    expect(AppList.of(later), [bank]);
  });

  test('has each program once, whatever the size of its letters', () {
    AppList.add(settings, mail);
    const again = CoveringApp(file: 'MAIL.EXE', name: 'Post');
    AppList.add(settings, again);
    expect(AppList.of(settings), [again]);
  });

  test('takes no more than the share part does', () {
    for (var i = 0; i < CoveringApp.most; i++) {
      final app = CoveringApp(file: 'app$i.exe', name: 'App $i');
      expect(AppList.add(settings, app), isTrue);
    }
    expect(AppList.add(settings, mail), isFalse);
    expect(AppList.of(settings), hasLength(CoveringApp.most));
  });

  test('takes no more than fits into a line', () {
    var count = 0;
    while (AppList.add(
      settings,
      CoveringApp(file: '${'é' * 200}$count', name: 'é' * 60),
    )) {
      count++;
    }
    expect(count, inInclusiveRange(10, CoveringApp.most - 1));
    expect(AppList.of(settings), hasLength(count));
  });

  test('a changed file of settings names no other program', () {
    settings.setChoice(
      'coveringApps',
      r'[{"file":"C:\\a\\mail.exe","name":"Mail"},{"file":"explorer.exe",'
          '"name":"Explorer"},{"file":"Bank.exe","name":"Bank"},7]',
    );
    expect(AppList.of(settings), [bank]);
    settings.setChoice('coveringApps', 'nonsense');
    expect(AppList.of(settings), isEmpty);
  });

  test('a long name of an app becomes short', () {
    final name = CoveringApp.shorten('a' * 80);
    expect(name.length, 60);
    expect(name, endsWith('…'));
    expect(CoveringApp.shorten(' Mail\n2 '), 'Mail 2');
  });

  test('the share part takes every name, however it is written', () {
    // It counts as Windows does, where an emoji is two.
    final emoji = CoveringApp.shorten('📬' * 60);
    expect(emoji, '${'📬' * 29}…');
    expect(CoveringApp.shorten('📬' * 30), '📬' * 30);
    // Half an emoji is no text, and can't be sent.
    final half = '📬'.substring(0, 1);
    expect(CoveringApp.shorten('Mail$half 2'), 'Mail\uFFFD 2');
    expect(CoveringApp.isFile('mail$half.exe'), isFalse);
  });
}
