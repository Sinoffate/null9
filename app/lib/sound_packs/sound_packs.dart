import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../sounds/own_sounds.dart';
import '../sounds/sound_player.dart';
import '../sounds/tones.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../voice_input/voice_input.dart';
import '../files/file_source.dart';
import 'pack_choices.dart';
import 'pack_files.dart';
import 'pack_in_use.dart';
import 'sound_pack.dart';

/// Uses sound packs, and takes that back.
class SoundPacks {
  const SoundPacks({
    required this.session,
    required this.player,
    this.own = const OwnSounds(),
    this.files = const SystemSoundPackFiles(),
  });

  final Session session;

  /// Has the sounds that the person chose.
  VoiceInput get voice => session.voice;

  /// Null on a phone, which plays none of these sounds.
  final SoundPlayer? player;
  final OwnSounds own;
  final SoundPackFiles files;

  /// Whether the app plays exactly the sounds with these [ids].
  bool uses(Map<Tone, String> ids) => isPack(ids, voice.settings.tones);

  /// Whether the app plays exactly the pack from [source].
  bool usesFrom(String source) => switch (voice.settings.pack) {
    final pack? => pack.source == source && uses(pack.ids),
    null => false,
  };

  /// Makes [pack] the sounds of the app, and offers to undo that. Throws a
  /// [SoundPackException] if that did not work.
  Future<void> use(
    ScaffoldMessengerState messenger,
    SoundPack pack, {
    String? from,
    String? source,
  }) async {
    final tones = await choicesFor(pack, voice.settings.tones, own);
    final before = voice.settings;
    voice.change(
      before.withPack(
        PackInUse(name: pack.name, ids: pack.ids, from: from, source: source),
        tones,
      ),
    );
    if (!messenger.mounted) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('You use ${pack.name} now.'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => voice.change(
              voice.settings.withPack(before.pack, before.tones),
            ),
          ),
        ),
      );
  }
}

/// Gives everything below it the sound packs. There are none unless the person tries what
/// comes after 0.5.0.
class SoundPackScope extends InheritedNotifier<Settings> {
  const SoundPackScope({
    super.key,
    required Settings settings,
    required this.packs,
    required super.child,
  }) : super(notifier: settings);

  final SoundPacks packs;

  static SoundPacks? of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SoundPackScope>();
    return scope?.notifier!.triesLater ?? false ? scope!.packs : null;
  }

  @override
  bool updateShouldNotify(SoundPackScope oldWidget) =>
      packs.session != oldWidget.packs.session ||
      super.updateShouldNotify(oldWidget);
}

/// So that scrolling back does not load them again. Each can take 1 MB.
final _loaded = Expando<Map<String, SoundPack>>();
const _mostLoaded = 8;

/// Why a file was refused. Loading it again would not change that.
final _refused = Expando<Map<String, SoundPackException>>();
const _mostRefused = 100;

/// A pack that is here already, or null.
SoundPack? loadedPack(FileSource api, String id) => _loaded[api]?[id];

/// Loads a shared pack with [read], and keeps it under [id]. Throws an [ApiException] or a
/// [SoundPackException].
Future<SoundPack> loadPack(
  FileSource api,
  String id,
  Future<List<int>> Function() read,
) async {
  if (loadedPack(api, id) case final pack?) return pack;
  if (_refused[api]?[id] case final problem?) throw problem;
  final file = await read();
  final SoundPack pack;
  try {
    pack = await readSoundPack(file);
  } on SoundPackException catch (problem) {
    final refused = _refused[api] ??= {};
    if (refused.length >= _mostRefused) refused.remove(refused.keys.first);
    refused[id] = problem;
    rethrow;
  }
  final all = _loaded[api] ??= {};
  if (all.length >= _mostLoaded) all.remove(all.keys.first);
  return all[id] = pack;
}

/// "1 sound" or "6 sounds".
String soundsInWords(int count) => count == 1 ? '1 sound' : '$count sounds';
