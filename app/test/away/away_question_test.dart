import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../notifications/fake_phone.dart';
import '../permissions/open_app.dart';

const _held = {'view_channel', 'connect', 'speak'};

ServerDetails _server({List<String> voice = const ['Workshop', 'Away']}) =>
    ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      away: const Away(channelId: 'Away', minutes: 5),
      channels: [
        for (final name in voice)
          Channel(
            id: name,
            name: name,
            kind: ChannelKind.voice,
            permissions: _held,
          ),
        const Channel(
          id: 'netcode',
          name: 'netcode',
          kind: ChannelKind.text,
          permissions: _held,
        ),
      ],
    );

void main() {
  late OpenApp it;
  late Duration? idle;
  late int sounds;

  setUp(() {
    idle = const Duration(hours: 1);
    sounds = 0;
    it = OpenApp()
      ..api.serverList = [_server()]
      ..idleTime = (() async => idle)
      ..askStillThere = () => sounds++;
  });

  Future<void> beQuiet(WidgetTester tester, {int minutes = 4}) async {
    for (var i = 0; i < minutes * 60; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    await beQuiet(tester);
  }

  final question = find.text('Are you still there?');

  testDesktop('asks, and closes when the person is there', (tester) async {
    await start(tester);
    expect(question, findsOneWidget);
    expect(sounds, 1);
    expect(
      find.textContaining(
        'because you have been quiet for 5 minutes. You will arrive muted.',
        findRichText: true,
      ),
      findsOneWidget,
    );
    expect(find.text('Speak, click or press any key to stay.'), findsOneWidget);
    // Nobody hears a muted person, so that is no answer.
    await it.calls.setMuted(true);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Click or press any key to stay.'), findsOneWidget);
    await tapOn(tester, button("I'm here"));
    expect(question, findsNothing);
    await beQuiet(tester);
    expect(question, findsOneWidget);
    await tapOn(tester, find.byTooltip('Close'));
    await beQuiet(tester, minutes: 2);
    expect(it.session.callChannel!.name, 'Workshop');
    await beQuiet(tester, minutes: 2);
    expect(question, findsOneWidget);
    idle = Duration.zero;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(question, findsNothing);
  });

  testDesktop('leaves no question behind when nothing was drawn', (
    tester,
  ) async {
    // As while the window is minimized, or a phone's screen is off.
    await it.open(tester);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await beQuiet(tester, minutes: 6);
    expect(it.session.callChannel!.name, 'Away');
    expect(sounds, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(question, findsNothing);
    expect(find.text('You were moved to Away'), findsOneWidget);
  });

  testWidgets('asks with a notification while a phone is dark', (tester) async {
    it.phone = FakePhone();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await it.open(tester, size: phone);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await beQuiet(tester);
    final notice = it.notices.visible.values.single;
    expect(notice.title, 'Are you still there?');
    expect(notice.body, endsWith('Turn on the screen or speak to stay.'));
    await beQuiet(tester, minutes: 1);
    expect(it.session.callChannel!.name, 'Away');
    expect(it.notices.visible, isEmpty);
    // Between the two calls, the phone looked for messages on its other connection.
    it.live.ready({'s1': 100});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  });

  for (final (who, silence) in <(String, Future<void> Function(OpenApp))>[
    ('who is muted', (it) => it.calls.setMuted(true)),
    (
      'who holds a button to talk',
      (it) => it.voice.change(const VoiceSettings(mode: VoiceMode.pushToTalk)),
    ),
  ]) {
    testWidgets('does not tell someone $who to speak to a dark phone', (
      tester,
    ) async {
      it.phone = FakePhone();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await it.open(tester, size: phone);
      await it.session.joinCall(it.session.server!.channels.first);
      await silence(it);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await beQuiet(tester);
      expect(
        it.notices.visible.values.single.body,
        endsWith('Turn on the screen to stay.'),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    });
  }

  testDesktop('closes only itself when another window is on top', (
    tester,
  ) async {
    await start(tester);
    final context = tester.element(question);
    showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(title: Text('Another window')),
    );
    await tester.pumpAndSettle();
    idle = Duration.zero;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Another window'), findsOneWidget);
    Navigator.of(tester.element(find.text('Another window'))).pop();
    await tester.pumpAndSettle();
    expect(question, findsNothing);
  });

  testDesktop('says that it moved the person, and brings them back', (
    tester,
  ) async {
    await start(tester);
    await beQuiet(tester, minutes: 1);
    expect(question, findsNothing);
    expect(find.text('You were moved to Away'), findsOneWidget);
    expect(it.session.callChannel!.name, 'Away');
    await tapOn(tester, button('Go back to Workshop'));
    expect(it.session.callChannel!.name, 'Workshop');
    expect(it.calls.state.value.isMuted, isTrue);
    expect(find.text('You were moved to Away'), findsNothing);
  });

  testDesktop('has no way back to a channel that is gone', (tester) async {
    await start(tester);
    await beQuiet(tester, minutes: 1);
    it.api.serverList = [
      _server(voice: ['Away']),
    ];
    it.live.event('channels_changed', 101);
    await tester.pumpAndSettle();
    expect(find.textContaining('Go back to'), findsNothing);
    await tapOn(tester, button('Stay here'));
    expect(find.text('You were moved to Away'), findsNothing);
    expect(it.session.callChannel!.name, 'Away');
  });

  testDesktop('never asks where the system does not say', (tester) async {
    it.idleTime = null;
    await start(tester);
    await beQuiet(tester, minutes: 3);
    expect(question, findsNothing);
    expect(it.calls.state.value.phase, CallPhase.inCall);
  });

  for (final (size, scale) in [(desktop, 2.0), (phone, 1.0), (phone, 2.0)]) {
    testWidgets('is readable at $size with text of $scale', (tester) async {
      final handle = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await start(tester, size: size);
      expect(question, findsOneWidget);
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        expect(tester.takeException(), isNull);
      }

      await check();
      await beQuiet(tester, minutes: 1);
      expect(find.text('You were moved to Away'), findsOneWidget);
      await check();
      handle.dispose();
    });
  }
}
