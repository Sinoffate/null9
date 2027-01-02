import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/watch_together/shared_video.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_secret_store.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';

const _desktop = Size(1440, 900);
const _phone = Size(390, 844);

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late AppModel app;

  setUp(() {
    api = FakeNull9Api()
      ..memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'mako', username: 'mako', displayName: 'Mako'),
      ];
    live = FakeLive();
  });

  /// One that Mako started.
  Message film({DateTime? ended}) => Message(
    id: 'film',
    channelId: 'workshop',
    seq: 102,
    authorId: 'mako',
    authorName: 'Mako',
    body: '',
    nonce: 'nonce',
    createdAt: DateTime.now(),
    isStream: true,
    videoFrom: fromYoutube,
    streamEndedAt: ended,
  );

  /// Says how a video is now. Its clock is the same as here.
  Future<void> push(
    WidgetTester tester, {
    String id = 'film',
    String startedBy = 'mako',
    String? changedBy,
    bool playing = false,
    bool viewersControl = true,
    int position = 95000,
    int revision = 1,
  }) async {
    final news = {
      'video_id': id,
      'channel_id': 'workshop',
      'started_by': startedBy,
      'youtube_id': 'dQw4w9WgXcQ',
      'viewers_control': viewersControl,
      'playing': playing,
      'position_ms': position,
      'moved_at': DateTime.now().millisecondsSinceEpoch,
      'revision': revision,
      'changed_by': changedBy ?? startedBy,
      'viewers': ['mako', 'ann'],
    };
    api.videoList[id] = SharedVideo.read(news)!;
    live.push({'type': 'video', ...news});
    for (final one in live.socket.sent.cast<Json>()) {
      if (one['type'] != 'video_clock') continue;
      live.push({...one, 'now': DateTime.now().millisecondsSinceEpoch});
    }
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = _desktop,
    double text = 1,
    bool triesLater = true,
  }) async {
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
    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = triesLater;
    app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse('voice.example.org'),
          'token',
          api.account,
        ),
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
      knownDevices: KnownDevices(FakeSecretStore()),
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
      ),
    );
    await app.start();
    await tester.pumpAndSettle();
    live.ready({'s1': 100});
    await tester.pumpAndSettle();
    addTearDown(app.dispose);
    await tester.tap(find.text('Streams').first);
    await tester.pumpAndSettle();
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  Future<void> tapOn(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Agrees to YouTube. The page is read from the disk.
  Future<void> agree(WidgetTester tester) async {
    await tapOn(tester, button('Load YouTube'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  List<Object?> sent(String type) => [
    for (final one in live.socket.sent.cast<Json>())
      if (one['type'] == type) one['video_id'],
  ];

  testWidgets('starting a video opens it and watches', (tester) async {
    await open(tester);
    await tapOn(tester, button('Watch a video'));
    final start = button('Start the video');
    expect(tester.widget<ButtonStyleButton>(start).enabled, false);

    final link = find.widgetWithText(TextField, 'Link to a video on YouTube');
    await tester.enterText(link, 'https://example.org/film');
    await tester.pumpAndSettle();
    expect(find.text('That is no link to a YouTube video'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(start).enabled, false);

    await tester.enterText(link, 'https://youtu.be/dQw4w9WgXcQ?t=95');
    await tester.pumpAndSettle();
    expect(find.text('It starts paused, at 1:35.'), findsOneWidget);
    await tapOn(tester, start);
    expect(api.log, contains('video  dQw4w9WgXcQ at 95 s in workshop'));
    expect(sent('video_watch'), ['video-dQw4w9WgXcQ']);
    await push(tester, id: 'video-dQw4w9WgXcQ', startedBy: 'ann');
    expect(find.text("Ann's video"), findsWidgets);
    expect(find.textContaining('sees your internet address'), findsOneWidget);
    await agree(tester);
    expect(find.text('Open on YouTube'), findsOneWidget);
    expect(find.text('Watching: You, Mako'), findsOneWidget);
    expect(find.text('1:35'), findsOneWidget);

    await tapOn(tester, find.text('Viewers can pause and skip'));
    expect(api.log.last, 'viewers control video-dQw4w9WgXcQ: false');
    await tapOn(tester, button('End the video'));
    expect(api.log.last, 'end video-dQw4w9WgXcQ');
  });

  testWidgets('everyone can pause and skip, and sees who did', (tester) async {
    api.posted.add(film());
    await open(tester);
    expect(find.textContaining('A video to watch together'), findsOneWidget);
    await tapOn(tester, button('Watch'));
    expect(sent('video_watch'), ['film']);
    await push(tester);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('End the video'), findsNothing);

    await tapOn(tester, find.byTooltip('Play for everyone'));
    expect(api.log.last, 'play film at 95 s');
    expect(find.text('You pressed play'), findsOneWidget);
    await push(tester, changedBy: 'mako', revision: 3);
    expect(find.text('Mako paused'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Ahead 10 seconds for everyone'));
    expect(api.log.last, 'pause film at 105 s');
    expect(find.text('You skipped to 1:45'), findsOneWidget);

    await push(tester, viewersControl: false, revision: 5);
    expect(find.text('Only Mako can pause and skip.'), findsOneWidget);
    final play = find.ancestor(
      of: find.byIcon(Icons.play_arrow),
      matching: find.byType(IconButton),
    );
    expect(tester.widget<IconButton>(play).onPressed, null);

    live.push({'type': 'video_closed', 'video_id': 'film', 'reason': 'over'});
    await tester.pumpAndSettle();
    expect(find.text('The video is over'), findsOneWidget);
  });

  testWidgets('leaving the page stops watching', (tester) async {
    api.posted.add(film());
    await open(tester);
    await tapOn(tester, button('Watch'));
    await push(tester);
    await tapOn(tester, find.text('netcode').first);
    expect(sent('video_leave'), ['film']);
  });

  testWidgets('a call offers it under its activities', (tester) async {
    await open(tester);
    final session = app.session!;
    await session.joinCall(session.loadedChannel('workshop')!);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Workshop').first);
    await tapOn(tester, button('Activities'));
    await tapOn(tester, find.text('Watch together'));
    for (final name in ['Mute', 'Deafen', 'Leave']) {
      expect(find.text(name).hitTestable(), findsOneWidget, reason: name);
    }
    await tester.enterText(
      find.widgetWithText(TextField, 'Link to a video on YouTube'),
      'https://youtu.be/dQw4w9WgXcQ',
    );
    await tester.pumpAndSettle();
    await tapOn(tester, button('Start the video'));
    await push(tester, id: 'video-dQw4w9WgXcQ', startedBy: 'ann');
    expect(find.text('Load YouTube'), findsOneWidget);
    expect(session.callChannel?.id, 'workshop');
  });

  testWidgets('someone who does not try new things sees only the chat', (
    tester,
  ) async {
    api.posted.add(film());
    await open(tester, triesLater: false);
    expect(find.text('Watch a video'), findsNothing);
    expect(find.text('Watch'), findsNothing);
    await tapOn(tester, button('Chat'));
    expect(
      find.textContaining("This app can't show the video yet."),
      findsOneWidget,
    );
    expect(sent('video_watch'), isEmpty);
  });

  testWidgets('a video needs the permission for sound too', (tester) async {
    final workshop = api.serverList.first.channels.first;
    api.serverList = [
      ServerDetails(
        id: 's1',
        name: 'nullHybrid',
        seq: 100,
        hasVideos: true,
        hasPermissionParts: true,
        channels: [
          Channel(
            id: workshop.id,
            name: workshop.name,
            kind: ChannelKind.voice,
            // All that a stream without sound needs.
            permissions: {...workshop.permissions, 'start_streams'},
          ),
        ],
      ),
    ];
    await open(tester);
    expect(find.text('Start a stream'), findsOneWidget);
    expect(find.text('Watch a video'), findsNothing);
  });

  group('the player', () {
    late List<MethodCall> calls;
    const channel = MethodChannel('null9/youtube');

    /// Stands in for the system, which has a web view.
    void haveWindow(WidgetTester tester, {Duration? opensAfter}) {
      calls = [];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'open' && opensAfter != null) {
          await Future<void>.delayed(opensAfter);
        }
        return call.method == 'open' ? true : null;
      });
    }

    Object? last(String method) => [
      for (final call in calls)
        if (call.method == method) call.arguments,
    ].lastOrNull;

    Future<void> hear(
      WidgetTester tester,
      String text, {
      String method = 'said',
      int? number,
    }) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall(method, {
            'number': number ?? (last('open')! as Map)['number'],
            'text': text,
          }),
        ),
        null,
      );
      await tester.pumpAndSettle();
    }

    Future<void> watch(WidgetTester tester) async {
      haveWindow(tester);
      api.posted.add(film());
      await open(tester);
      await tapOn(tester, button('Watch'));
      await push(tester, playing: true);
      expect(calls, isEmpty);
      await agree(tester);
      await hear(tester, 'ready');
    }

    testWidgets('follows everyone, and has nothing in front', (tester) async {
      await watch(tester);
      expect((last('open')! as Map)['page'], contains('YT.Player'));
      expect(last('say'), startsWith('load dQw4w9WgXcQ 95.'));
      final place = last('show')! as Map;
      expect(place['width'], greaterThan(400));
      final controls = tester.getRect(find.byTooltip('Pause for everyone'));
      expect(controls.top, greaterThanOrEqualTo(place['y'] + place['height']));

      await hear(tester, 'at 1 95.00 600.00');
      calls.clear();
      // A window of the app in front of it.
      final page = tester.element(find.byTooltip('Pause for everyone'));
      showDialog<void>(
        context: page,
        builder: (_) => const AlertDialog(title: Text('In front')),
      ).ignore();
      await tester.pumpAndSettle();
      expect(calls.map((call) => call.method), ['say', 'hide']);
      expect(last('say'), 'pause');
      Navigator.of(page, rootNavigator: true).pop();
      await tester.pumpAndSettle();
      expect(last('show'), place);
      expect(last('say'), 'play');
    });

    testWidgets('stops while the app is away, and with the page', (
      tester,
    ) async {
      await watch(tester);
      final openNumber = (last('open')! as Map)['number'] as int;
      await hear(tester, 'at 1 95.00 600.00');
      calls.clear();
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(calls.map((call) => call.method), ['say', 'hide']);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(last('say'), 'play');

      // On Android, a closed screen takes the player along.
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      calls.removeWhere((call) => call.method != 'open');
      await hear(tester, '', method: 'gone', number: openNumber);
      expect(calls.where((call) => call.method == 'open'), isEmpty);
      tester.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(calls.where((call) => call.method == 'open'), hasLength(1));
      await tapOn(tester, find.text('netcode').first);
      expect(calls.last.method, 'close');
    });

    testWidgets('says what the person can do', (tester) async {
      await watch(tester);
      final number = (last('open')! as Map)['number'] as int;
      await hear(tester, 'error 150', number: number - 1);
      expect(find.text('Open on YouTube'), findsNothing);
      await hear(tester, 'blocked');
      expect(find.textContaining('Press play in the picture'), findsOneWidget);
      await hear(tester, 'at 1 95.00 600.00');
      expect(find.textContaining('Press play in the picture'), findsNothing);
      // Starting can look like a pause.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2100)),
      );
      await hear(tester, 'at 2 95.00 600.00');
      await hear(tester, 'at 2 95.00 600.00');
      expect(find.text('You paused only for yourself.'), findsOneWidget);
      await tapOn(tester, button('Go on with the others'));
      expect(last('say'), 'play');
      await hear(tester, 'error 150');
      expect(
        find.textContaining("YouTube doesn't let this video play here."),
        findsOneWidget,
      );
      expect(find.text('Open on YouTube'), findsOneWidget);
    });

    testWidgets('can be seen again after a slow start anew', (tester) async {
      await watch(tester);
      await hear(tester, 'at 1 95.00 600.00');
      final number = (last('open')! as Map)['number'] as int;
      haveWindow(tester, opensAfter: const Duration(milliseconds: 700));
      await hear(tester, '', method: 'gone', number: number);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      // The app draws meanwhile, and nothing could show yet.
      for (var i = 0; i < 5; i++) {
        tester.binding.scheduleFrame();
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(calls.map((call) => call.method), ['close', 'open']);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await hear(tester, 'ready');
      expect(calls.map((call) => call.method), [
        'close',
        'open',
        'show',
        'say',
      ]);
    });

    testWidgets('comes back after its program ended, but not for ever', (
      tester,
    ) async {
      await watch(tester);
      for (var i = 0; i < 4; i++) {
        await hear(tester, '', method: 'gone');
      }
      expect(calls.where((call) => call.method == 'open'), hasLength(4));
      expect(find.text('Open on YouTube'), findsOneWidget);
    });
  });

  for (final size in const [_phone, Size(700, 700), _desktop]) {
    testWidgets('large text fits at $size', (tester) async {
      api.posted.add(film());
      await open(tester, size: size, text: 2);
      await tapOn(tester, button('Watch a video'));
      expect(find.text('Viewers can pause and skip'), findsOneWidget);
      await tapOn(
        tester,
        size == _desktop ? button('Cancel') : find.byTooltip('Back').last,
      );
      await tapOn(tester, button('Watch'));
      await push(tester, viewersControl: false);
      expect(find.byTooltip('Play for everyone'), findsOneWidget);
    });
  }
}
