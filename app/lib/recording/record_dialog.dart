import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'recording_parts.dart';
import 'recordings.dart';

/// Asks before the call in [channelName] is recorded. Answers whether to go on.
Future<bool> askToRecord(
  BuildContext context,
  Recordings recordings,
  String channelName,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) =>
          _RecordDialog(recordings: recordings, channelName: channelName),
    ) ??
    false;

/// Speech takes about this much for each hour.
const _bytesAnHour = 60 * 1000 * 1000;

/// How long a recording fits in [bytes], in words.
String roomInWords(int bytes) {
  final hours = bytes ~/ _bytesAnHour;
  return switch (hours) {
    0 => 'Room for less than an hour',
    1 => 'Room for an hour',
    < 48 => 'Room for $hours hours',
    < 24 * 60 => 'Room for ${hours ~/ 24} days',
    _ => 'Room for months',
  };
}

class _RecordDialog extends StatelessWidget {
  const _RecordDialog({required this.recordings, required this.channelName});

  final Recordings recordings;
  final String channelName;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const style = TextStyle(fontSize: 16, height: 1.5);
    const bold = TextStyle(fontWeight: FontWeight.bold);
    return AlertDialog(
      title: const Text('Record this call?'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: DefaultTextStyle.merge(
          style: style,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Text(
                'Everyone in $channelName sees a sign that you are recording and '
                'hears a sound first. People who join later see it before '
                'anyone can hear them.',
              ),
              const Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: 'Ask everyone if they agree.', style: bold),
                    TextSpan(text: ' In many places the law requires it.'),
                  ],
                ),
              ),
              ListenableBuilder(
                listenable: recordings,
                builder: (context, _) => _place(palette),
              ),
              const Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: 'The file is not encrypted.', style: bold),
                    TextSpan(text: ' Anyone who can open it can listen to it.'),
                  ],
                ),
              ),
              Text(
                'Records the voices you can hear, and yours. Whispers and shared '
                'screens are never in it. Someone who does not see the sign yet '
                'is left out until they do. A changed app could record without '
                'this sign, and a dishonest server could hide it.',
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ListenableBuilder(
          listenable: recordings,
          builder: (context, _) => FilledButton(
            onPressed: recordings.folder == null
                ? null
                : () => Navigator.pop(context, true),
            child: const Text('Start recording'),
          ),
        ),
      ],
    );
  }

  Widget _place(Palette palette) {
    final folder = recordings.folder;
    final free = folder == null ? null : recordings.files.freeSpace(folder);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.main,
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 12,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (folder == null)
                const Text('Choose a folder on this computer for it.')
              else
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Saved on this computer only, in '),
                      TextSpan(
                        text: folderInWords(recordings, folder),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              Text(
                [
                  'About 60 MB for each hour',
                  if (free != null) roomInWords(free),
                ].join('. '),
                style: TextStyle(fontSize: 14, color: palette.muted),
              ),
            ],
          ),
          OutlinedButton(
            onPressed: recordings.changeFolder,
            child: Text(folder == null ? 'Choose folder' : 'Change folder'),
          ),
        ],
      ),
    );
  }
}
