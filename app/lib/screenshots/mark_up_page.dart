import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../files/image_check.dart';
import '../files/outgoing_file.dart';
import '../files/shared_picture.dart';
import '../theme/palette.dart';
import 'drawing.dart';
import 'mark_up.dart';

/// The longest side of a picture that is marked up. More would need too much memory on a phone.
const _maxSide = 4096;

/// Whether someone can draw on [file]. A moving picture would stop.
bool canMarkUp(OutgoingFile file) =>
    file.size <= maxImageBytes &&
    const [
      '.png',
      '.jpg',
      '.jpeg',
      '.webp',
    ].any(file.pickedName.toLowerCase().endsWith);

/// Lets the person draw on [file], which is not sent yet. Null if they changed nothing.
/// Throws [NotAPicture] if it can't be opened, or whatever reading it throws.
Future<OutgoingFile?> markUp(BuildContext context, OutgoingFile file) async {
  final bytes = BytesBuilder(copy: false);
  await file.open().forEach(bytes.add);
  final codec = await openPicture(bytes.takeBytes(), maxSide: _maxSide);
  final Drawing drawing;
  try {
    // Only the first picture of a moving one would be left.
    if (codec.frameCount > 1) throw const NotAPicture();
    final image = (await codec.getNextFrame()).image;
    try {
      drawing = Drawing(await pixelsOf(image));
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
  if (!context.mounted) {
    drawing.dispose();
    return null;
  }
  final marked = await Navigator.of(context, rootNavigator: true)
      .push<Uint8List>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => MarkUpPage(drawing: drawing),
        ),
      );
  if (marked == null) return null;
  final dot = file.name.lastIndexOf('.');
  final pickedDot = file.pickedName.lastIndexOf('.');
  return OutgoingFile(
    name: '${dot < 0 ? file.name : file.name.substring(0, dot)}.png',
    pickedName: '${file.pickedName.substring(0, pickedDot)}.png',
    size: marked.length,
    open: () => Stream.value(marked),
    // The new file holds nothing but its pixels.
    isCleaned: file.isCleaned,
  );
}

/// A whole page of the app to draw on a picture. Gives the new one as a PNG.
class MarkUpPage extends StatefulWidget {
  const MarkUpPage({super.key, required this.drawing});

  /// This page disposes of it.
  final Drawing drawing;

  @override
  State<MarkUpPage> createState() => _MarkUpPageState();
}

class _MarkUpPageState extends State<MarkUpPage> {
  bool _isBusy = false;

  @override
  void dispose() {
    widget.drawing.dispose();
    super.dispose();
  }

  Future<void> _cancel() async {
    if (!await mayDrop(context, widget.drawing) || !mounted) return;
    Navigator.pop(context);
  }

  Future<void> _done() async {
    if (widget.drawing.marks.isEmpty) return Navigator.pop(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    try {
      final picture = await widget.drawing.render();
      if (mounted) Navigator.pop(context, picture);
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('The picture could not be made.')),
      );
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cancel = OutlinedButton(
      onPressed: _isBusy ? null : () => unawaited(_cancel()),
      child: const Text('Cancel'),
    );
    final done = FilledButton(
      onPressed: _isBusy ? null : () => unawaited(_done()),
      child: Text(_isBusy ? 'One moment…' : 'Done'),
    );
    final isPhone = isNarrow(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isBusy) unawaited(_cancel());
      },
      child: Scaffold(
        backgroundColor: context.palette.main,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          'Mark up',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                    ),
                    if (!isPhone) ...[cancel, done],
                  ],
                ),
                Expanded(
                  child: AbsorbPointer(
                    absorbing: _isBusy,
                    child: MarkUp(drawing: widget.drawing),
                  ),
                ),
                if (isPhone)
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(child: cancel),
                      Expanded(child: done),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
