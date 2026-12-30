import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/interfaces/game/game_interface.dart';
import 'package:null9/interfaces/game/game_parts.dart';
import 'package:null9/interfaces/game/game_party.dart';
import 'package:null9/interfaces/game/game_scroll.dart';
import 'package:null9/interfaces/game/pixel_art.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/screens/trust_sign.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

Channel _text(String id, {int unread = 0}) => Channel(
  id: id,
  name: id,
  kind: ChannelKind.text,
  permissions: all,
  unread: unread,
);

Channel _voice(String id, {bool isMutedHere = false}) => Channel(
  id: id,
  name: id,
  kind: ChannelKind.voice,
  permissions: all,
  isMutedHere: isMutedHere,
);

CallPerson _person(
  String id, {
  bool isMuted = false,
  bool isTalking = false,
  bool isEncrypted = true,
}) => CallPerson(
  id: '$id:1',
  name: id,
  isMe: id == 'ann',
  isMuted: isMuted,
  isTalking: isTalking,
  isEncrypted: isEncrypted,
);

void main() {
  late OpenApp it;

  setUpAll(SceneFont.pixelifySans.load);
  setUp(() {
    it = OpenApp()..watcher = FakeWatcher();
    it.settings.interface = gameInterface.id;
    it.api.serverList = [
      serverWith().withChannels([
        _text('netcode'),
        _text('raids', unread: 4),
        _text('memes', unread: 2),
        _voice('workshop'),
        _voice('lounge'),
      ]),
    ];
  });

  Finder option(String text) =>
      find.byWidgetPredicate((one) => one is GameOption && one.text == text);
  Future<void> pick(WidgetTester tester, String text) =>
      tapOn(tester, option(text).first);
  Finder said(String text) => find.textContaining(text);

  void calls(Map<String, Map<String, Object>> calls) => it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': ['ann', 'tess', 'mako'],
    'calls': calls,
  });

  Future<void> join(
    WidgetTester tester,
    List<CallPerson> others, {
    Set<String> overdue = const {},
    List<RecordingSign> recordings = const [],
    bool maySpeak = true,
  }) async {
    if (it.session.callChannel == null) {
      await it.session.joinCall(it.session.channelHere('workshop')!);
    }
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      isMicrophoneOpen: maySpeak,
      isMuted: !maySpeak,
      maySpeak: maySpeak,
      notPrivate: null,
      overdue: overdue,
      recordings: recordings,
      people: [_person('ann'), ...others],
    );
    await tester.pumpAndSettle();
  }

  group('the Backlog', () {
    testDesktop('has the strength of what is unread', (tester) async {
      await it.open(tester);
      expect(find.text('6 unread'), findsOne);
      it.api.post('memes', 'one more', by: 'mako');
      await tester.pumpAndSettle();
      expect(said('damage'), findsNothing);
    });

    testDesktop('is hit only by what was really read', (tester) async {
      for (var n = 0; n < 4; n++) {
        it.api.post('raids', 'message $n', by: 'mako');
      }
      await it.open(tester);
      final before = it.session.channelHere('raids')!.unread;
      expect(before, greaterThan(0));
      await pick(tester, 'raids');
      final after = it.session.channelHere('raids')!.unread;
      expect(after, 0);
      expect(find.text('The Backlog takes $before damage.'), findsOne);
      expect(find.text('2 unread'), findsOne);
      expect(find.text('message 3'), findsOne);
    });

    testDesktop('is another one on another server', (tester) async {
      it.api.serverList = [
        ...it.api.serverList,
        ServerDetails(
          id: 's2',
          name: 'Another',
          seq: 100,
          ownerId: 'ann',
          permissions: all,
          channels: [_text('news', unread: 2)],
        ),
      ];
      await it.open(tester);
      for (final (server, unread) in [('s2', 2), ('s1', 6), ('s2', 2)]) {
        it.session.selectServer(server);
        await tester.pumpAndSettle();
        expect(find.text('$unread unread'), findsOne);
        expect(said('damage'), findsNothing);
      }
    });

    testDesktop('leaves a chest when all is read', (tester) async {
      it.api.serverList = [
        serverWith().withChannels([_text('netcode')]),
      ];
      await it.open(tester);
      expect(find.text('All read'), findsOne);
      expect(
        find.byWidgetPredicate(
          (one) => one is PixelPicture && one.art == PixelArt.chest,
        ),
        findsOne,
      );
    });
  });

  testDesktop('unread channels come first', (tester) async {
    await it.open(tester);
    double top(String name) => tester.getTopLeft(option(name)).dy;
    expect(top('raids'), lessThan(top('netcode')));
    expect(top('memes'), lessThan(top('netcode')));
  });

  group('travelling', () {
    testDesktop('says who is where, and who records, before joining', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await it.open(tester);
      calls({
        'lounge': {
          'mako': {'recording': true},
          'tess': <String, Object>{},
        },
      });
      await tester.pumpAndSettle();
      await pick(tester, 'Travel');
      expect(
        find.bySemanticsLabel('lounge, 2 inside, being recorded'),
        findsOne,
      );
      expect(find.bySemanticsLabel('workshop, empty'), findsOne);
      expect(it.calls.joined, isNull);
      await pick(tester, 'lounge');
      expect(it.session.callChannel?.id, 'lounge');
      expect(find.text('You reach lounge.'), findsOne);
      semantics.dispose();
    });

    testDesktop('to where nobody may go says why', (tester) async {
      it.api.serverList = [
        serverWith().withChannels(const [
          Channel(
            id: 'vault',
            name: 'vault',
            kind: ChannelKind.voice,
            permissions: {'view_channel'},
          ),
        ]),
      ];
      await it.open(tester);
      await pick(tester, 'Travel');
      await pick(tester, 'vault');
      expect(it.calls.joined, isNull);
      expect(said('You may not join calls here'), findsOne);
    });
  });

  group('the call', () {
    testDesktop('is muted, deafened and left with one press', (tester) async {
      await it.open(tester);
      await join(tester, [_person('tess')]);
      await pick(tester, 'Mute');
      expect(it.calls.state.value.isMuted, isTrue);
      expect(find.text('You are muted'), findsOne);
      await pick(tester, 'Unmute');
      expect(it.calls.state.value.isMuted, isFalse);
      await pick(tester, 'Deafen');
      expect(it.calls.state.value.isDeafened, isTrue);
      await pick(tester, 'Undeafen');
      expect(it.calls.state.value.isDeafened, isFalse);
      await pick(tester, 'Run');
      expect(it.calls.leaveCount, 1);
      expect(find.text('You left the party.'), findsOne);
      expect(find.text('Open road'), findsOne);
    });

    testDesktop('nothing but its own buttons changes', (tester) async {
      await it.open(tester);
      await join(tester, [_person('tess')]);
      final before = it.calls.state.value;
      for (final menu in ['Travel', 'Items', 'Volume', 'More', 'Read']) {
        await pick(tester, menu);
      }
      await pick(tester, 'raids');
      await tester.tap(find.byTooltip('Close raids'));
      await tester.pumpAndSettle();
      // The figure, and not the row about them.
      await tester.tap(
        find.descendant(
          of: find.byType(PartyFigures),
          matching: find.text('tess'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsOne);
      expect(it.calls.state.value, same(before));
    });

    testDesktop('has to be joined first', (tester) async {
      await it.open(tester);
      for (final text in ['Mute', 'Deafen', 'Share', 'Run']) {
        expect(tester.widget<GameOption>(option(text)).onPressed, isNull);
      }
      expect(it.calls.leaveCount, 0);
    });

    testDesktop('stays muted after a moderator said so', (tester) async {
      final semantics = tester.ensureSemantics();
      it.api.serverList = [
        serverWith().withChannels([
          _text('netcode'),
          _voice('workshop', isMutedHere: true),
        ]),
      ];
      it.settings.setChoice(
        'soundboard.sounds',
        '[{"id":"0123456789abcdef","name":"Air horn","file":"a.wav",'
            '"length":900,"volume":1}]',
      );
      await it.open(tester);
      await join(tester, [_person('tess')], maySpeak: false);
      expect(find.text('Muted by a moderator'), findsWidgets);
      expect(option('Mute'), findsNothing);
      expect(option('Unmute'), findsNothing);
      await tester.tap(option('Muted'));
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isMuted, isTrue);
      await pick(tester, 'Items');
      expect(tester.widget<GameOption>(option('Air horn')).onPressed, isNull);
      semantics.dispose();
    });

    testDesktop('says everything about everyone in it', (tester) async {
      await it.open(tester);
      calls({
        'workshop': {
          'ann': <String, Object>{},
          'tess': {'recording': true},
          'mako': {'muted': true},
        },
      });
      await join(
        tester,
        [_person('tess'), _person('mako', isEncrypted: false)],
        overdue: {'mako:1'},
        recordings: const [RecordingSign(id: 't1', personId: 'tess:1')],
      );
      Finder inParty(Finder what) =>
          find.descendant(of: find.byType(PartyWindow), matching: what);
      expect(inParty(find.text('Recording')), findsOne);
      expect(inParty(find.text(soundBlocked)), findsOne);
      expect(find.text("Problem with mako's sound"), findsOne);
      expect(said('is recording this call'), findsOne);
    });

    testDesktop('keeps those who talk in sight in a crowd', (tester) async {
      await it.open(tester, size: gameInterface.leastSize);
      await join(tester, [
        for (var n = 0; n < 24; n++) _person('p$n', isTalking: n == 23),
      ]);
      expect(tester.takeException(), isNull);
      final figures = find.byType(PartyFigures);
      expect(
        find.descendant(of: figures, matching: find.text('p23')),
        findsOne,
      );
      expect(
        find.descendant(of: figures, matching: said(' more')).hitTestable(),
        findsOne,
      );
    });
  });

  testDesktop('a sound is played by its name', (tester) async {
    it.settings.setChoice(
      'soundboard.sounds',
      '[{"id":"0123456789abcdef","name":"Air horn","file":"a.wav",'
          '"length":900,"volume":1}]',
    );
    await it.open(tester);
    await pick(tester, 'Items');
    expect(said('nobody would hear a sound'), findsOne);
    expect(tester.widget<GameOption>(option('Air horn')).onPressed, isNull);
    await join(tester, [_person('tess')]);
    expect(tester.widget<GameOption>(option('Air horn')).onPressed, isNotNull);
  });

  testDesktop('a list ends on a whole row', (tester) async {
    it.api.serverList = [
      serverWith().withChannels([
        for (var n = 0; n < 60; n++) _text('a-channel-with-a-long-name-$n'),
      ]),
    ];
    await it.open(tester, size: gameInterface.leastSize);
    final arrow = find.descendant(
      of: find.byType(GameScroll).first,
      matching: find.byType(GestureDetector),
    );
    final list = find.byType(GameScroll).first;
    final cover = tester
        .getRect(
          find.descendant(of: list, matching: find.byType(ColoredBox)).last,
        )
        .top;
    for (var n = 0; n < 60; n++) {
      final row = tester.getRect(option('a-channel-with-a-long-name-$n'));
      expect(row.top < cover - 1 && row.bottom > cover + 1, isFalse);
    }
    expect(arrow, findsWidgets);
  });

  testDesktop('the keyboard is enough', (tester) async {
    await it.open(tester);
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    // It begins at "Read".
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.enter);
    expect(find.text('Travel to which room?'), findsOne);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.enter);
    expect(find.text('How loud is each friend, for you?'), findsOne);
  });

  group('the scene', () {
    Future<int> framesIn(WidgetTester tester, Duration time) async {
      var frames = 0;
      final end = tester.binding.clock.now().add(time);
      while (tester.binding.clock.now().isBefore(end)) {
        await tester.binding.delayed(const Duration(milliseconds: 50));
        if (!tester.binding.hasScheduledFrame) continue;
        frames++;
        await tester.pump();
      }
      return frames;
    }

    void allowMotion(WidgetTester tester) =>
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures();

    testDesktop('rests while nobody else is in the call', (tester) async {
      await it.open(tester);
      allowMotion(tester);
      await join(tester, const []);
      expect(await framesIn(tester, const Duration(seconds: 5)), 0);
    });

    testDesktop('moves while someone talks, and rests out of sight', (
      tester,
    ) async {
      await it.open(tester);
      allowMotion(tester);
      await join(tester, [_person('tess')]);
      expect(await framesIn(tester, const Duration(seconds: 5)), 0);
      await join(tester, [_person('tess', isTalking: true)]);
      expect(
        await framesIn(tester, const Duration(seconds: 5)),
        inInclusiveRange(4, 8),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(await framesIn(tester, const Duration(seconds: 5)), 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testDesktop('rests for those who want less motion', (tester) async {
      await it.open(tester);
      await join(tester, [_person('tess', isTalking: true)]);
      expect(await framesIn(tester, const Duration(seconds: 5)), 0);
    });
  });
}
