import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../sounds/tone_player.dart';
import '../sounds/tone_settings.dart';
import '../sounds/tones.dart';
import '../theme/palette.dart';
import 'pack_choices.dart';
import 'pack_window.dart';
import 'server_packs.dart';
import 'share_pack_dialog.dart';
import 'sound_pack.dart';
import 'sound_packs.dart';

/// All sounds of the app that the person can change, and the pack that they come from.
class AppSounds extends StatelessWidget {
  const AppSounds(this.packs, {super.key});

  /// Has a player.
  final SoundPacks packs;

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await packs.files.open();
      if (file == null) return;
      final pack = await readSoundPack(file);
      if (context.mounted) await showPack(context, packs, pack);
    } on SoundPackException catch (problem) {
      if (!messenger.mounted) return;
      messenger
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text([?problem.title, problem.message].join('. '))),
        );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([packs.voice, packs.session]),
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final voice = packs.voice;
    final settings = voice.settings;
    final server = packs.session.server;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Semantics(
          header: true,
          child: Text('Sounds of the app', style: text.titleSmall),
        ),
        Text(
          'Only you hear them. They are never part of a call, unless your microphone '
          'picks up your speakers. Those for joining and leaving can be turned off with '
          'their volume.',
          style: text.bodySmall,
        ),
        _card(context),
        ToneSettings(
          groups: [
            if (settings.sounds) ...ToneSettings.microphone,
            ...ToneSettings.joining,
          ],
          choices: settings.tones,
          onChanged: (tones) => voice.change(voice.settings.withTones(tones)),
          player: TonePlayer(packs.player!, packs.own),
          speakerId: voice.speakerForSounds,
          above: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Play a sound when I mute or deafen'),
            subtitle: const Text('Also while another app is in front.'),
            value: settings.sounds,
            onChanged: (sounds) => voice.change(settings.withSounds(sounds)),
          ),
          actions: [
            if (server != null)
              OutlinedButton.icon(
                onPressed: () => unawaited(
                  showServerPacks(context, packs: packs, server: server),
                ),
                icon: const Icon(Icons.groups_outlined),
                label: Text('Packs on ${server.name}'),
              ),
            OutlinedButton.icon(
              onPressed: () => unawaited(_open(context)),
              icon: const Icon(Icons.insert_drive_file_outlined),
              label: const Text('Open a file'),
            ),
          ],
        ),
      ],
    );
  }

  /// What the person uses now.
  Widget _card(BuildContext context) {
    final palette = context.palette;
    final settings = packs.voice.settings;
    final tones = settings.tones;
    final changed = tonesToShare(tones).length;
    final (name, about) = switch (settings.pack) {
      final pack? when pack.isIn(tones) => (
        pack.isAll(tones) ? pack.name : '${pack.name}, changed by you',
        [
          if (pack.from case final from?) 'From $from',
          '${pack.countIn(tones)} of ${Tone.values.length} sounds',
        ].join('. '),
      ),
      _ when changed > 0 => (
        'Your own choice',
        '$changed of ${Tone.values.length} sounds are not the original ones',
      ),
      _ => ('The original sounds', 'All ${Tone.values.length} of them'),
    };
    return Container(
      constraints: const BoxConstraints(maxWidth: 640),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 12,
        children: [
          Icon(Icons.music_note_outlined, color: palette.muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  about,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => unawaited(
              showSharePack(
                context,
                packs: packs,
                server: packs.session.server,
              ),
            ),
            icon: const Icon(Icons.send_outlined),
            label: const Text('Share'),
          ),
        ],
      ),
    );
  }
}
