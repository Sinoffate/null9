import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../call/share_support.dart';
import '../theme/palette.dart';

/// What zooming in does, and why it can't where it doesn't work.
class ZoomSettings extends StatefulWidget {
  const ZoomSettings({super.key, required this.calls});

  final CallService calls;

  @override
  State<ZoomSettings> createState() => _ZoomSettingsState();
}

class _ZoomSettingsState extends State<ZoomSettings> {
  late final _works = widget.calls.canZoom();

  /// Null while it works, or nobody knows yet.
  static String? _problem(ShareSupport support, bool? works) => switch (works) {
    null => null,
    true when support.desktopOffers => null,
    true => 'It does nothing while the processor encodes your share.',
    false when support.desktopOffers =>
      'It does not work on this desktop, which does not tell Null9 where your '
          'mouse is. GNOME and KDE do.',
    false when support.encodesOnCard =>
      'It does not work on this computer, because it has no graphics card that '
          'can encode a share.',
    false =>
      'It does not work here. It needs GNOME or KDE under Wayland, or Windows '
          'with a graphics card that can encode a share.',
  };

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _works,
    builder: (context, works) {
      final muted = TextStyle(fontSize: 14, color: context.palette.muted);
      final problem = _problem(widget.calls.shareSupport, works.data);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Semantics(
            header: true,
            child: Text('Zoom', style: context.palette.heading(18)),
          ),
          Text(
            'While you share, press "Zoom in", or hold the key that you chose '
            'for it under "Hotkeys". Everyone who watches then sees the part '
            'around your mouse twice as large. Your own screen stays as it is. '
            'A stream from OBS has no zoom.',
            style: muted,
          ),
          if (problem != null)
            Semantics(
              liveRegion: true,
              child: Text(
                problem,
                style: TextStyle(fontSize: 14, color: context.palette.text),
              ),
            ),
        ],
      );
    },
  );
}
