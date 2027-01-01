import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/read_aloud/read_aloud.dart';
import 'package:null9/read_aloud/read_aloud_settings.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:speech/speech.dart';

import '../direct/fake_direct.dart';
import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../sounds/fake_sound_player.dart';
import 'fake_speech.dart';

void main() {
  late Settings settings;
  late FakeSpeech speech;
  late FakeSoundPlayer player;
  late ReadAloud reader;

  Future<void> show(WidgetTester tester) async {
    final api = FakeNull9Api();
    final live = FakeLive();
    final app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse('voice.example.org'),
          'token',
          api.account,
        ),
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      makeDirect: (_) => FakeDirect(),
      settings: settings,
    );
    reader = ReadAloud(app: app, maker: speech, player: player);
    addTearDown(() {
      reader.dispose();
      app.dispose();
    });
    await app.start();
    await tester.pump();
    live.ready({'s1': 100});
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: SingleChildScrollView(
            child: ReadAloudSettings(readAloud: reader, session: app.session!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    speech = FakeSpeech();
    player = FakeSoundPlayer();
  });

  testWidgets('is hidden without the switch for what comes later', (
    tester,
  ) async {
    settings.triesLater = false;
    await show(tester);
    expect(find.text('Read messages to me'), findsNothing);
  });

  testWidgets('starts off, and lists the channels once it is on', (
    tester,
  ) async {
    await show(tester);
    expect(reader.choices.isOn, isFalse);
    expect(find.text('#releases'), findsNothing);
    await tester.tap(find.text('Read messages to me'));
    await tester.pumpAndSettle();
    expect(reader.choices.isOn, isTrue);
    final channel = find.text('#releases');
    await tester.ensureVisible(channel);
    await tester.tap(channel);
    expect(reader.choices.reads('releases'), isTrue);
    await tester.pump();
    await tester.tap(channel);
    expect(reader.choices.reads('releases'), isFalse);
  });

  testWidgets('asks about private messages apart, once the app has them', (
    tester,
  ) async {
    settings.setChoice('read_aloud.on', true);
    await show(tester);
    final choice = find.text('Read private messages too');
    expect(choice, findsNothing);
    settings.triesNext = true;
    await tester.pumpAndSettle();
    expect(reader.choices.readsPrivate, isFalse);
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    expect(reader.choices.readsPrivate, isTrue);
  });

  testWidgets('lets people choose and try a voice', (tester) async {
    settings.setChoice('read_aloud.on', true);
    await show(tester);
    await tester.tap(find.text("The system's choice"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hedda (de-DE)').last);
    await tester.pumpAndSettle();
    expect(reader.choices.voiceId, 'v2');
    await tester.tap(find.text('Try it'));
    await tester.pump();
    expect(speech.voiceId, 'v2');
    expect(player.started, hasLength(1));
    player.started.single.end();
    await tester.pump();
  });

  testWidgets('says why a message was not read', (tester) async {
    settings.setChoice('read_aloud.on', true);
    await show(tester);
    for (final (problem, words) in [
      (SpeechProblem.failed, 'Try another voice.'),
      (SpeechProblem.tooSlow, 'It took too long.'),
    ]) {
      speech.problem = problem;
      await reader.tryVoice();
      await tester.pump();
      expect(find.textContaining(words), findsOneWidget);
    }
  });

  testWidgets('says when the device has no voice', (tester) async {
    speech.known = const [];
    await show(tester);
    expect(find.textContaining('has no voice'), findsOneWidget);
    await tester.tap(find.text('Read messages to me'));
    expect(reader.choices.isOn, isFalse);
  });
}
