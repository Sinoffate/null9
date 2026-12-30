import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/file_list.dart' show sizeText;
import '../files/file_picker.dart';
import '../files/image_check.dart' show maxImageBytes;
import '../permissions/parts.dart';
import '../profiles/make_picture.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import 'emoji_picture.dart';

/// As the server has them. A letter is needed, or the time 10:30:15 would hold a name.
final _name = RegExp(r'^(?=.*[a-z])[a-z0-9_]{2,32}$');

/// The same limit as on the server.
const _most = 1000;

/// A name to begin with, from the name of a file. May be empty.
String nameFromFile(String file) {
  final words = file
      .replaceFirst(RegExp(r'\.[^.]*$'), '')
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  final name = words.substring(0, min(words.length, 32));
  return _name.hasMatch(name) ? name : '';
}

/// What is wrong with a name that someone typed for an emoji. Null if nothing is.
String? problemWithName(String name, Iterable<ServerEmoji> others) {
  if (!_name.hasMatch(name)) {
    return 'It has 2 to 32 letters from a to z, digits or _, with at least one '
        'letter.';
  }
  return others.any((other) => other.name == name)
      ? 'This server already has an emoji with that name.'
      : null;
}

/// The emoji of the server on screen, for people who may add and remove them.
class EmojiPage extends StatefulWidget {
  const EmojiPage({
    super.key,
    required this.session,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final FilePicker picker;

  @override
  State<EmojiPage> createState() => _EmojiPageState();
}

class _EmojiPageState extends State<EmojiPage> {
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;

  Future<void> _add() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      if (await _pickEmoji(widget.picker) case final picked? when mounted) {
        await showDialog<bool>(
          context: context,
          builder: (_) => _AddDialog(
            session: _session,
            picker: widget.picker,
            picked: picked,
          ),
        );
      }
    } on PictureProblem catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _rename(ServerEmoji emoji) => askName(
    context,
    _session,
    title: 'Rename :${emoji.name}:',
    label: 'Name',
    action: 'Rename',
    initial: emoji.name,
    onName: (typed) async {
      final name = typed.toLowerCase();
      final others = [
        for (final other
            in _session.emojiOf(_session.serverId)?.all ??
                const <ServerEmoji>[])
          if (other.id != emoji.id) other,
      ];
      if (problemWithName(name, others) case final problem?) {
        throw FormatException(problem);
      }
      await _session.changeEmoji(
        (api, serverId) => api.renameEmoji(serverId, emoji.id, name),
      );
    },
  );

  Future<void> _remove(ServerEmoji emoji) => askFirst(
    context,
    _session,
    title: 'Remove :${emoji.name}:?',
    text:
        'Its picture is erased for everyone at once. Old messages and reactions '
        'keep only its name.',
    action: 'Remove',
    onAction: () => _session.changeEmoji(
      (api, serverId) => api.removeEmoji(serverId, emoji.id),
    ),
  );

  Widget _row(ServerEmoji emoji) {
    final by = emoji.addedBy == _session.account.id
        ? 'you'
        : _session.nameOf(emoji.addedBy);
    final day = MaterialLocalizations.of(context)
        .formatMediumDate(emoji.addedAt);
    return Row(
      key: ValueKey(emoji.id),
      spacing: 16,
      children: [
        SizedBox(
          width: 40,
          child: ExcludeSemantics(
            child: Center(child: EmojiPicture(emoji, size: 34)),
          ),
        ),
        Expanded(
          child: PermissionRow(
            title: ':${emoji.name}:',
            detail: 'Added by $by, $day',
            keepsBeside: true,
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Rename ${emoji.name}',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => unawaited(_rename(emoji)),
                ),
                IconButton(
                  tooltip: 'Remove ${emoji.name}',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => unawaited(_remove(emoji)),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _session.emojiOf(_session.serverId);
    if (list == null) return const SizedBox.shrink();
    final EmojiList(:all, :usedBytes, :maxBytes) = list;
    // No picture is smaller than this.
    final isFull = all.length >= _most || maxBytes - usedBytes < 200;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (isFull)
              const Text(
                'There is no room for more emoji. Remove one first.',
                style: TextStyle(fontSize: 16),
              )
            else
              FilledButton.icon(
                onPressed: _isBusy ? null : () => unawaited(_add()),
                icon: const Icon(Icons.add),
                label: const Text('Add emoji'),
              ),
            Muted(
              '${all.length} emoji, ${sizeText(usedBytes)} of ${sizeText(maxBytes)}',
            ),
          ],
        ),
        if (_problem case final problem?) Problem(problem),
        if (all.isEmpty)
          const Muted(
            'There are none yet. A PNG, JPEG, GIF or WebP picture works.',
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final emoji in all) _row(emoji)],
        ),
      ],
    );
  }
}

