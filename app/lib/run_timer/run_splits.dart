import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart' show hasLargeText;
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'run_text.dart';
import 'run_timer.dart';

/// How far a split is from the best time. Green if it is ahead.
class RunDifference extends StatelessWidget {
  const RunDifference(this.time, this.best, {super.key, this.size = 15});

  final Duration time, best;
  final double size;

  static const _ahead = Color(0xFF8BD49C);

  @override
  Widget build(BuildContext context) {
    final text = runDifference(time, best);
    return Text(
      text,
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.bold,
        color: text.startsWith('−') ? context.palette.onMain(_ahead) : null,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// The splits of [timer], with at most [rows] in view. The one that the runner is in always
/// is.
class RunSplits extends StatefulWidget {
  const RunSplits({
    super.key,
    required this.timer,
    required this.rows,
    this.rowHeight = 34,
  });

  final RunTimer timer;
  final int rows;
  final double rowHeight;

  @override
  State<RunSplits> createState() => _RunSplitsState();
}

class _RunSplitsState extends State<RunSplits> {
  final _scroll = ScrollController();
  double _height = 0;

  @override
  void initState() {
    super.initState();
    widget.timer.addListener(_onPress);
    _follow();
  }

  @override
  void didUpdateWidget(RunSplits old) {
    super.didUpdateWidget(old);
    if (old.timer == widget.timer) return;
    old.timer.removeListener(_onPress);
    widget.timer.addListener(_onPress);
    _follow();
  }

  @override
  void dispose() {
    widget.timer.removeListener(_onPress);
    _scroll.dispose();
    super.dispose();
  }

  void _onPress() {
    setState(() {});
    _follow();
  }

  /// Leaves what is done just before the current split in view too.
  double _offset(double height) =>
      max(0, widget.timer.times.length - widget.rows ~/ 2) * height;

  void _follow() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    _scroll.jumpTo(min(_offset(_height), _scroll.position.maxScrollExtent));
  });

  @override
  Widget build(BuildContext context) {
    final isLarge = hasLargeText(context);
    final line = ReadingScope.room(context, 16) * 1.35;
    final height = max(widget.rowHeight, line * (isLarge ? 2 : 1) + 8);
    if (height != _height) {
      if (_height != 0) _follow();
      _height = height;
    }
    final count = widget.timer.run.splits.length;
    return SizedBox(
      height: height * min(count, widget.rows),
      child: ListView.builder(
        controller: _scroll,
        primary: false,
        padding: EdgeInsets.zero,
        itemExtent: height,
        itemCount: count,
        itemBuilder: (context, at) => _row(context, at, isLarge: isLarge),
      ),
    );
  }

  Widget _row(BuildContext context, int at, {required bool isLarge}) {
    final palette = context.palette;
    final timer = widget.timer;
    final name = timer.run.splits[at], best = timer.run.bests[at];
    final time = at < timer.times.length ? timer.times[at] : null;
    final isNow = timer.current == at;
    final title = Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontWeight: isNow ? FontWeight.bold : null),
    );
    final times = [
      if (time != null && best != null) RunDifference(time, best),
      if (time ?? best case final shown?)
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 62),
          child: Text(
            runTime(shown),
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
    ];
    return Semantics(
      container: true,
      selected: isNow,
      label: time != null
          ? splitInWords(name, time, best)
          : [name, if (best != null) 'best ${runTimeInWords(best)}'].join(', '),
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: isNow ? palette.selection : null,
          borderRadius: palette.corners,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 16,
            color: isNow
                ? palette.listText
                : time == null
                ? palette.muted
                : palette.text,
          ),
          child: isLarge
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    title,
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FittedBox(
                        child: Row(spacing: 10, children: times),
                      ),
                    ),
                  ],
                )
              : Row(
                  spacing: 10,
                  children: [
                    Expanded(child: title),
                    ...times,
                  ],
                ),
        ),
      ),
    );
  }
}
