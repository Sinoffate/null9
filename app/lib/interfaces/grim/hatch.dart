import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/reading.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'parts.dart';
import 'repair_games.dart';
import 'repairs.dart';

/// The way into a broken part, with the game that mends it. It never has to be played: the
/// duck can do it, and the part can stay broken.
class Hatch extends StatefulWidget {
  const Hatch({super.key, required this.module, required this.onClose});

  static const duckTime = Duration(milliseconds: 2200);
  static const stampTime = Duration(milliseconds: 1300);

  final GrimModule module;
  final VoidCallback onClose;

  @override
  State<Hatch> createState() => HatchState();
}

@visibleForTesting
class HatchState extends State<Hatch> {
  Repair get game => _game!;
  Repair? _game;
  late GrimState _state;
  Timer? _timer;
  bool _hasDuck = false, _isMended = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _state = GrimScope.of(context).state;
    _game ??= Repair.of(
      widget.module,
      Random(),
      isStill:
          MediaQuery.disableAnimationsOf(context) ||
          MediaQuery.accessibleNavigationOf(context),
    )..addListener(_look);
  }

  @override
  void dispose() {
    _timer?.cancel();
    game.dispose();
    super.dispose();
  }

  void _look() {
    if (game.isDone && !_isMended) _mend();
  }

  /// At once, so that nothing that closes the hatch now can undo it.
  void _mend() {
    setState(() => _isMended = true);
    _state.mend(widget.module);
    _timer = Timer(Hatch.stampTime, widget.onClose);
  }

  void _callDuck() {
    if (_hasDuck || _isMended) return;
    setState(() => _hasDuck = true);
    _timer = Timer(Hatch.duckTime, _mend);
  }

  void _close() {
    if (!_isMended) _state.say('You closed the hatch. It is still broken.');
    widget.onClose();
  }

  Widget _button(String text, Color colour, VoidCallback onTap) => Expanded(
    child: GrimTap(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: colour,
          border: Border.all(color: GrimColours.brass),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: GrimFonts.textStyle(17, height: 1.05),
        ),
      ),
    ),
  );

  Widget _news(BuildContext context) {
    final host = GrimScope.of(context).host;
    return ListenableBuilder(
      listenable: host.session,
      builder: (context, _) {
        final channel = host.textChannel;
        if (channel == null || channel.unread == 0) {
          return const SizedBox.shrink();
        }
        return Semantics(
          liveRegion: true,
          child: Text(
            '${channel.unread} new in ${channel.name}, behind this hatch',
            style: GrimFonts.textStyle(17, weight: 700),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isOver = _hasDuck || _isMended;
    // On a phone held sideways, the words stand on one line.
    final isLow = MediaQuery.sizeOf(context).height < 480;
    final how = Text(widget.module.how, style: GrimFonts.textStyle(17));
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: GrimPanel(
        colour: const Color(0xFF14100E),
        label: widget.module.repair,
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
        child: LayoutBuilder(
          builder: (context, box) {
            final title = Semantics(
              header: true,
              child: Text(
                widget.module.repair,
                style: GrimFonts.titleStyle(box.maxHeight < 500 ? 26 : 34),
              ),
            );
            final all = MediaQuery.withClampedTextScaling(
              // The game keeps some room next to the words about it.
              maxScaleFactor: box.maxHeight < 500 ? 1.15 : 1.6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  if (isLow)
                    Wrap(
                      spacing: 14,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [title, how],
                    )
                  else ...[
                    title,
                    how,
                  ],
                  _news(context),
                  Expanded(
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        ExcludeFocus(
                          excluding: isOver,
                          child: ExcludeSemantics(
                            excluding: isOver,
                            child: IgnorePointer(
                              ignoring: isOver,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: MediaQuery.withNoTextScaling(
                                  child: ReadingScope.fixed(
                                    child: RepairGame(game, isOver: isOver),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_isMended) const _Stamp(),
                      ],
                    ),
                  ),
                  ListenableBuilder(
                    listenable: game,
                    builder: (context, _) {
                      final note = _hasDuck && !_isMended
                          ? 'The duck is on it. It asks you not to watch.'
                          : _isMended
                          ? 'It holds. For now.'
                          : game.note;
                      final tune = switch (game) {
                        final OrganTune organ when organ.isPlaying && !isOver =>
                          ' The tune is ${organ.tuneInWords}.',
                        _ => '',
                      };
                      return Semantics(
                        liveRegion: true,
                        label: '$note$tune',
                        excludeSemantics: true,
                        child: Text(
                          note.isEmpty ? ' ' : note,
                          style: GrimFonts.textStyle(
                            18,
                            color: const Color(0xFFF3CF78),
                          ),
                        ),
                      );
                    },
                  ),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        if (!_isMended)
                          _button(
                            'Let the duck fix it',
                            const Color(0xFF2E2418),
                            _callDuck,
                          ),
                        _button(
                          _isMended
                              ? 'Close the hatch'
                              : 'Close the hatch, leave it broken',
                          const Color(0xFF1B1512),
                          _close,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
            return box.maxHeight < 640 ? ReadingScope.fixed(child: all) : all;
          },
        ),
      ),
    );
  }
}

class _Stamp extends StatelessWidget {
  const _Stamp();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 2.4, end: 1),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 260),
      curve: Curves.easeIn,
      builder: (context, size, child) => Transform.scale(
        scale: size,
        child: Transform.rotate(angle: -9 * pi / 180, child: child),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF120B0C),
          border: Border.all(color: GrimColours.ember, width: 7),
        ),
        padding: const EdgeInsets.fromLTRB(26, 6, 26, 12),
        child: ExcludeSemantics(
          child: Text(
            'Mended',
            textScaler: TextScaler.noScaling,
            style: GrimFonts.titleStyle(
              58,
              weight: 900,
              color: GrimColours.ember,
            ),
          ),
        ),
      ),
    ),
  );
}
