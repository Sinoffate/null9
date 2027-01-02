import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/direct/chat_view.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/profiles/profile_window.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/channel_list.dart' show CountBadge;
import 'package:null9/screens/search_view.dart';
import 'package:null9/screens/stream_view.dart';
import 'package:null9/voice_input/game_voice.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../direct/fake_direct.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../interfaces/fake_edge.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const _jump = 'Jump to a channel or person';
final _box = find.bySemanticsLabel('Quick switcher');
final _field = find.descendant(of: _box, matching: find.byType(TextField));

/// What can be pressed and says [word] first. Not by what a screen reader says now, because
/// that is only the box while it is open.
Finder _saying(String word) => find.byWidgetPredicate((widget) {
  final words = switch (widget) {
    Text(:final data, :final semanticsLabel) => semanticsLabel ?? data,
    Semantics(:final properties) => properties.label,
    _ => null,
  };
  return words != null && RegExp('^$word\\b').hasMatch(words);
}).hitTestable();

ServerDetails _friday({
  Set<String> held = all,
  bool isTakenOut = false,
  bool isMutedHere = false,
  DateTime? timedOutUntil,
}) => ServerDetails(
  id: 's2',
  name: 'Friday raids',
  seq: 100,
  ownerId: 'x',
  timedOutUntil: timedOutUntil,
  permissions: held,
  channels: [
    Channel(
      id: 'maps',
      name: 'new-maps',
      kind: ChannelKind.text,
      permissions: held,
    ),
    Channel(
      id: 'match',
      name: 'Next match',
      kind: ChannelKind.voice,
      permissions: held,
      isTakenOut: isTakenOut,
      isMutedHere: isMutedHere,
    ),
  ],
);

