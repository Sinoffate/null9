import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/ui/app.dart';
import 'package:null9/start/call_return.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/release_source.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/updates/update_file.dart';
import 'package:null9/updates/update_question.dart';
import 'package:null9/updates/updater.dart';
import 'package:null9/updates/updates_view.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import '../fake_updates.dart';

class _FakeSource implements ReleaseSource {
  List<Release> releases = const [];
  UpdateCheckException? error;
  int checks = 0;
  bool? withTests;

  @override
  Future<List<Release>> fetch({
    AppVersion? downTo,
    bool withTests = false,
  }) async {
    checks++;
    this.withTests = withTests;
    if (error case final error?) throw error;
    return releases;
  }
}

Release _release(String version, String change) => Release(
  version: AppVersion.tryParse(version)!,
  notes: [(kind: NoteKind.item, text: change)],
);

class _Return implements CallReturn {
  @override
  bool get isPossible => true;
  @override
  bool get endsMore => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _FakeSource source;
  setUp(() => source = _FakeSource());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UpdatesView(source: source)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> check(WidgetTester tester) async {
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
  }

  testWidgets('opens the licences of what the app is made of', (tester) async {
    await open(tester);
    final button = find.text('Licences of the parts in Null9');
    await tester.scrollUntilVisible(button, 300);
    // Only its first line may be there yet.
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    // Loading the licences shows a spinner that never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(LicensePage), findsOneWidget);
  });

  testWidgets('opens from the join screen and shows the notes', (tester) async {
    await tester.pumpWidget(Null9App(calls: FakeCallService()));
    await tester.tap(find.text('Updates'));
    await tester.pumpAndSettle();
    expect(find.textContaining('You have Null9 '), findsOneWidget);
    expect(find.text('Patch notes'), findsOneWidget);
  });

