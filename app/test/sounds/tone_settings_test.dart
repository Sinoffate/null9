import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/sounds/own_sounds.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tone_player.dart';
import 'package:null9/sounds/tone_settings.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/sounds/wav_reader.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

class _FakeSounds implements OwnSounds {
  final kept = <String>{};
  SoundProblem? problem;

  @override
  Future<OwnSound> add(XFile file) async {
    if (problem case final problem?) throw problem;
    final id = file.name.codeUnits.first.toRadixString(16).padLeft(64, '0');
    kept.add(id);
    return OwnSound(id: id, name: file.name);
  }

  @override
  Future<OwnSound> keep(Int16List samples, String name) =>
      throw UnimplementedError();

  @override
  Future<Int16List?> read(OwnSound sound) async =>
      kept.contains(sound.id) ? Int16List(1) : null;

  @override
  Future<void> keepOnly(Iterable<OwnSound> used) async {}
}

class _FakePlayer implements TonePlayer {
  @override
  final _FakeSounds own = _FakeSounds();
  final played = <(Tone, ToneChoice)>[];

  @override
  Future<bool> play(Tone tone, ToneChoice choice, {String? speakerId}) async {
    played.add((tone, choice));
    final file = choice.file;
    return file == null || own.kept.contains(file.id);
  }
}

void main() {
  late _FakePlayer player;
  late Map<Tone, ToneChoice> choices;
  XFile? picked;

  Future<void> show(
    WidgetTester tester, {
    Map<Tone, ToneChoice> initial = const {},
    double width = 700,
    List<List<Tone>> groups = ToneSettings.microphone,
  }) async {
    player = _FakePlayer();
    choices = initial;
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(
                child: StatefulBuilder(
                  builder: (context, setState) => ToneSettings(
                    groups: groups,
                    choices: choices,
                    onChanged: (changed) => setState(() => choices = changed),
                    player: player,
                    pickFile: () async => picked,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, Tone tone, String sound) async {
    await tester.tap(find.byType(OutlinedButton).at(tone.index));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, sound));
    await tester.pumpAndSettle();
  }

  final reset = find.text('Use the original sounds');

  testWidgets('one sound changes without the others', (tester) async {
    await show(tester);
    expect(reset, findsNothing);
    await choose(tester, Tone.unmute, 'Bells');
    const bells = ToneChoice(style: ToneStyle.bells);
    expect(choices, {Tone.unmute: bells});
    expect(player.played, [(Tone.unmute, bells)], reason: 'it is played once');
  });

  testWidgets('each has its own volume, and it plays when let go', (
    tester,
  ) async {
    await show(tester);
    final slider = find.byType(Slider).at(Tone.deafen.index);
    final drag = await tester.startGesture(tester.getCenter(slider));
    await drag.moveBy(const Offset(-600, 0));
    await tester.pump(const Duration(seconds: 1));
    expect(player.played, isEmpty);
    await drag.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 10));
    expect(choices.keys, [Tone.deafen]);
    expect(choices[Tone.deafen]!.volume, 0.1, reason: 'never silent');
    expect(find.text('10%'), findsOneWidget);
    expect(player.played.single, (Tone.deafen, choices[Tone.deafen]!));
  });

  testWidgets('equal volumes stand at the same place', (tester) async {
    await show(
      tester,
      groups: [...ToneSettings.microphone, ...ToneSettings.joining],
    );
    final scales = {
      for (final slider in tester.widgetList<Slider>(find.byType(Slider)))
        (slider.value, slider.min, slider.max),
    };
    expect(scales, {(0.5, 0.0, 1.0)});
  });

  testWidgets('the arrow keys play it once after a pause', (tester) async {
    await show(tester);
    for (var i = 0; i < 2; i++) {
      // The menu comes before the slider.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
    expect(choices[Tone.mute]!.volume, closeTo(0.6, 0.001));
    expect(player.played, [(Tone.mute, choices[Tone.mute]!)]);
  });

  testWidgets('an own file is used, and alike ones are pointed out', (
    tester,
  ) async {
    await show(tester);
    picked = XFile('door.wav');
    await choose(tester, Tone.mute, 'Choose a file…');
    expect(choices[Tone.mute]!.file!.name, 'door.wav');
    expect(find.text('door.wav'), findsOneWidget);
    expect(find.textContaining('sound the same'), findsNothing);
    await choose(tester, Tone.unmute, 'Choose a file…');
    expect(
      find.text(
        '"Mute" and "Unmute" sound the same, so you can\'t tell them apart.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('picking nothing changes nothing, and a bad file says why', (
    tester,
  ) async {
    await show(tester);
    picked = null;
    await choose(tester, Tone.mute, 'Choose a file…');
    expect(choices, isEmpty);
    picked = XFile('long.wav');
    player.own.problem = const SoundProblem('Too long.');
    await choose(tester, Tone.mute, 'Choose a file…');
    expect(choices, isEmpty);
    expect(find.text('Too long.'), findsOneWidget);
    await choose(tester, Tone.mute, 'Mallet');
    expect(find.text('Too long.'), findsNothing);
  });

  testWidgets('says when a file is gone', (tester) async {
    await show(
      tester,
      initial: {
        Tone.mute: ToneChoice(
          file: OwnSound(id: 'a' * 64, name: 'x.wav'),
        ),
      },
    );
    expect(find.textContaining("can't be played"), findsOneWidget);
  });

  testWidgets('going back to the original sounds can be undone', (
    tester,
  ) async {
    const before = {Tone.mute: ToneChoice(volume: 0.9)};
    await show(tester, initial: before);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(choices, isEmpty);
    expect(reset, findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(choices, before);
  });

  testWidgets('fits a narrow window with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(
      tester,
      width: 320,
      initial: {
        Tone.mute: ToneChoice(
          file: OwnSound(id: 'a' * 64, name: '${'long ' * 30}.wav'),
        ),
      },
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers hear which sound each part is for', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await show(tester);
    expect(find.bySemanticsLabel('Sound for Unmute, Original'), findsOneWidget);
    expect(find.byTooltip('Play Unmute'), findsOneWidget);
    expect(find.semantics.byValue('Volume for Unmute, 50%'), findsOne);
    handle.dispose();
  });

  testWidgets('each sound for joining can be turned off by its volume', (
    tester,
  ) async {
    await show(tester, groups: ToneSettings.joining);
    expect(find.text('You join'), findsOneWidget);
    expect(find.text('Someone leaves'), findsOneWidget);
    await tester.drag(find.byType(Slider).at(1), const Offset(-600, 0));
    await tester.pumpAndSettle(const Duration(milliseconds: 10));
    expect(choices.keys, [Tone.arrive]);
    expect(choices[Tone.arrive]!.volume, 0);
    expect(find.text('Off'), findsOneWidget);
    final play = find.widgetWithIcon(IconButton, Icons.play_arrow);
    expect(tester.widget<IconButton>(play.at(1)).onPressed, isNull);
    expect(tester.widget<IconButton>(play.first).onPressed, isNotNull);
    expect(tester.widget<IconButton>(play.last).onPressed, isNotNull);
  });

  testWidgets('going back to the original leaves other sounds alone', (
    tester,
  ) async {
    const mallet = ToneChoice(style: ToneStyle.mallet);
    const all = {Tone.mute: mallet, Tone.join: mallet};
    await show(tester, initial: all, groups: ToneSettings.joining);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(choices, {Tone.mute: mallet});
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(choices, all);
  });
}
