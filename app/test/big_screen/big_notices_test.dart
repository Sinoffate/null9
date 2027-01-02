import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';

import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../voice_input/fake_watcher.dart';

import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/big_screen/big_notices.dart';
import 'package:null9/big_screen/pads.dart';
import 'package:null9/api/models.dart';
import 'package:null9/big_screen/big_screen.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/live_alerts/live_card.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/tournaments/models.dart';
import 'package:null9/start/start_choice.dart';

import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/whispers/saved_whisper.dart';

import '../direct/fake_direct.dart';
import '../permissions/open_app.dart';
import '../tournaments/fake_tournament_api.dart';
import '../waiting_list/fake_waiting_list_api.dart';
import 'couch.dart';

const _whisper = WhisperTarget(keyId: 'raid', channelId: 'room');
const _gone = 'The microphone is gone.';
const _vee = WhisperDevice('vee:1', 'vee key', isKnown: false);

/// Every message that the app can show above a call, and what brings it up. A new one in
/// `_noticeList` of the main screen belongs in here.
final _messages =
    <String, ({String words, String first, void Function(Couch couch) show})>{
      'someone records': (
        words: 'Vee started recording this call.',
        first: 'Close',
        show: (couch) => couch.setPeople(
          [Couch.person('ann', 'Ann'), Couch.person('vee', 'Vee')],
          recordings: const [RecordingSign(id: 'r', personId: 'vee:1')],
        ),
      ),
      'a device wants to hear whispers': (
        words: 'says it is Vee wants to hear',
        first: 'Close',
        show: (couch) => couch.it.calls.showWhispers(
          const CallWhispers(
            sent: [
              WhisperTo(
                target: _whisper,
                isReady: true,
                isOpen: false,
                isPaused: false,
                asking: [_vee],
              ),
            ],
          ),
        ),
      ),
      'the voice settings have news': (
        words: 'The microphone is gone.',
        first: 'OK',
        show: (couch) => couch.it.voice.useForGame(null, notice: _gone),
      ),
      'the call ended': (
        words: 'Null9 took you out of the call',
        first: 'Close',
        show: (couch) => couch.it.calls.state.value = const CallState(
          notice: 'Encryption failed.',
          trouble: CallTrouble.encryption,
        ),
      ),
      'the camera stopped': (
        words: 'camera',
        first: 'Close',
        show: (couch) => couch.it.calls.cameras.ended = CameraEnd.stopped,
      ),
      'someone wants to watch the screen': (
        words: 'Let Dax watch your screen?',
        first: 'Keep out',
        show: (couch) => couch.it.calls.watching.state.value = const WatchState(
          own: OwnShareState(
            channelId: 'workshop',
            viewers: [],
            questions: [
              ShareDevice(
                identity: 'dax:1',
                deviceKey: 'key of dax',
                name: 'Dax',
                trust: DeviceTrust.wrongPerson,
              ),
            ],
          ),
        ),
      ),
      'someone shows teams': (
        words: 'Teams from Vee',
        first: 'Close',
        show: (couch) => couch.it.live.push({
          'type': 'presence',
          'server_id': 's1',
          'online': ['ann', 'vee'],
          'calls': {
            'workshop': {'ann': <String, Object>{}, 'vee': <String, Object>{}},
          },
          'shown_teams': {
            'workshop': {
              'by': 'vee',
              'teams': [
                {
                  'name': 'Team 1',
                  'people': ['ann'],
                },
                {
                  'name': 'Team 2',
                  'people': ['vee'],
                },
              ],
            },
          },
        }),
      ),
      'the encryption check of someone fails': (
        words: 'did not pass the encryption check',
        first: 'Close',
        show: (couch) => couch.setPeople(
          [
            Couch.person('ann', 'Ann'),
            Couch.person('dax', 'Dax', isEncrypted: false),
          ],
          overdue: const {'dax:1'},
        ),
      ),
      'a priority speaker is there': (
        words: 'is a priority speaker',
        first: 'OK',
        show: (couch) => couch.it.live.push({
          'type': 'presence',
          'server_id': 's1',
          'online': ['ann', 'tess'],
          'calls': {
            'workshop': {
              'ann': <String, Object>{},
              'tess': {'priority': true},
            },
          },
        }),
      ),
      'their match can be played': (
        words: 'You play Kit now',
        first: 'Later',
        show: (couch) {
          couch.it.api.tournaments.put(
            tournamentWith(const [
              Entrant(name: 'Kit'),
              Entrant(userIds: ['ann']),
            ]),
          );
          couch.it.live.push({
            'type': 'match_ready',
            'channel_id': 'netcode',
            'tournament_id': 't1',
            'number': 0,
          });
        },
      ),
      'they come in from the waiting list': (
        words: 'You play now.',
        first: 'Later',
        show: (couch) {
          couch.it.live
            ..push(
              waitingNews(waitingJson(playing: ['tess'], waiting: ['ann'])),
            )
            ..push(waitingNews(waitingJson(playing: ['ann?'], step: 'step-2')));
        },
      ),
      'someone gave them a task': (
        words: 'Tess gave you a task',
        first: 'Later',
        show: (couch) {
          final task = couch.it.api.tasks.add(
            'Try the fix',
            channelId: 'netcode',
            by: 'tess',
            assignedTo: 'ann',
            isNew: true,
          );
          couch.it.live.push({
            'type': 'task_given',
            'server_id': 's1',
            'channel_id': 'netcode',
            'task_id': task.id,
          });
        },
      ),
      'a device wants to read private conversations': (
        words: 'Is this new device yours?',
        first: 'Close',
        show: (couch) => couch.it.direct!.change(
          () => couch.it.direct!.ownDevices = const [
            OwnDevice(
              sessionId: 'laptop',
              name: 'Laptop',
              state: OwnDeviceState.waiting,
            ),
          ],
        ),
      ),
      'someone they follow goes live': (
        words: 'Mako is live',
        first: 'Not now',
        show: _goLive,
      ),
      'the gamepad is gone': (
        words: 'The gamepad is gone.',
        first: 'Close',
        show: (couch) => couch.pads.plugIn(null),
      ),
    };

