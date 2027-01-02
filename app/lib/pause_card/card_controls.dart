import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/palette.dart';
import 'card_design.dart';

/// Puts the pause card up and takes it away, in the panel of what this person shares or
/// streams. Nothing where there can be no card.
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _changes,
    builder: (context, _) {
      final card = _session.pauseCard;
      if (!_settings.triesLater || !card.canCover) {
        return const SizedBox.shrink();
      }
      final palette = context.palette;
      if (!card.covering.isOn) {
        return OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: palette.listText,
            side: BorderSide(color: palette.listMuted),
            minimumSize: const Size(48, 44),
          ),
          onPressed: () => unawaited(card.cover(_settings)),
          icon: const Icon(Icons.visibility_off_outlined, size: 18),
          label: const Text(
            'Cover',
            semanticsLabel: 'Cover what you share with the pause card',
          ),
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
    },
  );
}
