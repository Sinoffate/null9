import 'package:material_ui/material_ui.dart';

import '../../theme/reading.dart';
import 'game_colours.dart';
import 'game_parts.dart';

/// A list that ends on a whole row, with an arrow below that while there is more, as old
/// games have it.
class GameScroll extends StatefulWidget {
  const GameScroll({
    super.key,
    this.padding = EdgeInsets.zero,
    this.gap = 0,
    this.saysHowMany = false,
    required this.children,
  });

  final EdgeInsets padding;

  /// Between two rows.
  final double gap;

  /// Says "and 2 more" in place of the arrow.
  final bool saysHowMany;
  final List<Widget> children;

  @override
  State<GameScroll> createState() => _GameScrollState();
}

class _GameScrollState extends State<GameScroll> {
  final _scroll = ScrollController();
  final _view = GlobalKey();
  final _rows = <GlobalKey>[];

  /// How much is covered at the bottom, or null while nothing more is below.
  double? _cover;
  bool _isWaiting = false;

  /// How many rows are below the last one that is seen.
  int _hidden = 0;

  double get _arrowHeight =>
      widget.saysHowMany ? 4 + ReadingScope.room(context, 20) : 18;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Looks once everything has its place.
  void _look() {
    if (_isWaiting) return;
    _isWaiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isWaiting = false;
      if (!mounted || !_scroll.hasClients) return;
      final (cover, hidden) = _measure();
      if (cover == _cover && hidden == _hidden) return;
      setState(() {
        _cover = cover;
        _hidden = hidden;
      });
    });
  }

  (double?, int) _measure() {
    final position = _scroll.position;
    if (position.extentAfter < 1) return (null, 0);
    final view = _view.currentContext?.findRenderObject() as RenderBox?;
    if (view == null) return (null, 0);
    final height = view.size.height;
    final most = height - _arrowHeight;
    var end = 0.0, hidden = widget.children.length;
    for (final key in _rows.take(widget.children.length)) {
      final row = key.currentContext?.findRenderObject() as RenderBox?;
      if (row == null) continue;
      final bottom =
          row.localToGlobal(Offset.zero, ancestor: view).dy + row.size.height;
      if (bottom > most) break;
      end = bottom;
      hidden--;
    }
    // A row that is higher than the window is cut after all.
    return (end > most / 3 ? height - end : _arrowHeight, hidden);
  }

  void _more() => _scroll.animateTo(
    (_scroll.offset + _scroll.position.viewportDimension * 0.7).clamp(
      0,
      _scroll.position.maxScrollExtent,
    ),
    duration: MediaQuery.disableAnimationsOf(context)
        ? const Duration(milliseconds: 1)
        : const Duration(milliseconds: 150),
    curve: Curves.easeOut,
  );

  @override
  Widget build(BuildContext context) {
    while (_rows.length < widget.children.length) {
      _rows.add(GlobalKey());
    }
    _look();
    return NotificationListener<Notification>(
      onNotification: (news) {
        if (news is ScrollMetricsNotification || news is ScrollNotification) {
          _look();
        }
        return false;
      },
      child: Stack(
        key: _view,
        fit: StackFit.expand,
        children: [
          Scrollbar(
            controller: _scroll,
            child: SingleChildScrollView(
              controller: _scroll,
              padding: widget.padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: widget.gap,
                children: [
                  for (final (n, child) in widget.children.indexed)
                    KeyedSubtree(key: _rows[n], child: child),
                ],
              ),
            ),
          ),
          if (_cover case final cover?)
            Positioned(
              left: 0,
              right: 10,
              bottom: 0,
              height: cover,
              // The keyboard and a screen reader get to every row without it.
              child: ExcludeSemantics(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _more,
                  child: ColoredBox(
                    color: GameColours.window,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: widget.saysHowMany && _hidden > 0
                            ? Text(
                                'and $_hidden more',
                                maxLines: 1,
                                style: nameText(
                                  size: 15,
                                  color: GameColours.gold,
                                ),
                              )
                            : const CustomPaint(
                                size: Size(16, 10),
                                painter: _MorePainter(),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MorePainter extends CustomPainter {
  const _MorePainter();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close(),
    Paint()..color = GameColours.gold,
  );

  @override
  bool shouldRepaint(_MorePainter old) => false;
}
