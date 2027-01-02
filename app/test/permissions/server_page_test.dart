import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';

import 'open_app.dart';

Finder _menu(String label) => find.descendant(
  of: find.byWidgetPredicate(
    (w) => w is InputDecorator && w.decoration.labelText == label,
  ),
  matching: find.byType(DropdownButton<int?>),
);

int? _chosen(WidgetTester tester, String label) =>
    tester.widget<DropdownButton<int?>>(_menu(label)).value;

Future<void> _choose(WidgetTester tester, String label, String choice) async {
  await tapOn(tester, _menu(label));
  await tester.tap(find.text(choice).last);
  await tester.pumpAndSettle();
}

const _picture = 'Largest picture';
const _rate = 'Most frames per second';
const _speed = 'Fastest for each shared screen';
const _viewers = 'Most viewers outside the call, for each shared screen';

void main() {
  testDesktop('renames the server, and leaves the limits alone', (
    tester,
  ) async {
    final it = OpenApp();
    await it.openSettings(tester, 'Server');
    expect(find.byIcon(Icons.dns_outlined), findsOneWidget);
    expect(isEnabled(tester, 'Save'), isFalse);
    await tester.enterText(field('Server name'), '  ');
    await tester.pump();
    expect(isEnabled(tester, 'Save'), isFalse);
    await tester.enterText(field('Server name'), ' Section ');
    await tester.pump();
    it.api.serverList = [serverWith(name: 'Section')];
    await tapOn(tester, find.text('Save'));
    expect(it.api.log, contains('change server {"name":"Section"}'));
    expect(find.text('Section settings'), findsOneWidget);
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('sets one limit and keeps the others', (tester) async {
    final it = OpenApp();
    // Not one that the menu offers.
    const speed = 7500;
    it.api.serverList = [
      serverWith(screenLimits: const ScreenLimits(maxKbps: speed)),
    ];
    await it.openSettings(tester, 'Server');
    expect(find.text('7.5 megabits per second'), findsOneWidget);
    await _choose(tester, _picture, '1080p');
    await _choose(tester, _rate, '60');
    await _choose(tester, _rate, 'No limit');
    it.api.serverList = [
      serverWith(
        screenLimits: const ScreenLimits(maxHeight: 1080, maxKbps: speed),
      ),
    ];
    await tapOn(tester, find.text('Save'));
    expect(
      it.api.log,
      contains(
        'change server '
        '{"limits":{"max_height":1080,"max_fps":null,"max_kbps":7500}}',
      ),
    );
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('sets how many can watch without joining, and nothing else', (
    tester,
  ) async {
    final it = OpenApp();
    await it.openSettings(tester, 'Server');
    expect(_chosen(tester, _viewers), 25);
    await tapOn(tester, _menu(_viewers));
    // The server always has a limit.
    expect(find.text('No limit'), findsNWidgets(3));
    await tester.tap(find.text('Nobody').last);
    await tester.pumpAndSettle();
    it.api.serverList = [serverWith(maxViewers: 0)];
    await tapOn(tester, find.text('Save'));
    expect(it.api.log, contains('change server {"max_viewers":0}'));
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('leaves that out for a server that does not know it', (
    tester,
  ) async {
    final it = OpenApp();
    it.api.serverList = [serverWith(maxViewers: null)];
    await it.openSettings(tester, 'Server');
    expect(_menu(_viewers), findsNothing);
    expect(_menu(_speed), findsOneWidget);
  });

  testDesktop('follows what others change, except where someone is choosing', (
    tester,
  ) async {
    final it = OpenApp();
    await it.openSettings(tester, 'Server');
    await _choose(tester, _picture, '720p');
    it.api.serverList = [
      serverWith(
        seq: 101,
        name: 'Renamed',
        screenLimits: const ScreenLimits(maxHeight: 1440, maxKbps: 5000),
      ),
    ];
    it.live.event('server_updated', 101);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Renamed'), findsOneWidget);
    expect(_chosen(tester, _picture), 720);
    expect(_chosen(tester, _speed), 5000);
  });

  testDesktop('keeps the choices when saving does not work', (tester) async {
    final it = OpenApp();
    await it.openSettings(tester, 'Server');
    await _choose(tester, _picture, '720p');
    it.permissions.refusal = const ApiException(ApiProblem.offline, 'No.');
    await tapOn(tester, find.text('Save'));
    expect(find.byType(SnackBar), findsOneWidget);
    expect(_chosen(tester, _picture), 720);
    expect(isEnabled(tester, 'Save'), isTrue);
  });

  group('the away channel', () {
    final tick = find.byType(CheckboxListTile);

    Future<void> pick(WidgetTester tester, String now, String choice) async {
      await tapOn(tester, find.text(now));
      await tester.tap(find.text(choice).last);
      await tester.pumpAndSettle();
    }

    testDesktop('is turned on, changed and turned off', (tester) async {
      final it = OpenApp();
      await it.openSettings(tester, 'Server');
      expect(find.text('After'), findsNothing);
      await tapOn(tester, tick);
      await pick(tester, '20 minutes', '1 hour');
      it.api.serverList = [
        serverWith(away: const Away(channelId: 'room', minutes: 60)),
      ];
      await tapOn(tester, find.text('Save'));
      expect(
        it.api.log,
        contains('change server {"away":{"channel_id":"room","minutes":60}}'),
      );
      expect(isEnabled(tester, 'Save'), isFalse);
      expect(find.text('1 hour'), findsOneWidget);
      await tapOn(tester, tick);
      await tapOn(tester, find.text('Save'));
      expect(it.api.log, contains('change server {"away":null}'));
    });

    testDesktop('says that it is off because the channel was deleted', (
      tester,
    ) async {
      final it = OpenApp()
        ..api.serverList = [
          serverWith(away: const Away(channelId: null, minutes: 45)),
        ];
      await it.openSettings(tester, 'Server');
      expect(find.textContaining('was deleted'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(tick).value, isFalse);
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, tick);
      expect(find.text('45 minutes'), findsOneWidget);
      expect(isEnabled(tester, 'Save'), isTrue);
    });

    testDesktop('needs a voice channel, and a server that knows it', (
      tester,
    ) async {
      final it = OpenApp()..api.serverList = [serverWith(hasVoice: false)];
      await it.openSettings(tester, 'Server');
      expect(find.text('Make a voice channel for it first'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(tick).onChanged, isNull);
      it.api.serverList = [serverWith(seq: 101, knowsAway: false)];
      it.live.event('server_updated', 101);
      await tester.pumpAndSettle();
      expect(tick, findsNothing);
    });
  });

  testDesktop('only shows it to people who may manage the server', (
    tester,
  ) async {
    final it = OpenApp();
    it.api.serverList = [
      serverWith(held: {'view_channel', 'manage_roles'}),
    ];
    await it.openSettings(tester, 'Roles');
    expect(find.byIcon(Icons.dns_outlined), findsNothing);
  });

  testDesktop('asks people not to record', (tester) async {
    final it = OpenApp();
    await it.openSettings(tester, 'Server');
    await tapOn(tester, find.text('Ask people not to record calls'));
    it.api.serverList = [serverWith(isRecordingAllowed: false)];
    await tapOn(tester, find.text('Save'));
    expect(it.api.log, contains('change server {"recording":false}'));
    expect(isEnabled(tester, 'Save'), isFalse);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
  });

  testWidgets('fits on a phone', (tester) async {
    final it = OpenApp();
    await it.openSettings(tester, 'Server', size: phone);
    expect(tester.takeException(), isNull);
    expect(field('Server name'), findsOneWidget);
  });

  testDesktop('sets the address of Seerr, and takes it away', (tester) async {
    final it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    await it.openSettings(tester, 'Server');
    const label = 'Address of your Seerr';
    for (final wrong in ['requests.example.com', 'https://a.example/seerr']) {
      await tester.enterText(field(label), wrong);
      await tester.pump();
      expect(isEnabled(tester, 'Save'), isFalse, reason: wrong);
      expect(
        find.textContaining('It must start with https://'),
        findsOneWidget,
      );
    }
    await tester.enterText(field(label), ' https://Requests.example.com/ ');
    await tester.pump();
    const address = 'https://requests.example.com';
    it.api.serverList = [serverWith(seerrAddress: address)];
    await tapOn(tester, find.text('Save'));
    expect(it.api.log, contains('change server {"seerr":"$address"}'));
    expect(tester.widget<EditableText>(field(label)).controller.text, address);
    expect(isEnabled(tester, 'Save'), isFalse);

    await tester.enterText(field(label), '');
    await tester.pump();
    it.api.serverList = [serverWith()];
    await tapOn(tester, find.text('Save'));
    expect(it.api.log, contains('change server {"seerr":null}'));
  });

  testDesktop('turns previews of links off', (tester) async {
    final it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    it.api.serverList = [serverWith(hasLinkPreviews: true)];
    await it.openSettings(tester, 'Server');
    await tapOn(tester, find.text('Show previews of links'));
    it.api.serverList = [serverWith(hasLinkPreviews: false)];
    await tapOn(tester, find.text('Save'));
    expect(it.api.log, contains('change server {"previews":false}'));
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  for (final (why, tries, has) in [
    ('the switch', false, true),
    ('the server', true, null),
  ]) {
    testDesktop('has no previews of links without $why', (tester) async {
      final it = OpenApp();
      it.settings
        ..isTestVersion = true
        ..triesNext = tries;
      it.api.serverList = [serverWith(hasLinkPreviews: has)];
      await it.openSettings(tester, 'Server');
      expect(find.text('Show previews of links'), findsNothing);
    });
  }

  testDesktop('has no Seerr without the right, the switch or the server', (
    tester,
  ) async {
    final it = OpenApp();
    it.settings.isTestVersion = true;
    await it.openSettings(tester, 'Server');
    expect(find.text('Films and series'), findsNothing);
    it.settings.triesNext = true;
    for (final server in [
      serverWith(knowsSeerr: false),
      serverWith(held: {...all}..remove('manage_server')),
      serverWith(),
    ]) {
      it.api.serverList = [server];
      await it.session.reload();
      await tester.pumpAndSettle();
      expect(
        find.text('Films and series').evaluate().length,
        server.knowsSeerr && server.permissions.contains('manage_server')
            ? 1
            : 0,
      );
    }
  });
}
