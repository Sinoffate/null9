import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/certificates/card_order.dart';
import 'package:null9/certificates/card_reader.dart';
import 'package:null9/security_keys/key_reader.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/two_factor/models.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/server_updates.dart';
import 'package:null9/updates/server_version.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/updates/update_question.dart';

import '../fake_card_reader.dart';
import '../fake_key_reader.dart';
import '../fake_settings_store.dart';
import '../permissions/open_app.dart';

ServerVersion _runs(
  String version, {
  bool isReleased = true,
  ServerUpdate? update,
}) => ServerVersion(
  AppVersion.tryParse(version)!,
  isReleased: isReleased,
  update: update,
);

ServerUpdate _says(
  ServerUpdateState state, {
  String detail = '',
  String version = '9999.0.0',
  bool getsTests = false,
  int at = 1,
}) => ServerUpdate(
  getsTests: getsTests,
  state: state,
  detail: detail,
  version: AppVersion.tryParse(version),
  at: at,
);

const _next = Duration(seconds: 3);

/// Progress never settles.
Future<void> _wait(WidgetTester tester) async {
  await tester.pump(_next);
  await tester.pump();
  await tester.pump();
}

/// Presses the button and answers the question, but for the last press.
Future<void> _ask(WidgetTester tester, {String? code}) async {
  await tapOn(tester, find.text('Check for updates'));
  await tapOn(tester, find.text('Update server'));
  final fields = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );
  expect(fields, findsNWidgets(code == null ? 1 : 2));
  await tester.enterText(fields.first, 'long password');
  if (code != null) await tester.enterText(fields.last, code);
}

Finder get _confirm => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, 'Update server'),
);

