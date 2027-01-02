import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../big_screen/pick.dart';
import '../call/call_service.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'recordings.dart';

const recordingIcon = Icons.radio_button_checked;

/// `Ana`, `Ana and Ben`, or `Ana, Ben and Cleo`.
String namesInWords(List<String> names) => names.length < 2
    ? names.join()
    : '${names.take(names.length - 1).join(', ')} and ${names.last}';

String _are(List<String> names) => names.length == 1 ? 'is' : 'are';

String recordingWords(List<String> names) =>
    '${namesInWords(names)} ${_are(names)} recording this call';

String _lengthInWords(Duration length) {
  final seconds = length.inSeconds % 60;
  final minutes = length.inMinutes % 60;
  String two(int number) => '$number'.padLeft(2, '0');
  return switch (length.inHours) {
    0 when minutes == 0 => '$seconds s',
    0 => '$minutes min ${two(seconds)} s',
    final hours => '$hours h ${two(minutes)} min',
  };
}

/// Beside whoever records, and on the channel.
class RecordingMark extends StatelessWidget {
  const RecordingMark({
    super.key,
    required this.colour,
    this.fontSize = 13,
    this.names = const [],
  });

  final Color colour;

  /// Who records, for a place that says it in full. Else it is one word.
  final List<String> names;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      Icon(recordingIcon, size: fontSize + 2, color: colour),
      Flexible(
        child: Text(
          names.isEmpty ? 'Recording' : recordingWords(names),
          maxLines: names.isEmpty ? 1 : 5,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: fontSize, color: colour),
        ),
      ),
    ],
  );
}

/// Says in the call panel who records. It has no way to close it.
class RecordingPanel extends StatelessWidget {
  const RecordingPanel({super.key, required this.recordings});

  final Recordings recordings;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: recordings,
    builder: (context, _) {
      final own = recordings.own;
      final names = recordings.names;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (own != null) _OwnRecording(recordings: recordings, own: own),
          if (names.isNotEmpty)
            _Box(
              child: Text(
                recordingWords(names),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
        ],
      );
    },
  );
}

class _Box extends StatelessWidget {
  const _Box({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.leave,
        borderRadius: palette.corners,
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(fontSize: 15, color: palette.onLeave),
        child: Row(
          spacing: 10,
          children: [
            Icon(recordingIcon, size: 20, color: palette.onLeave),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

class _OwnRecording extends StatefulWidget {
  const _OwnRecording({required this.recordings, required this.own});

  final Recordings recordings;
  final OwnRecording own;

  @override
  State<_OwnRecording> createState() => _OwnRecordingState();
}

class _OwnRecordingState extends State<_OwnRecording> {
  late final Timer _clock;
  bool _isStopping = false;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  Future<void> _stop() async {
    setState(() => _isStopping = true);
    await widget.recordings.stop();
    if (mounted) setState(() => _isStopping = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hasBegun = widget.own.hasBegun;
    return _Box(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'You are recording',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              Text(
                hasBegun
                    ? _lengthInWords(widget.recordings.length)
                    : 'Telling the others first',
              ),
            ],
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: palette.onLeave,
              foregroundColor: palette.leave,
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            onPressed: _isStopping ? null : _stop,
            icon: const Icon(Icons.stop_outlined, size: 18),
            label: const Text('Stop', semanticsLabel: 'Stop recording'),
          ),
        ],
      ),
    );
  }
}

/// The messages about recording at the top of the screen.
class RecordingNotes extends StatelessWidget {
  const RecordingNotes({
    super.key,
    required this.recordings,
    required this.calls,
    required this.onMute,
    required this.onLeave,
  });

  final Recordings recordings;
  final CallService calls;

  /// Mutes or unmutes. Null while this person can't.
  final Future<void> Function()? Function() onMute;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([recordings, calls.state]),
    builder: (context, _) => Column(
      children: [
        for (final note in [_news(context), _missing(), _finished()].nonNulls)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
            child: note,
          ),
      ],
    ),
  );

  Widget? _news(BuildContext context) {
    final names = recordings.news;
    if (names.isEmpty) return null;
    final who = namesInWords(names);
    final copy = names.length == 1 ? "${names.single}'s copy has" : 'They get';
    final isMuted = calls.state.value.isMuted;
    final mute = onMute();
    return Note(
      icon: recordingIcon,
      isBelow: MediaQuery.sizeOf(context).width < 760,
      title: isMuted
          ? '$who ${_are(names)} recording this call.'
          : '$who started recording this call.',
      text: isMuted
          ? 'Nobody can hear you now. Once you unmute, $copy what you say.'
          : '$copy everything you say from now on. If you don\'t agree, say so, '
                'mute yourself or leave.',
      action: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (mute != null)
            OutlinedButton(
              onPressed: () => unawaited(mute()),
              child: Text(isMuted ? 'Unmute' : 'Mute'),
            ),
          OutlinedButton(onPressed: onLeave, child: const Text('Leave')),
          CloseButtonOf(onPressed: recordings.dismissNews),
        ],
      ),
    );
  }

  Widget? _missing() {
    final names = recordings.missing;
    if (names.isEmpty) return null;
    final who = namesInWords(names);
    return Note(
      title: '$who ${_are(names)} not recorded yet.',
      text: names.length == 1
          ? "$who's app has not confirmed that it shows the sign. $who is added "
                'by itself once it does.'
          : 'Their apps have not confirmed that they show the sign. They are '
                'added by themselves once they do.',
      action: Careful(
        child: OutlinedButton(
          onPressed: recordings.dismissMissing,
          child: const Text('OK'),
        ),
      ),
    );
  }

  Widget? _finished() {
    final end = recordings.finished;
    if (end == null) return null;
    final path = end.path;
    return Note(
      icon: end.problem == null ? Icons.check : Icons.warning_amber_rounded,
      title: end.problem == null
          ? 'Your recording is saved.'
          : 'Your recording stopped.',
      text: [
        ?end.problem,
        if (path != null)
          '"${p.basename(path)}" is in ${folderInWords(recordings, p.dirname(path))}. '
              'It is not encrypted.',
        if (end.problem != null) 'It does not start again by itself.',
      ].join(' '),
      action: Careful(
        child: OutlinedButton(
          onPressed: recordings.dismissFinished,
          child: const Text('OK'),
        ),
      ),
    );
  }
}

/// The usual folder has a name that people know. The path of another one says more.
String folderInWords(Recordings recordings, String folder) =>
    folder == recordings.files.usualFolder
    ? '${p.basename(p.dirname(folder))}, ${p.basename(folder)}'
    : folder;
