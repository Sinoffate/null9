import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../files/file_picker.dart';
import '../files/outgoing_file.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'join_sounds.dart';
import 'sound_player.dart';
import 'wav_reader.dart';

/// Lets the person pick a WAV file. A phone shows every file.
class WavPicker implements FilePicker {
  const WavPicker();

  @override
  Future<List<PickedFile>> pick() async {
    if (Platform.isAndroid) return const AndroidFilePicker().pick();
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'WAV sounds, up to $maxJoinSoundSeconds seconds',
          extensions: ['wav'],
        ),
      ],
    );
    return [if (file != null) await fileAt(file.path)];
  }
}

/// Where people choose the sound that everyone in a voice channel hears when they join.
class JoinSoundEditor extends StatefulWidget {
  const JoinSoundEditor({
    super.key,
    required this.session,
    required this.volume,
    this.speakerId,
    this.picker = const WavPicker(),
    this.player,
  });

  final Session session;

  /// How loud this person hears join sounds, from 0 to 1.
  final double volume;
  final String? speakerId;
  final FilePicker picker;

  /// Null for the system's own.
  final SoundPlayer? player;

  @override
  State<JoinSoundEditor> createState() => _JoinSoundEditorState();
}

class _JoinSoundEditorState extends State<JoinSoundEditor> {
  /// Ten seconds of anything that people make in practice, such as 32 bits at 96 kHz for
  /// two channels.
  static const _maxFileBytes = 10 * 1000 * 1000;

  late final _player = widget.player ?? SoundPlayer.forJoinSounds();
  SoundPlayback? _playback;
  String? _busy;
  String? _problem;

  @override
  void dispose() {
    _playback?.stop();
    super.dispose();
  }

  Future<void> _do(String what, Future<void> Function() action) async {
    setState(() {
      _busy = what;
      _problem = null;
    });
    String? problem;
    try {
      await action();
    } on ApiException catch (error) {
      problem = error.message;
    } on SoundProblem catch (error) {
      problem = error.message;
    } on FileSystemException {
      problem = 'That file could not be read.';
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _problem = problem;
    });
  }

  void _stop() {
    _playback?.stop();
    setState(() => _playback = null);
  }

  /// As others hear it, with the volume that this person chose for such sounds.
  Future<void> _play(Int16List samples) async {
    _playback?.stop();
    final playback = _player.start(
      // Someone who turned these sounds off still has to hear what they choose.
      louder(tamed(samples), widget.volume == 0 ? 0.5 : widget.volume),
      name: 'Join sounds',
      speakerId: widget.speakerId,
    );
    setState(() => _playback = playback);
    await playback.done;
    if (mounted && identical(_playback, playback)) {
      setState(() => _playback = null);
    }
  }

  Future<Int16List> _read(PickedFile file) async {
    if (file.size > _maxFileBytes) {
      throw const SoundProblem(
        'This file is larger than 10 MB. Choose a smaller one.',
      );
    }
    final bytes = BytesBuilder(copy: false);
    await file.read(null).forEach(bytes.add);
    return _decode(bytes.takeBytes());
  }

  static Future<Int16List> _decode(Uint8List bytes) =>
      Isolate.run(() => readWav(bytes, maxSeconds: maxJoinSoundSeconds));

  Future<void> _pick() => _do('Getting the sound ready…', () async {
    final file = (await widget.picker.pick()).firstOrNull;
    if (file == null) return;
    final samples = await _read(file);
    if (!mounted) return;
    unawaited(_play(samples));
    final isWanted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Use this sound?'),
        content: const SizedBox(
          width: 360,
          child: Text(
            'Everyone in a voice channel hears it when you join, and so do you.',
            style: TextStyle(fontSize: 16),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => unawaited(_play(samples)),
            child: const Text('Play it again'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Use it'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    _stop();
    if (isWanted != true) return;
    setState(() => _busy = 'Sending the sound…');
    await widget.session.changeProfile(
      (api) => api.setJoinSound(joinSoundToBytes(samples)),
    );
  });

  Future<void> _playMine(String id) => _do('Loading the sound…', () async {
    final samples = joinSoundFromBytes(
      await widget.session.api.readJoinSound(id),
    );
    if (samples == null) {
      throw const SoundProblem('The server sent something that is no sound.');
    }
    if (mounted) unawaited(_play(samples));
  });

  Future<void> _remove() => _do('Removing the sound…', () {
    _stop();
    return widget.session.changeProfile((api) => api.removeJoinSound());
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final account = widget.session.account;
      final muted = TextStyle(fontSize: 14, color: context.palette.muted);
      final isBusy = _busy != null;
      final sound = account.joinSound;
      final off = [
        for (final server in widget.session.serversWithoutMyJoinSound)
          server.name,
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          const PageHeading('Your join sound'),
          Text(
            account.hasJoinSounds
                ? 'Everyone in a voice channel hears this when you join, and so '
                      'do you. Choose a WAV file of up to $maxJoinSoundSeconds '
                      'seconds.'
                : 'This server is too old for join sounds. Its owner can update '
                      'it.',
            style: muted,
          ),
          if (account.hasJoinSounds)
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                OutlinedButton(
                  onPressed: isBusy ? null : _pick,
                  child: Text(
                    sound == null ? 'Choose a sound' : 'Choose another sound',
                  ),
                ),
                if (sound != null) ...[
                  OutlinedButton(
                    onPressed: _playback != null
                        ? _stop
                        : isBusy
                        ? null
                        : () => _playMine(sound),
                    child: Text(_playback != null ? 'Stop' : 'Play'),
                  ),
                  OutlinedButton(
                    onPressed: isBusy ? null : _remove,
                    child: const Text('Remove the sound'),
                  ),
                ],
              ],
            ),
          if (_problem case final problem?) Problem(problem),
          if (_busy case final busy?)
            Semantics(liveRegion: true, child: Text(busy, style: muted)),
          if (off.isNotEmpty)
            Note(
              text:
                  'A moderator turned your join sound off on ${off.join(', ')}. '
                  'Nobody hears it there.',
            ),
        ],
      );
    },
  );
}
