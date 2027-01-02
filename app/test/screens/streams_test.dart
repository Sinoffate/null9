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
import 'package:null9/call/streaming.dart';
import 'package:null9/call/viewer_voice.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/screens/stream_view.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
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

ShareDevice _device(String user, {bool isInCall = false}) => ShareDevice(
  identity: '$user:1',
  deviceKey: 'key of $user:1',
  name: '${user[0].toUpperCase()}${user.substring(1)}',
  trust: DeviceTrust.notVerified,
  isMe: user == 'ann',
  isInCall: isInCall,
);

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late AppModel app;

  setUp(() {
    api = FakeNull9Api()
      ..memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'mako', username: 'mako', displayName: 'Mako'),
        Member(id: 'dax', username: 'dax', displayName: 'Dax'),
      ];
    live = FakeLive();
    calls = FakeCallService();
  });

  Message stream(
    String id,
    int seq, {
    String title = 'Racing in the hills',
    DateTime? ended,
    int replies = 0,
    String channel = 'workshop',
  }) => Message(
    id: id,
    channelId: channel,
    seq: seq,
    authorId: 'mako',
    authorName: 'Mako',
    body: title,
    nonce: 'nonce $id',
    createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
    isStream: true,
    streamEndedAt: ended,
    replyCount: replies,
  );

  Message reply(String id, int seq, String root, String body) => Message(
    id: id,
    channelId: 'workshop',
    seq: seq,
    authorId: 'dax',
    authorName: 'Dax',
    body: body,
    nonce: 'nonce $id',
    createdAt: DateTime.now(),
    threadRootId: root,
  );

  /// Says which streams the server has a watch group for.
  Future<void> present(
    WidgetTester tester,
    List<String> ids, {
    String channel = 'workshop',
  }) async {
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'mako', 'dax'],
      'calls': <String, Object?>{},
      'streams': {
        channel: {
          for (final id in ids) id: {'user_id': 'mako', 'watch_group': 'g $id'},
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
    bool triesLater = false,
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
      ..triesNext = triesLater
      ..triesLater = triesLater;
    app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse('voice.example.org'),
          'token',
          api.account,
        ),
      voice: voiceFor(calls),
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
        streamWindows: windows,
      ),
    );
    await app.start();
    await tester.pumpAndSettle();
    live.ready({'s1': 100});
    await tester.pumpAndSettle();
    addTearDown(app.dispose);
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  Future<void> tapOn(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openList(WidgetTester tester) =>
      tapOn(tester, find.text('Streams').first);

  WatchedShare share({
    WatchPhase phase = WatchPhase.watching,
    WatchEnd? end,
    bool isPictureClosed = false,
  }) => WatchedShare(
    id: 1,
    channelId: 'workshop',
    userId: 'mako',
    streamId: 'hills',
    name: 'Mako',
    phase: phase,
    end: end,
    sharer: _device('mako'),
    viewers: [_device('dax'), _device('ann')],
    hasPicture: phase == WatchPhase.watching && !isPictureClosed,
    hasSound: isPictureClosed,
    isPictureClosed: isPictureClosed,
  );

  Future<void> show(
    WidgetTester tester,
    List<WatchedShare> watched, {
    OwnShareState? own,
  }) async {
    calls.watching.state.value = WatchState(watched: watched, own: own);
    await tester.pumpAndSettle();
  }

  final chatField = find.descendant(
    of: find.byType(StreamSide),
    matching: find.byType(TextField),
  );

  _testDesktop('an older server shows nothing about streams', (tester) async {
    api.hasNoStreams = true;
    await open(tester);
    expect(find.text('Streams'), findsNothing);
  });

  _testDesktop('the list has what runs and what ended', (tester) async {
    api.posted.addAll([
      stream('old', 101, title: '', ended: DateTime.now(), replies: 3),
      stream('hills', 102),
    ]);
    await open(tester);
    await present(tester, ['hills']);
    expect(find.text('1 live'), findsOneWidget);
    await openList(tester);
    expect(find.text('Racing in the hills'), findsOneWidget);
    expect(find.text('Mako, in Workshop'), findsOneWidget);
    expect(find.text('Not in voice. Started 5 minutes ago.'), findsOneWidget);
    expect(find.text("Mako's stream"), findsOneWidget);
    expect(button('3 messages'), findsOneWidget);
    expect(button('Watch'), findsOneWidget);
    // Whether it is encrypted is said beside a picture only.
    expect(find.text('Encrypted'), findsNothing);
  });

  _testDesktop('watching joins no voice, and the chat is beside it', (
    tester,
  ) async {
    api.posted.addAll([
      stream('hills', 102),
      reply('r1', 103, 'hills', 'Nice corner'),
    ]);
    await open(tester);
    await present(tester, ['hills']);
    await openList(tester);
    await tapOn(tester, button('Watch'));
    expect(calls.watching.asked, ['watch workshop mako hills']);
    expect(calls.state.value.phase, CallPhase.idle);
    await show(tester, [share()]);
    expect(find.text('Nice corner'), findsOneWidget);
    expect(
      find.textContaining('The chat and the title are not'),
      findsOneWidget,
    );

    await tester.enterText(chatField, 'fast');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final sent = api.posted.last;
    expect(sent.body, 'fast');
    expect(sent.threadRootId, 'hills');

    await tapOn(tester, button('Viewers, 2'));
    expect(find.text('Dax'), findsOneWidget);
    expect(
      find.textContaining('Your app checks that, not the server.'),
      findsOneWidget,
    );
  });

  for (final size in const [_phone, _desktop]) {
    testWidgets('only the sound leaves the chat at $size', (tester) async {
      api.posted.addAll([
        stream('hills', 102),
        reply('r1', 103, 'hills', 'Nice corner'),
      ]);
      await open(tester, size: size);
      await present(tester, ['hills']);
      await openList(tester);
      await tapOn(tester, button('Watch'));
      await show(tester, [share()]);
      final before = tester.getTopLeft(find.byType(StreamSide));
      await show(tester, [share(isPictureClosed: true)]);
      expect(find.text('Only the sound'), findsOneWidget);
      expect(find.text('Nice corner'), findsOneWidget);
      if (size == _phone) {
        // The chat has the room of the picture.
        expect(
          tester.getTopLeft(find.byType(StreamSide)).dy,
          lessThan(before.dy - 50),
        );
      }
      await tapOn(tester, button('Show the picture').first);
      expect(calls.watching.asked.last, 'open picture 1');
      // The end takes the whole place again.
      await show(tester, [
        share(
          phase: WatchPhase.ended,
          end: WatchEnd.stopped,
          isPictureClosed: true,
        ),
      ]);
      expect(find.text('Only the sound'), findsNothing);
    });
  }

  _testDesktop('several at once, with the chat of the large one', (
    tester,
  ) async {
    WatchedShare one(int id, String stream) => WatchedShare(
      id: id,
      channelId: 'workshop',
      userId: 'mako',
      streamId: stream,
      name: 'Mako',
      phase: WatchPhase.watching,
      sharer: _device('mako'),
      viewers: [_device('ann')],
      hasPicture: true,
    );
    api.posted.addAll([
      stream('hills', 102),
      stream('boss', 103, title: 'Last boss'),
      reply('r1', 104, 'boss', 'Dodge left'),
    ]);
    await open(tester);
    await present(tester, ['hills', 'boss']);
    await openList(tester);
    await tapOn(tester, button('Watch').first);
    final first = calls.watching.asked.single.endsWith('hills') ? 1 : 2;
    await show(tester, [one(first, first == 1 ? 'hills' : 'boss')]);
    // The one that they look at is the last to pause.
    expect(calls.watching.preferred, first);
    await show(tester, [one(1, 'hills'), one(2, 'boss')]);
    expect(find.text('picture 1'), findsOneWidget);
    expect(find.text('picture 2'), findsOneWidget);
    expect(find.byType(StreamSide), findsOneWidget);

    await tapOn(tester, find.byTooltip('Show all'));
    expect(calls.watching.preferred, isNull);
    expect(find.byType(StreamSide), findsNothing);
    expect(find.textContaining('Last boss in Workshop'), findsOneWidget);
    await tester.tap(find.text('picture 2'));
    await tester.pumpAndSettle(kDoubleTapTimeout);
    expect(calls.watching.preferred, 2);
    expect(find.text('Dodge left'), findsOneWidget);
    await tapOn(tester, find.text('picture 1'));
    expect(calls.watching.preferred, 1);
    expect(find.text('Dodge left'), findsNothing);
    expect(chatField, findsOneWidget);
  });

  void hear(String emoji, int count) => live.push({
    'type': 'stream_reactions',
    'stream_id': 'hills',
    'reactions': [
      {'emoji': emoji, 'count': count},
    ],
  });

  Future<void> watch(WidgetTester tester, {bool triesLater = true}) async {
    api.posted.add(stream('hills', 102));
    await open(tester, triesLater: triesLater);
    await present(tester, ['hills']);
    await openList(tester);
    await tapOn(tester, button('Watch'));
    await show(tester, [share()]);
  }

  final reactions = find.byIcon(Icons.add_reaction_outlined);

  _testDesktop('viewers react, and see what others send', (tester) async {
    await watch(tester);
    await tapOn(tester, reactions);
    await tapOn(tester, find.byTooltip('fire'));
    expect(live.socket.sent.last, {
      'type': 'stream_reaction',
      'stream_id': 'hills',
      'emoji': '🔥',
    });
    // One that is not among the first few can be pressed again after that.
    await tapOn(tester, find.byTooltip('More emoji'));
    await tapOn(tester, find.byTooltip('party popper'));
    expect((live.socket.sent.last! as Map)['emoji'], '🎉');
    if (find.byTooltip('party popper').evaluate().isEmpty) {
      await tapOn(tester, reactions);
    }
    await tapOn(tester, find.byTooltip('party popper'));
    expect((live.socket.sent.last! as Map)['emoji'], '🎉');

    hear('👏', 7);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('7'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('7'), findsNothing);
  });

  _testDesktop('emoji are named after the server of the stream', (
    tester,
  ) async {
    api
      ..putEmoji('raid', Uint8List(1))
      ..serverList = [
        ...api.serverList,
        const ServerDetails(id: 's2', name: 'Friday raids', seq: 7),
      ]
      ..posted.add(stream('hills', 102));
    await open(
      tester,
      windows: StreamWindows(FakeWindows(tester)),
      triesLater: true,
    );
    final name = api.serverList.first.name;
    await present(tester, ['hills']);
    await openList(tester);
    await tapOn(tester, button('Watch'));
    await show(tester, [share()]);
    await tapOn(tester, find.byTooltip('Open in its own window'));
    await tapOn(tester, find.text('Friday raids').first);
    await tapOn(tester, reactions);
    await tapOn(tester, find.byTooltip('More emoji'));
    final dialog = find.byType(AlertDialog);
    Finder inDialog(String text) =>
        find.descendant(of: dialog, matching: find.text(text));
    expect(inDialog(name), findsOneWidget);
    expect(inDialog('Friday raids'), findsNothing);
  });

  _testDesktop('someone who turns reactions off sees none', (tester) async {
    await watch(tester);
    await tapOn(tester, reactions);
    await tapOn(tester, find.text('Show reactions'));
    expect(find.byTooltip('fire'), findsNothing);
    hear('👏', 7);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('7'), findsNothing);
  });

  _testDesktop('someone who may not react can still turn them off', (
    tester,
  ) async {
    final server = api.serverList.first;
    api.serverList = [
      ServerDetails(
        id: server.id,
        name: server.name,
        seq: server.seq,
        hasStreamReactions: true,
        channels: const [
          Channel(
            id: 'workshop',
            name: 'Workshop',
            kind: ChannelKind.voice,
            permissions: {'view_channel', 'connect'},
          ),
        ],
      ),
    ];
    await watch(tester);
    await tapOn(tester, reactions);
    expect(find.byTooltip('fire'), findsNothing);
    expect(find.text('Show reactions'), findsOneWidget);
  });

  _testDesktop('nobody notices reactions before their release', (tester) async {
    await watch(tester, triesLater: false);
    expect(reactions, findsNothing);
    hear('👏', 7);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('7'), findsNothing);
  });

  _testDesktop('whoever streams sees reactions in the panel and preview', (
    tester,
  ) async {
    await open(tester, triesLater: true);
    await openList(tester);
    await tapOn(tester, button('Start a stream'));
    await tapOn(tester, find.text('Notes'));
    calls.streaming.preview = const Text('what I stream');
    await tapOn(tester, button('Start streaming'));
    await tapOn(tester, button('Show preview').first);
    final id = api.posted.last.id;
    await show(
      tester,
      [],
      own: OwnShareState(channelId: 'workshop', streamId: id),
    );
    expect(find.text('No reactions right now'), findsOneWidget);
    live.push({
      'type': 'stream_reactions',
      'stream_id': id,
      'reactions': [
        {'emoji': '👏', 'count': 7},
      ],
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Over the preview, and below it.
    expect(find.text('👏'), findsOneWidget);
    expect(find.text('👏 7'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Hide reactions'));
    expect(find.text('👏'), findsNothing);
    expect(find.text('Reactions are hidden'), findsOneWidget);
    await tapOn(tester, button('Stop streaming').first);
    await tester.pump(const Duration(seconds: 11));
  });

  _testDesktop('the chat stays when the stream ends', (tester) async {
    api.posted.add(stream('hills', 102));
    await open(tester);
    await present(tester, ['hills']);
    await openList(tester);
    await tapOn(tester, button('Watch'));
    await show(tester, [share()]);
    live.event(
      'message_updated',
      104,
      message: stream('hills', 102, ended: DateTime.now()),
    );
    await show(tester, [share(phase: WatchPhase.ended, end: WatchEnd.over)]);
    expect(find.text('Mako stopped streaming'), findsOneWidget);
    expect(find.textContaining('stopped sharing'), findsNothing);
    expect(chatField, findsOneWidget);
    await tapOn(tester, button('Back to streams'));
    expect(find.text('Ended streams'), findsOneWidget);
  });

  _testDesktop('starting one joins no voice and says who sees what', (
    tester,
  ) async {
    await open(tester);
    await openList(tester);
    await tapOn(tester, button('Start a stream'));
    expect(
      find.textContaining(
        'Everyone who can see Workshop sees the title and the chat, also those '
        'who may not join it.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('your microphone stays off'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'What are you streaming? (optional)'),
      'My game',
    );
    await tapOn(tester, find.text('Notes'));
    calls.streaming.preview = const Text('what I stream');
    await tapOn(tester, button('Start streaming'));
    expect(api.log, contains('stream My game in workshop'));
    expect(calls.state.value.phase, CallPhase.idle);
    expect(find.text('You are streaming'), findsWidgets);
    expect(
      find.textContaining('You are not in voice, and your microphone is off.'),
      findsOneWidget,
    );

    // How much goes out is in sight, and the rest behind the icon.
    expect(find.textContaining('Sending'), findsNothing);
    calls.streaming.details = const StreamDetails(
      isMine: true,
      kbps: 4800,
      goalKbps: 28000,
      codec: 'AV1',
      usesHardware: true,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Sending 4.8 of up to 28.0 Mbps'), findsWidgets);
    await tapOn(tester, find.byIcon(Icons.info_outline).first);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Graphics hardware'), findsOneWidget);
    await tapOn(tester, find.byIcon(Icons.info_outline).first);
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    [AppLifecycleState.inactive, AppLifecycleState.hidden].forEach(lifecycle);
    expect(calls.streaming.isMeasured, isFalse);
    [AppLifecycleState.inactive, AppLifecycleState.resumed].forEach(lifecycle);
    expect(calls.streaming.isMeasured, isTrue);
    await tester.pumpAndSettle();

    await tapOn(tester, button('Show preview').first);
    expect(find.text('what I stream'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Hide preview').first);

    // Its chat stays beside another channel.
    await tapOn(tester, find.text('netcode').first);
    expect(chatField, findsOneWidget);
    expect(find.text('Message netcode'), findsOneWidget);

    // A smaller window has no room for both.
    tester.view.physicalSize = const Size(1000, 800);
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('netcode'),
      find.byType(ListView).first,
      const Offset(0, -40),
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('netcode').first);
    expect(chatField, findsNothing);
    expect(find.text('Message netcode'), findsOneWidget);

    await tapOn(tester, button('Stop streaming').first);
    expect(calls.streaming.state.value.isOn, isFalse);
    expect(find.text('You are streaming'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('on a phone, the details leave free how to stop', (tester) async {
    await open(tester, size: _phone);
    calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
      channelId: 'workshop',
      streamId: 'mine',
      isEncrypted: true,
    );
    calls.streaming.details = const StreamDetails(isMine: true, kbps: 4800);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.info_outline).first);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Connection').hitTestable(), findsOneWidget);
    for (final free in ['Encrypted', 'Stop streaming']) {
      expect(find.text(free).hitTestable(), findsOneWidget, reason: free);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  _testDesktop('starting one asks for the encoder too, and keeps it', (
    tester,
  ) async {
    final encoders = find.byType(DropdownButtonFormField<ShareEncoder>);
    await open(tester);
    calls.encoders = {ShareEncoder.nvenc: {}};
    await openList(tester);
    await tapOn(tester, button('Start a stream'));
    await tester.ensureVisible(encoders);
    await tapOn(tester, encoders);
    await tapOn(tester, find.text('NVIDIA NVENC').last);
    await tester.ensureVisible(find.text('Notes'));
    await tapOn(tester, find.text('Notes'));
    await tapOn(tester, button('Start streaming'));
    const nvenc = EncoderChoice(ShareEncoder.nvenc);
    expect(calls.streaming.encoder, nvenc);
    expect(find.text('Encoder: NVIDIA NVENC'), findsOneWidget);
    await tapOn(tester, button('Stop streaming').first);
    await openList(tester);
    await tapOn(tester, button('Start a stream'));
    expect(find.text('NVIDIA NVENC'), findsOneWidget);
    await tapOn(tester, find.text('Cancel'));
    await tester.pump(const Duration(seconds: 2));
  });

  _testDesktop('starts with the settings of the last one, but no source', (
    tester,
  ) async {
    Future<void> pick(String label, String item) async {
      final list = find.widgetWithText(DropdownButtonFormField<Object>, label);
      await tester.ensureVisible(list);
      await tapOn(tester, list);
      await tester.ensureVisible(find.text(item).last);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text(item).last);
    }

    await open(tester);
    await openList(tester);
    await tapOn(tester, button('Start a stream'));
    await pick('Resolution', '1920 × 1080');
    await pick('Frames per second', '144');
    await tester.ensureVisible(find.text('Notes'));
    await tapOn(tester, find.text('Notes'));
    await tapOn(tester, button('Start streaming'));
    await tapOn(tester, button('Stop streaming').first);

    await openList(tester);
    await tapOn(tester, button('Start a stream'));
    expect(find.text('1920 × 1080'), findsOneWidget);
    expect(find.text('144'), findsOneWidget);
    expect(
      tester.widget<ButtonStyleButton>(button('Start streaming')).onPressed,
      isNull,
    );
    await tapOn(tester, find.text('Cancel'));
    await tester.pump(const Duration(seconds: 2));
  });

  _testDesktop('sound goes along when it is wanted, and the panel says so', (
    tester,
  ) async {
    await open(tester);
    await openList(tester);
    Future<void> start({required bool isOn}) async {
      await tapOn(tester, button('Start a stream'));
      final sound = find.widgetWithText(SwitchListTile, 'Share sound too');
      expect(tester.widget<SwitchListTile>(sound).value, isOn);
      if (!isOn) await tapOn(tester, sound);
      await tapOn(tester, find.text('Notes'));
      await tapOn(tester, button('Start streaming'));
    }

    await start(isOn: false);
    expect(calls.streaming.withSound, isTrue);
    expect(find.textContaining('Viewers hear your sound.'), findsOneWidget);

    calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
      channelId: 'workshop',
      streamId: 'x',
      soundNotice: 'You stream without sound now.',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Viewers hear your sound.'), findsNothing);
    expect(find.text('You stream without sound now.'), findsOneWidget);

    // It is remembered.
    calls.streaming.state.value = const StreamState();
    await tester.pumpAndSettle();
    await openList(tester);
    await start(isOn: true);
    expect(calls.streaming.withSound, isTrue);
    await tester.pump(const Duration(seconds: 2));
  });

  _testDesktop('no sound is offered where the person may not speak', (
    tester,
  ) async {
    api.addLounge(
      permissions: const {'view_channel', 'connect', 'share_screen'},
    );
    await open(tester);
    await openList(tester);
    await tapOn(tester, button('Start a stream'));
    expect(find.text('Share sound too'), findsOneWidget);
    await tapOn(tester, find.text('Workshop').last);
    await tapOn(tester, find.text('Lounge').last);
    expect(find.text('Share sound too'), findsNothing);
    await tapOn(tester, find.text('Notes'));
    await tapOn(tester, button('Start streaming'));
    expect(calls.streaming.withSound, isFalse);
    await tester.pump(const Duration(seconds: 2));
  });

  _testDesktop('a streamer decides whether viewers hear them', (tester) async {
    await open(tester);
    final voice = calls.viewerVoice;
    calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
      channelId: 'workshop',
      streamId: 'x',
      isEncrypted: true,
    );
    calls.watching.state.value = WatchState(
      own: OwnShareState(
        channelId: 'workshop',
        viewers: [
          const ShareDevice(
            identity: 'dax:1',
            deviceKey: 'key',
            name: 'Dax',
            trust: DeviceTrust.notVerified,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final row = find.widgetWithText(SwitchListTile, 'Viewers hear your mic');
    bool isOn() => tester.widget<SwitchListTile>(row).value;
    expect(isOn(), isFalse);
    expect(find.textContaining('your microphone is off'), findsOneWidget);
    await tapOn(tester, row);
    expect(isOn(), isTrue);
    expect(find.text('It opens when you speak.'), findsOneWidget);
    expect(find.textContaining('your microphone is off'), findsNothing);
    voice.state.value = const ViewerVoiceState(
      isOn: true,
      isReady: true,
      isOpen: true,
    );
    await tester.pumpAndSettle();
    expect(find.text('They hear you now.'), findsOneWidget);
    await tapOn(tester, row);
    expect(isOn(), isFalse);

    voice.turnOff('The connection was lost.');
    await tester.pumpAndSettle();
    expect(find.text('The connection was lost.'), findsOneWidget);
    voice.error = const CallException('No microphone is connected.');
    await tapOn(tester, row);
    expect(find.text('No microphone is connected.'), findsOneWidget);
    voice.canTurnOn = false;
    voice.turnOff();
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(row).onChanged, isNull);
    await tester.pump(const Duration(seconds: 5));
  });

  _testDesktop('one stream or share at a time', (tester) async {
    await open(tester);
    calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
      channelId: 'workshop',
      streamId: 'x',
    );
    await tester.pumpAndSettle();
    await openList(tester);
    expect(
      tester.widget<ButtonStyleButton>(button('Start a stream')).onPressed,
      isNull,
    );
  });

  _testDesktop('someone who may not join may read, but not watch', (
    tester,
  ) async {
    api
      ..addLounge(permissions: const {'view_channel', 'send_messages'})
      ..posted.add(stream('hills', 102, channel: 'lounge'));
    await open(tester);
    await present(tester, ['hills'], channel: 'lounge');
    await openList(tester);
    expect(button('Watch'), findsNothing);
    await tapOn(tester, button('Chat'));
    expect(
      find.text('You may read the chat here, but not watch.'),
      findsOneWidget,
    );
    expect(chatField, findsOneWidget);
  });

  _testDesktop('a window opens once there is a picture', (tester) async {
    final windows = FakeWindows(tester);
    api.posted.add(stream('hills', 102));
    await open(tester, windows: StreamWindows(windows));
    await present(tester, ['hills']);
    await openList(tester);
    await tapOn(tester, button('Open in a window'));
    expect(windows.log, isEmpty);
    await show(tester, [share()]);
    expect(windows.log, isNotEmpty);
  });

  _testDesktop('the window has the chat, whatever the app shows', (
    tester,
  ) async {
    final system = FakeWindows(tester);
    api.posted.addAll([
      stream('hills', 102),
      reply('r1', 103, 'hills', 'Nice corner'),
    ]);
    await open(tester, windows: StreamWindows(system));
    await present(tester, ['hills']);
    await openList(tester);
    await tapOn(tester, button('Watch'));
    await show(tester, [share()]);
    await tapOn(tester, find.byTooltip('Open in its own window'));
    await tapOn(tester, find.text('netcode').first);
    // Only the window has it now.
    expect(chatField, findsOneWidget);
    expect(find.text('Nice corner'), findsOneWidget);

    final again = reply('r2', 104, 'hills', 'And again');
    api.posted.add(again);
    live.event('message_created', 104, message: again);
    await tester.pumpAndSettle();
    expect(find.text('And again'), findsOneWidget);

    await tapOn(tester, chatField);
    system.log.clear();
    await tester.enterText(chatField, 'fast');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    // The picture goes full screen with an F. The chat takes it as a letter.
    expect(system.log, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(api.posted.last.threadRootId, 'hills');
    expect(api.posted.last.body, 'fas');

    await tapOn(tester, find.byTooltip('Hide chat'));
    expect(chatField, findsNothing);
    await tapOn(tester, find.byTooltip('Show chat'));
    expect(find.text('And again'), findsOneWidget);

    // The page beside it goes on with the same chat when the window closes.
    await openList(tester);
    await tapOn(tester, button('Watching'));
    system.askToClose(system.opened.keys.single);
    await tester.pumpAndSettle();
    expect(chatField, findsOneWidget);
    expect(find.text('And again'), findsOneWidget);
  });

  testWidgets('on a phone the chat is below the picture', (tester) async {
    api.posted.addAll([
      stream('hills', 102),
      reply('r1', 103, 'hills', 'Nice corner'),
    ]);
    await open(tester, size: _phone);
    await present(tester, ['hills']);
    await openList(tester);
    await tapOn(tester, button('Watch'));
    await show(tester, [share()]);
    expect(find.text('Nice corner'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.text('Watch or stream without joining voice'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.text('netcode'), findsOneWidget);
  });

  for (final size in const [_phone, Size(700, 700), _desktop]) {
    testWidgets('large text fits at $size', (tester) async {
      api.posted.addAll([
        stream('old', 101, ended: DateTime.now(), replies: 3),
        stream('hills', 102),
      ]);
      await open(tester, size: size, text: 2);
      await present(tester, ['hills']);
      await openList(tester);
      await tester.ensureVisible(button('Watch'));
      await tester.pumpAndSettle();
      await tapOn(tester, button('Watch'));
      await show(tester, [share()]);
      await show(tester, [share(isPictureClosed: true)]);
      expect(find.text('Only the sound'), findsOneWidget);
    });
  }
}