typedef _Picked = ({Uint8List picture, String name});

/// Null if the person changed their mind. Throws a [PictureProblem].
Future<_Picked?> _pickEmoji(FilePicker picker) async {
  try {
    final file = (await picker.pick()).firstOrNull;
    if (file == null) return null;
    if (file.size > maxImageBytes) throw PictureProblem.tooLarge;
    final bytes = BytesBuilder(copy: false);
    await file.read(null).forEach(bytes.add);
    return (
      picture: await makeEmoji(bytes.takeBytes()),
      name: nameFromFile(file.name),
    );
  } on FileSystemException {
    throw const PictureProblem('That file could not be read.');
  }
}

/// Shows a new emoji as others will see it, and asks for its name.
class _AddDialog extends StatefulWidget {
  const _AddDialog({
    required this.session,
    required this.picker,
    required this.picked,
  });

  final Session session;
  final FilePicker picker;
  final _Picked picked;

  @override
  State<_AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends State<_AddDialog> {
  late Uint8List _picture = widget.picked.picture;
  late final _text = TextEditingController(text: widget.picked.name);
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _another() async {
    try {
      final picked = await _pickEmoji(widget.picker);
      if (picked == null || !mounted) return;
      setState(() {
        _picture = picked.picture;
        _problem = null;
        if (_text.text.isEmpty) _text.text = picked.name;
      });
    } on PictureProblem catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
  }

  Widget _image(double size) {
    final moves =
        ProfileScope.of(context)?.moves(context, isPointedAt: true) ?? false;
    return TickerMode(
      enabled: moves,
      child: Image.memory(
        _picture,
        width: size,
        height: size,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      ),
    );
  }

  /// A line of a message in [look].
  Widget _line(Look look) {
    final palette = Palette.of(look);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: palette.main,
        border: Border.all(color: palette.line),
        borderRadius: context.palette.corners,
      ),
      child: Text.rich(
        TextSpan(
          children: [
            const TextSpan(text: 'Ready '),
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _image(22),
            ),
            const TextSpan(text: ' to go'),
          ],
        ),
        style: TextStyle(fontSize: 16, height: 1.5, color: palette.text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final name = _text.text.trim().toLowerCase();
    final wrong = problemWithName(
      name,
      session.emojiOf(session.serverId)?.all ?? const [],
    );
    return ActionDialog(
      session: session,
      title: 'Add emoji',
      action: 'Add',
      onAction: wrong != null
          ? null
          : () => session.changeEmoji(
              (api, serverId) => api.addEmoji(serverId, name, _picture),
            ),
      children: [
        Wrap(
          spacing: 18,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _image(96),
            ExcludeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [_line(Look.standard), _line(Look.light)],
              ),
            ),
          ],
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            onPressed: () => unawaited(_another()),
            child: const Text('Another picture'),
          ),
        ),
        if (_problem case final problem?) Problem(problem),
        LabelledField(
          label: 'Name',
          controller: _text,
          autofocus: true,
          help: _text.text.isEmpty || wrong == null
              ? 'People type :$name: to use it.'
              : wrong,
          onChanged: (_) => setState(() {}),
        ),
        const Muted(
          'Null9 drew the picture again, without the notes that files can hold.',
        ),
      ],
    );
  }
}
