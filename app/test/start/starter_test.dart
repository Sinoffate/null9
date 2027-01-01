import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/start/start_channel.dart';
import 'package:null9/start/start_choice.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../permissions/open_app.dart';

class _Network extends ConnectivityPlatform {
  _Network(this.result);

  final ConnectivityResult result;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => [result];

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
  late OpenApp it;
  late DateTime now;

  setUp(() {
    now = DateTime(2027, 1, 1, 20);
    it = OpenApp()..now = () => now;
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    ConnectivityPlatform.instance = _Network(ConnectivityResult.wifi);
  });

  /// Opens the app as if the person did, and stops before the server says who is in a call.
  Future<void> start(WidgetTester tester, {StartPlace? place = _room}) async {
    it.settings.setStartPlace('ann', place);
    // The app exists only once it opens.
    it.beforeStart = (app) => app.starter.personStarted();
    await it.open(tester);
  }

  /// The timers of a start end, so that no test leaves one.
  Future<void> rest(WidgetTester tester) =>
      tester.pump(const Duration(minutes: 2));

  Future<void> startAndHear(WidgetTester tester, {StartPlace? place = _room}) =>
      start(tester, place: place).then((_) async {
        it.presence(['ann']);
        await tester.pumpAndSettle();
      });

  (String, String)? said() => switch (it.app.starter.notice) {
    final notice? => (notice.title, notice.text),
    null => null,
  };

  group('joins muted', () {
    for (final mode in VoiceMode.values) {
      testDesktop('and sends no sound with ${mode.name}', (tester) async {
        it.watcher = null;
        await it.voice.change(VoiceSettings(mode: mode));
        await startAndHear(tester);
        expect(it.calls.joined, isNotNull);
        expect(it.session.callChannel?.id, 'room');
        expect(it.calls.state.value.phase, CallPhase.inCall);
        expect(it.calls.state.value.isMuted, isTrue);
        expect(it.calls.state.value.isMicrophoneOpen, isFalse);
        expect(it.calls.isMicrophoneOpen, isFalse);
        // Time alone changes nothing.
        await tester.pump(const Duration(minutes: 5));
        expect(it.calls.state.value.isMuted, isTrue);
        expect(it.calls.isMicrophoneOpen, isFalse);
        expect(said(), isNull);
      });
    }

    testDesktop('until the person unmutes', (tester) async {
      await startAndHear(tester);
      await tapOn(tester, find.text('Unmute'));
      expect(it.calls.state.value.isMuted, isFalse);
      await rest(tester);
    });
  });

