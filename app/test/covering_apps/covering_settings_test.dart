import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/covering_apps/app_list.dart';
import 'package:null9/covering_apps/covering_settings.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/ui/share_dialog.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import 'fake_app_finder.dart';

void main() {
  late Settings settings;
  late FakeAppFinder finder;
  StreamerMode? mode;

  setUp(() {
    settings = Settings(FakeSettingsStore());
    finder = FakeAppFinder();
    mode = null;
  });

  Future<void> press(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  group('the settings', () {
    Future<void> show(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: CoveringSettings(settings: settings, finder: finder),
          ),
        ),
      ),
    );

    testWidgets('suggest nothing, and say what can not be hidden', (
      tester,
    ) async {
      await show(tester);
      expect(find.text('Mail'), findsNothing);
      expect(find.text("This can't hide everything"), findsOneWidget);
      expect(find.text('To be sure, share a single window.'), findsOneWidget);
    });

    testWidgets('add an app that is open, and take it off again', (
      tester,
    ) async {
      await show(tester);
      await press(tester, find.text('Add an app'));
      expect(find.text('Open now'), findsNWidgets(2));
      await press(tester, find.text('Bank'));
      expect(AppList.of(settings), [bank]);

      // It is not offered twice.
      await press(tester, find.text('Add an app'));
      expect(find.text('Open now'), findsOneWidget);
      await press(tester, find.text('Cancel'));
      await press(tester, find.byTooltip('Take Bank off the list'));
      expect(AppList.of(settings), isEmpty);
    });

    testWidgets('say when a program can not be on the list', (tester) async {
      await show(tester);
      await press(tester, find.text('Add an app'));
      await press(tester, find.text('Look for another one'));
      expect(
        find.text('That program can not cover your screen.'),
        findsOneWidget,
      );
      finder.picked = mail;
      await press(tester, find.text('Look for another one'));
      expect(AppList.of(settings), [mail]);
      expect(find.text('Cancel'), findsNothing);
    });
  });

  group('the window for sharing', () {
    ShareChoice? choice;

    Future<void> open(WidgetTester tester, {bool checksApps = true}) async {
      choice = null;
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final calls = FakeCallService(
        shareSupport: ShareSupport(
          screens: true,
          windows: true,
          checksApps: checksApps,
        ),
      );
      calls.state.value = const CallState(phase: CallPhase.inCall);
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          builder: (_, child) => switch (mode) {
            final mode? => StreamerScope(mode: mode, child: child!),
            null => child!,
          },
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => choice = await showDialog<ShareChoice>(
                context: context,
                builder: (_) => ShareDialog(
                  calls: calls,
                  coveringIn: settings,
                  offersStream: true,
                  finder: finder,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await press(tester, find.text('Open'));
      for (final source in await calls.shareSources()) {
        finder.files = {...finder.files, source.id: 'MAIL.exe'};
      }
    }

    Finder tile(IconData icon) => find.widgetWithIcon(ListTile, icon).first;

    testWidgets('names no app in streamer mode until a press', (tester) async {
      AppList.add(settings, mail);
      StreamerMode.setUse(settings, StreamerModeUse.always);
      mode = StreamerMode(settings, FakeCallService(), addressOf: () => null);
      addTearDown(mode!.dispose);
      await open(tester);
      await press(tester, tile(Icons.monitor));
      expect(
        find.textContaining('while an app on your list is open'),
        findsOneWidget,
      );
      await press(tester, find.text('Change'));
      expect(find.textContaining('Mail'), findsNothing);
      await press(tester, find.text('Show anyway'));
      expect(find.text('Mail'), findsOneWidget);
    });

    testWidgets('names the apps for a whole screen, and not for a window', (
      tester,
    ) async {
      AppList.add(settings, mail);
      AppList.add(settings, bank);
      await open(tester);
      await press(tester, tile(Icons.monitor));
      const words =
          'Viewers see the pause card while Mail or Bank is open. '
          "It can't hide everything.";
      expect(find.text(words), findsOneWidget);
      await press(tester, tile(Icons.web_asset));
      expect(find.text(words), findsNothing);
    });

    testWidgets('lets the person choose apps', (tester) async {
      await open(tester);
      await press(tester, tile(Icons.monitor));
      await press(tester, find.text('Choose'));
      await press(tester, find.text('Add an app'));
      await press(tester, find.text('Mail'));
      await press(tester, find.text('Done'));
      expect(find.text('Change'), findsOneWidget);
      expect(AppList.of(settings), [mail]);
    });

    testWidgets('says where nobody can look', (tester) async {
      await open(tester, checksApps: false);
      await press(tester, tile(Icons.monitor));
      expect(
        find.textContaining('Your system does not let Null9 know'),
        findsOneWidget,
      );
      expect(find.text('Choose'), findsNothing);
    });

    testWidgets('says that nothing covers a stream from OBS', (tester) async {
      AppList.add(settings, mail);
      await open(tester);
      await press(tester, tile(Icons.cast));
      expect(find.textContaining('No app covers what OBS'), findsOneWidget);
      expect(find.text('Change'), findsNothing);
    });

    testWidgets('asks each time for the window of an app on the list', (
      tester,
    ) async {
      AppList.add(settings, mail);
      await open(tester);
      await press(tester, tile(Icons.web_asset));
      await press(tester, find.byType(FilledButton));
      expect(find.text('Mail covers your screen'), findsOneWidget);
      await press(tester, find.text('Cancel').last);
      expect(choice, isNull);
      await press(tester, find.byType(FilledButton));
      await press(tester, find.text('Share it'));
      expect(choice?.source.kind, ShareKind.window);
    });

    testWidgets('two quick presses share once, and close nothing else', (
      tester,
    ) async {
      AppList.add(settings, bank);
      finder.takes = const Duration(milliseconds: 100);
      await open(tester);
      await press(tester, tile(Icons.web_asset));
      final share = find.byType(FilledButton);
      await tester.ensureVisible(share);
      await tester.tap(share);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(share);
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(choice?.source.kind, ShareKind.window);
      expect(find.text('Open'), findsOneWidget);
    });
  });
}
