import 'package:material_ui/material_ui.dart';

import 'grim_colours.dart';
import 'parts.dart';

/// Rows that may not all fit, with a line below them that says how many more there are.
/// A press on it shows the next ones.
class Overflowing extends StatefulWidget {
  const Overflowing({
    super.key,
    required this.count,
    required this.across,
    required this.gap,
    required this.builder,
  });

  static const lineHeight = 26.0;

  final int count;
  final int across;

  /// Between two rows.
  final double gap;

  /// Makes something that scrolls with the controller.
  final Widget Function(ScrollController controller) builder;

  @override
  State<Overflowing> createState() => _OverflowingState();
}

class _OverflowingState extends State<Overflowing> {
  final _scroll = ScrollController();
  bool _hasLine = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onMetrics(ScrollMetricsNotification note) {
    if (note.depth != 0) return false;
    // The line takes room itself, so without it there would be that much more.
    final has =
        note.metrics.maxScrollExtent >
        (_hasLine ? Overflowing.lineHeight : 0) + 1;
    // Also for how many are hidden now.
    setState(() => _hasLine = has);
    return false;
  }

  int _hidden() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return 0;
    final Overflowing(:count, :across, :gap) = widget;
    final at = _scroll.position;
    final rows = (count / across).ceil();
    final row = (at.maxScrollExtent + at.viewportDimension + gap) / rows;
    // A row counts once all but a few dots of it are there.
    final seen = (at.pixels + at.viewportDimension + gap + 4) ~/ row;
    return (count - seen * across).clamp(0, count);
  }

  void _go() {
    final at = _scroll.position;
    final to = _hidden() == 0
        ? 0.0
        : (at.pixels + at.viewportDimension + widget.gap).clamp(
            0.0,
            at.maxScrollExtent,
          );
    if (MediaQuery.disableAnimationsOf(context)) return at.jumpTo(to);
    at.animateTo(
      to,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: _onMetrics,
          child: widget.builder(_scroll),
        ),
      ),
      if (_hasLine)
        SizedBox(
          height: Overflowing.lineHeight,
          child: ListenableBuilder(
            listenable: _scroll,
            builder: (context, _) {
              final hidden = _hidden();
              final words = hidden == 0
                  ? 'Back to the top'
                  : 'And $hidden more below';
              return GrimTap(
                label: words,
                onTap: _go,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      Icon(
                        hidden == 0 ? Icons.arrow_upward : Icons.arrow_downward,
                        size: 16,
                        color: const Color(0xFFF3CF78),
                      ),
                      Text(
                        words,
                        textScaler: TextScaler.noScaling,
                        style: GrimFonts.textStyle(
                          16,
                          height: 1,
                          color: const Color(0xFFF3CF78),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
    ],
  );
}
