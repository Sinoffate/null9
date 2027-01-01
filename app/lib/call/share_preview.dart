import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:livekit_client/livekit_client.dart';

import 'share_support.dart';

/// A small picture of what the share part captures, with four bytes for each pixel: red,
/// green, blue, and one that is always 255.
class PreviewPicture {
  const PreviewPicture(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Uint8List pixels;

  /// The largest that there is, as in the share part's `previews.rs`.
  static const mostWidth = 1920, mostHeight = 1080;
}

/// Shows the person what [screen] captures. It is silent, and nothing of it leaves the
/// device. Null if the desktop would ask once more what to share.
Widget? previewOfScreen(LocalVideoTrack screen, ShareSupport support) =>
    switch (screen.currentOptions) {
      ScreenShareCaptureOptions(deviceId: final sourceId?)
          when !support.desktopAsks =>
        CapturePreview(
          key: ValueKey(screen.mediaStreamTrack.id),
          sourceId: sourceId,
        ),
      _ => null,
    };

const _notThere = Center(child: Text("The preview didn't start"));

/// Captures a screen or window once more, only for the person who shares it. The track that
/// goes out is black while nobody watches, so it can't be shown.
class CapturePreview extends StatefulWidget {
  const CapturePreview({
    super.key,
    required this.sourceId,
    this.open = LocalVideoTrack.createScreenShareTrack,
  });

  final String sourceId;
  final Future<LocalVideoTrack> Function(ScreenShareCaptureOptions options)
  open;

  @override
  State<CapturePreview> createState() => _CapturePreviewState();
}

class _CapturePreviewState extends State<CapturePreview> {
  LocalVideoTrack? _track;
  var _hasFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final LocalVideoTrack track;
    try {
      track = await widget.open(
        ScreenShareCaptureOptions(sourceId: widget.sourceId, maxFrameRate: 30),
      );
    } catch (_) {
      if (mounted) setState(() => _hasFailed = true);
      return;
    }
    if (!mounted) return unawaited(track.stop());
    setState(() => _track = track);
  }

  @override
  void dispose() {
    unawaited(_track?.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_track) {
    final track? => VideoTrackRenderer(
      track,
      fit: VideoViewFit.contain,
      mirrorMode: VideoViewMirrorMode.off,
    ),
    null when _hasFailed => _notThere,
    null => const SizedBox.shrink(),
  };
}

/// Shows all of someone's share, whatever its shape. One from a phone is usually upright, and
/// turns with the phone.
Widget wholePicture(VideoTrack track) =>
    VideoTrackRenderer(track, fit: VideoViewFit.contain);

/// Shows the small pictures of the share part. It makes them only while someone listens.
class PartPreview extends StatefulWidget {
  const PartPreview({super.key, required this.pictures, required this.onSize});

  final Stream<PreviewPicture> pictures;

  /// Told how many pixels of the screen there are for them. Pictures of just that size are
  /// sharp, because nothing scales them again.
  final void Function(int width, int height) onSize;

  @override
  State<PartPreview> createState() => _PartPreviewState();
}

class _PartPreviewState extends State<PartPreview> {
  StreamSubscription<PreviewPicture>? _pictures;
  Size? _size;
  Timer? _resizing;
  ui.Image? _shown;
  var _isDrawing = false;

  void _fit(Size size) {
    if (size == _size || size.isEmpty || !size.isFinite) return;
    _size = size;
    void tell() => widget.onSize(size.width.round(), size.height.round());
    _resizing?.cancel();
    if (_pictures == null) {
      tell();
      _pictures = widget.pictures.listen(_draw);
    } else {
      // Not for each step while someone drags the edge of a window.
      _resizing = Timer(const Duration(milliseconds: 200), tell);
    }
  }

  void _draw(PreviewPicture picture) {
    // The next one comes soon.
    if (_isDrawing) return;
    _isDrawing = true;
    ui.decodeImageFromPixels(
      picture.pixels,
      picture.width,
      picture.height,
      ui.PixelFormat.rgba8888,
      (image) {
        _isDrawing = false;
        if (!mounted) return image.dispose();
        final before = _shown;
        setState(() => _shown = image);
        before?.dispose();
      },
    );
  }

  @override
  void dispose() {
    _resizing?.cancel();
    unawaited(_pictures?.cancel());
    _shown?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, space) {
      _fit(space.biggest * MediaQuery.devicePixelRatioOf(context));
      return switch (_shown) {
        final image? => SizedBox.expand(
          child: RawImage(
            image: image,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
          ),
        ),
        null => const SizedBox.expand(),
      };
    },
  );
}
