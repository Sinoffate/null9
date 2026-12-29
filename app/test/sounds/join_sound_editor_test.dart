import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/sounds/join_sound_editor.dart';
import 'package:null9/sounds/join_sounds.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/sounds/wav_reader.dart';

import '../permissions/open_app.dart';
import 'fake_sound_player.dart';
import 'wav.dart';

class _Picker implements FilePicker {
  List<PickedFile> picked = [];

  @override
  Future<List<PickedFile>> pick() async => picked;
}

PickedFile _file(Uint8List bytes) =>
    (name: 'horn.wav', size: bytes.length, read: (_) => Stream.value(bytes));

void main() {
  late OpenApp it;
  late _Picker picker;
  late FakeSoundPlayer player;

  setUp(() {
    it = OpenApp();
    picker = _Picker();
    player = FakeSoundPlayer();
  });

  /// The app has to be open for its session. The editor then stands alone.
  Future<void> show(WidgetTester tester, {double volume = 1}) async {
    await it.open(tester);
    it.api.log.clear();
    await tester.pumpWidget(
      MaterialApp(
        theme: Theme.of(tester.element(find.byType(Scaffold).first)),
        home: Scaffold(
          body: JoinSoundEditor(
            session: it.session,
            volume: volume,
            picker: picker,
            player: player,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Reading the file happens in another isolate, which needs real time.
  Future<void> choose(WidgetTester tester, Uint8List file) async {
    picker.picked = [_file(file)];
    await tester.tap(find.widgetWithText(OutlinedButton, 'Choose a sound'));
    for (var i = 0; i < 100; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      if (find.byType(AlertDialog).evaluate().isNotEmpty) return;
      if (find.byType(Problem).evaluate().isNotEmpty) return;
    }
  }

  testDesktop('a sound is heard, then sent, and can be removed', (
    tester,
  ) async {
    await show(tester);
    final file = wav(seconds: 10, rate: 8000, loudness: 0.1);
    await choose(tester, file);
    final samples = readWav(file, maxSeconds: maxJoinSoundSeconds);
    expect(samples, hasLength(10 * toneRate));
    expect(player.started.single.samples, samples);
    expect(it.api.log, isEmpty, reason: 'nobody else has it yet');

    await tapOn(tester, button('Use it'));
    expect(player.started.single.isStopped, isTrue);
    expect(it.api.joinSounds.values.single, joinSoundToBytes(samples));

    await tapOn(tester, button('Play'));
    expect(player.started, hasLength(2));
    await tapOn(tester, button('Stop'));
    expect(player.started.last.isStopped, isTrue);

    await tapOn(tester, button('Remove the sound'));
    expect(it.api.log, contains('remove join sound'));
    expect(button('Remove the sound'), findsNothing);
  });

  testDesktop('nothing is sent when the person changes their mind', (
    tester,
  ) async {
    await show(tester, volume: 0);
    await choose(tester, wav());
    expect(
      player.started.single.samples.any((sample) => sample > 1000),
      isTrue,
      reason: 'also for someone who turned join sounds off',
    );
    await tapOn(tester, button('Cancel'));
    expect(player.started.single.isStopped, isTrue);
    expect(it.api.log, isEmpty);
  });

  testDesktop('a file that is no good says why', (tester) async {
    await show(tester);
    await choose(tester, wav(seconds: 10.1, rate: 8000));
    expect(find.textContaining('longer than 10 seconds'), findsOneWidget);
    await choose(tester, Uint8List.fromList([1, 2, 3]));
    expect(it.api.log, isEmpty);
  });

  testDesktop('an old server and a moderator are explained', (tester) async {
    it.api
      ..account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        hasJoinSounds: false,
      )
      ..memberList = [
        const Member(
          id: 'ann',
          username: 'ann',
          displayName: 'Ann',
          isJoinSoundOff: true,
        ),
        ...people.skip(1),
      ];
    await show(tester);
    expect(find.textContaining('too old for join sounds'), findsOneWidget);
    expect(find.textContaining('off on nullHybrid'), findsOneWidget);
    expect(find.textContaining('Choose a'), findsNothing);
  });
}