void main() {
  test('a test build is older than the release it leads to', () {
    final releases = [
      for (final version in ['0.3.0', '0.4.0', '0.3.1', '0.4.0', '0.2.0'])
        Release(version: AppVersion.tryParse(version)!, notes: const []),
    ];
    List<String> newer(ServerVersion version) => [
      for (final release in version.newerIn(releases)) '${release.version}',
    ];
    expect(newer(_runs('0.3.0')), ['0.4.0', '0.3.1']);
    expect(newer(_runs('0.3.0', isReleased: false)), [
      '0.4.0',
      '0.3.1',
      '0.3.0',
    ]);
    expect(newer(_runs('0.4.0')), isEmpty);
  });

  test('says how trying the version on a copy of the database went', () {
    String says(String state, String detail, [int? seconds]) =>
        ServerUpdate.fromJson({
          'channel': 'stable',
          'state': state,
          'detail': detail,
          'version': '9999.0.0',
          'at': 1,
          'change_seconds': ?seconds,
        }).says;
    expect(says('working', 'checking'), contains('copy of the database'));
    expect(says('failed', 'check-failed'), contains('never went away'));
    // The helper takes another press as a yes.
    expect(
      says('failed', 'check-space'),
      contains('press Update server again'),
    );
    expect(says('working', 'stopping'), 'Stopping the server…');
    expect(says('working', 'stopping', 9), 'Stopping the server…');
    expect(
      says('working', 'starting', 45),
      'Starting Null9 9999.0.0… The change of the database took 45 seconds on '
      'a copy.',
    );
    expect(says('working', 'stopping', 200), contains('about 3 minutes'));
    expect(says('done', '', 45), 'The server was updated to Null9 9999.0.0.');
  });

  testDesktop('shows an admin what is newer than the server', (tester) async {
    final it = OpenApp();
    it.api.version = _runs('9998.0.0');
    it.releases
      ..versions = ['9999.1.0', '9999.0.0', '9998.0.0']
      ..notes = [(kind: NoteKind.item, text: 'Calls start faster.')];
    await it.openSettings(tester, 'Updates');
    expect(find.text('This server runs Null9 9998.0.0'), findsOneWidget);
    expect(find.textContaining('is out'), findsNothing);
    // Nothing leaves the device before the person asks.
    expect(it.releases.checks, 0);

    await tapOn(tester, find.text('Check for updates'));
    expect(it.releases.checks, 1);
    expect(find.text('Null9 9999.1.0 is out.'), findsWidgets);
    expect(find.text('9999.1.0'), findsOneWidget);
    expect(find.text('9999.0.0'), findsOneWidget);
    expect(find.text('9998.0.0'), findsNothing);
    expect(find.text('Calls start faster.'), findsNWidgets(2));
    expect(find.text('Show how to update'), findsOneWidget);
  });

  testDesktop('says when the server is up to date, or why it cannot tell', (
    tester,
  ) async {
    final it = OpenApp();
    it.api.version = _runs('9999.0.0', isReleased: false);
    it.releases.fails = true;
    await it.openSettings(tester, 'Updates');
    expect(find.textContaining('A test build'), findsOneWidget);
    await tapOn(tester, find.text('Check for updates'));
    expect(find.text('No connection.'), findsOneWidget);
    expect(find.text('No newer version is out.'), findsNothing);

    it.releases.fails = false;
    await tapOn(tester, find.text('Check for updates'));
    expect(find.text('No connection.'), findsNothing);
    expect(find.text('No newer version is out.'), findsOneWidget);
    expect(find.text('Show how to update'), findsNothing);
  });

  testDesktop('shows test versions for a server that was built by hand', (
    tester,
  ) async {
    final it = OpenApp();
    it.api.version = _runs('9999.0.0', isReleased: false);
    it.releases.versions = ['9999.0.0-test.2', '9999.0.0-test.1'];
    await it.openSettings(tester, 'Updates');
    await tapOn(tester, find.text('Check for updates'));
    expect(find.text('Null9 9999.0.0-test.2 is out.'), findsOneWidget);
    expect(find.text('No newer version is out.'), findsNothing);
    expect(find.textContaining('may already have this'), findsOneWidget);
    expect(find.text('Show how to update'), findsOneWidget);
  });

  testDesktop('helps with a server that is too old to tell', (tester) async {
    final it = OpenApp();
    it.api.version = null;
    await it.openSettings(tester, 'Updates');
    expect(find.textContaining('from before Null9 could tell'), findsOneWidget);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    Uri? opened;
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: UpdateScope(
          checks: UpdateChecks(Settings(FakeSettingsStore())),
          child: Scaffold(
            body: ServerUpdatesPage(
              session: it.session,
              openLink: (address) async {
                opened = address;
                return false;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Show how to update'));
    expect('$opened', endsWith('/docs/self-hosting.md#update'));
    expect(copied, '$opened');
    expect(find.textContaining('The address is copied'), findsOneWidget);
  });

  testDesktop('updates the server, and follows it while it is away', (
    tester,
  ) async {
    final it = OpenApp();
    it.releases.versions = ['9999.0.0'];
    it.api.version = _runs('0.0.1', update: _says(ServerUpdateState.idle));
    await it.openSettings(tester, 'Updates');
    expect(find.text('Show how to update'), findsNothing);
    await _ask(tester);
    expect(find.textContaining('This ends all calls'), findsOneWidget);
    expect(it.api.log, isNot(contains(startsWith('update the server'))));

    await tester.tap(_confirm);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(it.api.log, contains('update the server with long password'));
    expect(find.text('Asking the server to update…'), findsOneWidget);
    // Nobody can ask twice.
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Update server').last,
          )
          .onPressed,
      isNull,
    );

    it.api.version = _runs(
      '0.0.1',
      update: _says(ServerUpdateState.working, detail: 'downloading', at: 2),
    );
    await _wait(tester);
    expect(find.text('Downloading Null9 9999.0.0…'), findsOneWidget);

    it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
    await _wait(tester);
    expect(find.textContaining('The server is away'), findsOneWidget);
    expect(find.text('No answer.'), findsNothing);

    it.api
      ..failure = null
      ..version = _runs(
        '9999.0.0',
        update: _says(ServerUpdateState.done, at: 3),
      );
    await _wait(tester);
    await tester.pumpAndSettle();
    expect(
      find.text('The server was updated to Null9 9999.0.0.'),
      findsOneWidget,
    );
    expect(find.text('This server runs Null9 9999.0.0'), findsOneWidget);
    expect(find.text('Update server'), findsNothing);
  });

  testDesktop('asks for a code, and stays open when the answer is wrong', (
    tester,
  ) async {
    final it = OpenApp();
    it.releases.versions = ['9999.0.0'];
    it.api
      ..twoFactorOn = true
      ..version = _runs('0.0.1', update: _says(ServerUpdateState.idle));
    await it.openSettings(tester, 'Updates');
    await _ask(tester, code: '000000');
    await tapOn(tester, _confirm);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('Asking the server'), findsNothing);
    await tapOn(tester, find.text('Cancel'));
    expect(find.text('Update server'), findsOneWidget);
  });

  testDesktop('takes a security key from someone who has no app', (
    tester,
  ) async {
    final reader = FakeKeyReader();
    final before = KeyReader.here;
    KeyReader.here = reader;
    addTearDown(() => KeyReader.here = before);
    final it = OpenApp();
    it.releases.versions = ['9999.0.0'];
    it.api
      ..knowsKeys = true
      ..securityKeys.add(
        SecurityKey(id: 'k1', name: 'Mine', addedAt: DateTime(2026)),
      )
      ..version = _runs('0.0.1', update: _says(ServerUpdateState.idle));
    var asked = 0;
    it.api.onUpdateServer = () => asked++;
    await it.openSettings(tester, 'Updates');
    // Nobody types a code.
    await _ask(tester, code: '');
    expect(find.text('Recovery code'), findsOneWidget);
    await tester.tap(_confirm);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Use your security key'), findsOneWidget);
    expect(asked, 0);

    // Changing your mind asks for nothing.
    reader.cancel();
    await tester.pumpAndSettle();
    expect(find.text('Update the server?'), findsOneWidget);
    expect(asked, 0);

    await tester.tap(_confirm);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    reader.touch();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Asking the server to update…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testDesktop('lets a smart card sign for an update only', (tester) async {
    final before = CardReader.here;
    final reader = FakeCardReader();
    CardReader.here = reader;
    addTearDown(() => CardReader.here = before);
    final it = OpenApp();
    it.releases.versions = ['9999.0.0'];
    it.api
      ..knowsCards = true
      ..cards.add(SecurityKey(id: 'c1', name: 'Mine', addedAt: DateTime(2026)))
      ..version = _runs('0.0.1', update: _says(ServerUpdateState.idle));
    var asked = 0;
    it.api.onUpdateServer = () => asked++;
    await it.openSettings(tester, 'Updates');
    await _ask(tester, code: '');
    await tester.tap(_confirm);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(reader.asked.single.$1.purpose, CardPurpose.updateServer);
    expect(asked, 0);
    reader.sign();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(asked, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testDesktop('stops waiting for a helper that does nothing', (tester) async {
    final it = OpenApp();
    it.releases.versions = ['9999.0.0'];
    it.api.version = _runs('0.0.1', update: _says(ServerUpdateState.idle));
    await it.openSettings(tester, 'Updates');
    await _ask(tester);
    await tester.tap(_confirm);
    await tester.pump();
    for (var i = 0; i < 11; i++) {
      await _wait(tester);
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('The server has not begun'), findsOneWidget);
    expect(find.text('Update server'), findsOneWidget);

    // It stopped in the middle, so the server no longer offers updates.
    await tapOn(tester, find.text('Update server'));
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'long password',
    );
    await tester.tap(_confirm);
    await tester.pump();
    it.api.version = _runs('0.0.1');
    await _wait(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('stopped answering'), findsOneWidget);
    expect(find.text('Show how to update'), findsOneWidget);
  });

  testDesktop('gives up on a server that stays away', (tester) async {
    final it = OpenApp();
    it.api.version = _runs(
      '0.0.1',
      update: _says(ServerUpdateState.working, detail: 'starting'),
    );
    await it.open(tester);
    await tester.tap(find.text('Server settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Updates').last);
    await _wait(tester);
    it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
    for (var i = 0; i < 401; i++) {
      await _wait(tester);
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('nothing new for 20 minutes'), findsOneWidget);
  });

  testDesktop('offers test versions only to a server that gets them', (
    tester,
  ) async {
    for (final getsTests in [false, true]) {
      final it = OpenApp();
      it.releases.versions = ['9999.0.0-test.7'];
      it.api.version = _runs(
        '0.0.1',
        update: _says(ServerUpdateState.idle, getsTests: getsTests),
      );
      await it.openSettings(tester, 'Updates');
      await tapOn(tester, find.text('Check for updates'));
      expect(
        find.text('Null9 9999.0.0-test.7 is out.'),
        getsTests ? findsWidgets : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  test('has words for all that the helper says', () {
    final script = File('../deploy/updater/update.sh').readAsStringSync();
    final words = [
      for (final match in RegExp(
        r'tell (working|failed) ([a-z-]+)',
      ).allMatches(script))
        [match[1]!, match[2]!],
      for (final match in RegExp(
        r'(?:problem=|undo_or_say )([a-z-]+)',
      ).allMatches(script))
        ['failed', match[1]!],
    ];
    expect(words.length, greaterThan(20));
    for (final [state, detail] in words) {
      if (detail == 'failed') continue;
      final states = ServerUpdateState.values.byName(state);
      expect(
        _says(states, detail: detail).says,
        isNot(_says(states, detail: 'never heard of').says),
        reason: '$state $detail',
      );
    }
  });

  testDesktop('is not there for people who do not run the server', (
    tester,
  ) async {
    final it = OpenApp();
    it.api.account = const Account(
      id: 'ann',
      username: 'ann',
      displayName: 'Ann',
      isAdmin: false,
    );
    await it.open(tester);
    await tapOn(tester, find.text('Server settings'));
    expect(find.text('Roles'), findsWidgets);
    expect(find.text('Updates'), findsNothing);
    expect(it.api.log, isNot(contains('version')));
  });

  testWidgets('fits a phone', (tester) async {
    final it = OpenApp();
    it.api.version = _runs('0.0.1');
    it.releases.versions = ['9999.0.0'];
    await it.open(tester, size: phone);
    await tapOn(tester, find.text('Server settings'));
    await tapOn(tester, find.text('Updates').last);
    await tapOn(tester, find.text('Check for updates'));
    expect(find.text('Null9 9999.0.0 is out.'), findsWidgets);
  });
}
