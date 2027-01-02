import 'package:material_ui/material_ui.dart';

import '../files/file_settings.dart';
import '../files/outgoing_file.dart';
import '../theme/palette.dart';
import 'outgoing_words.dart';
import 'words_scope.dart';

/// Who finds a picture in [channel] by its words.
String channelWordsNote(String channel) =>
    'With them, a search in $channel finds this picture.';

/// The same in a private chat.
const privateWordsNote =
    'With them, whoever is in this chat finds this picture when they search on '
    'their own device. They can\'t be taken out once the picture is sent.';

/// Has the words in a picture read once it is added to a message, and leads to them.
class AttachedWords extends StatefulWidget {
  const AttachedWords({
    super.key,
    required this.file,
    required this.isOpen,
    required this.onPressed,
  });

  final OutgoingFile file;

  /// Whether the words are on screen.
  final bool isOpen;
  final VoidCallback onPressed;

  @override
  State<AttachedWords> createState() => _AttachedWordsState();
}

class _AttachedWordsState extends State<AttachedWords> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final file = widget.file;
    final reader = WordsScope.of(context);
    if (reader != null && FileSettings.readsWords(context)) {
      file.words ??= OutgoingWords(reader, file);
    } else {
      file.words?.giveUp();
      file.words = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = widget.file.words;
    if (words == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: words,
      builder: (context, _) {
        if (words.isReading) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                SizedBox.square(
                  dimension: 16,
                  child: ExcludeSemantics(
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: context.palette.muted,
                    ),
                  ),
                ),
                Text(
                  'Reading',
                  semanticsLabel: 'Reading ${widget.file.pickedName}',
                  style: TextStyle(fontSize: 14, color: context.palette.muted),
                ),
              ],
            ),
          );
        }
        if (words.text.isEmpty) return const SizedBox.shrink();
        if (words.areOut) {
          return TextButton.icon(
            icon: const Icon(Icons.undo),
            label: Text(
              'Put the words back',
              semanticsLabel:
                  'Put the words back into ${widget.file.pickedName}',
            ),
            onPressed: () => words.areOut = false,
          );
        }
        return Semantics(
          liveRegion: true,
          expanded: widget.isOpen,
          child: TextButton.icon(
            icon: const Icon(Icons.document_scanner_outlined),
            label: Text(
              'Words, ${words.count}',
              semanticsLabel:
                  'Words in this picture, ${words.count}. '
                  '${widget.file.pickedName}',
            ),
            onPressed: widget.onPressed,
          ),
        );
      },
    );
  }
}

/// The words that go with a picture, and the way to take them out.
class AttachedWordsPanel extends StatelessWidget {
  const AttachedWordsPanel({
    super.key,
    required this.words,
    required this.note,
    required this.onTakenOut,
  });

  final OutgoingWords words;

  /// Who finds the picture with them.
  final String note;
  final VoidCallback onTakenOut;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 480),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.palette.panel,
      borderRadius: context.palette.corners,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Semantics(
          header: true,
          child: const Text(
            'Words in this picture',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        // Never as a link, because pictures can say anything.
        SelectableText(
          words.text,
          minLines: 1,
          maxLines: 5,
          style: const TextStyle(fontSize: 16),
        ),
        Text(
          '$note Your device read them.',
          style: TextStyle(fontSize: 14, color: context.palette.muted),
        ),
        OutlinedButton(
          onPressed: () {
            words.areOut = true;
            onTakenOut();
          },
          child: const Text('Take the words out'),
        ),
      ],
    ),
  );
}
