import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/start/call_return.dart';
import 'package:null9/start/start_choice.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_settings_store.dart';
import '../permissions/open_app.dart';

class _Network extends ConnectivityPlatform {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [
    ConnectivityResult.wifi,
  ];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      const Stream.empty();
}

const _room = StartPlace(
  joins: true,
  serverId: 's1',
  channelId: 'room',
  channelName: 'Staff room',
);

void main() {
  final began = DateTime(2027, 1, 2, 20);

  CutOffCall cutOff({
    bool isMuted = false,
    bool isDeafened = false,
    String accountId = 'ann',
  }) => CutOffCall(
    accountId: accountId,
    place: _room,
    isMuted: isMuted,
    isDeafened: isDeafened,
    at: began,
  );

  group('a kept call', () {
    late FakeSettingsStore store;
    late Settings settings;

    setUp(() => settings = Settings(store = FakeSettingsStore()));

    Future<Settings> startAgain() async {
      final next = Settings(store);
      await next.load();
      return next;
    }

    test('is on the disk once that is said, and counts once', () async {
      settings.keepCall(cutOff(isMuted: true));
      await settings.whenSaved();
      var next = await startAgain();
      final call = next.takeCall(began.add(const Duration(seconds: 20)));
      expect(call?.toJson(), cutOff(isMuted: true).toJson());
      await next.whenSaved();
      next = await startAgain();
      expect(next.takeCall(began), isNull);
    });

    test('counts for ten minutes, and not with a wrong clock', () {
      for (final (since, counts) in [
        (const Duration(minutes: 10), true),
        (const Duration(minutes: 11), false),
        (const Duration(minutes: -1), false),
      ]) {
        settings.keepCall(cutOff());
        expect(
          settings.takeCall(began.add(since)),
          counts ? isNotNull : isNull,
          reason: '$since',
        );
      }
    });

    test('is nothing if this app did not write it', () {
      for (final text in ['{', '[]', '{"account":"ann"}', 'null']) {
        settings.setChoice('start.cut_off_call', text);
        expect(settings.takeCall(began), isNull, reason: text);
      }
    });
  });

  late OpenApp it;
  late DateTime now;

  setUp(() {
    now = began.add(const Duration(seconds: 20));
    it = OpenApp()
      ..now = (() => now)
      ..watcher = null;
    ConnectivityPlatform.instance = _Network();
  });

  Future<void> start(WidgetTester tester, CutOffCall call) async {
    it.beforeStart = (app) => app.starter
      ..cutOff = call
      ..personStarted();
    await it.open(tester);
  }

  /// Like the server while it has not noticed yet that the last version is gone, if [inCall]
  /// is that channel.
  Future<void> hear(WidgetTester tester, {String? inCall}) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann'],
      'calls': {
        ?inCall: {'ann': <String, Object>{}},
      },
    });
    await tester.pumpAndSettle();
  }

  Future<void> rest(WidgetTester tester) =>
      tester.pump(const Duration(minutes: 2));

  group('comes back', () {
    for (final (isMuted, isDeafened) in [
      (false, false),
      (true, false),
      (true, true),
    ]) {
      testDesktop('with muted $isMuted and deafened $isDeafened as before', (
        tester,
      ) async {
        await it.voice.change(
          const VoiceSettings(mode: VoiceMode.voiceActivation),
        );
        await start(tester, cutOff(isMuted: isMuted, isDeafened: isDeafened));
        await hear(tester);
        final state = it.calls.state.value;
        expect(it.session.callChannel?.id, 'room');
        expect((state.isMuted, state.isDeafened), (isMuted, isDeafened));
        expect(find.text('Back after the update'), findsOneWidget);
        await rest(tester);
        expect(find.text('Back after the update'), findsNothing);
      });
    }

    testDesktop('also while the server thinks that it never left', (
      tester,
    ) async {
      await start(tester, cutOff());
      await hear(tester, inCall: 'room');
      expect(it.session.callChannel?.id, 'room');
      await rest(tester);
    });

    testDesktop('muted if the update took long', (tester) async {
      now = began.add(const Duration(minutes: 3));
      await start(tester, cutOff());
      await hear(tester);
      expect(it.session.callChannel?.id, 'room');
      expect(it.calls.state.value.isMuted, isTrue);
      expect(find.text('Back after the update, now muted'), findsOneWidget);
      await rest(tester);
    });

    testDesktop('and not to the channel chosen for a start', (tester) async {
      it.settings
        ..isTestVersion = true
        ..triesLater = true
        ..setStartPlace(
          'ann',
          const StartPlace(
            joins: false,
            serverId: 's1',
            channelId: 'roadmap',
            channelName: 'roadmap',
          ),
        );
      await start(tester, cutOff());
      await hear(tester);
      expect(it.session.callChannel?.id, 'room');
      expect(it.settings.startPlaceOf('ann')?.channelId, 'roadmap');
      await rest(tester);
    });
  });

  group('joins nothing', () {
    testDesktop('if the person is in another call by now', (tester) async {
      await start(tester, cutOff());
      await hear(tester, inCall: 'other');
      expect(it.calls.joined, isNull);
      expect(
        it.app.starter.notice?.title,
        'You are in a call on another device',
      );
      await rest(tester);
    });

    testDesktop('for another account', (tester) async {
      await start(tester, cutOff(accountId: 'ben'));
      await hear(tester);
      await rest(tester);
      expect(it.calls.joined, isNull);
    });

    testDesktop('if the person opens a phone app too late', (tester) async {
      now = began.add(const Duration(minutes: 11));
      await start(tester, cutOff());
      await hear(tester);
      await rest(tester);
      expect(it.calls.joined, isNull);
    });

    testDesktop('if the channel has no room any more, and says so', (
      tester,
    ) async {
      it.api.callFailure = const ApiException(ApiProblem.conflict, 'Full.');
      await start(tester, cutOff());
      await hear(tester);
      expect(it.app.starter.notice?.title, 'Staff room is full');
      await rest(tester);
    });

    testDesktop('if the channel is gone, without offering a choice', (
      tester,
    ) async {
      it.api.serverList = [serverWith(hasVoice: false)];
      await start(tester, cutOff());
      expect(it.app.starter.notice?.title, 'Staff room is gone');
      expect(find.text('Choose'), findsNothing);
      await rest(tester);
    });
  });

  group('the call of a session', () {
    late SessionCallReturn back;

    Future<void> joinRoom(WidgetTester tester) async {
      await it.open(tester);
      back = SessionCallReturn(
        it.settings,
        session: () => it.app.session,
        now: () => now,
      );
      expect(back.isPossible, isFalse);
      await it.session.joinCall(
        it.session.server!.channels.firstWhere((one) => one.id == 'room'),
      );
      await tester.pumpAndSettle();
    }

    testDesktop('is kept as it is, left and joined again', (tester) async {
      await joinRoom(tester);
      expect(back.isPossible, isTrue);
      expect(back.endsMore, isFalse);
      await it.calls.setMuted(true);
      await back.keep();
      await back.leave();
      expect(it.calls.state.value.phase, CallPhase.idle);
      final kept = it.settings.takeCall(now);
      expect(kept?.place, _room);
      expect((kept?.isMuted, kept?.isDeafened), (true, false));
      await back.comeBack();
      await tester.pumpAndSettle();
      expect(it.session.callChannel?.id, 'room');
      expect(it.calls.state.value.isMuted, isTrue);
    });

    testDesktop('is written only when it changes, until it is forgotten', (
      tester,
    ) async {
      await joinRoom(tester);
      await back.keep();
      final saves = it.store.saves;
      await back.keep();
      expect(it.store.saves, saves);
      await it.calls.setMuted(true);
      await back.keep();
      expect(it.store.saves, saves + 1);
      back.forget();
      await back.keep();
      expect(it.settings.takeCall(now)?.isMuted, isTrue);
    });

    testDesktop('is forgotten once it ended', (tester) async {
      await joinRoom(tester);
      await back.keep();
      await it.session.leaveCall();
      await back.keep();
      expect(it.settings.takeCall(now), isNull);
    });
  });
}
