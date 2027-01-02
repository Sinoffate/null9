import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/part_in_screen.dart';
import '../call/screen_part.dart';
import '../call/share_preview.dart';
import '../ui/share_dialog.dart';
import 'part_page.dart';
import 'screen_part_words.dart';

/// Asks for the part of the screen that [choice] wants to share. Null if it is for all of it.
PickPart? pickPartOf(BuildContext context, ShareChoice choice) =>
    choice.isInPart
    ? (look) async {
        // The screen may have changed since the person chose.
        if (choice.part case final part? when part.of == look.size.value) {
          return part;
        }
        return context.mounted ? choosePart(context, look) : null;
      }
    : null;

/// Whether viewers see all of a screen or only a part, in the window for sharing.
class PartChoice extends StatefulWidget {
  const PartChoice({
    super.key,
    required this.calls,
    required this.source,
    required this.whyNot,
    required this.isInPart,
    required this.part,
    required this.onChanged,
  });

  final CallService calls;
  final ShareSource source;

  /// Why only all of it can be shared. Null if a part can.
  final String? whyNot;
  final bool isInPart;
  final ScreenPart? part;
  final void Function(bool isInPart, ScreenPart? part) onChanged;

  @override
  State<PartChoice> createState() => _PartChoiceState();
}

class _PartChoiceState extends State<PartChoice> {
  /// The screen when the person chose the part.
  ui.Image? _picture;
  var _isLooking = false;
  String? _problem;

  @override
  void dispose() {
    _picture?.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    // The desktop asks for the screen first.
    if (widget.calls.shareSupport.desktopOffers) {
      return widget.onChanged(true, null);
    }
    if (_isLooking) return;
    setState(() {
      _isLooking = true;
      _problem = null;
    });
    final source = widget.source;
    ScreenPart? part;
    PreviewPicture? newest;
    final hasShown = await widget.calls.lookAt(source, (look) async {
      if (!mounted) return;
      final pictures = look.pictures.listen((picture) => newest = picture);
      part = await choosePart(context, look, start: widget.part);
      unawaited(pictures.cancel());
    });
    if (!mounted) return;
    setState(() {
      _isLooking = false;
      if (!hasShown) {
        _problem =
            'Null9 could not show your screen. You can still share all of it.';
      }
    });
    if (part == null || source != widget.source) return;
    if (newest case final picture?) _keep(picture);
    widget.onChanged(true, part);
  }

  void _keep(PreviewPicture picture) => ui.decodeImageFromPixels(
    picture.pixels,
    picture.width,
    picture.height,
    ui.PixelFormat.rgba8888,
    (image) {
      if (!mounted) return image.dispose();
      final before = _picture;
      setState(() => _picture = image);
      before?.dispose();
    },
  );

  @override
  Widget build(BuildContext context) {
    final part = widget.part;
    final whyNot = widget.whyNot;
    final isAsked = widget.calls.shareSupport.desktopOffers;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Viewers see'),
              ChoiceChip(
                label: const Text('All of it'),
                selected: !widget.isInPart,
                onSelected: (_) => widget.onChanged(false, null),
              ),
              ChoiceChip(
                label: const Text('A part of it'),
                selected: widget.isInPart,
                onSelected: whyNot != null || _isLooking
                    ? null
                    : (_) => unawaited(_choose()),
              ),
              if (part != null) ...[
                Text(sizeInDots(part)),
                TextButton(
                  onPressed: _isLooking ? null : () => unawaited(_choose()),
                  child: const Text('Change the frame'),
                ),
              ],
            ],
          ),
          if (_isLooking) const Text('Looking at your screen…'),
          if (whyNot ?? _problem case final words?) Text(words),
          if (widget.isInPart && isAsked)
            const Text(
              'You draw a frame around that part once your desktop has asked for '
              'the screen. Nobody sees anything before that.',
            ),
          if (widget.isInPart)
            const Text(
              'What opens inside the frame is seen too, such as a notification.',
            ),
          if ((part, _picture) case (final part?, final picture?))
            ExcludeSemantics(
              child: SizedBox(
                height: 110,
                child: AspectRatio(
                  aspectRatio: part.of.width / part.of.height,
                  child: CustomPaint(
                    foregroundPainter: FramePainter(part),
                    child: RawImage(image: picture, fit: BoxFit.fill),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
