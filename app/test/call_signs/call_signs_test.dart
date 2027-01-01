import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/call_signs/call_signs.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late VoiceInput voice;
  late Session session;
  late CallSigns signs;
  late List<SignNews> news;

  /// Runs [body] in the call in Workshop, with time that only passes when it says so.
  void inCall(
    void Function(FakeAsync time) body, {
    bool triesLater = true,
    bool hasSigns = true,
    VoiceMode mode = VoiceMode.voiceActivation,
  }) => fakeAsync((time) {
    api = FakeNull9Api()
      ..grant = CallGrant(
        url: FakeNull9Api().grant.url,
        token: FakeNull9Api().grant.token,
        hasSigns: hasSigns,
      );
    final server = api.serverList.first;
    api.serverList = [
      ServerDetails(
        id: server.id,
        name: server.name,
        seq: server.seq,
        channels: server.channels,
        permissions: server.permissions,
        cameraLimits: const CameraLimits(maxCameras: 4),
      ),
      const ServerDetails(id: 's2', name: 'Friday raids', seq: 7),
    ];
    live = FakeLive();
    calls = FakeCallService();
    voice = voiceFor(calls);
    session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: api.account,
      connectLive: live.connect,
      voice: voice,
      onEnded: (_) {},
      triesNext: () => true,
      triesLater: () => triesLater,
    );
    signs = session.signs;
    news = [];
    signs.news.listen(news.add);
    session.start();
    time.flushMicrotasks();
    live.ready({'s1': 100, 's2': 7});
    time.flushMicrotasks();
    session.joinCall(
      session.server!.channels.firstWhere((one) => one.id == 'workshop'),
    );
    time.flushMicrotasks();
    voice.change(voice.settings.withMode(mode));
    time.flushMicrotasks();
    body(time);
    session.dispose();
    voice.dispose();
    time.flushMicrotasks();
  });

  void tell(FakeAsync time, Map<String, Json> people) {
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': const <String>[],
      'calls': {'workshop': people},
    });
    time.flushMicrotasks();
  }

  void talk({required bool isTalking}) {
    final old = calls.state.value;
    calls.state.value = CallState(
      phase: old.phase,
      isMuted: old.isMuted,
      people: [
        CallPerson(
          id: 'me',
          name: 'Ana',
          isMe: true,
          isMuted: old.isMuted,
          isEncrypted: true,
          isTalking: isTalking,
        ),
      ],
      notPrivate: null,
    );
  }

  Iterable<String> asked() =>
      api.log.where((one) => one.startsWith('hand') || one.startsWith('break'));

  test('are offered only by a server that knows them, in a call', () {
    inCall((time) {
      expect(signs.isOffered, true);
      session.leaveCall();
      time.flushMicrotasks();
      expect(signs.isOffered, false);
    });
    inCall((time) => expect(signs.isOffered, false), hasSigns: false);
    inCall((time) => expect(signs.isOffered, false), triesLater: false);
  });

  test('list the hands in the order that the server says', () {
    inCall((time) {
      tell(time, {
        'ann': {'raised_hand': 3},
        benId: {'raised_hand': 1},
        'cleo': {'raised_hand': 2},
        'dax': {},
      });
      expect(
        [for (final hand in signs.hands) hand.userId],
        [benId, 'cleo', 'ann'],
      );
      expect(signs.place, 3);
    });
    inCall((time) {
      tell(time, {
        benId: {'raised_hand': 1},
      });
      expect(signs.hands, isEmpty);
    }, triesLater: false);
  });

  test('stay known while another server is on screen', () {
    inCall((time) {
      session.selectServer('s2');
      time.flushMicrotasks();
      tell(time, {
        'ann': {},
        benId: {'raised_hand': 1},
        'cleo': {'break_minutes': 4, 'self_muted': true},
      });
      expect(signs.handOf('workshop', benId), 1);
      expect(signs.breakOf('workshop', 'cleo'), 4);
    });
  });

  group('a hand', () {
    test('goes up at once and is lowered with the next press', () {
      inCall((time) {
        signs.toggleHand();
        expect((signs.isHandUp, signs.place), (true, null));
        time.flushMicrotasks();
        tell(time, {
          'ann': {'raised_hand': 1},
        });
        expect(signs.place, 1);
        signs.toggleHand();
        expect(signs.isHandUp, false);
        time.flushMicrotasks();
        expect(asked(), ['hand workshop true', 'hand workshop false']);
      });
    });

    test('that did not go up says so', () {
      inCall((time) {
        api.failure = ApiException.offline;
        signs.toggleHand();
        time.flushMicrotasks();
        expect(signs.isHandUp, false);
        expect(signs.problem, 'Your hand did not go up');
        api.failure = null;
        signs.toggleHand();
        time.flushMicrotasks();
        expect((signs.isHandUp, signs.problem), (true, null));
      });
    });

    test('that the server never shows is not up for ever', () {
      inCall((time) {
        signs.toggleHand();
        time.elapse(const Duration(seconds: 10));
        expect(signs.isHandUp, false);
      });
    });

    test('that someone lowered says who, for 10 seconds', () {
      inCall((time) {
        signs.toggleHand();
        time.flushMicrotasks();
        live.push({
          'type': 'hand_lowered',
          'channel_id': 'workshop',
          'by': benId,
        });
        time.flushMicrotasks();
        expect(signs.isHandUp, false);
        expect(signs.loweredBy, 'Ben');
        time.elapse(const Duration(seconds: 10));
        expect(signs.loweredBy, null);
      });
    });

    test('of someone else makes one sound, however many go up together', () {
      inCall((time) {
        tell(time, {
          'ann': {},
          'dax': {'raised_hand': 1},
        });
        // It was up before.
        expect(news, isEmpty);
        tell(time, {
          'dax': {'raised_hand': 1},
          benId: {'raised_hand': 2},
        });
        time.elapse(const Duration(seconds: 1));
        tell(time, {
          'dax': {'raised_hand': 1},
          benId: {'raised_hand': 2},
          'ann': {'raised_hand': 3},
          'cleo': {'raised_hand': 4},
        });
        expect(
          [for (final one in news) (one.words, one.hasSound)],
          [
            ('Ben raised a hand', true),
            ('Your hand is up, 3rd', false),
            ('${session.nameOf('cleo')} raised a hand', false),
          ],
        );
        news.clear();
        tell(time, {'ann': {}});
        time.elapse(const Duration(seconds: 2));
        expect(news, isEmpty);
        tell(time, {
          'ann': {},
          benId: {'raised_hand': 1},
        });
        expect(news.single.hasSound, true);
      });
    });

    test('is asked about after talking, until this person keeps it up', () {
      inCall((time) {
        tell(time, {
          'ann': {'raised_hand': 1},
        });
        void say(int seconds) {
          talk(isTalking: true);
          time.elapse(Duration(seconds: seconds));
          talk(isTalking: false);
        }

        say(1);
        time.elapse(const Duration(seconds: 5));
        expect(signs.question, null);
        say(4);
        time.elapse(const Duration(seconds: 2));
        expect(signs.question, null);
        time.elapse(const Duration(milliseconds: 1500));
        expect(signs.question, SignQuestion.lowerHand);
        time.elapse(const Duration(seconds: 30));
        expect(signs.question, null);
        say(4);
        time.elapse(const Duration(seconds: 4));
        expect(signs.question, SignQuestion.lowerHand);
        signs.leaveAsIs();
        expect(signs.question, null);
        say(4);
        time.elapse(const Duration(seconds: 4));
        expect(signs.question, null);
        // The next hand is another one.
        tell(time, {'ann': {}});
        tell(time, {
          'ann': {'raised_hand': 1},
        });
        say(4);
        time.elapse(const Duration(seconds: 4));
        expect(signs.question, SignQuestion.lowerHand);
      });
    });
  });

  group('a break', () {
    void isOn(FakeAsync time, {int minutes = 0}) => tell(time, {
      'ann': {'break_minutes': minutes, 'self_muted': true},
    });

    test('mutes first, also without a server', () {
      inCall((time) {
        api.failure = ApiException.offline;
        signs.toggleBreak();
        expect(calls.state.value.isMuted, true);
        time.flushMicrotasks();
        expect(signs.isAway, false);
        expect(signs.problem, 'Others can\'t see that you are away');
        expect(calls.state.value.isMuted, true);
      });
    });

    test('is not started when the microphone stays open', () {
      inCall((time) {
        calls.muteFails = true;
        signs.toggleBreak();
        time.flushMicrotasks();
        expect(asked(), isEmpty);
        expect(signs.isAway, false);
        expect(signs.problem, 'It did not work.');
      });
    });

    test('goes on with the minutes of the server', () {
      inCall((time) {
        signs.toggleBreak();
        time.flushMicrotasks();
        expect((signs.isAway, signs.breakMinutes), (true, 0));
        expect(news.single.words, contains('back soon'));
        isOn(time, minutes: 4);
        expect((signs.isAway, signs.breakMinutes), (true, 4));
      });
    });

    test('ends with "I\'m back" and leaves the person muted', () {
      inCall((time) {
        signs.toggleBreak();
        time.flushMicrotasks();
        isOn(time);
        signs.toggleBreak();
        time.flushMicrotasks();
        expect(asked(), ['break workshop true', 'break workshop false']);
        expect((signs.isAway, signs.isStillMuted), (false, true));
        expect(calls.state.value.isMuted, true);
        calls.setMuted(false);
        time.flushMicrotasks();
        expect(signs.isStillMuted, false);
      });
    });

    test('ends as soon as the person unmutes', () {
      inCall((time) {
        signs.toggleBreak();
        time.flushMicrotasks();
        isOn(time);
        calls.setMuted(false);
        time.flushMicrotasks();
        expect((signs.isAway, signs.isStillMuted), (false, false));
      });
    });

    test('never opens the microphone when the server ends it', () {
      inCall((time) {
        signs.toggleBreak();
        time.flushMicrotasks();
        isOn(time);
        tell(time, {
          'ann': {'self_muted': true},
        });
        expect(signs.isAway, false);
        expect(calls.state.value.isMuted, true);
      });
    });

    test('ends with the talk key, unless they were muted before', () {
      inCall((time) {
        signs.toggleBreak();
        time.flushMicrotasks();
        isOn(time);
        voice.hold(true);
        time.flushMicrotasks();
        expect(calls.state.value.isMuted, false);
        expect(signs.isAway, false);
        voice.hold(false);
        calls.setMuted(true);
        signs.toggleBreak();
        time.flushMicrotasks();
        voice.hold(true);
        time.flushMicrotasks();
        expect(calls.state.value.isMuted, true);
        expect(signs.isAway, true);
      }, mode: VoiceMode.pushToTalk);
    });

    test(
      'from another device never lets the talk key open this microphone',
      () {
        inCall((time) {
          calls.setMuted(true);
          time.flushMicrotasks();
          isOn(time);
          expect(signs.isAway, true);
          voice.hold(true);
          time.flushMicrotasks();
          expect(calls.state.value.isMuted, true);
        }, mode: VoiceMode.pushToTalk);
      },
    );

    test('does not count any more once the person muted or deafened', () {
      for (final change in [
        () async {
          await calls.setMuted(false);
          await calls.setMuted(true);
        },
        () async {
          await calls.setDeafened(true);
          await calls.setDeafened(false);
          await calls.setMuted(true);
        },
      ]) {
        inCall((time) {
          signs.toggleBreak();
          time.flushMicrotasks();
          isOn(time);
          change();
          time.flushMicrotasks();
          // The server still shows it.
          time.elapse(const Duration(seconds: 6));
          expect(signs.isAway, true);
          voice.hold(true);
          time.flushMicrotasks();
          expect(calls.state.value.isMuted, true);
        }, mode: VoiceMode.pushToTalk);
      }
    });

    test('that did not end with a whisper is not ended again and again', () {
      inCall((time) {
        signs.toggleBreak();
        time.flushMicrotasks();
        isOn(time);
        api.failure = ApiException.offline;
        for (var i = 0; i < 3; i++) {
          calls.state.value = CallState(
            phase: CallPhase.inCall,
            isMuted: true,
            people: [...calls.state.value.people],
            whispers: const CallWhispers(heldKey: 'w1'),
            notPrivate: null,
          );
          time.flushMicrotasks();
        }
        expect(asked(), ['break workshop true', 'break workshop false']);
      });
    });

    test('ends with a whisper, which leaves the call muted', () {
      inCall((time) {
        signs.toggleBreak();
        time.flushMicrotasks();
        isOn(time);
        calls.state.value = CallState(
          phase: CallPhase.inCall,
          isMuted: true,
          people: calls.state.value.people,
          whispers: const CallWhispers(heldKey: 'w1'),
          notPrivate: null,
        );
        time.flushMicrotasks();
        expect(asked().last, 'break workshop false');
        expect(asked(), hasLength(2));
        expect(signs.isAway, false);
        expect(calls.state.value.isMuted, true);
      });
    });

    test('is over in another call', () {
      inCall((time) {
        signs.toggleBreak();
        time.flushMicrotasks();
        session.leaveCall();
        time.flushMicrotasks();
        expect(signs.isAway, false);
      });
    });

    test('asks once about a camera that is still on', () {
      inCall((time) {
        calls.cameras.all = const [
          CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
        ];
        signs.toggleBreak();
        time.flushMicrotasks();
        expect(signs.question, SignQuestion.camera);
        signs.leaveAsIs();
        expect(signs.question, null);
      });
    });
  });
}
