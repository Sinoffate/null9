import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart' show sizeText;
import '../files/file_picker.dart';
import '../files/file_settings.dart';
import '../files/image_check.dart';
import '../files/photo_details.dart';
import '../files/picture_motion.dart';
import '../permissions/parts.dart';
import '../profiles/make_picture.dart' show PictureProblem;
import '../screens/parts.dart';
import '../state/session.dart';
import 'gif_picture.dart';

/// The same limits as on the server.
const _most = 1000;
const _longestName = 60;
const _maxPixels = 2100000;

/// How many the page shows at first, and adds each time. Each one loads its whole file.
const _atOnce = 30;

/// A name to begin with, from the name of a file.
String gifNameFromFile(String file) {
  final words = file
      .replaceFirst(RegExp(r'\.[^.]*$'), '')
      .replaceAll(RegExp(r'[\s_/\\-]+'), ' ')
      .trim();
  return String.fromCharCodes(words.runes.take(_longestName)).trim();
}

/// What is wrong with a name that someone typed. Null if nothing is.
String? problemWithGifName(String name) => switch (name) {
  '' => 'Give it a name, so that people can find it.',
  _ when name.runes.length > _longestName =>
    'It can have up to $_longestName characters.',
  _ when name.contains(RegExp(r'[/\\]')) => 'It can’t have a / or \\ in it.',
  _ => null,
};

/// Takes everything but the picture out of a GIF. Throws a [PictureProblem] if the server would
/// not take it.
Uint8List cleanGif(Uint8List file) {
  final facts = readImageFacts(file);
  if (facts == null || facts.format != ImageFormat.gif) {
    throw const PictureProblem('That is not a GIF. Pick a file that is one.');
  }
  if (facts.width * facts.height > _maxPixels) {
    throw const PictureProblem(
      'That GIF has too many pixels. It can be as large as 1920 by 1080.',
    );
  }
  final clean = removePhotoDetails(file);
  if (clean == null) throw const PictureProblem('That GIF is damaged.');
  if (clean.length > maxGifBytes) throw _tooLarge;
  return clean;
}

final _tooLarge = PictureProblem(
  'That GIF is too large. It can have up to ${sizeText(maxGifBytes)}.',
);

/// The GIFs of the server on screen, for people who may add and remove them.
class GifsPage extends StatefulWidget {
  const GifsPage({
    super.key,
    required this.session,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final FilePicker picker;

  @override
  State<GifsPage> createState() => _GifsPageState();
}

class _GifsPageState extends State<GifsPage> {
  late final String _serverId = widget.session.serverId!;
  bool _isLoading = true;
  bool _isBusy = false;
  int _shown = _atOnce;
  GifList? _list;
  String? _problem;

  Session get _session => widget.session;
  Null9Api get _api => _session.api;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final list = await _api.serverGifs(_serverId);
      if (!mounted) return;
      setState(() {
        _list = list;
        _problem = null;
      });
    } on ApiException catch (error) {
      if (mounted) setState(() => _problem = error.message);
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _add() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    String? problem;
    try {
      final file = (await widget.picker.pick()).firstOrNull;
      if (file != null) {
        // Notes that come out can make it fit.
        if (file.size > 2 * maxGifBytes) throw _tooLarge;
        final bytes = BytesBuilder(copy: false);
        await file.read(null).forEach(bytes.add);
        final gif = cleanGif(bytes.takeBytes());
        if (mounted) await _name(gif, gifNameFromFile(file.name));
      }
    } on PictureProblem catch (error) {
      problem = error.message;
    } on FileSystemException {
      problem = 'That file could not be read.';
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem ?? _problem;
    });
  }

  Future<void> _name(Uint8List gif, String name) => showDialog<bool>(
    context: context,
    builder: (_) => _AddDialog(
      session: _session,
      gif: gif,
      name: name,
      onAdd: (name) async {
        await _api.addGif(_serverId, name, gif);
        await _load();
      },
    ),
  );

  Future<void> _rename(ServerGif gif) => askName(
    context,
    _session,
    title: 'Rename ${gif.name}',
    label: 'Name',
    action: 'Rename',
    initial: gif.name,
    onName: (name) async {
      if (problemWithGifName(name) case final problem?) {
        throw FormatException(problem);
      }
      await _api.renameGif(_serverId, gif.id, name);
      await _load();
    },
  );