  testWidgets('offers what is coming only in a test version', (tester) async {
    final settings = Settings(FakeSettingsStore());
    final offer = find.text('Try what is coming in 0.5.0');
    final later = find.text('Try what comes after 0.5.0');
    Future<void> show() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdatesView(
              key: UniqueKey(),
              source: source,
              settings: settings,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show();
    expect(find.text('Check for updates'), findsOneWidget);
    expect(offer, findsNothing);
    expect(later, findsNothing);

    settings.isTestVersion = true;
    await show();
    expect(settings.triesNext, isFalse);
    await tester.tap(offer);
    await tester.pump();
    expect(settings.triesNext, isTrue);
    await tester.tap(offer);
    await tester.pump();
    expect(settings.triesNext, isFalse);

    expect(settings.triesLater, isFalse);
    await tester.tap(later);
    await tester.pump();
    expect((settings.triesNext, settings.triesLater), (false, true));
    await tester.tap(later);
    await tester.pump();
    expect(settings.triesLater, isFalse);
  });

  testWidgets('does not check until asked', (tester) async {
    await open(tester);
    expect(source.checks, 0);
  });

  testWidgets('shows only versions newer than the installed one', (
    tester,
  ) async {
    source.releases = [
      _release('9999.1.0', 'Newest change'),
      _release('9999.0.0', 'Newer change'),
      _release('0.0.1', 'Ancient change'),
    ];
    await open(tester);
    await check(tester);
    expect(find.text('Null9 9999.1.0 is out'), findsOneWidget);
    expect(find.text('Newest change'), findsOneWidget);
    expect(find.text('Newer change'), findsOneWidget);
    expect(find.text('Ancient change'), findsNothing);
  });

  testWidgets('says when no newer version is out', (tester) async {
    await open(tester);
    await check(tester);
    expect(find.text('No newer version is out.'), findsOneWidget);
  });

  testWidgets('says why a check failed and can check again', (tester) async {
    source.error = const UpdateCheckException('No connection.');
    await open(tester);
    await check(tester);
    expect(find.text('No connection.'), findsOneWidget);
    source.error = null;
    await check(tester);
    expect(find.text('No connection.'), findsNothing);
    expect(find.text('No newer version is out.'), findsOneWidget);
  });

  testWidgets('copies the address of the releases page', (tester) async {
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
    source.releases = [_release('9999.0.0', 'A change')];
    await open(tester);
    await check(tester);
    await tester.tap(find.text('Copy address'));
    expect(copied, releasesPage);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    source.releases = [_release('9999.0.0', 'A change')];
    await open(tester);
    await check(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('updates in two presses, but not during a call', (tester) async {
    final calls = FakeCallService();
    final download = FakeDownload()..hold = Completer();
    final installer = FakeInstaller();
    var quits = 0;
    source.releases = [_release('9999.0.0', 'A change')];
    final checks = UpdateChecks(Settings(FakeSettingsStore()))
      ..updater = Updater(
        installed: const AppVersion(0, 2, 0),
        download: download,
        installer: installer,
        calls: calls.state,
        quit: () async => quits++,
        source: source,
      );
    await tester.pumpWidget(
      MaterialApp(
        home: UpdateScope(
          checks: checks,
          child: Scaffold(body: UpdatesView(source: source)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await check(tester);
    expect(find.text('Copy address'), findsNothing);
    await tester.tap(find.text('Update'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Downloading… 50%'), findsOneWidget);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    download.hold!.complete();
    await tester.pumpAndSettle();
    // The fake hands over 9.0.0, as if only that one had a known signature.
    expect(find.textContaining('installs 9.0.0 first'), findsOneWidget);
    await tester.tap(find.text('Restart to update'));
    await tester.pumpAndSettle();
    expect(installer.installs, 0);
    expect(find.textContaining('when your call has ended'), findsOneWidget);
    calls.state.value = const CallState();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restart to update'));
    await tester.pumpAndSettle();
    expect((installer.installs, quits), (1, 1));
  });

  for (final system in [UpdateSystem.windows, UpdateSystem.android]) {
    testWidgets('says what happens to the call on ${system.name}', (
      tester,
    ) async {
      final calls = FakeCallService();
      calls.state.value = const CallState(phase: CallPhase.inCall);
      source.releases = [_release('9999.0.0', 'A change')];
      final checks = UpdateChecks(Settings(FakeSettingsStore()))
        ..updater = Updater(
          installed: const AppVersion(0, 2, 0),
          download: FakeDownload(),
          installer: FakeInstaller()..system = system,
          calls: calls.state,
          quit: () async {},
          callReturn: _Return(),
          source: source,
        );
      await tester.pumpWidget(
        MaterialApp(
          home: UpdateScope(
            checks: checks,
            child: Scaffold(body: UpdatesView(source: source)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await check(tester);
      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();
      expect(find.textContaining('puts you back'), findsOneWidget);
      expect(find.textContaining('record ends'), findsOneWidget);
      expect(find.textContaining('has ended'), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton).last).enabled,
        isTrue,
      );
    });
  }

  testWidgets('says on Android what Android will do', (tester) async {
    source.releases = [_release('9999.0.0', 'A change')];
    final checks = UpdateChecks(Settings(FakeSettingsStore()))
      ..updater = Updater(
        installed: const AppVersion(0, 2, 0),
        download: FakeDownload(),
        installer: FakeInstaller()..system = UpdateSystem.android,
        calls: FakeCallService().state,
        quit: () async {},
        source: source,
      );
    await tester.pumpWidget(
      MaterialApp(
        home: UpdateScope(
          checks: checks,
          child: Scaffold(body: UpdatesView(source: source)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await check(tester);
    expect(find.textContaining('Android asks you'), findsOneWidget);
    await tester.tap(find.text('Update'));
    await tester.pumpAndSettle();
    expect(find.text('Install update'), findsOneWidget);
    expect(find.textContaining('Open it again'), findsOneWidget);
    expect(find.textContaining('estart'), findsNothing);
  });

  group('choosing between stable and test versions', () {
    late UpdateChecks checks;
    late FakeDownload download;

    Future<void> openAs(WidgetTester tester, String changelog) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler('flutter/assets', (message) async {
        final key = utf8.decode(message!.buffer.asUint8List());
        return key == 'CHANGELOG.md'
            ? ByteData.sublistView(utf8.encode(changelog))
            : null;
      });
      addTearDown(
        () => messenger.setMockMessageHandler('flutter/assets', null),
      );
      download = FakeDownload();
      checks = UpdateChecks(Settings(FakeSettingsStore()), source: source)
        ..updater = Updater(
          installed: parseChangelog(changelog).first.version,
          download: download,
          installer: FakeInstaller(),
          calls: FakeCallService().state,
          quit: () async {},
          source: source,
        );
      await tester.pumpWidget(
        MaterialApp(
          home: UpdateScope(
            checks: checks,
            child: Scaffold(body: UpdatesView(source: source)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    const stable = '## 0.3.0 - 2027-01-31\n\n- A.\n';
    const test = '## 0.3.1-test.7 - 2027-02-01\n\n- B.\n\n$stable';
    Future<void> toggle(WidgetTester tester) async {
      await tester.tap(find.text('Get test versions'));
      await tester.pumpAndSettle();
    }

    testWidgets('warns before the first test version', (tester) async {
      await openAs(tester, stable);
      await toggle(tester);
      expect(find.textContaining('less protected'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await check(tester);
      expect(source.withTests, isFalse);
      await toggle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Get test versions'));
      await tester.pumpAndSettle();
      source.releases = [_release('0.3.1-test.9', 'A change')];
      await check(tester);
      expect(source.withTests, isTrue);
      expect(find.text('Null9 0.3.1-test.9 is out'), findsOneWidget);
      await tester.tap(find.text('Update'));
      await tester.pumpAndSettle();
      expect(source.withTests, isTrue);
      expect(download.backTo, isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('waits for the next stable version, or goes back', (
      tester,
    ) async {
      source.releases = [_release('0.3.0', 'A change')];
      await openAs(tester, test);
      await toggle(tester);
      await check(tester);
      expect(source.withTests, isFalse);
      expect(find.textContaining('You keep this test version'), findsOneWidget);
      await tester.tap(find.text('Go back to 0.3.0 now'));
      await tester.pumpAndSettle();
      expect(download.asked, isNull);
      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(download.backTo, const AppVersion(0, 3, 0));
      expect(find.text('Restart to update'), findsOneWidget);
      // Not while this one waits to be installed.
      final tile = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Get test versions'),
      );
      expect(tile.onChanged, isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('does not offer a stable version that is too old', (
      tester,
    ) async {
      source.releases = [_release('0.2.0', 'A change')];
      await openAs(tester, test);
      await toggle(tester);
      await check(tester);
      expect(find.textContaining('You keep this test version'), findsOneWidget);
      expect(find.textContaining('Go back'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('explains on Android why it cannot switch', (tester) async {
      await openAs(tester, test);
      expect(find.textContaining('You get test versions'), findsOneWidget);
      expect(find.byType(SwitchListTile), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}
