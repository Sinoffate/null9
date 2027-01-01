import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/camera_access.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/cameras/camera_choices.dart';
import 'package:null9/cameras/camera_tile.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkey_settings.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';

import '../fake_cameras.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../interfaces/command_line_test.dart' show line, run, type;
import '../interfaces/fake_edge.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const _held = {...all, 'use_camera', 'limit_shares'};
const _own = CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown);
const _limits = CameraLimits(maxCameras: 10, maxHeight: 720);

/// The ways to a camera beside the buttons of the call, and how its screens stay readable.
void main() {
  // A font that arrives while a test ends would count as an animation left running.
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late OpenApp it;
  FakeCameras cameras() => it.calls.cameras;

  void serve([CameraLimits? limits = _limits]) => it.api.serverList = [
    ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      ownerId: 'ann',
      permissions: _held,
      roles: roles,
      channels: const [
        Channel(
          id: 'netcode',
          name: 'netcode',
          kind: ChannelKind.text,
          permissions: _held,
        ),
        Channel(
          id: 'den',
          name: 'den',
          kind: ChannelKind.voice,
          permissions: _held,
        ),
      ],
      cameraLimits: limits,
    ),
  ];

  setUp(() {
    it = OpenApp()..watcher = FakeWatcher();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    serve();
  });

  Future<void> join(WidgetTester tester) async {
    await it.session.joinCall(it.session.channelHere('den')!);
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: [
        for (final (id, name) in [
          ('me', 'Ann'),
          ('tess:pc', 'Tess'),
          ('mako:pc', 'Mako with a very long name'),
        ])
          CallPerson(
            id: id,
            name: name,
            isMe: id == 'me',
            isMuted: false,
            isEncrypted: true,
            isTalking: false,
          ),
      ],
    );
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': <String>['ann', 'tess', 'mako'],
      'calls': {
        'den': {
          for (final id in ['ann', 'tess', 'mako']) id: <String, Object>{},
        },
      },
    });
    await tester.pumpAndSettle();
    cameras().done.clear();
  }

  final window = find.text('Your camera');

  group('The hotkey', () {
    late FakeHotkeyWatcher watcher;

    Future<void> open(WidgetTester tester) async {
      watcher = FakeHotkeyWatcher();
      final hotkeys = it.hotkeys = Hotkeys(
        voice: it.voice,
        watchers: KeyWatchers(
          talk: FakeWatcher(),
          held: FakeHeldKeysWatcher(),
          hotkeys: watcher,
        ),
        save: (_) {},
        choices: const HotkeyChoices().having(
          HotkeyAction.camera,
          const Hotkey(HoldKey.c, ctrl: true),
        ),
      );
      addTearDown(hotkeys.dispose);
      await it.open(tester);
      await join(tester);
    }

    Future<void> press(WidgetTester tester) async {
      watcher.press(HotkeyAction.camera.name);
      await tester.pumpAndSettle();
    }

    testDesktop('puts nobody on camera by itself, and stops at once', (
      tester,
    ) async {
      await open(tester);
      await press(tester);
      expect(window, findsOneWidget);
      expect(cameras().isOn, isFalse);
      await tapOn(tester, button('Turn on camera'));
      expect(cameras().isOn, isTrue);
      await press(tester);
      expect(cameras().isOn, isFalse);
      expect(window, findsNothing);
    });

    testDesktop('does nothing while the switch is off', (tester) async {
      it.settings.triesNext = false;
      await open(tester);
      await press(tester);
      expect(window, findsNothing);
      expect(cameras().done, isEmpty);
    });
  });

  testDesktop('The hotkey is listed only for who sees cameras', (tester) async {
    for (final has in [true, false]) {
      final hotkeys = Hotkeys(
        voice: it.voice,
        watchers: KeyWatchers(
          talk: FakeWatcher(),
          held: FakeHeldKeysWatcher(),
          hotkeys: FakeHotkeyWatcher(),
        ),
        save: (_) {},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: HotkeySettings(
                hotkeys: hotkeys,
                system: KeySystem.windows,
                hasCameras: has,
              ),
            ),
          ),
        ),
      );
      expect(
        find.text(HotkeyAction.camera.title),
        has ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      hotkeys.dispose();
    }
  });

  group('On the command line', () {
    setUp(() => it.settings.interface = commandLineInterface.id);

    testDesktop('/camera shows the own picture first, /camera off ends it', (
      tester,
    ) async {
      await it.open(tester);
      await join(tester);
      await run(tester, '/camera off');
      expect(find.text('Your camera is not on.'), findsOneWidget);
      await run(tester, '/camera');
      expect(window, findsOneWidget);
      await tapOn(tester, button('Turn on camera'));
      expect(cameras().isOn, isTrue);
      await run(tester, '/camera');
      expect(find.textContaining('on already'), findsOneWidget);
      await run(tester, '/camera off');
      expect(cameras().isOn, isFalse);
    });

    testDesktop('they are unknown while the switch is off', (tester) async {
      it.settings.triesNext = false;
      await it.open(tester);
      await join(tester);
      expect(line, findsOneWidget);
      await type(tester, '/cam');
      expect(find.text('/camera'), findsNothing);
      await run(tester, '/camera');
      expect(find.textContaining('There is no command'), findsOneWidget);
      expect(window, findsNothing);
    });
  });

  for (final size in [desktop, phone]) {
    for (final one in interfaces) {
      testWidgets(
        '${one.name} says that the camera is on, and stops it, at $size',
        (tester) async {
          FakeEdge();
          it.settings.interface = one.id;
          await it.open(tester, size: size);
          await join(tester);
          cameras().all = [_own];
          await tester.pumpAndSettle();
          expect(find.textContaining('Others see you'), findsWidgets);
          final stop = [
            for (final words in ['Stop camera', '/camera off']) ...[
              ...find.textContaining(words).hitTestable().evaluate(),
              ...find.byTooltip(words).hitTestable().evaluate(),
            ],
          ];
          expect(stop, isNotEmpty);
          await tester.tap(find.byWidget(stop.first.widget).first);
          await tester.pumpAndSettle();
          expect(cameras().isOn, isFalse);
        },
        variant: TargetPlatformVariant.only(
          size == phone ? TargetPlatform.android : TargetPlatform.linux,
        ),
      );
    }
  }

  group('The settings', () {
    Future<void> open(WidgetTester tester, {Size size = desktop}) async {
      await it.open(tester, size: size);
      await tapOn(
        tester,
        size == phone
            ? find.byIcon(Icons.settings_outlined).first
            : find.widgetWithText(TextButton, 'Settings'),
      );
      await tapOn(tester, find.text('Voice and sound'));
    }

    testDesktop('show the camera to its owner alone, and let go of it', (
      tester,
    ) async {
      await open(tester);
      expect(cameras().done, isEmpty);
      await tapOn(tester, button('Test camera'));
      expect(cameras().done, ['open one normal']);
      expect(cameras().isOn, isFalse);
      await tapOn(tester, button('Stop the test'));
      expect(cameras().done.last, 'close');
      await tapOn(tester, find.text('360p'));
      expect(it.settings.cameraQuality, CameraQuality.low);
      expect(find.text('Load cameras on mobile data'), findsNothing);
    });

    testWidgets('show none on a phone while others see it', (tester) async {
      await open(tester, size: phone);
      await tapOn(tester, button('Test camera'));
      expect(cameras().done, ['open null normal']);
      cameras().all = [_own];
      await tester.pumpAndSettle();
      expect(cameras().done.last, 'close');
      expect(isEnabled(tester, 'Test camera'), isFalse);
      expect(find.textContaining('on in a call'), findsOneWidget);
    });

    testDesktop('have no camera while the switch is off', (tester) async {
      it.settings.triesNext = false;
      await open(tester);
      expect(button('Test camera'), findsNothing);
    });
  });

  group('The server', () {
    testDesktop('sets one limit for cameras and keeps the other', (
      tester,
    ) async {
      await it.openSettings(tester, 'Server');
      Finder menu(String label) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is InputDecorator && w.decoration.labelText == label,
        ),
        matching: find.byType(DropdownButton<int?>),
      );
      await tapOn(tester, menu('Most cameras in a call'));
      await tester.tap(find.text('5').last);
      await tester.pumpAndSettle();
      serve(const CameraLimits(maxCameras: 5, maxHeight: 720));
      await tapOn(tester, find.text('Save'));
      expect(
        it.api.log,
        contains(
          'change server '
          '{"cameras":{"max_cameras":5,"max_height":720}}',
        ),
      );
    });

    testDesktop('has no limits for cameras while the switch is off', (
      tester,
    ) async {
      it.settings.triesNext = false;
      await it.openSettings(tester, 'Server');
      expect(find.text('Limits for cameras'), findsNothing);
      expect(find.textContaining('amera'), findsNothing);
    });
  });

  test('Windows says in one of two places that it blocks cameras', () {
    const all =
        r'Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager'
        r'\ConsentStore\webcam';
    bool isBlocked(Map<String, String> registry) => isBlockedByWindows(
      (key, name) => name == 'Value' ? registry[key] : null,
    );
    expect(isBlocked(const {}), isFalse);
    expect(isBlocked({all: 'Allow', '$all\\NonPackaged': 'Allow'}), isFalse);
    expect(isBlocked({all: 'Deny'}), isTrue);
    expect(isBlocked({all: 'Allow', '$all\\NonPackaged': 'Deny'}), isTrue);
  });

  group('With large text', () {
    for (final size in [desktop, const Size(1000, 600), phone]) {
      testWidgets(
        'cameras can be read and used at $size',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          await it.open(tester, size: size);
          await tapOn(tester, find.text('den').first);
          await join(tester);
          cameras().all = [
            _own,
            for (final sign in [CameraSign.shown, CameraSign.notLoaded])
              CallCamera(
                personId: sign == CameraSign.shown ? 'tess:pc' : 'mako:pc',
                isMine: false,
                sign: sign,
              ),
          ];
          await tester.pumpAndSettle();
          expect(find.byType(CameraTile), findsWidgets);
          Future<void> check() async {
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            expect(tester.takeException(), isNull);
          }

          final semantics = tester.ensureSemantics();
          await check();
          await tester.tap(find.byType(CameraTile).first, warnIfMissed: false);
          await tester.pumpAndSettle();
          await check();
          cameras().all = const [];
          await tester.pumpAndSettle();
          await tapOn(tester, button('Camera').first);
          expect(window, findsOneWidget);
          await check();
          semantics.dispose();
        },
        variant: TargetPlatformVariant.only(
          size == phone ? TargetPlatform.android : TargetPlatform.linux,
        ),
      );
    }
  });
}
