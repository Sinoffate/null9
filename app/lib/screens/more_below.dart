import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// Shows that a part goes on below: its end fades out while there is more to scroll to.
class MoreBelow extends StatefulWidget {
  const MoreBelow({
    super.key,
    required this.background,
    this.hasButton = false,
    required this.builder,
  });

  /// What the part stands on.
  final Color background;

  /// Whether a button says it too, and scrolls. For what nobody should miss.
  final bool hasButton;

  /// Makes the part that scrolls with the controller.
  final Widget Function(ScrollController scroll) builder;

  @override
  State<MoreBelow> createState() => _MoreBelowState();
}

class _MoreBelowState extends State<MoreBelow> {
  final _scroll = ScrollController();
  bool _hasMore = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _look(ScrollMetrics metrics, int depth) {
    if (depth == 0 && metrics.axis == Axis.vertical) {
      final hasMore = metrics.extentAfter > 1;
      if (hasMore != _hasMore) setState(() => _hasMore = hasMore);
    }
    return false;
  }

  void _goOn() {
    final position = _scroll.position;
    // Some of what was seen stays in view.
    final to = min(
      position.pixels + position.viewportDimension * 0.7,
      position.maxScrollExtent,
    );
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(to);
    } else {
      unawaited(
        _scroll.animateTo(
          to,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (news) => _look(news.metrics, news.depth),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (news) => _look(news.metrics, news.depth),
          child: widget.builder(_scroll),
        ),
      ),
      if (_hasMore)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 48,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    widget.background.withValues(alpha: 0),
                    widget.background,
                  ],
                ),
              ),
            ),
          ),
        ),
      if (_hasMore && widget.hasButton)
        Positioned(
          left: 0,
          right: 0,
          bottom: 2,
          child: Center(
            child: FilledButton.icon(
              onPressed: _goOn,
              icon: const Icon(Icons.arrow_downward, size: 18),
              label: const Text('More below'),
            ),
          ),
        ),
    ],
  );
}