void _goLive(Couch couch) {
  final stream = Message(
    id: 'live',
    channelId: 'lounge',
    seq: ++couch.it.api.seq,
    authorId: 'mako',
    authorName: 'Mako',
    body: 'The last boss',
    nonce: 'n',
    createdAt: DateTime.now(),
    isStream: true,
  );
  couch.it.api.posted.add(stream);
  couch.it.live.push({
    'type': 'stream_started',
    'server_id': 's1',
    'channel_id': 'lounge',
    'message_id': stream.id,
  });
}

void main() {
  late Couch couch;
  setUp(() {
    couch = Couch();
    couch.it
      ..direct = FakeDirect()
      ..api.notifications = const NotificationSettings(streamFollows: {'mako'});
    couch.it.settings.saveWhispers('ann', const [
      SavedWhisper(
        id: 'raid',
        serverId: 's1',
        name: 'Raid leads',
        people: {'tess', 'vee'},
      ),
    ]);
  });

  Future<void> start(WidgetTester tester, {bool joins = true}) async {
    // Without them there are no whispers.
    final hotkeys = couch.it.hotkeys = Hotkeys(
      voice: couch.it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
      choices: const HotkeyChoices(),
    );
    addTearDown(hotkeys.dispose);
    await couch.open(tester);
    if (joins) await couch.join(tester, 'Workshop');
  }

  for (final MapEntry(key: name, value: message) in _messages.entries) {
    testDesktop('someone can read and close it when $name', (tester) async {
      await start(tester);
      message.show(couch);
      for (var n = 0; n < 6; n++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final words = find.textContaining(message.words, findRichText: true);
      expect(words.hitTestable(), findsOne);
      expect(Couch.selected, message.first);
      // It appeared by itself, so a press that was meant for something else is no answer.
      await couch.press(tester, PadButton.select);
      expect(words.hitTestable(), findsOne);
      await Couch.settle(tester);

      if (name == 'the gamepad is gone') couch.pads.plugIn(PadSigns.letters);
      await tester.pumpAndSettle();
      if (name != 'the gamepad is gone') {
        // Everything on it can be reached, and what is wide enough for a TV is not cut off.
        final all = {
          for (final one
              in find
                  .descendant(
                    of: find.byType(BigNotices),
                    matching: find.bySubtype<ButtonStyleButton>(),
                  )
                  .hitTestable()
                  .evaluate())
            _textOf(one),
        };
        expect(await _reachable(tester, couch), containsAll(all));
        await couch.press(tester, PadButton.back);
      }
      final watching = couch.it.calls.watching;
      if (watching.asked.lastOrNull == 'answer dax:1 false') {
        watching.state.value = const WatchState();
        await tester.pumpAndSettle();
      }
      expect(words.hitTestable(), findsNothing);
      // The page has the selection again.
      expect(Couch.selected, isNotNull);
      expect(tester.takeException(), isNull);
    });
  }

  testDesktop('someone watches who went live, without the normal view', (
    tester,
  ) async {
    await start(tester);
    _goLive(couch);
    await Couch.settle(tester);
    // Once, and not as a card at the top as well.
    expect(find.byType(LiveCard), findsOne);
    await couch.go(tester, PadButton.right, 'Watch');
    await couch.press(tester, PadButton.select);
    expect(find.byType(LiveCard), findsNothing);
    expect(couch.it.settings.interface, BigScreen.id);
    expect(couch.it.calls.watching.asked, ['watch lounge mako']);
  });

  testDesktop('someone is asked before a task opens in the normal view', (
    tester,
  ) async {
    await start(tester);
    _messages['someone gave them a task']!.show(couch);
    await Couch.settle(tester);
    await couch.go(tester, PadButton.right, 'Open');
    await couch.press(tester, PadButton.select);
    expect(Couch.selected, 'Not now');
  });

  group('When a call is split into teams', () {
    void serveTeam() {
      final room = Couch.serverWithRooms();
      couch.it.api.serverList = [
        ServerDetails(
          id: room.id,
          name: room.name,
          seq: room.seq,
          ownerId: room.ownerId,
          permissions: room.permissions,
          roles: room.roles,
          groups: room.groups,
          cameraLimits: room.cameraLimits,
          channels: [
            ...room.channels,
            const Channel(
              id: 't1',
              name: 'Team 1',
              kind: ChannelKind.voice,
              permissions: all,
              temporary: Temporary(splitFrom: 'workshop'),
            ),
          ],
        ),
      ];
    }

    Future<void> draw(WidgetTester tester) async {
      for (var n = 0; n < 12; n++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    testDesktop('no press opens the microphone by mistake', (tester) async {
      serveTeam();
      await start(tester);
      couch.it.live.push({
        'type': 'call_moved',
        'channel_id': 'workshop',
        'to_channel_id': 't1',
        'by': 'mako',
      });
      await draw(tester);
      couch.it.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        isMuted: true,
      );
      await draw(tester);
      final words = find.textContaining('split the call into teams');
      expect(words.hitTestable(), findsOne);
      expect(
        find
            .descendant(
              of: find.byType(BigNotices),
              matching: find.text('Unmute'),
            )
            .hitTestable(),
        findsOne,
      );
      expect(Couch.selected, 'OK');
      await couch.press(tester, PadButton.select);
      expect(words.hitTestable(), findsOne);
      await Couch.settle(tester);
      await couch.press(tester, PadButton.select);
      expect(words.hitTestable(), findsNothing);
      expect(couch.it.calls.state.value.isMuted, isTrue);
    });

    testDesktop('no press moves someone who shares by mistake', (tester) async {
      serveTeam();
      await start(tester);
      couch.it.api.log.clear();
      couch.it.live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': ['ann', 'mako'],
        'calls': {
          'workshop': {
            'ann': {'sharing_screen': true},
          },
        },
        'splits': {
          'workshop': {
            'teams': ['t1'],
            'is_ending': false,
            'question': {'to_channel_id': 't1', 'by': 'mako'},
          },
        },
      });
      await draw(tester);
      final question = find.text('Stop sharing and move to Team 1?');
      expect(question.hitTestable(), findsOne);
      expect(Couch.selected, 'Stay here');
      await couch.press(tester, PadButton.select);
      expect(question.hitTestable(), findsOne);
      await Couch.settle(tester);
      await couch.press(tester, PadButton.select);
      expect(question, findsNothing);
      expect(couch.it.api.log.where((one) => one.startsWith('answer teams')), [
        'answer teams workshop false',
      ]);
    });
  });

  testDesktop('someone can stay when the sleep timer ends', (tester) async {
    final opened = tester.binding.clock.now();
    couch.it.now = () =>
        DateTime(2027).add(tester.binding.clock.now().difference(opened));
    couch.it.settings.interface = null;
    await start(tester, joins: false);
    await couch.it.session.joinCall(couch.it.session.channelHere('workshop')!);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('More').last);
    await tapOn(tester, find.text('Sleep timer…'));
    await tapOn(tester, find.text('1 hour'));
    await tapOn(tester, button('Set it'));
    couch.it.settings.interface = BigScreen.id;
    await Couch.settle(tester);
    final question = find.textContaining('Leaving in ');
    await tester.pump(const Duration(minutes: 59, seconds: 5));
    await Couch.settle(tester);
    expect(question.hitTestable(), findsOne);
    expect(Couch.selected, 'Stay');
    await couch.press(tester, PadButton.select);
    expect(question, findsNothing);
    expect(couch.it.session.callChannel?.id, 'workshop');
    await couch.it.session.leaveCall();
    await tester.pumpAndSettle();
  });

  testDesktop('someone hears why Null9 could not join at the start', (
    tester,
  ) async {
    couch.it.settings.setStartPlace(
      'ann',
      const StartPlace(
        joins: true,
        serverId: 's1',
        channelId: 'gone',
        channelName: 'Old room',
      ),
    );
    couch.it.beforeStart = (app) => app.starter.personStarted();
    await start(tester, joins: false);
    final words = find.textContaining('Old room', findRichText: true);
    expect(words.hitTestable(), findsOne);
    await couch.press(tester, PadButton.back);
    expect(words, findsNothing);
  });

  testDesktop('says how many more there are, one after the other', (
    tester,
  ) async {
    await start(tester);
    couch.it.voice.useForGame(null, notice: _gone);
    await Couch.settle(tester);
    _messages['someone records']!.show(couch);
    await Couch.settle(tester);
    // The one that matters most comes first.
    expect(find.textContaining('started recording').hitTestable(), findsOne);
    expect(find.text('and 1 more'), findsOne);
    await couch.press(tester, PadButton.back);
    await Couch.settle(tester);
    expect(find.text('The microphone is gone.').hitTestable(), findsOne);
  });

  testDesktop('keeps a message that has no close button within reach', (
    tester,
  ) async {
    await start(tester);
    _messages['a device wants to hear whispers']!.show(couch);
    await Couch.settle(tester);
    await couch.press(tester, PadButton.back);
    await couch.go(tester, PadButton.up, '1 message');
    await couch.press(tester, PadButton.select);
    expect(
      find.textContaining('wants to hear', findRichText: true).hitTestable(),
      findsOne,
    );
  });
}

String? _textOf(Element element) {
  String? text;
  void look(Element one) {
    if (one.widget case Text(:final data?)) text ??= data;
    one.visitChildren(look);
  }

  look(element);
  return text;
}

/// Everything that the four directions lead to from what is selected now, and then selects
/// that again.
Future<Set<String?>> _reachable(WidgetTester tester, Couch couch) async {
  final seen = <FocusNode, String?>{};
  final start = FocusManager.instance.primaryFocus!;
  final open = [start];
  while (open.isNotEmpty) {
    final from = open.removeLast();
    for (final way in PadButton.values.where((one) => one.isDirection)) {
      from.requestFocus();
      await tester.pump();
      seen[from] ??= Couch.selected;
      await couch.press(tester, way);
      final now = FocusManager.instance.primaryFocus!;
      if (seen.containsKey(now) || open.contains(now)) continue;
      open.add(now);
    }
  }
  start.requestFocus();
  await tester.pumpAndSettle();
  return seen.values.toSet();
}
