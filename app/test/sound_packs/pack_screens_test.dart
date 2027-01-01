import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/file_list.dart';
import 'package:null9/sound_packs/app_sounds.dart';
import 'package:null9/sound_packs/pack_files.dart';
import 'package:null9/sound_packs/pack_in_use.dart';
import 'package:null9/sound_packs/sound_pack.dart';
import 'package:null9/sound_packs/sound_packs.dart';
import 'package:null9/sounds/join_sounds.dart' show joinSoundToBytes;
import 'package:null9/sounds/own_sounds.dart';
import 'package:null9/sounds/sound_player.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart' hide tapOn;
import '../sounds/fake_sound_player.dart';

Int16List beep(double pitch, {double seconds = 0.2, double loudness = 0.2}) =>
    Int16List.fromList([
      for (var i = 0; i < seconds * toneRate; i++)
        (sin(2 * pi * pitch * i / toneRate) * loudness * 32767).round(),
    ]);

class _FakeFiles implements SoundPackFiles {
  List<int>? opened;
  final saved = <String, Uint8List>{};
  bool isCancelled = false;

  @override
  Future<List<int>?> open() async => opened;

  @override
  Future<bool> save(String name, Uint8List file) async {
    if (!isCancelled) saved[name] = file;
    return !isCancelled;
  }
}

