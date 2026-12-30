import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps a picture of [child] while nothing in it changes, so that what moves elsewhere does
/// not draw all of its shapes and letters again. As soon as something in it changes, it is
/// drawn as usual, until it has been still for a while again.
///
/// Whatever draws in a layer of its own, such as a list, is always drawn as usual.
class Still extends SingleChildRenderObjectWidget {
  const Still({super.key, required super.child});

  @override
  RenderStill createRenderObject(BuildContext context) =>
      RenderStill(MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderStill renderObject) =>
      renderObject.pixelRatio = MediaQuery.devicePixelRatioOf(context);
}

class RenderStill extends RenderProxyBox {
  RenderStill(this._pixelRatio);

  static const patience = Duration(milliseconds: 300);

  double _pixelRatio;
  set pixelRatio(double value) {
    if (value == _pixelRatio) return;
    _pixelRatio = value;
    markNeedsPaint();
  }

  ui.Image? _picture;

  /// Where the picture begins. On a whole dot of the screen, or its letters get blurred.
  Offset _start = Offset.zero;
  Timer? _waiting;

  /// Whether the next frame only swaps the shapes for the picture of them.
  bool _isSwap = false;

  @visibleForTesting
  bool get isPicture => _picture != null;

  @override
  bool get isRepaintBoundary => true;

  /// Also comes from everything in [child] that changed.
  @override
  void markNeedsPaint() {
    _isSwap = false;
    super.markNeedsPaint();
  }

  static bool _isFlat(ContainerLayer layer) {
    for (
      var child = layer.firstChild;
      child != null;
      child = child.nextSibling
    ) {
      if (child is OffsetLayer && child is! OpacityLayer) return false;
      if (child is ContainerLayer) {
        if (!_isFlat(child)) return false;
      } else if (child is! PictureLayer) {
        return false;
      }
    }
    return true;
  }

  void _keep() {
    _waiting = null;
    final shapes = layer as OffsetLayer?;
    if (!attached || shapes == null || size.isEmpty || !_isFlat(shapes)) {
      return;
    }
    final place = localToGlobal(Offset.zero) * _pixelRatio;
    _start =
        Offset(
          place.dx.floorToDouble() - place.dx,
          place.dy.floorToDouble() - place.dy,
        ) /
        _pixelRatio;
    try {
      _picture = shapes.toImageSync(
        _start & (size + const Offset(1, 1)),
        pixelRatio: _pixelRatio,
      );
    } on Exception {
      // Too large for this device, which then goes on drawing the shapes.
      return;
    }
    markNeedsPaint();
    _isSwap = true;
  }

  void _drop() {
    _waiting?.cancel();
    _waiting = null;
    _picture?.dispose();
    _picture = null;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_picture case final picture? when _isSwap) {
      _isSwap = false;
      context.canvas.drawImageRect(
        picture,
        Rect.fromLTWH(0, 0, picture.width * 1.0, picture.height * 1.0),
        (offset + _start) &
            Size(picture.width / _pixelRatio, picture.height / _pixelRatio),
        Paint()..filterQuality = FilterQuality.low,
      );
      return;
    }
    _drop();
    super.paint(context, offset);
    _waiting = Timer(patience, _keep);
  }

  @override
  void detach() {
    _drop();
    super.detach();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    markNeedsPaint();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }
}
