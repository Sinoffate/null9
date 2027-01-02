import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Shows a picture, and says how large it stands on the screen. One that is scrolled out of
/// sight is not on it.
class ShownPicture extends StatefulWidget {
  const ShownPicture({super.key, required this.onShown, required this.child});

  /// Told the size in pixels of the screen, or null when it can't be seen any more. The
  /// object stands for this place, because one picture can be in several.
  final void Function(Object place, Size? size) onShown;
  final Widget child;

  @override
  State<ShownPicture> createState() => _ShownPictureState();
}

class _ShownPictureState extends State<ShownPicture> {
  ScrollPosition? _scrolled;
  Size? _told;
  bool _isWaiting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scrolled = Scrollable.maybeOf(context)?.position;
    if (scrolled == _scrolled) return;
    _scrolled?.removeListener(_look);
    _scrolled = scrolled?..addListener(_look);
  }

  /// What stands above it may have come or gone.
  @override
  void didUpdateWidget(ShownPicture old) {
    super.didUpdateWidget(old);
    _look();
  }

  @override
  void dispose() {
    _scrolled?.removeListener(_look);
    // Not while widgets are being built, because others listen.
    final onShown = widget.onShown;
    if (_told != null) scheduleMicrotask(() => onShown(this, null));
    super.dispose();
  }

  /// Once the next layout is done.
  void _look() {
    if (_isWaiting) return;
    _isWaiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isWaiting = false;
      if (!mounted) return;
      final size = _sizeNow();
      if (size == _told) return;
      _told = size;
      widget.onShown(this, size);
    });
  }

  Size? _sizeNow() {
    final box = context.findRenderObject()! as RenderBox;
    if (!box.hasSize || box.size.isEmpty) return null;
    if (_scrolled != null) {
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport is RenderBox) {
        final seen = MatrixUtils.transformRect(
          box.getTransformTo(viewport),
          Offset.zero & box.size,
        );
        final room = Offset.zero & (viewport! as RenderBox).size;
        if (!seen.overlaps(room)) return null;
      }
    }
    return box.size * MediaQuery.devicePixelRatioOf(context);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, limits) {
      // Also runs when only the size changes.
      _look();
      return widget.child;
    },
  );
}