void main() {
  late OpenApp it;
  late FakeSoundPlayer player;
  late OwnSounds own;
  late _FakeFiles files;
  late SoundPacks packs;

  final glass = SoundPack('Glass workshop', {
    Tone.mute: beep(500),
    Tone.unmute: beep(700),
    Tone.join: beep(900, loudness: 1),
  });

  setUp(() {
    final folder = Directory.systemTemp.createTempSync('null9_packs');
    addTearDown(() => folder.deleteSync(recursive: true));
    own = OwnSounds(() async => folder);
    it = OpenApp()..api.serverList = [serverWith(held: sharer)];
    player = FakeSoundPlayer();
    files = _FakeFiles();
  });

  /// Files and other threads are outside of the test's own clock.
  Future<void> settle(WidgetTester tester) async {
    for (var turn = 0; turn < 40; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 3)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  /// Taps, and goes on once [until] holds. A slow disk can take longer than
  /// one [settle].
  Future<void> tapOn(
    WidgetTester tester,
    Finder finder, {
    bool Function()? until,
  }) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settle(tester);
    for (var wait = 0; wait < 50 && !(until?.call() ?? true); wait++) {
      await settle(tester);
    }
  }

  bool Function() shows(Finder finder) =>
      () => finder.evaluate().isNotEmpty;

  /// The window for sharing reads the files first. Until then its button is
  /// off, and a tap on it does nothing.
  bool Function() canPress(String label) => shows(
    find.byWidgetPredicate(
      (widget) =>
          widget is FilledButton &&
          widget.enabled &&
          widget.child is Text &&
          (widget.child! as Text).data == label,
    ),
  );

  /// Uses the pack in the open window, which closes once its files are kept.
  Future<void> usePack(WidgetTester tester) {
    final button = find.text('Use these sounds');
    return tapOn(tester, button, until: () => button.evaluate().isEmpty);
  }

  Future<void> show(
    WidgetTester tester,
    Widget Function() child, {
    SoundPlayer? Function()? plays,
    Size size = const Size(1200, 1400),
  }) async {
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    await it.open(tester, size: size);
    packs = SoundPacks(
      session: it.session,
      player: plays == null ? player : plays(),
      own: own,
      files: files,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: SoundPackScope(
            settings: it.settings,
            packs: packs,
            child: SingleChildScrollView(child: child()),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> showSounds(WidgetTester tester) =>
      show(tester, () => AppSounds(packs));

  /// Tess posted [content] in a channel.
  Future<void> showInChat(
    WidgetTester tester,
    List<int> content, {
    SoundPlayer? Function()? plays,
  }) {
    it.api.contents['f1'] = Uint8List.fromList(content);
    return show(
      tester,
      () => FileList(
        api: it.api,
        files: [
          SharedFile(id: 'f1', name: 'glass.null9sounds', size: content.length),
        ],
        author: 'Tess',
      ),
      plays: plays,
    );
  }

  Map<Tone, ToneChoice> tones() => it.voice.settings.tones;

  group('in a chat', () {
    testDesktop('someone can listen, use a pack and undo it', (tester) async {
      await it.voice.change(
        it.voice.settings.withTones({
          Tone.mute: const ToneChoice(volume: 0.3),
          Tone.join: const ToneChoice(volume: 0),
        }),
      );
      final before = tones();
      // Someone made this file without Null9.
      final file = utf8
          .decode(writeSoundPack(glass))
          .replaceFirst(
            base64Encode(joinSoundToBytes(glass.sounds[Tone.join]!)),
            base64Encode(joinSoundToBytes(beep(900, loudness: 1))),
          );
      await showInChat(tester, utf8.encode(file));
      expect(find.text('Glass workshop'), findsOneWidget);
      expect(find.text('Sound pack, 3 sounds'), findsOneWidget);
      expect(player.started, isEmpty);

      await tapOn(tester, find.text('Listen'));
      expect(
        find.text(
          'From Tess. Three sounds are in it. The original ones stay for the rest.',
        ),
        findsOneWidget,
      );
      expect(find.text('Null9 made "You join" quieter.'), findsOneWidget);
      expect(find.text('Original'), findsNWidgets(5));
      expect(player.started, isEmpty);

      await tapOn(tester, find.byTooltip('Play Mute'));
      expect(
        player.started.single.samples.reduce(max),
        closeTo(0.06 * 32767, 9),
      );
      expect(find.byTooltip('Stop Mute'), findsOneWidget);
      // One that is turned off can be heard here all the same.
      await tapOn(tester, find.byTooltip('Play You join'));
      expect(player.started.first.isStopped, isTrue);
      expect(player.started.last.samples.reduce(max), greaterThan(1000));

      expect(tones(), before);
      await usePack(tester);
      expect(player.started.last.isStopped, isTrue);
      expect(find.text('You use Glass workshop now.'), findsOneWidget);
      expect(find.text('In use'), findsOneWidget);
      expect(tones()[Tone.mute]!.file!.id, glass.ids[Tone.mute]);
      expect(tones()[Tone.mute]!.volume, 0.3);
      expect(tones()[Tone.join]!.volume, 0);
      expect(it.voice.settings.pack!.from, 'Tess');

      await tapOn(tester, find.text('Undo'));
      expect(tones(), before);
      expect(it.voice.settings.pack, isNull);
      expect(find.text('In use'), findsNothing);
    });

    testDesktop('"Play all" goes through all eight, and closing ends it', (
      tester,
    ) async {
      await showInChat(tester, writeSoundPack(glass));
      await tapOn(tester, find.text('Listen'));
      await tapOn(tester, find.text('Play all'));
      for (final (i, tone) in packTones.indexed) {
        expect(player.started, hasLength(i + 1));
        expect(find.byTooltip('Stop ${tone.title}'), findsOneWidget);
        if (tone == packTones.last) break;
        player.started.last.end();
        await settle(tester);
      }
      await tapOn(tester, find.text('Cancel'));
      expect(player.started.last.isStopped, isTrue);
      expect(player.started, hasLength(8));
    });

    testDesktop('warns of sounds that nobody can tell apart', (tester) async {
      final same = SoundPack('Same', {
        Tone.mute: beep(500),
        Tone.unmute: beep(500),
      });
      await showInChat(tester, writeSoundPack(same));
      await tapOn(tester, find.text('Listen'));
      expect(
        find.textContaining('Mute and Unmute sound the same in this pack.'),
        findsOneWidget,
      );
    });

    testDesktop('refuses what is no pack, and does not offer to save it', (
      tester,
    ) async {
      await showInChat(tester, [1, 2, 3]);
      expect(find.text("A sound pack that Null9 can't use"), findsOneWidget);
      expect(find.text('Listen'), findsNothing);
      expect(find.byTooltip('Save glass.null9sounds'), findsNothing);
    });

    testDesktop('can be loaded again', (tester) async {
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      await it.open(tester);
      it.api.failure = const ApiException(ApiProblem.offline, 'No.');
      await tester.pumpWidget(const SizedBox());
      it.api.contents['f1'] = writeSoundPack(glass);
      packs = SoundPacks(session: it.session, player: player, own: own);
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: SoundPackScope(
              settings: it.settings,
              packs: packs,
              child: FileList(
                api: it.api,
                files: const [
                  SharedFile(id: 'f1', name: 'glass.null9sounds', size: 9),
                ],
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('It did not load.'), findsOneWidget);
      it.api.failure = null;
      await tapOn(tester, find.text('Try again'));
      expect(find.text('Sound pack, 3 sounds'), findsOneWidget);
    });

    testDesktop('a phone says why there is no button', (tester) async {
      await showInChat(tester, writeSoundPack(glass), plays: () => null);
      expect(find.textContaining('use it on a computer'), findsOneWidget);
      expect(find.text('Listen'), findsNothing);
      // It takes no data for nothing.
      expect(it.api.log.where((line) => line.contains('f1')), isEmpty);
    });
  });

  group('in the settings', () {
    testDesktop('says what is in use, and what the person changed', (
      tester,
    ) async {
      files.opened = writeSoundPack(glass);
      await showSounds(tester);
      expect(find.text('The original sounds'), findsOneWidget);
      await tapOn(tester, find.text('Open a file'));
      await usePack(tester);
      expect(find.text('3 of 8 sounds'), findsOneWidget);
      // The card and three rows.
      expect(find.text('Glass workshop'), findsNWidgets(4));

      final changed = {...tones(), Tone.join: const ToneChoice()};
      await it.voice.change(it.voice.settings.withTones(changed));
      await settle(tester);
      expect(find.text('Glass workshop, changed by you'), findsOneWidget);
      expect(find.text('2 of 8 sounds'), findsOneWidget);

      await tapOn(tester, find.text('Use the original sounds'));
      expect(find.text('The original sounds'), findsOneWidget);
      await tapOn(tester, find.text('Undo'));
      expect(find.text('Glass workshop, changed by you'), findsOneWidget);
    });

    testDesktop('says why a file is refused', (tester) async {
      files.opened = [1, 2, 3];
      await showSounds(tester);
      await tapOn(tester, find.text('Open a file'));
      expect(find.text('This is not a Null9 sound pack.'), findsOneWidget);
    });

    testDesktop('hides the sounds of the microphone while they are off', (
      tester,
    ) async {
      await showSounds(tester);
      expect(find.byTooltip('Play Mute'), findsOneWidget);
      await tapOn(tester, find.text('Play a sound when I mute or deafen'));
      expect(find.byTooltip('Play Mute'), findsNothing);
      expect(find.byTooltip('Play You join'), findsOneWidget);
    });
  });

  group('sharing', () {
    Future<void> useOwn(Map<Tone, Int16List> sounds) async => it.voice.change(
      it.voice.settings.withTones({
        for (final MapEntry(:key, :value) in sounds.entries)
          key: ToneChoice(file: await own.keep(value, 'Private name.wav')),
      }),
    );

    testDesktop('there has to be something to share', (tester) async {
      await showSounds(tester);
      await tapOn(tester, find.text('Share'));
      expect(
        find.textContaining('You use only the original sounds.'),
        findsOneWidget,
      );
      expect(find.text('Post'), findsNothing);
    });

    testDesktop('posts the changed sounds in a channel', (tester) async {
      it.api.serverList = [serverWith(held: sharer, maxFileBytes: 2000000)];
      await tester.runAsync(() => useOwn({Tone.mute: beep(500)}));
      await showSounds(tester);
      await tapOn(tester, find.text('Share'), until: canPress('Post'));
      expect(find.textContaining('that you may pass on'), findsOneWidget);
      await tapOn(tester, find.text('Post'));
      expect(find.textContaining('name'), findsWidgets);
      expect(it.api.posted, isEmpty);
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Frogs');
      final done = find.text('Frogs is posted in #netcode.');
      await tapOn(tester, find.text('Post'), until: shows(done));
      expect(done, findsOneWidget);
      final sent = it.api.posted.last.files.single;
      expect(sent.name, 'frogs.null9sounds');
      final content = it.api.contents[sent.id]!;
      expect(readSoundPackHere(content).sounds.keys, [Tone.mute]);
      expect(String.fromCharCodes(content), isNot(contains('Private')));
    });

    testDesktop('saves a file, unless the person picks no place', (
      tester,
    ) async {
      await tester.runAsync(() => useOwn({Tone.mute: beep(500)}));
      await showSounds(tester);
      await tapOn(tester, find.text('Share'), until: canPress('Post'));
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Frogs');
      await tapOn(tester, find.text('Save it as a file'));
      files.isCancelled = true;
      await tapOn(tester, find.text('Save'), until: canPress('Save'));
      expect(find.text('Share your sounds'), findsOneWidget);
      files.isCancelled = false;
      final done = find.text('Frogs is saved as a file.');
      await tapOn(tester, find.text('Save'), until: shows(done));
      expect(files.saved.keys, ['frogs.null9sounds']);
      expect(done, findsOneWidget);
    });

    testDesktop('a sound that is too quiet has to be changed first', (
      tester,
    ) async {
      await tester.runAsync(() => useOwn({Tone.mute: Int16List(9000)}));
      await showSounds(tester);
      final problem = find.textContaining('"Mute" is too quiet.');
      await tapOn(tester, find.text('Share'), until: shows(problem));
      expect(problem, findsOneWidget);
      final button = find.widgetWithText(FilledButton, 'Share');
      expect(tester.widget<FilledButton>(button).enabled, isFalse);
    });
  });

  group('on a server', () {
    void shared(String by, {String name = 'Glass workshop'}) {
      final id = 'x${it.api.packFiles.length}';
      it.api.packFiles[id] = writeSoundPack(SoundPack(name, glass.sounds));
      it.api.packList = [
        ServerSoundPack(id: id, name: name, sharedBy: by),
        ...it.api.packList!,
      ];
    }

    Future<void> openList(WidgetTester tester) async {
      await showSounds(tester);
      await tapOn(tester, find.text('Packs on nullHybrid'));
    }

    testDesktop('loads a pack only when someone listens', (tester) async {
      shared('tess');
      await openList(tester);
      expect(find.text('Shared by Tess'), findsOneWidget);
      expect(it.api.log, isNot(contains('sound pack x0 of s1')));
      await tapOn(tester, find.text('Listen'));
      expect(it.api.log, contains('sound pack x0 of s1'));
      await tapOn(tester, find.text('Cancel'));
      expect(find.text('Shared by Tess. 3 sounds'), findsOneWidget);

      // Using it closes the list, because "Undo" is behind it.
      await tapOn(tester, find.text('Listen'));
      await usePack(tester);
      expect(find.text('Sound packs on nullHybrid'), findsNothing);
      await tapOn(tester, find.text('Packs on nullHybrid'));
      expect(find.text('In use'), findsOneWidget);
    });

    testDesktop('shares the sounds in use, and takes them out', (tester) async {
      files.opened = writeSoundPack(glass);
      await showSounds(tester);
      await tapOn(tester, find.text('Open a file'));
      await usePack(tester);
      await tapOn(tester, find.text('Packs on nullHybrid'));
      expect(find.text('Nobody shared a pack here yet.'), findsOneWidget);
      await tapOn(
        tester,
        find.text('Share the sounds you use'),
        until: canPress('Share'),
      );
      await tapOn(
        tester,
        find.widgetWithText(FilledButton, 'Share'),
        until: shows(find.text('Shared by you')),
      );
      expect(find.text('Shared by you'), findsOneWidget);
      final sent = readSoundPackHere(it.api.packFiles.values.single);
      expect(sent.name, glass.name);
      expect(sent.ids, glass.ids);

      await tapOn(
        tester,
        find.byTooltip('Take Glass workshop out of the list'),
      );
      await tapOn(tester, find.text('Take it out'));
      expect(it.api.packList, isEmpty);
      expect(find.text('Nobody shared a pack here yet.'), findsOneWidget);
    });

    testDesktop('says why someone can not share', (tester) async {
      it.api.serverList = [
        serverWith(held: const {'send_messages'}),
      ];
      shared('tess');
      await openList(tester);
      expect(
        find.text('You may not share packs on this server.'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.delete_outline), findsNothing);

      it = OpenApp()..api.serverList = [serverWith(held: sharer)];
      for (var i = 0; i < 5; i++) {
        shared('ann', name: 'Pack $i');
      }
      await openList(tester);
      expect(find.textContaining('You have 5 packs here'), findsOneWidget);
      expect(find.text('Share the sounds you use'), findsNothing);
    });

    testDesktop('says that a server is too old', (tester) async {
      it.api.packList = null;
      await openList(tester);
      expect(
        find.textContaining("This server can't keep sound packs yet."),
        findsOneWidget,
      );
    });
  });

  testDesktop('stays out of sight until someone tries what is new', (
    tester,
  ) async {
    it.settings.isTestVersion = true;
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Voice and sound'));
    expect(find.text('Sounds of the app'), findsNothing);
    expect(find.text('Sounds for joining and leaving'), findsOneWidget);
    it.settings.triesLater = true;
    await settle(tester);
    expect(find.text('Sounds of the app'), findsOneWidget);
    expect(find.text('Sounds for joining and leaving'), findsNothing);
  });

  test('does not load a refused file again, but a failed one', () async {
    var reads = 0;
    Future<void> load(String id, Object? failure) => loadPack(it.api, id, () {
      reads++;
      return failure == null ? Future.value([1, 2, 3]) : Future.error(failure);
    });
    for (var i = 0; i < 2; i++) {
      await expectLater(load('bad', null), throwsA(isA<SoundPackException>()));
    }
    expect(reads, 1);
    const offline = ApiException(ApiProblem.offline, 'No.');
    for (var i = 0; i < 2; i++) {
      await expectLater(load('late', offline), throwsA(offline));
    }
    expect(reads, 3);
  });

  test('what is in use comes back from what was saved', () {
    final pack = PackInUse(
      name: glass.name,
      ids: glass.ids,
      from: 'Tess',
      source: 'f1',
    );
    final read = PackInUse.fromJson(pack.toJson())!;
    expect(read.toJson(), pack.toJson());
    for (final bad in [
      null,
      'x',
      <String, Object?>{},
      {'name': 1, 'ids': 2},
    ]) {
      expect(PackInUse.fromJson(bad), isNull);
    }
  });
}

const sharer = {...all, 'share_themes'};