  Future<void> _remove(ServerGif gif) => askFirst(
    context,
    _session,
    title: 'Remove ${gif.name}?',
    text:
        'It is erased for everyone at once, also from the messages that people sent '
        'it in.',
    action: 'Remove',
    onAction: () async {
      await _api.removeGif(_serverId, gif.id);
      await _load();
    },
  );

  Widget _row(ServerGif gif) {
    final by = gif.addedBy == _session.account.id
        ? 'you'
        : _session.nameOf(gif.addedBy);
    final day = MaterialLocalizations.of(context).formatMediumDate(gif.addedAt);
    return Row(
      key: ValueKey(gif.id),
      spacing: 16,
      children: [
        SizedBox(
          width: 72,
          height: 54,
          child: FileSettings.loadsPictures(context)
              ? Image(
                  image: GifPicture(
                    _api,
                    gif.id,
                    maxSide: (72 * MediaQuery.devicePixelRatioOf(context))
                        .round(),
                  ),
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined),
                )
              : const Icon(Icons.gif_box_outlined),
        ),
        Expanded(
          child: PermissionRow(
            title: gif.name,
            detail: 'Added by $by, $day. ${sizeText(gif.size)}',
            keepsBeside: true,
            control: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Rename ${gif.name}',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => unawaited(_rename(gif)),
                ),
                IconButton(
                  tooltip: 'Remove ${gif.name}',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => unawaited(_remove(gif)),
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
    if (_isLoading) return const Muted('Loading…');
    final list = _list;
    if (list == null) {
      return _problem == null
          ? const Text(
              'This server can’t keep GIFs yet. Whoever runs it has to update it.',
              style: TextStyle(fontSize: 16),
            )
          : Problem(_problem!);
    }
    final GifList(:all, :usedBytes, :maxBytes) = list;
    final isFull = all.length >= _most || usedBytes >= maxBytes;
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
                'There is no room for more GIFs. Remove one first.',
                style: TextStyle(fontSize: 16),
              )
            else
              FilledButton.icon(
                onPressed: _isBusy ? null : () => unawaited(_add()),
                icon: const Icon(Icons.add),
                label: const Text('Add a GIF'),
              ),
            Muted(
              '${all.length} ${all.length == 1 ? 'GIF' : 'GIFs'}, '
              '${sizeText(usedBytes)} of ${sizeText(maxBytes)}',
            ),
          ],
        ),
        if (_problem case final problem?) Problem(problem),
        if (all.isEmpty)
          Muted(
            'There are none yet. Each can have up to ${sizeText(maxGifBytes)}.',
          ),
        PictureMotionControl(
          builder: (_, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (final gif in all.take(_shown)) _row(gif)],
          ),
        ),
        if (all.length > _shown)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() => _shown += _atOnce),
              child: Text('Show more (${all.length - _shown} left)'),
            ),
          ),
      ],
    );
  }
}

/// Shows a new GIF, and asks for its name.
class _AddDialog extends StatefulWidget {
  const _AddDialog({
    required this.session,
    required this.gif,
    required this.name,
    required this.onAdd,
  });

  final Session session;
  final Uint8List gif;
  final String name;
  final Future<void> Function(String name) onAdd;

  @override
  State<_AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends State<_AddDialog> {
  late final _text = TextEditingController(text: widget.name);
  bool _isShown = true;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _text.text.trim();
    final wrong = problemWithGifName(name);
    return ActionDialog(
      session: widget.session,
      title: 'Add a GIF',
      action: 'Add',
      onAction: wrong != null || !_isShown ? null : () => widget.onAdd(name),
      children: [
        PictureMotionControl(
          builder: (_, _) => ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: min(240, MediaQuery.sizeOf(context).height / 3),
            ),
            child: Image.memory(
              widget.gif,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _isShown) setState(() => _isShown = false);
                });
                return const Problem('That GIF is damaged. Pick another one.');
              },
            ),
          ),
        ),
        LabelledField(
          label: 'Name',
          controller: _text,
          autofocus: true,
          help: wrong ?? 'People can search for it.',
          onChanged: (_) => setState(() {}),
        ),
        const Muted(
          'Everyone on this server can send it. Null9 took out the notes that files can '
          'hold.',
        ),
      ],
    );
  }
}
