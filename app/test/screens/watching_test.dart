import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/stream_details.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/pointing/dot_over.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/stream_details/detail_parts.dart';
import 'package:null9/stream_details/stream_details_button.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/ui/share_dialog.dart' show encodingInWords;
import 'package:null9/updates/update_checks.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_secret_store.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import '../stream_windows/fake_windows.dart';

const _desktop = Size(1440, 900);
const _phone = Size(390, 844);

void _testDesktop(String about, WidgetTesterCallback body) => testWidgets(
  about,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.linux),
);

ShareDevice _device(
  String user, {
  String? name,
  DeviceTrust trust = DeviceTrust.notVerified,
  bool isInCall = false,
  int device = 1,
}) => ShareDevice(
  identity: '$user:$device',
  deviceKey: 'key of $user:$device',
  name: name ?? '${user[0].toUpperCase()}${user.substring(1)}',
  trust: trust,
  isMe: user == 'ann',
  isInCall: isInCall,
);

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late KnownDevices known;
  late AppModel app;

  setUp(() {
    api = FakeNull9Api()
      ..memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'mako', username: 'mako', displayName: 'Mako'),
        Member(id: 'tess', username: 'tess.l', displayName: 'Tess'),
        Member(id: 'dax', username: 'dax', displayName: 'Dax'),
      ];
    live = FakeLive();
    calls = FakeCallService();
  });

  FakeWatching watching() => calls.watching;

  /// Says who is in the call in Workshop, and what they share.
  Future<void> present(
    WidgetTester tester, {
    Map<String, List<String>> shares = const {
      'mako': ['g'],
    },
    List<String> others = const ['tess'],
    String channel = 'workshop',
  }) async {
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'mako', 'tess'],
      'calls': {
        channel: {
          for (final id in others) id: <String, Object?>{},
          for (final MapEntry(key: id, value: groups) in shares.entries)
            id: {'sharing_screen': true, 'watch_groups': groups},
        },
      },
    });
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = _desktop,
    double text = 1,
    StreamWindows? windows,
  }) async {
    // A ring that turns would never let the test go on.
    tester.platformDispatcher
      ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      )
      ..textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = ServerAddress.parse('voice.example.org');
    final settings = Settings(FakeSettingsStore());
    known = KnownDevices(
      FakeSecretStore(),
      now: () => DateTime(2026, 12, 3),
      shapesOf: (name) => {name.toLowerCase()},
    );
    app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(server, 'token', api.account),
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
      knownDevices: known,
    );
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: FakeNotices(),
    );
    addTearDown(notifications.dispose);
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
        notifications: notifications,
        streamWindows: windows,
      ),
    );
    await app.start();
    await tester.pumpAndSettle();
    live.ready({'s1': 100});
    await tester.pumpAndSettle();
    addTearDown(app.dispose);
  }

  final detailsIcon = find.descendant(
    of: find.byType(StreamDetailsButton),
    matching: find.byIcon(Icons.info_outline),
  );
  const details = StreamDetails(
    isMine: false,
    width: 1920,
    height: 1080,
    frameRate: 29.7,
    kbps: 4210,
    codec: 'VP8',
    usesHardware: false,
    roundTrip: Duration(milliseconds: 24),
    held: Duration(milliseconds: 41),
    lost: 0.0004,
  );

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  Future<void> tapOn(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  WatchedShare share({
    WatchPhase phase = WatchPhase.watching,
    WatchEnd? end,
    bool hasPicture = true,
    bool hasSound = false,
    double volume = 1,
    double volumeBefore = 1,
    bool isPaused = false,
    bool isPictureClosed = false,
    bool isPausedBySharer = false,
    bool hasTwoSizes = false,
    int id = 1,
    String user = 'mako',
    String name = 'Mako',
    List<ShareDevice>? viewers,
    PointingTurn turn = PointingTurn.none,
    ShareDevice? pointer,
  }) => WatchedShare(
    turn: turn,
    pointer: pointer,
    id: id,
    channelId: 'workshop',
    userId: user,
    name: name,
    phase: phase,
    end: end,
    sharer: _device(user),
    viewers:
        viewers ??
        [_device('tess', isInCall: true), _device('dax'), _device('ann')],
    hasPicture: hasPicture,
    hasSound: hasSound,
    volume: volume,
    volumeBefore: volumeBefore,
    isPausedBySharer: isPausedBySharer,
    isPaused: isPaused,
    isPictureClosed: isPictureClosed,
    hasTwoSizes: hasTwoSizes,
  );

  Future<void> show(
    WidgetTester tester,
    List<WatchedShare> watched, {
    OwnShareState? own,
  }) async {
    watching().state.value = WatchState(watched: watched, own: own);
    await tester.pumpAndSettle();
  }

  Finder volumeOf(String name) =>
      find.bySemanticsLabel("Volume of $name's screen");

  /// Presses "Watch", and shows what comes of it.
  Future<void> watch(WidgetTester tester, WatchedShare share) async {
    await tapOn(tester, button('Watch').first);
    await show(tester, [share]);
    if (find.text("Mako's screen").evaluate().isEmpty) {
      await tapOn(tester, find.text("Watching Mako's screen"));
    }
  }

  Future<void> join(WidgetTester tester) =>
      tapOn(tester, find.text('Workshop'));

  group('someone outside the call', () {
    _testDesktop('watches with one button, and joins nothing', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await present(tester);
      expect(find.semantics.byLabel("Watch Mako's screen"), findsOne);
      await tapOn(tester, button('Watch'));
      expect(watching().asked, ['watch workshop mako']);
      expect(api.log.where((line) => line.startsWith('call')), isEmpty);

      await show(tester, [
        share(phase: WatchPhase.checking, hasPicture: false, viewers: const []),
      ]);
      expect(find.text('Checking encryption'), findsNWidgets(2));
      expect(button('Cancel'), findsOneWidget);

      await show(tester, [share()]);
      expect(find.text('picture 1'), findsOneWidget);
      expect(find.text("Watching Mako's screen"), findsOneWidget);
      expect(find.text('Encrypted'), findsOneWidget);
      expect(find.textContaining('You are not in voice.'), findsOneWidget);
      // In the list of channels too.
      expect(find.text('Watching'), findsOneWidget);
      expect(button('Watch'), findsNothing);

      await tapOn(tester, button('Stop watching'));
      expect(watching().asked.last, 'close 1');
      await show(tester, []);
      expect(find.text('picture 1'), findsNothing);
      handle.dispose();
    });

    _testDesktop('sees everyone who watches', (tester) async {
      await open(tester);
      await present(tester);
      await watch(tester, share());
      expect(find.text('Viewers, 3'), findsOneWidget);
      expect(find.text('In voice. Code not compared'), findsOneWidget);
      expect(find.text('Only watching. Code not compared'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('Only watching'), findsOneWidget);
      await tapOn(tester, find.text('3 viewers'));
      expect(find.text('Viewers, 3'), findsNothing);
      await tapOn(tester, find.text('3 viewers'));
      expect(find.text('Viewers, 3'), findsOneWidget);
    });

    _testDesktop('chooses how sharp a share is, if it comes in two sizes', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await present(tester);
      await watch(tester, share());
      final size = find.bySemanticsLabel("Sharpness of Mako's screen");
      expect(size, findsNothing);
      await show(tester, [share(hasTwoSizes: true)]);
      await tapOn(tester, size);
      await tapOn(tester, find.text('Light'));
      expect(watching().asked.last, 'size 1 light');
      handle.dispose();
    });

    _testDesktop('chooses how loud the sound of a share is', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await present(tester);
      await watch(tester, share());
      expect(find.byType(Slider), findsNothing);
      expect(find.textContaining('You hear nobody'), findsOneWidget);

      await show(tester, [share(hasSound: true)]);
      await tapOn(tester, volumeOf('Mako'));
      expect(find.textContaining('only what is shared'), findsOneWidget);
      expect(
        find.semantics.byLabel("Volume of Mako's screen, for you"),
        findsOne,
      );
      expect(find.text('100%'), findsOneWidget);
      await tester.drag(find.byType(Slider), const Offset(60, 0));
      final asked = watching().asked.last;
      expect(asked, startsWith('volume 1 '));
      expect(double.parse(asked.split(' ').last), greaterThan(1));

      await tapOn(tester, find.byTooltip('Silence this share'));
      expect(watching().asked.last, 'volume 1 0.0');
      await show(tester, [share(hasSound: true, volume: 0)]);
      expect(find.text('0%'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Hear this share'));
      expect(watching().asked.last, 'volume 1 1.0');

      // Never louder than it was.
      await show(tester, [share(hasSound: true, volume: 0, volumeBefore: 0.2)]);
      await tapOn(tester, find.byTooltip('Hear this share'));
      expect(watching().asked.last, 'volume 1 0.2');
      handle.dispose();
    });

    WatchedShare onlySound({
      int id = 1,
      String name = 'Mako',
      bool hasSound = true,
      WatchPhase phase = WatchPhase.watching,
    }) => share(
      id: id,
      name: name,
      phase: phase,
      hasPicture: false,
      hasSound: hasSound,
      isPictureClosed: true,
    );

    /// As someone who tries what comes after 0.5.0.
    void tryLater() => app.settings
      ..isTestVersion = true
      ..triesLater = true;

    _testDesktop('closes the picture, and opens it again', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await present(tester);
      await watch(tester, share(hasSound: true));
      expect(find.byTooltip('Only the sound'), findsNothing);
      tryLater();
      await show(tester, [share()]);
      expect(find.byTooltip('Only the sound'), findsNothing);
      await show(tester, [share(hasSound: true)]);
      await tapOn(tester, find.byTooltip('Only the sound'));
      expect(watching().asked.last, 'close picture 1');

      await show(tester, [onlySound()]);
      expect(find.text('picture 1'), findsNothing);
      expect(find.text('Only the sound'), findsOneWidget);
      expect(find.text("Listening to Mako's screen"), findsOneWidget);
      expect(find.text('Encrypted'), findsOneWidget);
      expect(find.textContaining('only what is shared'), findsOneWidget);
      // One in the line, and one in the panel. None is above it.
      expect(volumeOf('Mako'), findsNWidgets(2));
      expect(find.byTooltip('Full screen'), findsNothing);
      // They are still on the list.
      expect(find.text('Viewers, 3'), findsOneWidget);
      await tapOn(
        tester,
        find.bySemanticsLabel("Show the picture of Mako's screen"),
      );
      expect(watching().asked.last, 'open picture 1');
      await tapOn(tester, find.bySemanticsLabel("Stop watching Mako's screen"));
      expect(watching().asked.last, 'close 1');

      // The sound goes on while the picture comes back, and there is a way back from there.
      await show(tester, [share(hasPicture: false, hasSound: true)]);
      expect(find.text('Opening the picture'), findsNWidgets(2));
      await tapOn(tester, button('Only the sound'));
      expect(watching().asked.last, 'close picture 1');

      await show(tester, [onlySound(hasSound: false)]);
      expect(find.text('No sound right now'), findsNWidgets(2));
      // The end and a question need the whole place.
      await show(tester, [onlySound(phase: WatchPhase.asking)]);
      expect(find.text('Is this Mako?'), findsOneWidget);
      handle.dispose();
    });

    _testDesktop('listens while they read, and goes back to the picture', (
      tester,
    ) async {
      await open(tester);
      await present(tester);
      await watch(tester, onlySound());
      await tapOn(tester, find.text('netcode').first);
      expect(find.text('Only the sound'), findsNothing);
      await tapOn(tester, button('Show the picture'));
      expect(watching().asked.last, 'open picture 1');
      await show(tester, [share(hasSound: true)]);
      expect(find.text('picture 1'), findsOneWidget);

      // In a call, the panel is smaller.
      await join(tester);
      await show(tester, [onlySound()]);
      await tapOn(tester, find.byTooltip('Show the picture'));
      expect(watching().asked.last, 'open picture 1');
      await tapOn(tester, find.byTooltip('Stop listening'));
      expect(watching().asked.last, 'close 1');
    });

    _testDesktop('hears one of several without its picture', (tester) async {
      await open(tester);
      await present(tester);
      final tess = share(id: 2, user: 'tess', name: 'Tess', hasSound: true);
      await watch(tester, share());
      await show(tester, [onlySound(), tess]);
      await tapOn(tester, find.text('Watching 2 screens'));
      expect(find.text('Shared screens'), findsOneWidget);
      expect(find.text('picture 2'), findsOneWidget);
      expect(find.text('picture 1'), findsNothing);
      expect(find.text('Only the sound'), findsOneWidget);
      expect(button('Show the picture'), findsOneWidget);
      // Small beside another one, a press makes it large.
      await tapOn(tester, find.byTooltip("Make Tess's screen large"));
      expect(find.text('Only the sound'), findsOneWidget);
      await tapOn(tester, find.text("Mako's screen"));
      expect(button('Show the picture'), findsOneWidget);
    });

    _testDesktop('closes its own window with the picture', (tester) async {
      final system = FakeWindows(tester);
      await open(tester, windows: StreamWindows(system));
      await present(tester);
      await watch(tester, share(hasSound: true));
      await tapOn(tester, find.byTooltip('Open in its own window'));
      expect(system.opened, isNotEmpty);
      await show(tester, [onlySound()]);
      expect(system.opened, isEmpty);
      expect(button('Show the picture'), findsWidgets);
    });

    for (final text in [1.0, 2.0]) {
      testWidgets('hears only the sound on a phone with text at $text', (
        tester,
      ) async {
        await open(tester, size: _phone, text: text);
        await present(tester);
        await show(tester, [onlySound()]);
        await tapOn(tester, find.text("Listening to Mako's screen"));
        expect(find.text('Only the sound'), findsOneWidget);
        // The viewers get the room of the picture.
        expect(
          tester.getTopLeft(find.text('Viewers, 3')).dy,
          lessThan(300 * text),
        );
      });
    }

    _testDesktop('keeps watching while they read, and finds the way back', (
      tester,
    ) async {
      await open(tester);
      await present(tester);
      await watch(tester, share());
      await tapOn(tester, find.text('netcode').first);
      expect(find.text('picture 1'), findsNothing);
      expect(button('Stop watching'), findsOneWidget);
      expect(watching().asked, ['watch workshop mako']);
      await tapOn(tester, find.text("Watching Mako's screen"));
      expect(find.text('picture 1'), findsOneWidget);
    });

    _testDesktop('joins voice, and the picture goes on', (tester) async {
      await open(tester);
      await present(tester);
      await watch(tester, share());
      await tapOn(tester, button('Join voice'));
      expect(find.text('In Workshop'), findsOneWidget);
      expect(find.text('picture 1'), findsOneWidget);
      expect(find.textContaining('You are not in voice.'), findsNothing);
      await tapOn(tester, find.byTooltip('Stop watching'));
      expect(watching().asked.last, 'close 1');
    });

    for (final (end, title, buttons) in [
      (
        WatchEnd.notAvailable,
        'This share is not available',
        ['Close', 'Join voice', 'Try again'],
      ),
      (
        WatchEnd.full,
        'This share is full',
        ['Close', 'Join voice', 'Try again'],
      ),
      (WatchEnd.takenOut, 'Mako took you out of this share', ['Close']),
      (WatchEnd.over, 'Mako stopped sharing', ['Close']),
      (WatchEnd.removed, "You can't watch this any more", ['Close']),
    ]) {
      _testDesktop('reads: $title', (tester) async {
        await open(tester);
        await present(tester);
        await watch(tester, share());
        await show(tester, [
          share(phase: WatchPhase.ended, end: end, hasPicture: false),
        ]);
        expect(find.text(title), findsOneWidget);
        for (final label in ['Close', 'Join voice', 'Try again']) {
          expect(
            button(label),
            buttons.contains(label) ? findsOneWidget : findsNothing,
          );
        }
        expect(button('Stop watching'), findsNothing);
        if (buttons.contains('Try again')) {
          await tapOn(tester, button('Try again'));
          expect(watching().asked.last, 'try again 1');
        }
        await tapOn(tester, button('Close'));
        expect(watching().asked.last, 'close 1');
      });
    }

    _testDesktop('hears of the end while they read something else', (
      tester,
    ) async {
      await open(tester);
      await present(tester);
      await watch(tester, share());
      await tapOn(tester, find.text('netcode').first);
      await show(tester, [
        share(
          phase: WatchPhase.ended,
          end: WatchEnd.takenOut,
          hasPicture: false,
        ),
      ]);
      expect(
        find.textContaining('Mako took you out of this share'),
        findsOneWidget,
      );
      await tapOn(tester, button('Close'));
      expect(watching().asked.last, 'close 1');
    });

    _testDesktop('sees why the picture waits', (tester) async {
      await open(tester);
      await present(tester);
      await watch(
        tester,
        share(phase: WatchPhase.reconnecting, hasPicture: false),
      );
      expect(find.text('Reconnecting'), findsNWidgets(2));
      await show(tester, [share(isPaused: true, hasPicture: false)]);
      expect(find.text('Paused, so that the rest stays clear'), findsOneWidget);
      // The picture that was there last stays hidden.
      await show(tester, [share(isPausedBySharer: true)]);
      expect(find.text('Paused'), findsNWidgets(2));
      expect(
        find.textContaining('Mako shows nothing right now'),
        findsOneWidget,
      );
    });

    _testDesktop('is asked before a doubtful device is shown', (tester) async {
      await open(tester);
      await present(tester);
      await known.verify(
        userId: 'mako',
        deviceKey: 'another key',
        name: 'Mako',
        username: 'mako',
      );
      await watch(tester, share(phase: WatchPhase.asking, hasPicture: false));
      expect(find.text('Is this Mako?'), findsOneWidget);
      expect(
        find.textContaining("not the device of Mako's that you verified"),
        findsOneWidget,
      );
      await tapOn(tester, button('Watch anyway'));
      expect(watching().asked.last, 'anyway 1');
      await tapOn(tester, button("Don't watch"));
      expect(watching().asked.last, 'close 1');
    });

    _testDesktop('gets no button where they may not join, or were taken out', (
      tester,
    ) async {
      api.addLounge(permissions: {'view_channel'});
      await open(tester);
      await present(tester, channel: 'lounge');
      expect(button('Watch'), findsNothing);
      expect(find.text('Sharing'), findsOneWidget);

      await present(tester);
      expect(button('Watch'), findsOneWidget);
      watching().takenOutBy.add('mako');
      await show(tester, [
        share(phase: WatchPhase.ended, end: WatchEnd.takenOut),
      ]);
      expect(button('Watch'), findsNothing);
      expect(find.text('Sharing'), findsOneWidget);
    });

    _testDesktop('finds the button on the page of the channel', (tester) async {
      await open(tester);
      await present(tester);
      await tester.tap(find.text('Workshop'), buttons: 2);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Open without joining'));
      expect(find.text('Mako shares a screen'), findsOneWidget);
      expect(button('Watch'), findsNWidgets(2));
    });

    final three = [
      share(hasSound: true),
      share(id: 2, user: 'dax', name: 'Dax', hasSound: true),
      share(id: 3, user: 'tess', name: 'Tess', hasSound: true),
    ];

    _testDesktop('sees several at once, and one of them large', (tester) async {
      await open(tester);
      await present(tester);
      await show(tester, three);
      await tapOn(tester, find.text('Watching 3 screens'));
      Size sizeOf(int id) => tester.getSize(find.text('picture $id'));
      expect(sizeOf(1), sizeOf(2));
      expect(sizeOf(1), sizeOf(3));

      // One that is not checked yet counts for all of them.
      await show(tester, [
        ...three.take(2),
        share(
          id: 3,
          user: 'tess',
          name: 'Tess',
          phase: WatchPhase.checking,
          hasPicture: false,
        ),
      ]);
      expect(find.text('Encrypted'), findsNothing);
      await show(tester, three);
      expect(find.text('Encrypted'), findsOneWidget);

      await tapOn(tester, find.byTooltip("Make Dax's screen large"));
      expect(watching().preferred, 2);
      expect(sizeOf(2).width, greaterThan(sizeOf(1).width * 2));
      expect(sizeOf(1), sizeOf(3));
      expect(find.text('Viewers, 3'), findsOneWidget);

      // A small one takes the place of the large one.
      await tapOn(tester, find.text('picture 3'));
      expect(watching().preferred, 3);
      expect(sizeOf(3).width, greaterThan(sizeOf(2).width * 2));

      await tapOn(tester, button('Show all'));
      expect(watching().preferred, isNull);
      expect(sizeOf(3), sizeOf(2));
      await tester.tap(find.text('picture 1'));
      // It could still become a double click.
      await tester.pumpAndSettle(kDoubleTapTimeout);
      expect(watching().preferred, 1);
    });

    _testDesktop('adds one to those that are open', (tester) async {
      await open(tester);
      await present(
        tester,
        shares: {
          'mako': ['g'],
          'dax': ['h'],
        },
      );
      await tapOn(tester, button('Watch').last);
      await show(tester, [share()]);
      expect(find.text('Viewers, 3'), findsOneWidget);
      await tapOn(tester, button('Watch'));
      expect(watching().asked, ['watch workshop mako', 'watch workshop dax']);
      await show(tester, three.take(2).toList());
      expect(find.text('Shared screens'), findsOneWidget);
      expect(find.text('picture 1'), findsOneWidget);
      expect(find.text('picture 2'), findsOneWidget);

      await tapOn(tester, find.byTooltip("Stop watching Dax's screen"));
      expect(watching().asked.last, 'close 2');
      await show(tester, [share()]);
      expect(find.text('Viewers, 3'), findsOneWidget);
    });

    _testDesktop('gives each of several its own volume', (tester) async {
      final handle = tester.ensureSemantics();
      final system = FakeWindows(tester);
      await open(tester, windows: StreamWindows(system));
      await present(tester);
      await show(tester, [
        share(hasSound: true),
        share(id: 2, user: 'dax', name: 'Dax', hasSound: true, volume: 0.5),
        share(id: 3, user: 'tess', name: 'Tess'),
      ]);
      await tapOn(tester, find.text('Watching 3 screens'));
      expect(volumeOf('Mako'), findsOneWidget);
      expect(volumeOf('Tess'), findsNothing);
      await tapOn(tester, volumeOf('Dax'));
      expect(find.text('50%'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Silence this share'));
      expect(watching().asked.last, 'volume 2 0.0');
      handle.dispose();
    });

    _testDesktop('puts one of several in its own window', (tester) async {
      final system = FakeWindows(tester);
      await open(tester, windows: StreamWindows(system));
      await present(tester);
      await show(tester, three);
      await tapOn(tester, find.text('Watching 3 screens'));
      final before = tester.getSize(find.text('picture 3')).width;
      await tapOn(tester, find.byTooltip('Open in its own window').first);
      await tapOn(tester, find.byTooltip('Open in its own window').first);
      expect(system.opened, hasLength(2));
      // The one that is left has the room to itself.
      expect(
        tester.getSize(find.text('picture 3')).width,
        greaterThan(before * 1.5),
      );
      expect(find.text('picture 1'), findsOneWidget);
      await tapOn(tester, button('Show it here').first);
      expect(system.opened, hasLength(1));
      expect(find.text('picture 1'), findsOneWidget);
    });

    for (final (size, text) in [
      (const Size(3440, 1440), 1.0),
      (_desktop, 2.0),
      (const Size(1000, 600), 1.0),
      (_phone, 1.0),
      (_phone, 2.0),
    ]) {
      testWidgets('sees several in $size with text at $text', (tester) async {
        final isPhone = size == _phone;
        await open(tester, size: size, text: text);
        await present(tester);
        final four = [
          ...three,
          share(
            id: 4,
            user: 'mako',
            phase: WatchPhase.ended,
            end: WatchEnd.notAvailable,
          ),
        ];
        await show(tester, four);
        await tapOn(tester, find.text('Watching 3 screens'));
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        if (isPhone) {
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        }
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        final large = find.byTooltip("Make Dax's screen large");
        await tester.ensureVisible(large);
        await tester.pumpAndSettle();
        await tapOn(tester, large);
        expect(find.text('picture 2'), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (isPhone) {
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        }
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      });
    }

    for (final text in [1.0, 2.0]) {
      testWidgets('fits a phone with text at $text', (tester) async {
        await open(tester, size: _phone, text: text);
        await present(tester);
        await tester.ensureVisible(button('Watch'));
        await watch(tester, share(hasSound: true));
        expect(find.text('picture 1'), findsOneWidget);
        await tapOn(tester, find.byIcon(Icons.volume_up_outlined));
        expect(find.byType(Slider), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await tapOn(tester, find.byIcon(Icons.volume_up_outlined).first);
        expect(find.byType(Slider), findsNothing);
        // Large text leaves little room, so it may have to scroll.
        await tester.ensureVisible(
          find.text('Viewers, 3', skipOffstage: false),
        );
        await tester.pumpAndSettle();
        expect(find.text('Viewers, 3'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await show(tester, [
          share(phase: WatchPhase.ended, end: WatchEnd.notAvailable),
        ]);
        expect(tester.takeException(), isNull);
        await tapOn(tester, find.byTooltip('Back'));
        expect(find.text('picture 1'), findsNothing);
      });
    }
  });

  group('pointing', () {
    final ann = _device('ann'), tess = _device('tess', isInCall: true);

    /// A picture of 1600 by 900.
    Widget picture(WatchedShare share) => const Center(
      child: AspectRatio(aspectRatio: 16 / 9, child: Texture(textureId: 7)),
    );

    for (final (size, text) in [(_desktop, 1.0), (_desktop, 2.0)]) {
      _testDesktop('goes to the right place with text of size $text', (
        tester,
      ) async {
        await open(tester, size: size, text: text);
        await present(tester);
        watching().picture = picture;
        await watch(tester, share(turn: PointingTurn.offered, pointer: ann));
        expect(find.text('Mako lets you point'), findsOneWidget);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(find.byType(Texture).first));
        expect(watching().points, isEmpty);
        await tapOn(tester, button('Start pointing'));
        expect(watching().asked.last, 'start pointing 1');

        await show(tester, [share(turn: PointingTurn.on, pointer: ann)]);
        // Large text leaves room only for the small sign.
        expect(
          find.text(text > 1 ? 'You point' : "You point on Mako's screen"),
          findsOneWidget,
        );
        final at = tester.getRect(find.byType(Texture).first);
        expect(at.width / at.height, closeTo(16 / 9, 0.01));
        await mouse.moveTo(at.topLeft + Offset(at.width / 4, at.height * 0.7));
        expect(watching().points.last.x, closeTo(0.25, 0.001));
        expect(watching().points.last.y, closeTo(0.7, 0.001));
        expect(watching().points.last.isPressed, isFalse);
        await mouse.down(at.center);
        await mouse.up();
        expect(watching().points.last.isPressed, isTrue);
        final count = watching().points.length;
        // Beside the picture, nothing is sent.
        await mouse.moveTo(at.topLeft - const Offset(3, 3));
        expect(watching().points, hasLength(count));

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        expect(watching().points, hasLength(count + 2));
        expect(watching().points.last.isPressed, isTrue);
        await tapOn(tester, button(text > 1 ? 'Stop' : 'Stop pointing'));
        expect(watching().asked.last, 'stop pointing 1');
        await mouse.removePointer();
      });
    }

    testWidgets('a finger has the dot above it, and reaches the lower edge', (
      tester,
    ) async {
      await open(tester, size: _phone);
      await present(tester);
      watching().picture = picture;
      await watch(tester, share(turn: PointingTurn.on, pointer: ann));
      final at = tester.getRect(find.byType(Texture).first);
      final finger = await tester.startGesture(
        at.bottomCenter.translate(0, -1),
      );
      expect(watching().points.last.y, closeTo(1, 0.02));
      await finger.moveTo(at.topCenter.translate(0, 60));
      // 56 above it, but less where the picture is low.
      final lift = math.min(56, (at.height - 60) / 2);
      expect(watching().points.last.y * at.height, closeTo(60 - lift, 1));
      expect(watching().points.last.isPressed, isFalse);
      await finger.up();
      expect(tester.takeException(), isNull);
      await tester.pump(DotOnShare.staysFor);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    for (final text in [1.0, 2.0]) {
      testWidgets(
        'has room in full screen on a narrow phone with text of size $text',
        (tester) async {
          await open(tester, size: const Size(360, 760), text: text);
          await present(tester);
          watching().picture = picture;
          WatchedShare now(PointingTurn turn) =>
              share(hasSound: true, turn: turn, pointer: ann);
          await watch(tester, now(PointingTurn.offered));
          await tester.ensureVisible(find.byTooltip('Full screen'));
          await tapOn(tester, find.byTooltip('Full screen'));
          final leave = find.byTooltip('Leave full screen');
          void expectRoom() {
            expect(tester.takeException(), isNull);
            expect(tester.getRect(leave).right, lessThanOrEqualTo(360));
          }

          expectRoom();
          await tapOn(
            tester,
            find.byTooltip('Mako lets you point. Start pointing'),
          );
          expect(watching().asked.last, 'start pointing 1');
          await show(tester, [now(PointingTurn.resting)]);
          expectRoom();
          expect(find.byTooltip('Pointing waits'), findsOneWidget);
          await show(tester, [now(PointingTurn.on)]);
          expectRoom();
          // Nothing lies over the place where they point.
          expect(
            tester.getRect(find.byType(DotOver).last).top,
            greaterThanOrEqualTo(tester.getRect(leave).bottom),
          );
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await tapOn(tester, find.byTooltip('Stop pointing'));
          expect(watching().asked.last, 'stop pointing 1');
          await tapOn(tester, leave);
          expect(leave, findsNothing);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }

    _testDesktop('does not take the keyboard from someone who writes', (
      tester,
    ) async {
      final field = FocusNode();
      addTearDown(field.dispose);
      Future<void> pump({required bool points}) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextField(focusNode: field),
                Expanded(
                  child: DotOver(
                    dot: watching().ownDot,
                    name: 'You',
                    isResting: !points,
                    onPoint: points ? (_) {} : null,
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await pump(points: true);
      await tester.pump();
      expect(field.hasFocus, isFalse);
      await pump(points: false);
      field.requestFocus();
      await tester.pump();
      await pump(points: true);
      await tester.pump();
      expect(field.hasFocus, isTrue);
    });

    _testDesktop('nobody else can send anything', (tester) async {
      await open(tester);
      await present(tester);
      watching().picture = picture;
      await watch(tester, share(pointer: tess));
      watching().dotOf(share()).show(const PointedDot(0.5, 0.5));
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.byType(Texture).first));
      await tester.pump(const Duration(seconds: 1));
      expect(watching().points, isEmpty);
      for (final (turn, text) in [
        (PointingTurn.resting, 'You can point again when Mako goes on'),
        (PointingTurn.ended, 'Mako ended the pointing'),
        (PointingTurn.passedOn, 'Mako lets Tess point now'),
      ]) {
        await show(tester, [share(turn: turn, pointer: tess)]);
        expect(find.text(text), findsOneWidget);
        await tester.tapAt(tester.getCenter(find.byType(Texture).first));
        // Two quick ones would fill the screen.
        await tester.pump(const Duration(seconds: 1));
      }
      expect(watching().points, isEmpty);
      await tapOn(tester, find.byTooltip('Close'));
      expect(watching().asked.last, 'stop pointing 1');
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('someone who shares', () {
    OwnShareState own({
      List<ShareDevice> viewers = const [],
      List<ShareDevice> questions = const [],
      Set<String> takingOut = const {},
      ShareDevice? pointer,
      ShareDevice? lostPointer,
      bool isDotOnScreen = false,
    }) => OwnShareState(
      pointer: pointer,
      lostPointer: lostPointer,
      isDotOnScreen: isDotOnScreen,
      canPoint: const {'tess:1'},
      channelId: 'workshop',
      viewers: viewers,
      questions: questions,
      takingOut: takingOut,
    );

    Future<void> start(WidgetTester tester, OwnShareState state) async {
      await join(tester);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        people: [FakeCallService.me],
        notPrivate: null,
        shares: [
          CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
        ],
      );
      await show(tester, [], own: state);
    }

    _testDesktop('lets one of them point, and ends it', (tester) async {
      await open(tester);
      final tess = _device('tess', isInCall: true);
      final viewers = [tess, _device('dax')];
      await start(tester, own(viewers: viewers));
      await tapOn(tester, button('2 viewers'));
      expect(button('Let them point'), findsNWidgets(2));
      // Dax has an older app.
      expect(find.textContaining('Needs a newer Null9'), findsOneWidget);
      await tapOn(tester, button('Let them point').last);
      expect(watching().asked, isEmpty);
      await tapOn(tester, button('Let them point').first);
      expect(watching().asked, ['let point tess:1']);
      await show(
        tester,
        [],
        own: own(viewers: viewers, pointer: tess),
      );
      expect(find.textContaining('May point on your screen'), findsOneWidget);
      await tapOn(tester, button('End it').last);
      expect(watching().asked.last, 'let point null');
      await tapOn(tester, find.byTooltip('Close'));

      expect(find.text('Tess may point'), findsOneWidget);
      watching().ownDot.show(const PointedDot(0.5, 0.5));
      await tester.pump();
      expect(find.text('Tess points'), findsOneWidget);
      expect(find.text('Only the viewers see the dot here.'), findsOneWidget);
      await tapOn(tester, button('End it'));
      expect(watching().asked.last, 'let point null');
      await show(tester, [], own: own(lostPointer: tess));
      expect(
        find.text("Tess stopped watching and can't point now"),
        findsOneWidget,
      );
      watching().ownDot.clear();
    });

    for (final isOnScreen in [false, true]) {
      _testDesktop(
        'gets the preview for the dot unless it is on the screen: $isOnScreen',
        (tester) async {
          calls.preview = const Text('preview');
          await open(tester);
          final tess = _device('tess');
          final state = own(
            viewers: [tess],
            pointer: tess,
            isDotOnScreen: isOnScreen,
          );
          await start(tester, state);
          expect(find.text('preview'), findsNothing);
          watching().ownDot.show(const PointedDot(0.5, 0.5));
          await tester.pumpAndSettle();
          final seen = isOnScreen ? findsNothing : findsOneWidget;
          expect(find.text('preview'), seen);
          // It stays between two dots, and until it is hidden.
          watching().ownDot.clear();
          await tester.pumpAndSettle();
          expect(find.text('preview'), seen);
          expect(find.text('Only the viewers see the dot here.'), findsNothing);
          if (isOnScreen) return;
          await tapOn(tester, find.byTooltip('Hide preview'));
          watching().ownDot.show(const PointedDot(0.5, 0.5));
          await tester.pumpAndSettle();
          expect(find.text('preview'), findsNothing);
          await show(tester, [], own: own(viewers: [tess]));
          watching().ownDot.clear();
        },
      );
    }

    _testDesktop('always sees how many watch, and who', (tester) async {
      await open(tester);
      await start(tester, own());
      expect(button('0 viewers'), findsOneWidget);
      await show(
        tester,
        [],
        own: own(
          viewers: [
            _device('tess', isInCall: true),
            _device('dax'),
            _device('dax', device: 2),
          ],
        ),
      );
      await tapOn(tester, button('3 viewers'));
      expect(find.text('Who watches your screen'), findsOneWidget);
      // Every device has a row of its own.
      expect(find.text('Dax, device 1'), findsOneWidget);
      expect(find.text('Dax, device 2'), findsOneWidget);
      expect(find.text('In voice. Code not compared'), findsOneWidget);
      expect(find.text('Stop'), findsOneWidget);
    });

    _testDesktop('sees and says whom viewers hear', (tester) async {
      await open(tester);
      await start(tester, own(viewers: [_device('dax')]));
      final row = find.widgetWithText(SwitchListTile, 'Viewers hear your mic');
      expect(find.text('Off. People in voice still hear you.'), findsOneWidget);
      await tapOn(tester, row);
      expect(calls.viewerVoice.state.value.isOn, isTrue);

      Future<void> hear(Set<String> heard) async {
        calls.state.value = CallState(
          phase: CallPhase.inCall,
          people: const [
            CallPerson(
              id: 'ann:1',
              name: 'Ann',
              isMe: true,
              isMuted: false,
              isEncrypted: true,
            ),
            CallPerson(
              id: 'mako:1',
              name: 'Mako',
              isMe: false,
              isMuted: false,
              isEncrypted: true,
            ),
          ],
          notPrivate: null,
          heardByViewers: heard,
        );
        await tester.pumpAndSettle();
      }

      // Their own switch says it already.
      await hear({'ann:1'});
      expect(find.textContaining(RegExp(r"Viewers hear .*'s")), findsNothing);
      expect(find.text('Viewers hear you'), findsOneWidget);
      await hear({'mako:1'});
      expect(find.text("Viewers hear Mako's microphone"), findsOneWidget);
      expect(find.text('Viewers hear their microphone'), findsOneWidget);
      await hear({});
      expect(find.textContaining("Viewers hear Mako's"), findsNothing);
    });

    _testDesktop('takes someone out after a question', (tester) async {
      await open(tester);
      final viewers = [_device('tess', isInCall: true)];
      await start(tester, own(viewers: viewers));
      await tapOn(tester, button('1 viewer'));
      await tapOn(tester, button('Take out'));
      expect(find.text('Take Tess out of this share?'), findsOneWidget);
      expect(find.textContaining('Tess stays in voice.'), findsOneWidget);
      // Enter takes nobody out.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(watching().asked, isEmpty);
      expect(find.text('Who watches your screen'), findsOneWidget);

      await tapOn(tester, button('Take out'));
      await tapOn(tester, button('Take out').last);
      expect(watching().asked, ['take out tess']);
      await show(
        tester,
        [],
        own: own(viewers: viewers, takingOut: {'tess'}),
      );
      expect(find.text('Taking out'), findsOneWidget);
      expect(button('Take out'), findsNothing);
    });

    _testDesktop('is asked about a device with a warning', (tester) async {
      await open(tester);
      await known.verify(
        userId: 'dax',
        deviceKey: 'another key',
        name: 'Dax',
        username: 'dax',
      );
      await start(
        tester,
        own(
          questions: [
            _device('dax', trust: DeviceTrust.otherDevice),
            _device('mako', trust: DeviceTrust.removed),
          ],
        ),
      );
      expect(find.text('Let Dax watch your screen?'), findsOneWidget);
      expect(find.text('and 1 more'), findsOneWidget);
      await tapOn(tester, button('Look closer'));
      expect(find.text('Is this Dax?'), findsOneWidget);
      // They have no code for each other outside the call.
      expect(button('Compare codes'), findsNothing);
      await tapOn(tester, button('Close'));
      await tapOn(tester, button('Keep out'));
      expect(watching().asked, ['answer dax:1 false']);
      await tapOn(tester, button('Let them watch'));
      expect(watching().asked.last, 'answer dax:1 true');
      await show(tester, [], own: own());
      expect(find.textContaining('watch your screen?'), findsNothing);
    });

    _testDesktop('shares the sound too, and finds the switch as it was', (
      tester,
    ) async {
      Finder sound() => find.byType(SwitchListTile);
      Future<void> pick() async {
        await tapOn(tester, button('Share'));
        await tapOn(tester, find.text('Notes'));
      }

      await open(tester);
      await join(tester);
      await pick();
      expect(tester.widget<SwitchListTile>(sound()).value, isFalse);
      await tapOn(tester, sound());
      await tapOn(tester, find.text('Share Notes'));
      expect(calls.isSharedWithSound, isTrue);

      await calls.stopShare();
      await tester.pumpAndSettle();
      await pick();
      expect(tester.widget<SwitchListTile>(sound()).value, isTrue);
      await tapOn(tester, sound());
      await tapOn(tester, find.text('Share Notes'));
      expect(calls.isSharedWithSound, isFalse);
    });

    _testDesktop('sees a preview once they want it', (tester) async {
      final system = FakeWindows(tester);
      await open(tester, windows: StreamWindows(system));
      await start(tester, own());
      // Nothing can be shown, as of a stream from OBS.
      expect(button('Show preview'), findsNothing);
      calls.preview = const Text('what I share');
      await show(tester, [], own: own(viewers: [_device('tess')]));
      final picture = find.text('what I share');
      expect(picture, findsNothing);
      await tapOn(tester, button('Show preview'));
      expect(picture, findsOneWidget);
      expect(find.text('Only you see this'), findsOneWidget);

      // Nobody sees it while the app is minimized.
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(picture, findsNothing);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(picture, findsOneWidget);

      // Only one of the two places shows it.
      await tapOn(tester, find.byTooltip('Open the preview in its own window'));
      expect(system.log, ['open What you share']);
      expect(picture, findsOneWidget);
      expect(find.text('The preview is in its own window'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close the preview window'));
      expect(system.opened, isEmpty);
      expect(picture, findsOneWidget);

      await tapOn(tester, find.byTooltip('Hide preview'));
      expect(picture, findsNothing);
      expect(button('Show preview'), findsOneWidget);
    });

    _testDesktop('loses the preview window with the share', (tester) async {
      final system = FakeWindows(tester);
      await open(tester, windows: StreamWindows(system));
      calls.preview = const Text('what I share');
      await start(tester, own());
      await tapOn(tester, button('Show preview'));
      await tapOn(tester, find.byTooltip('Open the preview in its own window'));
      expect(system.opened, hasLength(1));
      calls.preview = null;
      await calls.stopShare();
      await tester.pumpAndSettle();
      expect(system.opened, isEmpty);
    });

    _testDesktop('sees that the sound goes along', (tester) async {
      await open(tester);
      await start(tester, own());
      expect(find.text('You share your screen'), findsOneWidget);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        people: [FakeCallService.me],
        notPrivate: null,
        isSharingSound: true,
        shareEncoder: ShareEncoder.nvenc,
        shareFormat: (
          now: ShareFormat.h264,
          wish: ShareFormat.h265,
          isForViewers: true,
        ),
        shares: [
          CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text('You share your screen and sound'), findsOneWidget);
      expect(
        find.text(
          'Encoder: NVIDIA NVENC. It sends H.264 while someone watches who '
          'cannot play H.265.',
        ),
        findsOneWidget,
      );
    });

    test('says what the encoder makes, and when AV1 did not work', () {
      String words(ShareFormat now) => encodingInWords(ShareEncoder.nvenc, (
        now: now,
        wish: ShareFormat.av1,
        isForViewers: false,
      ));
      expect(words(ShareFormat.av1), 'Encoder: NVIDIA NVENC, AV1');
      expect(
        words(ShareFormat.h264),
        'Encoder: NVIDIA NVENC. AV1 did not work, so it sends H.264.',
      );
    });

    _testDesktop('finds the encoder and the preset as they were', (
      tester,
    ) async {
      Future<void> pick(Type list, String item) async {
        await tester.ensureVisible(find.byType(list));
        await tester.pumpAndSettle();
        await tapOn(tester, find.byType(list));
        await tapOn(tester, find.text(item).last);
      }

      await open(tester);
      calls.encoders = {ShareEncoder.nvenc: {}, ShareEncoder.card: {}};
      await join(tester);
      await tapOn(tester, button('Share'));
      await pick(DropdownButtonFormField<ShareEncoder>, 'NVIDIA NVENC');
      await pick(DropdownButtonFormField<int>, 'P2');
      await tester.ensureVisible(find.text('Notes'));
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Notes'));
      await tapOn(tester, find.text('Share Notes'));
      const chosen = EncoderChoice(ShareEncoder.nvenc, 2);
      expect(calls.sharedEncoder, chosen);

      await calls.stopShare();
      await tester.pumpAndSettle();
      await tapOn(tester, button('Share'));
      await tapOn(tester, find.text('Notes'));
      await tapOn(tester, find.text('Share Notes'));
      expect(calls.sharedEncoder, chosen);
    });

    _testDesktop('reads who can watch before anything is shared', (
      tester,
    ) async {
      await open(tester);
      await join(tester);
      await tapOn(tester, button('Share'));
      expect(
        find.textContaining('Anyone who may join Workshop can watch'),
        findsOneWidget,
      );
    });
  });

  group('the details of a stream', () {
    _testDesktop('show the connection and the viewers', (tester) async {
      await open(tester);
      await present(tester);
      watching().details = details;
      await watch(tester, share());
      final before = find.text('Dax').evaluate().length;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(detailsIcon));
      await tester.pumpAndSettle();
      for (final text in [
        '1920 × 1080',
        '30',
        '4.2 Mbps',
        '24 ms',
        '41 ms',
        'Less than 0.1%',
        'VP8',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.textContaining("probably on Mako's side"), findsOneWidget);
      expect(find.text('Dax'), findsNWidgets(before + 1));
      // Someone who comes later is there at once.
      await show(tester, [
        share(viewers: [_device('ann')]),
      ]);
      expect(find.text('Dax'), findsNWidgets(before - 1));
    });

    for (final (codec, encoder) in [
      ('VP8', 'Processor'),
      ('H264', 'Graphics card or OBS'),
      ('AV1', null),
    ]) {
      _testDesktop('say who encodes and decodes $codec with what', (
        tester,
      ) async {
        await open(tester);
        await present(tester);
        watching().details = StreamDetails(
          isMine: false,
          codec: codec,
          usesHardware: false,
        );
        await watch(tester, share());
        await tapOn(tester, detailsIcon);
        String? valueOf(String name) => tester
            .widgetList<DetailRow>(find.byType(DetailRow))
            .where((row) => row.name == name)
            .firstOrNull
            ?.value;
        expect(valueOf('Codec'), codec);
        expect(valueOf('Mako encodes with'), encoder);
        expect(valueOf('You decode with'), 'Processor');
      });
    }

    _testDesktop('say what is wrong', (tester) async {
      await open(tester);
      await present(tester);
      watching().details = const StreamDetails(isMine: false, lost: 0.062);
      await watch(tester, share());
      await tapOn(tester, detailsIcon);
      expect(find.textContaining('get lost on the way to you'), findsOneWidget);
      expect(find.text('6.2%'), findsOneWidget);
      expect(find.text('Measuring'), findsWidgets);
    });

    _testDesktop('are in its own window too, with the viewers', (tester) async {
      final system = FakeWindows(tester);
      await open(tester, windows: StreamWindows(system));
      await present(tester);
      watching().details = details;
      await watch(tester, share());
      await tapOn(tester, find.byTooltip('Open in its own window'));
      final view = system.opened.keys.single;
      Finder inWindow(Finder all) => find.byElementPredicate(
        (element) =>
            all.evaluate().contains(element) && View.of(element).viewId == view,
      );
      expect(inWindow(find.text('picture 1')), findsOneWidget);
      expect(find.text('picture 1'), findsOneWidget);
      // Beside the icon, and above the list.
      expect(inWindow(find.text('3 viewers')), findsOneWidget);
      await tapOn(tester, inWindow(find.byIcon(Icons.info_outline)));
      expect(inWindow(find.text('3 viewers')), findsNWidgets(2));
      expect(inWindow(find.text('Dax')), findsOneWidget);
      // It says so and closes when the share is over.
      await show(tester, [share(phase: WatchPhase.ended, end: WatchEnd.over)]);
      expect(inWindow(find.text('Mako stopped sharing')), findsOneWidget);
      await show(tester, []);
      expect(system.opened, isEmpty);
    });

    _testDesktop('are there for the person who shares', (tester) async {
      await open(tester);
      await join(tester);
      await calls.startShare(
        const ShareSource(id: '0', name: 'Screen', kind: ShareKind.screen),
        frameRate: 30,
      );
      calls.details = const StreamDetails(
        isMine: true,
        limit: SendLimit.connection,
        codec: 'VP8',
        usesHardware: false,
      );
      OwnShareState own([List<ShareDevice> viewers = const []]) =>
          OwnShareState(channelId: 'workshop', viewers: viewers);
      await show(tester, [], own: own([_device('tess')]));
      await tapOn(tester, detailsIcon);
      expect(find.textContaining("can't carry more"), findsOneWidget);
      expect(find.text('You encode with'), findsOneWidget);
      expect(find.text('You decode with'), findsNothing);
      expect(find.text('Only watching. Code not compared'), findsOneWidget);
      await tapOn(tester, detailsIcon);

      calls.details = null;
      await show(tester, [], own: own());
      await tapOn(tester, detailsIcon);
      expect(find.textContaining('Nothing is sent now.'), findsOneWidget);
      await tapOn(tester, detailsIcon);

      calls.canMeasure = false;
      await tapOn(tester, detailsIcon);
      expect(find.textContaining("can't measure"), findsOneWidget);
    });

    _testDesktop('say in sight how much goes out', (tester) async {
      await open(tester);
      await join(tester);
      await calls.startShare(
        const ShareSource(id: '0', name: 'Screen', kind: ShareKind.screen),
        frameRate: 30,
      );
      calls.details = const StreamDetails(isMine: true, kbps: 12400);
      await show(
        tester,
        [],
        own: OwnShareState(channelId: 'workshop', viewers: [_device('tess')]),
      );
      expect(find.text('Sending 12.4 Mbps'), findsOneWidget);
    });

    for (final text in [1.0, 1.5]) {
      testWidgets('leave a phone its buttons with text of size $text', (
        tester,
      ) async {
        await open(tester, size: _phone, text: text);
        await join(tester);
        await calls.startShare(
          const ShareSource(id: '0', name: 'Screen', kind: ShareKind.screen),
          frameRate: 30,
        );
        calls.details = const StreamDetails(isMine: true, kbps: 12400);
        await show(
          tester,
          [],
          own: OwnShareState(channelId: 'workshop', viewers: [_device('tess')]),
        );
        await tester.tap(detailsIcon);
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Connection').hitTestable(), findsOneWidget);
        for (final free in ['Encrypted', 'Stop', 'Mute', 'Deafen', 'Leave']) {
          expect(find.text(free).hitTestable(), findsOneWidget, reason: free);
        }
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    for (final text in [1.0, 2.0]) {
      testWidgets('fit on a phone with text of size $text', (tester) async {
        await open(tester, size: _phone, text: text);
        await present(tester);
        watching().details = details;
        await watch(tester, share());
        await tapOn(tester, detailsIcon);
        expect(find.text('1920 × 1080'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