  testDesktop('says for a minute why the person is in the call', (
    tester,
  ) async {
    const words = 'Joined when Null9 started';
    await startAndHear(tester);
    expect(find.text(words), findsOneWidget);
    await tester.pump(const Duration(seconds: 50));
    expect(find.text(words), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    expect(find.text(words), findsNothing);
  });

  group('joins nothing', () {
    Future<void> expectNothing(WidgetTester tester) async {
      it.presence(['ann']);
      await tester.pumpAndSettle();
      await rest(tester);
      expect(it.calls.joined, isNull);
      expect(it.api.log.where((line) => line.contains('call')), isEmpty);
      expect(said(), isNull);
    }

    testDesktop('if something else than the person started Null9', (
      tester,
    ) async {
      it.settings.setStartPlace('ann', _room);
      await it.open(tester);
      await expectNothing(tester);
    });

    testDesktop('without a choice', (tester) async {
      await start(tester, place: null);
      await expectNothing(tester);
      expect(it.session.channel?.id, 'netcode');
    });

    testDesktop('without the switch for what comes later', (tester) async {
      it.settings.triesLater = false;
      await start(tester);
      await expectNothing(tester);
    });

    testDesktop('if the person only wants to see a channel', (tester) async {
      await start(
        tester,
        place: const StartPlace(
          joins: false,
          serverId: 's1',
          channelId: 'roadmap',
          channelName: 'roadmap',
        ),
      );
      expect(it.session.channel?.id, 'roadmap');
      await expectNothing(tester);
    });

    testDesktop('if the person changed their mind meanwhile', (tester) async {
      await start(tester);
      it.settings.setStartPlace('ann', null);
      await expectNothing(tester);
    });

    testDesktop('in place of the call that the person joined', (tester) async {
      await start(tester);
      final other = it.session.server!.channels.firstWhere(
        (one) => one.id == 'room',
      );
      await it.session.joinCall(other);
      it.presence(['ann']);
      await tester.pumpAndSettle();
      await rest(tester);
      expect(it.calls.state.value.isMuted, isFalse, reason: 'it is their own');
      expect(find.text('Joined when Null9 started'), findsNothing);
    });

    testDesktop('after someone signed in just now', (tester) async {
      await start(tester);
      await it.app.signOut();
      await tester.pumpAndSettle();
      it.calls.joined = null;
      await it.app.signIn(
        ServerAddress.parse('voice.example.org'),
        username: 'ann',
        password: 'long enough',
      );
      await tester.pumpAndSettle();
      it.live.ready({'s1': 100});
      it.presence(['ann']);
      await tester.pumpAndSettle();
      await rest(tester);
      expect(it.calls.joined, isNull);
    });
  });

  testDesktop('only shows the channel during a call on another device', (
    tester,
  ) async {
    await start(tester);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann'],
      'calls': {
        'other': {'ann': <String, Object>{}},
      },
    });
    await tester.pumpAndSettle();
    expect(it.calls.joined, isNull);
    expect(it.session.channel?.id, 'room');
    expect(said(), (
      'You are in a call on another device',
      'So Null9 only opened Staff room here.',
    ));
    await rest(tester);
    expect(it.calls.joined, isNull);
  });

  group('says why it could not join', () {
    for (final (problem, expected) in [
      (
        ApiProblem.conflict,
        ('Staff room is full', 'You can join once someone leaves.'),
      ),
      (
        ApiProblem.forbidden,
        (
          'You may not join Staff room any more',
          'Choose another channel to start in.',
        ),
      ),
      (
        ApiProblem.notFound,
        ('Staff room is gone', 'Choose another channel to start in.'),
      ),
      (
        ApiProblem.offline,
        (
          "nullHybrid doesn't answer",
          'You are not in Staff room. Join it when the server is back.',
        ),
      ),
      (ApiProblem.tooFast, ('You are not in Staff room', 'Too fast.')),
    ]) {
      testDesktop('after the answer ${problem.name}', (tester) async {
        it.api.callFailure = ApiException(problem, 'Too fast.');
        await startAndHear(tester);
        expect(said(), expected);
        expect(it.session.callNotice, isNull, reason: 'once is enough');
        // It does not try again.
        it.api.callFailure = null;
        it.presence(['ann']);
        await rest(tester);
        expect(it.calls.joined, isNull);
        await tapOn(tester, find.byTooltip('Close this message'));
        expect(said(), isNull);
      });
    }

    testDesktop('when the channel is gone', (tester) async {
      it.api.serverList = [serverWith(hasVoice: false)];
      await start(tester);
      expect(said()?.$1, 'Staff room is gone');
      expect(it.session.channel?.id, 'netcode');
      await rest(tester);
    });

    testDesktop('when the server is gone', (tester) async {
      await start(
        tester,
        place: const StartPlace(
          joins: true,
          serverId: 's9',
          channelId: 'x',
          channelName: 'Attic',
        ),
      );
      expect(said()?.$1, 'Attic is gone');
      expect(it.session.serverId, 's1');
      await rest(tester);
    });

    testDesktop('when the person may not join it', (tester) async {
      it.api.serverList = [
        serverWith(held: {'view_channel'}, ownerId: 'mako'),
      ];
      await start(tester);
      expect(said()?.$1, 'You may not join Staff room any more');
      expect(it.calls.joined, isNull);
      await rest(tester);
    });

    testDesktop('when the person is in a timeout', (tester) async {
      it.api.serverList = [
        serverWith(timedOutUntil: DateTime.now().add(const Duration(days: 1))),
      ];
      await start(tester);
      expect(said()?.$1, "You can't join Staff room now");
      await rest(tester);
      await tester.pumpWidget(const SizedBox());
      it.app.session?.dispose();
      it.app.session = null;
    });

    testDesktop('when the server does not answer at all', (tester) async {
      it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await start(tester);
      expect(said(), (
        "The server doesn't answer",
        'You are not in Staff room. Join it when the server is back.',
      ));
      it.api.failure = null;
      await rest(tester);
      expect(it.calls.joined, isNull);
    });

    testDesktop('when the device is offline', (tester) async {
      ConnectivityPlatform.instance = _Network(ConnectivityResult.none);
      it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await start(tester);
      expect(said(), (
        'This device is offline',
        'You are not in Staff room. Join it when you are online again.',
      ));
      it.api.failure = null;
      await rest(tester);
    });

    testDesktop('when the server never says who is in a call', (tester) async {
      await start(tester);
      await tester.pump(const Duration(seconds: 21));
      expect(said()?.$1, "nullHybrid doesn't answer");
      it.presence(['ann']);
      await tester.pumpAndSettle();
      expect(it.calls.joined, isNull, reason: 'the person may have left');
    });

    testDesktop('after the computer slept meanwhile', (tester) async {
      await start(tester);
      now = now.add(const Duration(hours: 3));
      it.presence(['ann']);
      await tester.pumpAndSettle();
      expect(it.calls.joined, isNull);
      expect(said()?.$1, "nullHybrid doesn't answer");
      await rest(tester);
    });

    testDesktop('when the connection fails after that', (tester) async {
      it.calls.joinError = const CallException('No way through.');
      await startAndHear(tester);
      expect(it.session.callNotice, contains('No way through.'));
      expect(said(), isNull);
      await rest(tester);
    });
  });

  testDesktop('keeps the new name of the channel', (tester) async {
    await startAndHear(tester, place: _room.named('Old name'));
    expect(it.settings.startPlaceOf('ann'), _room);
    await rest(tester);
  });

  testDesktop('hears from a phone that runs already', (tester) async {
    await it.open(tester);
    it.presence(['ann']);
    await tester.pumpAndSettle();
    it.settings.setStartPlace('ann', _room);
    watchPhoneStarts(it.app.starter);
    Future<void> say(String method) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'null9/start',
          const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
          (_) {},
        );
    await say('other');
    await tester.pumpAndSettle();
    expect(it.calls.joined, isNull);
    await say('started');
    await tester.pumpAndSettle();
    expect(it.session.callChannel?.id, 'room');
    expect(it.calls.state.value.isMuted, isTrue);
    await rest(tester);
  });

  testDesktop('waits for fresh news after the app was asleep', (tester) async {
    await it.open(tester);
    it.presence(['ann']);
    await tester.pumpAndSettle();
    it.settings.setStartPlace('ann', _room);
    it.session.pause();
    it.app.starter.personStarted();
    await tester.pump(const Duration(seconds: 1));
    expect(it.calls.joined, isNull, reason: 'that was long ago');
    it.session.resume();
    await tester.pump();
    it.live.ready({'s1': 100});
    await tester.pump();
    expect(it.calls.joined, isNull);
    it.presence(['ann']);
    await tester.pumpAndSettle();
    expect(it.session.callChannel?.id, 'room');
    await rest(tester);
  });

  group('the settings', () {
    Future<void> open(WidgetTester tester) async {
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, settingsPage('Start and window'));
    }

    Future<void> pick(WidgetTester tester, String name) async {
      await tapOn(tester, find.byType(DropdownButtonFormField<String>));
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    testDesktop('keep a voice channel, and say what others see', (
      tester,
    ) async {
      await open(tester);
      expect(find.textContaining('People see you'), findsNothing);
      await tapOn(tester, find.text('Your usual voice channel'));
      expect(
        find.text(
          'People see you in the channel as soon as Null9 starts. You join muted, '
          'and only you can unmute.',
        ),
        findsOneWidget,
      );
      expect(it.settings.startPlaceOf('ann'), isNull, reason: 'not chosen yet');
      await pick(tester, 'nullHybrid, Staff room');
      expect(it.settings.startPlaceOf('ann'), _room);
      await tapOn(tester, find.text('Your first server'));
      expect(it.settings.startPlaceOf('ann'), isNull);
    });

    testDesktop('keep a channel that is only shown', (tester) async {
      await open(tester);
      await tapOn(tester, find.text('A channel'));
      await pick(tester, 'nullHybrid, #roadmap');
      expect(it.settings.startPlaceOf('ann')?.channelId, 'roadmap');
      expect(it.settings.startPlaceOf('ann')?.joins, isFalse);
      expect(find.textContaining('People see you'), findsNothing);
    });

    testDesktop('open from a message about a channel that is gone', (
      tester,
    ) async {
      it.api.serverList = [serverWith(hasVoice: false)];
      await start(tester);
      await tapOn(tester, find.text('Choose'));
      expect(find.text('When Null9 starts, open'), findsOneWidget);
      expect(said(), isNull);
      expect(
        find.text("You can't choose Staff room any more."),
        findsOneWidget,
      );
      await rest(tester);
    });
  });

  group('a phone', () {
    Future<void> startPhone(WidgetTester tester) async {
      it.settings.setStartPlace('ann', _room);
      it.beforeStart = (app) => app.starter.personStarted();
      await it.open(tester, size: phone);
      it.presence(['ann']);
      await tester.pumpAndSettle();
    }

    final isList = find.byTooltip('Null9 settings');

    testWidgets('shows the channel that it joined', (tester) async {
      await startPhone(tester);
      expect(find.text('Joined when Null9 started'), findsOneWidget);
      expect(isList, findsNothing);
      expect(it.calls.isMicrophoneOpen, isFalse);
      await rest(tester);
    });

    testWidgets('shows the channels if it may not join', (tester) async {
      it.api.serverList = [
        serverWith(held: {'view_channel'}, ownerId: 'mako'),
      ];
      await startPhone(tester);
      expect(find.textContaining('You may not join'), findsOneWidget);
      expect(isList, findsOneWidget);
      await tapOn(tester, find.text('Choose'));
      expect(find.text('When Null9 starts, open'), findsOneWidget);
      await rest(tester);
    });
  });
}
