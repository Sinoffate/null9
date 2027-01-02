import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/celebrations/celebration.dart';
import 'package:null9/celebrations/channel_choice.dart';
import 'package:null9/permissions/log_text.dart';
import 'package:null9/permissions/models.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.serverList = [serverWith(hasCelebrations: true)];
  });

  final choice = find.byType(CelebrationsChannel);
  final list = find.descendant(
    of: choice,
    matching: find.byType(DropdownButton<String?>),
  );
  Finder inChoice(String text) =>
      find.descendant(of: choice, matching: find.text(text));

  void picked(String? channelId, {bool isOn = true}) =>
      it.api.celebrations.own['s1'] = OwnCelebrations(
        isOn: isOn,
        channelId: channelId,
      );

  testDesktop('is off at first, and takes text channels', (tester) async {
    await it.openSettings(tester, 'Server');
    expect(inChoice('No channel'), findsOne);
    expect(isEnabled(tester, 'Save'), isFalse);
    await tapOn(tester, list);
    expect(find.text('Staff room'), findsNothing);
    await tapOn(tester, find.text('roadmap').last);
    picked('roadmap');
    // A change on the server raises its number.
    it.api.serverList = [serverWith(hasCelebrations: true, seq: 101)];
    await tapOn(tester, button('Save'));
    expect(it.api.log, contains('change server {"celebrations":"roadmap"}'));
    expect(inChoice('roadmap'), findsOne);
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('turns off again', (tester) async {
    picked('netcode');
    await it.openSettings(tester, 'Server');
    expect(inChoice('netcode'), findsOne);
    await tapOn(tester, list);
    await tapOn(tester, find.text('No channel').last);
    await tapOn(tester, button('Save'));
    expect(it.api.log, contains('change server {"celebrations":null}'));
  });

  testDesktop('there is nothing to save after the old choice', (tester) async {
    picked('netcode');
    await it.openSettings(tester, 'Server');
    for (final name in ['roadmap', 'netcode']) {
      await tapOn(tester, list);
      await tapOn(tester, find.text(name).last);
    }
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('says that someone picked a hidden channel', (tester) async {
    picked(null);
    await it.openSettings(tester, 'Server');
    expect(inChoice("A channel that you can't see"), findsOne);
  });

  testDesktop('is only there for who may, tries it, on a new server', (
    tester,
  ) async {
    it.api.serverList = [serverWith()];
    await it.openSettings(tester, 'Server');
    expect(choice, findsNothing);
    it.api.serverList = [
      serverWith(
        hasCelebrations: true,
        ownerId: 'mako',
        held: const {'view_channel', 'limit_shares'},
      ),
    ];
    it.live.event('server_updated', 2000);
    await tester.pumpAndSettle();
    expect(choice, findsNothing);
    expect(
      it.api.log.where((line) => line.startsWith('own celebrations')),
      isEmpty,
    );
  });

  testDesktop('the log says what changed', (tester) async {
    await it.open(tester);
    LogEntry entry(String action, [Json details = const {}]) => LogEntry(
      id: 'l1',
      createdAt: DateTime(2026, 12, 30),
      action: action,
      actorId: 'mako',
      channelId: 'netcode',
      details: details,
    );
    for (final (one, expected) in [
      (entry('celebrations_channel_set'), "chose netcode for people's days"),
      (
        entry('celebrations_channel_unset'),
        "no longer celebrates people's days in netcode",
      ),
      (
        entry('message_deleted', {'is_celebration': true}),
        "deleted the message about people's days in netcode",
      ),
    ]) {
      expect(logText(it.session, one), expected);
    }
  });
}
