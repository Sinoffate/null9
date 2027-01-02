import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../screen_part/frame_controls.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'card_design.dart';

/// Puts the pause card up and takes it away, and zooms in for viewers, in the panel of what
/// this person shares or streams. Nothing where there can be no card.
class CardControls extends StatefulWidget {
  const CardControls({
    super.key,
    required this.session,
    required this.settings,
  });

  final Session session;
  final Settings settings;

  @override
  State<CardControls> createState() => _CardControlsState();
}

class _CardControlsState extends State<CardControls> {
  Settings get _settings => widget.settings;
  Session get _session => widget.session;
  CallService get _calls => _session.calls;
  CardDesign? _design;

  late final _changes = Listenable.merge([
    _session.callState,
    _calls.streaming.state,
    _settings,
    _session.shareFrame,
  ]);

  @override
  void initState() {
    super.initState();
    _changes.addListener(_getReady);
    _getReady();
  }

  @override
  void dispose() {
    _changes.removeListener(_getReady);
    _session.pauseCard.forget();
    super.dispose();
  }

  /// Draws the card before anyone asks for it, so that its words come at once.
  void _getReady() {
    final card = _session.pauseCard;
    if (!_settings.triesLater || !card.canCover) return;
    final design = CardDesign.of(_settings);
    if (design == _design) return;
    _design = design;
    unawaited(card.getReady(_settings));
  }

  static ButtonStyle _style(Palette palette, {Color? background}) =>
      OutlinedButton.styleFrom(
        foregroundColor: palette.listText,
        backgroundColor: background,
        side: BorderSide(color: palette.listMuted),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(48, 44),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _changes,
    builder: (context, _) {
      final frame = FrameControls.of(_session);
      final card = _session.pauseCard;
      // Someone may turn the setting off meanwhile, and still has to get rid of the card.
      final hasCard = card.canCover && (_settings.triesLater || frame != null);
      if (!hasCard) return frame ?? const SizedBox.shrink();
      if (frame != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            frame,
            // The question comes first.
            if (!card.mustStay()) _card(context.palette),
          ],
        );
      }
      return _card(context.palette);
    },
  );

  Widget _card(Palette palette) {
    final card = _session.pauseCard;
    if (!card.covering.isOn) {
      final zoom = _session.shareZoom;
      final isZoomed = zoom.now.isOn;
      final cover = OutlinedButton.icon(
        style: _style(palette),
        onPressed: () => unawaited(card.cover(_settings)),
        icon: const Icon(Icons.visibility_off_outlined, size: 18),
        label: const Text(
          'Cover',
          semanticsLabel: 'Cover what you share with the pause card',
        ),
      );
      if (!zoom.now.isPossible) return cover;
      return Row(
        spacing: 8,
        children: [
          Expanded(child: cover),
          Expanded(
            child: OutlinedButton.icon(
              style: _style(
                palette,
                background: isZoomed ? palette.selection : null,
              ),
              onPressed: () => zoom.turn(isOn: !isZoomed),
              icon: Icon(isZoomed ? Icons.zoom_out : Icons.zoom_in, size: 18),
              label: Text(
                isZoomed ? 'Zoom out' : 'Zoom in',
                semanticsLabel: isZoomed
                    ? 'Show viewers everything again'
                    : 'Show viewers the part around your mouse twice as large',
              ),
            ),
          ),
        ],
      );
    }
    final words = switch (card.covering) {
      Covering.shown =>
        'Viewers see the pause card. Your microphone stays as it is.',
      Covering.stopped =>
        'Viewers see "Paused" and no picture. Your microphone stays as it '
            'is.',
      _ => 'Covering your screen',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Semantics(
          container: true,
          liveRegion: true,
          child: Text(
            words,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: palette.listText,
            ),
          ),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: palette.selection,
            foregroundColor: palette.listText,
            minimumSize: const Size(48, 44),
          ),
          onPressed: card.uncover,
          icon: const Icon(Icons.visibility_outlined, size: 18),
          label: const Text('Show my screen again'),
        ),
      ],
    );
  }
}
