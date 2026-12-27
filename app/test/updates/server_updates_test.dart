import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/server_updates.dart';
import 'package:null9/updates/server_version.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/updates/update_question.dart';

import '../fake_settings_store.dart';
import '../permissions/open_app.dart';

ServerVersion _runs(String version, {bool isReleased = true}) =>
    ServerVersion(AppVersion.tryParse(version)!, isReleased: isReleased);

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