bool _hasFocus(WidgetTester tester) =>
    Focus.of(tester.element(find.text(_jump))).hasPrimaryFocus;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // A font that arrives while a test ends would count as an animation left running.
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );
  late OpenApp it;
  setUp(() {
    it = OpenApp()..api.serverList = [serverWith(), _friday()];
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    final hotkeys = it.hotkeys = Hotkeys(
      voice: it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
    );
    addTearDown(hotkeys.dispose);
    await it.open(tester, size: size);
    it.live.ready({'s1': 100, 's2': 100});
    await tester.pumpAndSettle();
  }

  Future<void> ctrlK(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester) =>
      press(tester, LogicalKeyboardKey.enter);

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(_field, text);
    await tester.pumpAndSettle();
  }

  /// The rows, as a screen reader says them.
  List<String> rows(WidgetTester tester) => [
    for (final row in tester.widgetList<Semantics>(
      find.descendant(
        of: _box,
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.selected != null,
        ),
      ),
    ))
      row.properties.label!,
  ];

  String marked(WidgetTester tester) => tester
      .widgetList<Semantics>(
        find.descendant(
          of: _box,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && (w.properties.selected ?? false),
          ),
        ),
      )
      .single
      .properties
      .label!;

  void calls(Map<String, Map<String, Map<String, Object>>> now) =>
      it.live.push({
        'type': 'presence',
        'server_id': 's2',
        'online': ['ann', 'tess', 'mako'],
        'calls': now,
      });

  testDesktop('without the switch Ctrl+K searches messages as before', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await open(tester);
    await ctrlK(tester);
    expect(_box, findsNothing);
    expect(find.byType(SearchView), findsOneWidget);
    expect(find.text(_jump), findsNothing);
    expect(it.settings.choicesWith('switcher.'), isEmpty);
  });

  testDesktop('a few letters and Enter go to a channel of another server', (
    tester,
  ) async {
    await open(tester);
    await ctrlK(tester);
    it.api.log.clear();
    await type(tester, 'ne');
    expect(rows(tester), [
      'netcode, text channel, nullHybrid',
      'new-maps, text channel, Friday raids',
      'Next match, voice channel, Friday raids',
      'Search messages for "ne" in nullHybrid',
    ]);
    expect(marked(tester), startsWith('netcode'));
    // Nothing was asked for.
    await tester.pump(const Duration(seconds: 2));
    expect(it.api.log, isEmpty);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(marked(tester), startsWith('new-maps'));
    await enter(tester);
    expect(_box, findsNothing);
    expect(it.session.serverId, 's2');
    expect(it.session.channel?.id, 'maps');
  });

  testDesktop('Escape and a second Ctrl+K close it, and keep what was typed', (
    tester,
  ) async {
    await open(tester);
    final message = find.byType(EditableText).first;
    await tester.enterText(message, 'half a mess');
    await ctrlK(tester);
    expect(_box, findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(_box, findsNothing);
    final writes = tester.widget<EditableText>(message);
    expect(writes.controller.text, 'half a mess');
    expect(writes.focusNode.hasFocus, isTrue);
    await ctrlK(tester);
    await ctrlK(tester);
    expect(_box, findsNothing);
    expect(writes.focusNode.hasFocus, isTrue);
  });

  testDesktop('a voice channel takes two presses', (tester) async {
    await open(tester);
    calls({
      'match': {'tess': {}, 'mako': {}},
    });
    await ctrlK(tester);
    await type(tester, 'next');
    expect(rows(tester).first, contains('Friday raids. 2 people'));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('Join Next match'), findsOneWidget);
    expect(find.text('are there'), findsOneWidget);
    expect(find.text('Your microphone will be on'), findsOneWidget);
    // Held down.
    for (var n = 0; n < 5; n++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(_box, findsOneWidget);
    expect(it.session.callChannel, isNull);

    await enter(tester);
    expect(_box, findsNothing);
    expect(it.session.callChannel?.id, 'match');
    expect(it.session.serverId, 's2');
  });

  testDesktop('a double press joins nothing', (tester) async {
    await open(tester);
    await ctrlK(tester);
    await type(tester, 'next');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(_box, findsOneWidget);
    expect(it.api.log.where((line) => line.contains('call')), isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    await enter(tester);
    expect(it.session.callChannel?.id, 'match');
  });

  testDesktop('it can be opened without joining', (tester) async {
    await open(tester);
    await ctrlK(tester);
    await type(tester, 'next');
    await enter(tester);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 300));
    await enter(tester);
    expect(it.session.channel?.id, 'match');
    expect(it.session.callChannel, isNull);
  });

  for (final (why, server, words) in [
    ('may not', _friday(held: {'view_channel'}), 'You may not join calls here'),
    (
      'was taken out',
      _friday(isTakenOut: true),
      'A moderator took you out of this call',
    ),
    (
      'is timed out',
      _friday(timedOutUntil: DateTime.now().add(const Duration(hours: 1))),
      'You are timed out on Friday raids, so you may not join calls there yet',
    ),
  ]) {
    testDesktop('someone who $why has no way to join', (tester) async {
      it.api.serverList = [serverWith(), server];
      await open(tester);
      await ctrlK(tester);
      await type(tester, 'next');
      await enter(tester);
      expect(find.text('Join Next match'), findsNothing);
      expect(find.text(words), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      await enter(tester);
      expect(it.session.channel?.id, 'match');
      expect(it.session.callChannel, isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testDesktop('it says so when the microphone stays off', (tester) async {
    it.api.serverList = [serverWith(), _friday(isMutedHere: true)];
    await open(tester);
    await ctrlK(tester);
    await type(tester, 'next');
    await enter(tester);
    expect(find.text('Muted by a moderator'), findsOneWidget);
    expect(find.text('Join Next match'), findsOneWidget);
  });

  testDesktop('it says so when a game closed the microphone', (tester) async {
    await open(tester);
    await it.voice.change(it.voice.settings.withMode(VoiceMode.pushToTalk));
    it.voice.useForGame(const GameVoice(mode: VoiceMode.voiceActivation));
    await tester.pumpAndSettle();
    await ctrlK(tester);
    await type(tester, 'next');
    await enter(tester);
    expect(
      find.text('A game changed your microphone, so you join muted'),
      findsOneWidget,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await enter(tester);
    expect(it.calls.state.value.isMuted, isTrue);
  });

  testDesktop('the call stays in reach, and moving asks before a share ends', (
    tester,
  ) async {
    await open(tester);
    await it.session.joinCall(it.session.channelHere('room')!);
    it.calls.state.value = const CallState(phase: CallPhase.inCall);
    await tester.pumpAndSettle();
    await ctrlK(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(CallBar),
        matching: find.bySemanticsLabel('Mute'),
      ),
    );
    await tester.pumpAndSettle();
    expect(it.calls.state.value.isMuted, isTrue);
    expect(_box, findsOneWidget);
    expect(
      tester.getRect(_box).overlaps(tester.getRect(find.byType(CallBar))),
      isFalse,
    );
    await type(tester, 'next');
    await enter(tester);
    expect(find.text('Move to Next match'), findsOneWidget);
    expect(find.text('Your microphone stays muted'), findsOneWidget);

    // Someone who shares is asked, and Enter is the answer that moves nobody.
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: 's', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    await tester.pump(const Duration(milliseconds: 300));
    await enter(tester);
    expect(find.text('Stop sharing and move to Next match?'), findsOneWidget);
    await enter(tester);
    expect(it.session.callChannel?.id, 'room');
    expect(it.session.serverId, 's1');

    // The channel of the call opens at once.
    await ctrlK(tester);
    await type(tester, 'staff');
    await enter(tester);
    expect(_box, findsNothing);
    expect(it.session.channel?.id, 'room');
  });

  for (final one in interfaces) {
    for (final size in {
      one.isEdgeBar ? const Size(1024, 640) : one.leastSize,
      desktop,
      const Size(3440, 1440),
    }) {
      testDesktop('${one.name} keeps the call in reach at $size', (
        tester,
      ) async {
        if (one.isEdgeBar) FakeEdge();
        it.settings.interface = one.id;
        await open(tester, size: size);
        await it.session.joinCall(it.session.channelHere('room')!);
        it.calls.state.value = const CallState(phase: CallPhase.inCall);
        await tester.pumpAndSettle();
        await ctrlK(tester);
        if (one.isBigScreen) {
          expect(_box, findsNothing);
          await tapOn(tester, find.text('Open it there'));
        }
        expect(_box, findsOneWidget);
        for (final label in ['Deafen', 'Leave']) {
          expect(_saying(label), findsWidgets, reason: label);
        }
        await tester.tap(_saying('Mute').first);
        await tester.pumpAndSettle();
        expect(it.calls.state.value.isMuted, isTrue);
        expect(_box, findsOneWidget);
        expect(_field.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testDesktop('a person opens as their profile, on their server', (
    tester,
  ) async {
    await open(tester);
    await ctrlK(tester);
    await type(tester, 'tess');
    expect(rows(tester), hasLength(3));
    expect(rows(tester).first, contains('Profile, Friday raids'));
    await enter(tester);
    expect(find.byType(ProfileWindow), findsOneWidget);
    expect(it.session.serverId, 's2');
    await tapOn(tester, find.text('Close'));
    // Nobody looks for themselves.
    await ctrlK(tester);
    await type(tester, 'ann');
    expect(
      find.text('No channel, stream or person has this name.'),
      findsOneWidget,
    );
  });

  group('with private messages', () {
    late FakeDirect direct;
    setUp(() {
      direct = it.direct = FakeDirect();
      it.settings.triesNext = true;
    });

    DirectChat? shown() => find.byType(ChatView).evaluate().isEmpty
        ? null
        : (find.byType(ChatView).evaluate().single.widget as ChatView).chat;

    testDesktop('a person opens them, and is not offered where they are open', (
      tester,
    ) async {
      await open(tester);
      await ctrlK(tester);
      await type(tester, 'tess');
      expect(rows(tester).first, contains('Private messages, Friday raids'));
      await enter(tester);
      expect(find.byType(ProfileWindow), findsNothing);
      expect(shown()?.others.single.id, 'tess');
      // Nothing about them needs the other server.
      expect(it.session.serverId, 's1');
      await ctrlK(tester);
      expect(rows(tester), [startsWith(it.session.channel!.name)]);
      await enter(tester);
      expect(shown(), isNull);
      await ctrlK(tester);
      expect(rows(tester).first, startsWith('Tess, person'));
      await enter(tester);
      expect(shown()?.others.single.id, 'tess');
    });

    for (final (why, prepare) in <(String, void Function())>[
      (
        'this device has none yet',
        () => direct.access = DirectAccess.notApproved,
      ),
      (
        'the person blocked them',
        () => it.api.whispers = const WhisperChoices(blocked: {'tess'}),
      ),
      (
        'their conversation is closed',
        () => direct.chats = [
          FakeChat(others: [tess], direct: direct, state: DirectState.closed),
        ],
      ),
      (
        'they refuse messages',
        () => direct.chats = [
          FakeChat(others: [tess], direct: direct, hold: const HoldRefused()),
        ],
      ),
    ]) {
      testDesktop('a person opens as their profile if $why', (tester) async {
        prepare();
        await open(tester);
        await ctrlK(tester);
        await type(tester, 'tess');
        expect(rows(tester).first, contains('Profile, Friday raids'));
        await enter(tester);
        expect(find.byType(ProfileWindow), findsOneWidget);
        expect(shown(), isNull);
      });
    }

    testDesktop('unread ones are listed, the newest first', (tester) async {
      const gone = DirectPerson(id: 'gone', name: 'Gone', username: 'gone');
      FakeChat chat(
        List<DirectPerson> others,
        int day, {
        int unread = 1,
        String name = '',
        DirectState state = DirectState.open,
      }) => FakeChat(
        others: others,
        direct: direct,
        isGroup: name.isNotEmpty,
        name: name,
        unread: unread,
        lastAt: DateTime(2026, 1, day),
        state: state,
      );
      final group = chat([tess, mako], 3, name: 'Movie night');
      direct.chats = [
        chat([tess], 1, unread: 2),
        group,
        chat([gone], 2),
        chat([vee], 4, unread: 0),
        chat([mako], 5)..notifies = false,
        chat([mako, vee], 6, name: 'Win a prize', state: DirectState.request),
      ];
      it.api.serverList = [
        serverWith().withChannels([
          const Channel(
            id: 'netcode',
            name: 'netcode',
            kind: ChannelKind.text,
            permissions: all,
          ),
          const Channel(
            id: 'loud',
            name: 'loud',
            kind: ChannelKind.text,
            permissions: all,
            unread: 1,
          ),
        ]),
        _friday(),
      ];
      await open(tester);
      await ctrlK(tester);
      expect(rows(tester), [
        'Movie night, group, Private group, 1 unread',
        'Gone, person, Private messages, 1 unread',
        startsWith('Tess, person, Private messages, '),
        'loud, text channel, nullHybrid, 1 unread',
      ]);
      expect(rows(tester)[2], endsWith('2 unread'));
      // What is read elsewhere meanwhile leaves the list.
      direct.change(() => direct.chats.first.unread = 0);
      await tester.pumpAndSettle();
      expect(rows(tester), hasLength(3));
      await type(tester, 'prize');
      expect(rows(tester), [startsWith('Search messages')]);
      await type(tester, 'movie');
      await enter(tester);
      expect(shown(), group);
    });
  });

  testDesktop('a stream opens for watching', (tester) async {
    await open(tester);
    final stream = Message(
      id: 'hills',
      channelId: 'room',
      seq: 102,
      authorId: 'tess',
      authorName: 'Tess',
      body: 'Nela plays',
      nonce: 'hills',
      createdAt: DateTime.now(),
      isStream: true,
    );
    it.api.posted.add(stream);
    it.live.event('message_created', stream.seq, message: stream);
    await tester.pumpAndSettle();
    await ctrlK(tester);
    await type(tester, 'nela');
    expect(rows(tester).first, contains('nullHybrid. In Staff room'));
    await enter(tester);
    expect(find.byType(StreamPage), findsOneWidget);
    expect(it.session.callChannel, isNull);
  });

  testDesktop('the last row searches messages for the words', (tester) async {
    await open(tester);
    await ctrlK(tester);
    await type(tester, 'spaceship');
    expect(marked(tester), 'Search messages for "spaceship" in nullHybrid');
    it.api.log.clear();
    await enter(tester);
    expect(find.byType(SearchView), findsOneWidget);
    expect(it.api.log.join(), contains('spaceship'));
    expect(find.widgetWithText(TextField, 'spaceship'), findsOneWidget);
    // The button starts with an empty field again.
    await tester.tap(find.byIcon(Icons.search).first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'spaceship'), findsNothing);
  });

  testDesktop('with nothing typed it lists the last places, then unread ones', (
    tester,
  ) async {
    await open(tester);
    for (final (channel, server) in [('maps', 's2'), ('roadmap', 's1')]) {
      it.session.selectServer(server);
      it.session.selectChannel(channel);
      await tester.pumpAndSettle();
    }
    it.session.selectChannel('netcode');
    await tester.pumpAndSettle();
    await ctrlK(tester);
    expect(find.text('Visited last'), findsOneWidget);
    expect(find.text('Unread'), findsNothing);
    expect(rows(tester), [startsWith('roadmap'), startsWith('new-maps')]);
    await enter(tester);
    expect(it.session.channel?.id, 'roadmap');
  });

  testDesktop('muted channels are among the unread ones only with a mention', (
    tester,
  ) async {
    Channel channel(String name, {int unread = 1, int mentions = 0}) => Channel(
      id: name,
      name: name,
      kind: ChannelKind.text,
      permissions: all,
      unread: unread,
      mentions: mentions,
    );
    it.api.serverList = [
      serverWith().withChannels([
        channel('netcode', unread: 0),
        channel('loud'),
        channel('muted'),
        channel('muted-mention', mentions: 2),
      ]),
    ];
    it.api.notifications = const NotificationSettings(
      channels: {
        'muted': NotifyLevel.nothing,
        'muted-mention': NotifyLevel.nothing,
      },
    );
    await open(tester);
    await ctrlK(tester);
    expect(rows(tester), [
      'loud, text channel, nullHybrid, 1 unread',
      'muted-mention, text channel, nullHybrid, 2 mentions, 1 unread',
    ]);
    expect(
      find.descendant(of: _box, matching: find.byType(CountBadge)),
      findsOneWidget,
    );
  });

  testDesktop('a channel that is gone leaves the list at once', (tester) async {
    await open(tester);
    await ctrlK(tester);
    await type(tester, 'maps');
    expect(rows(tester).first, startsWith('new-maps'));
    it.api.serverList = [serverWith(), _friday().withChannels(const [])];
    it.live.event('channel_deleted', 101, server: 's2');
    await tester.pumpAndSettle();
    expect(rows(tester).where((row) => row.startsWith('new-maps')), isEmpty);
  });

  testDesktop('the visited places go with a deleted account', (tester) async {
    await open(tester);
    expect(it.settings.choicesWith('switcher.'), isNotEmpty);
    await it.session.deleteAccount(const Password('long enough'));
    await tester.pumpAndSettle();
    expect(it.app.session, isNull);
    expect(it.settings.choicesWith('switcher.'), isEmpty);
  });

  testDesktop('the search page opens it too, also without a key', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byIcon(Icons.search));
    await tester.pumpAndSettle();
    final line = find.ancestor(
      of: find.text(_jump),
      matching: find.byType(InkWell),
    );
    final key = find.descendant(of: line, matching: find.text('Ctrl + K'));
    expect(key, findsOneWidget);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(_box, findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);

    await it.hotkeys!.change(
      it.hotkeys!.choices.having(HotkeyAction.search, null),
    );
    // Someone comes back to the page from the settings.
    it.settings.triesNext = !it.settings.triesNext;
    await tester.pumpAndSettle();
    expect(line, findsOneWidget);
    expect(key, findsNothing);

    // From the field, with the keyboard only.
    Focus.of(tester.element(find.text('Search').last)).requestFocus();
    for (var n = 0; n < 60 && !_hasFocus(tester); n++) {
      await press(tester, LogicalKeyboardKey.tab);
    }
    expect(_hasFocus(tester), isTrue);
    await enter(tester);
    expect(_box, findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);

    // It makes room for what someone looks for.
    await tester.enterText(
      find.descendant(
        of: find.byType(SearchView),
        matching: find.byType(TextField),
      ),
      'hello',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text(_jump), findsNothing);
  });

  testDesktop('it closes when the person is signed out', (tester) async {
    await open(tester);
    await ctrlK(tester);
    it.api.onSignedOut!(ApiProblem.signedOut);
    await tester.pumpAndSettle();
    expect(it.app.session, isNull);
    expect(_box, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testDesktop('many places do not overflow, and the mark stays in sight', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith().withChannels([
        for (var n = 0; n < 1000; n++)
          Channel(
            id: 'c$n',
            name: 'room-$n',
            kind: ChannelKind.text,
            permissions: all,
          ),
      ]),
    ];
    await open(tester);
    await ctrlK(tester);
    await type(tester, 'room');
    expect(find.text('Keep typing to find the other 950.'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(marked(tester), startsWith('Search messages'));
    final row = find.text('Search messages for "room"');
    expect(tester.getRect(_box).contains(tester.getCenter(row)), isTrue);
    expect(row.hitTestable(), findsOneWidget);
  });

  testWidgets('on a phone it opens from the search button', (tester) async {
    await open(tester, size: phone);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(tester.getSize(_box).width, phone.width);
    await type(tester, 'next');
    await tapOn(tester, find.text('Next match', findRichText: true));
    await tester.pump(const Duration(milliseconds: 300));
    await tapOn(tester, find.text('Join Next match'));
    expect(it.session.callChannel?.id, 'match');
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('and Back closes it', (tester) async {
    await open(tester, size: phone);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_box, findsNothing);
    expect(find.byTooltip('Search'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
