import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart' show ApiException;
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';

/// What the pictures of a sent message need to show their words.
typedef SentWords = ({
  /// Gets the words in a file.
  Future<String> Function(String fileId) read,

  /// Takes them out. Null where this person can't.
  Future<void> Function(String fileId)? remove,

  /// Whether this person sent the message.
  bool isOwn,

  /// The files in which a search found what it looked for.
  Set<String> found,
});

/// Shows the words in a picture that was sent by [author].
Future<void> showSentWords(
  BuildContext context, {
  required SentWords words,
  required String fileId,
  required String? author,
}) {
  final sheet = CallPlaces.maybeOf(context)?.sheet;
  if (sheet != null && sheet.hasPlace) {
    return sheet.show(
      SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: SentWordsView(
            words: words,
            fileId: fileId,
            author: author,
            onClose: sheet.close,
          ),
        ),
      ),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: SentWordsView(
            words: words,
            fileId: fileId,
            author: author,
            onClose: () => Navigator.pop(context),
          ),
        ),
      ),
    ),
  );
}

class SentWordsView extends StatefulWidget {
  const SentWordsView({
    super.key,
    required this.words,
    required this.fileId,
    required this.author,
    required this.onClose,
  });

  final SentWords words;
  final String fileId;
  final String? author;
  final VoidCallback onClose;

  @override
  State<SentWordsView> createState() => _SentWordsViewState();
}

class _SentWordsViewState extends State<SentWordsView> {
  String? _text;
  String? _problem;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() => _ask(() async {
    final text = await widget.words.read(widget.fileId);
    if (mounted) setState(() => _text = text);
  });

  Future<void> _remove(Future<void> Function(String fileId) remove) =>
      _ask(() async {
        await remove(widget.fileId);
        if (mounted) widget.onClose();
      });

  Future<void> _ask(Future<void> Function() what) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await what();
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    final device = widget.words.isOwn
        ? 'your device'
        : '${widget.author ?? 'the sender'}\'s device';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Semantics(
          header: true,
          child: Text('Words in this picture', style: windowTitle(context)),
        ),
        if (text != null) ...[
          // Never as a link, because whoever sent them can have made them up.
          SelectableText(text, style: const TextStyle(fontSize: 16)),
          Text(
            'Null9 on $device read them. They can be wrong, so look at the '
            'picture.',
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          ),
        ] else if (_isBusy)
          const Text('Loading…'),
        if (_problem case final problem?) Problem(problem),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (text == null && _problem != null)
              OutlinedButton(onPressed: _load, child: const Text('Try again')),
            if ((text, widget.words.remove) case (_?, final remove?))
              OutlinedButton(
                onPressed: _isBusy ? null : () => _remove(remove),
                child: const Text('Take the words out'),
              ),
            FilledButton(
              autofocus: true,
              onPressed: widget.onClose,
              child: const Text('Close'),
            ),
          ],
        ),
      ],
    );
  }
}
