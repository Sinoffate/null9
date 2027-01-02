import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'open_run.dart';
import 'run_clock.dart';
import 'run_questions.dart';
import 'run_splits.dart';
import 'run_text.dart';
import 'run_timer.dart';

/// The person's own run timer, with its splits and buttons. Empty while none is open.
class RunCard extends StatefulWidget {
  const RunCard({
    super.key,
    required this.open,
    required this.onChange,
    required this.onPost,
    required this.onWindow,
    this.isPhone = false,
    this.rows = 6,
  });

  static const width = 460.0;

  final OpenRun open;

  /// Sets up this run or another one.
  final VoidCallback onChange;

  /// Posts a run that is done. Null if there is nowhere to.
  final VoidCallback? onPost;

  /// Opens the window for OBS. Null where there is none.
  final VoidCallback? onWindow;

  /// Whether the button to split is for a thumb.
  final bool isPhone;

  /// How many splits are in view at most.
  final int rows;

  @override
  State<RunCard> createState() => _RunCardState();
}

class _RunCardState extends State<RunCard> {
  RunTimer? _timer;
  late RunPhase _phase;
  late int _done;

  @override
  void initState() {
    super.initState();
    widget.open.addListener(_onOpen);
    _follow();
  }

  @override
  void didUpdateWidget(RunCard old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open) return;
    old.open.removeListener(_onOpen);
    widget.open.addListener(_onOpen);
    _follow();
  }

  @override
  void dispose() {
    widget.open.removeListener(_onOpen);
    _timer?.removeListener(_onPress);
    super.dispose();
  }

  void _onOpen() => setState(_follow);

  void _follow() {
    final timer = widget.open.timer;
    if (timer == _timer) return;
    _timer?.removeListener(_onPress);
    _timer = timer?..addListener(_onPress);
    _note();
  }

  void _note() {
    _phase = _timer?.phase ?? RunPhase.ready;
    _done = _timer?.times.length ?? 0;
  }

  void _onPress() {
    if (_news case final news?) {
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          news,
          TextDirection.ltr,
        ),
      );
    }
    setState(_note);
  }

  /// What a screen reader says about the last press. The time itself is read only when the
  /// person asks.
  String? get _news {
    final timer = _timer!;
    final splits = timer.run.splits, times = timer.times;
    final best = timer.isNewBest ? '. New best' : '';
    if (times.length > _done && splits.isNotEmpty) {
      final at = times.length - 1;
      return '${splitInWords(splits[at], times[at], timer.run.bests[at])}$best';
    }
    if (times.length < _done && timer.phase == RunPhase.running) {
      return splits.isEmpty
          ? 'The time goes on'
          : '${splits[times.length]} is taken back';
    }
    if (timer.phase == _phase) return null;
    return switch (timer.phase) {
      RunPhase.ready => 'Back to zero',
      RunPhase.running when _phase == RunPhase.ready => 'Started',
      RunPhase.running => 'The time goes on',
      _ => 'Stopped at ${runTimeInWords(timer.elapsed)}$best',
    };
  }

  Future<void> _close() async {
    final timer = _timer;
    if (timer?.phase == RunPhase.running) {
      final closes = await askAboutRun(
        context,
        title: 'Close the timer?',
        text: 'Your run still goes on, and its time would be lost.',
        keep: 'Keep it open',
        action: 'Close it',
      );
      // Another one can be open by now.
      if (!closes || widget.open.timer != timer) return;
    }
    widget.open.close();
  }

  @override
  Widget build(BuildContext context) {
    final timer = _timer;
    if (timer == null) return const SizedBox.shrink();
    final palette = context.palette;
    final isOver = switch (timer.phase) {
      RunPhase.finished || RunPhase.stopped => true,
      _ => false,
    };
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Run timer',
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Row(
              spacing: 8,
              children: [
                const Icon(runIcon, size: 18),
                Expanded(
                  child: Text(
                    timer.run.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (!hasLargeText(context))
                  Muted(isOver ? 'You ran' : 'You run'),
                _menu(timer),
              ],
            ),
            if (timer.run.splits.isNotEmpty)
              RunSplits(
                timer: timer,
                rows: widget.rows,
                rowHeight: widget.isPhone ? 40 : 34,
              ),
            if (timer.phase == RunPhase.stopped)
              ..._stopped(timer)
            else
              _time(timer),
            _buttons(timer),
          ],
        ),
      ),
    );
  }

  Widget _menu(RunTimer timer) => MenuAnchor(
    menuChildren: [
      if (widget.onWindow case final open?)
        MenuItemButton(
          leadingIcon: const Icon(Icons.open_in_new),
          onPressed: open,
          child: const Text('Open a window for OBS'),
        ),
      if (timer.phase != RunPhase.running)
        MenuItemButton(
          leadingIcon: const Icon(Icons.settings_outlined),
          onPressed: widget.onChange,
          child: const Text('Change the run…'),
        ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.close),
        onPressed: () => unawaited(_close()),
        child: const Text('Close the timer'),
      ),
    ],
    builder: (context, menu, _) => IconButton(
      tooltip: 'More for the run timer',
      visualDensity: widget.isPhone ? null : VisualDensity.compact,
      icon: const Icon(Icons.more_horiz, size: 20),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
  );

  Widget _time(RunTimer timer) {
    final pace = _pace(timer);
    final time = RunClock(timer: timer, builder: (_, time) => RunTime(time));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: hasLargeText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [time, pace],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 12,
              children: [
                Expanded(flex: 2, child: pace),
                Expanded(flex: 3, child: time),
              ],
            ),
    );
  }

  /// How the run goes, beside its time.
  Widget _pace(RunTimer timer) {
    final last = timer.lastSplit, best = timer.run.best;
    final difference = switch (last) {
      (:final time, :final best?) => RunDifference(time, best, size: 18),
      _ => null,
    };
    final words = switch (timer.phase) {
      RunPhase.finished when timer.isNewBest => 'New best',
      RunPhase.finished => 'Behind your best',
      RunPhase.running when difference != null => 'Last split',
      _ when best != null => 'Best ${runTime(best)}',
      RunPhase.ready => 'No time yet',
      _ => null,
    };
    return Wrap(
      spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [if (words != null) Muted(words, size: 15), ?difference],
    );
  }

  List<Widget> _stopped(RunTimer timer) {
    final splits = timer.run.splits;
    final faster = timer.fasterSplits;
    final best = switch (faster) {
      [] => '',
      [final one] => ' ${splits[one]} was your best so far.',
      _ => ' ${faster.length} of them were your best so far.',
    };
    return [
      Text(
        'Stopped at ${runTime(timer.elapsed)}',
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
      Muted('${timer.times.length} of ${splits.length} splits.$best', size: 15),
    ];
  }

  /// The one to press first, and the others. It stays the same button, so that it keeps the
  /// focus.
  Widget _buttons(RunTimer timer) {
    final hasSplits = timer.run.splits.isNotEmpty;
    Widget other(String text, VoidCallback? onPressed, [IconData? icon]) =>
        OutlinedButton(
          key: ValueKey(text),
          onPressed: onPressed,
          child: _Words(text, icon),
        );
    final again = other('Again', timer.again, Icons.repeat);
    final close = other('Close', widget.open.close);
    final goOn = other('Go on', timer.undo, Icons.undo);
    final hasBetter =
        timer.phase == RunPhase.stopped &&
        timer.fasterSplits.isNotEmpty &&
        !timer.isKept;
    final (main, icon, onMain, others) = switch (timer.phase) {
      RunPhase.ready => (
        'Start',
        Icons.play_arrow,
        timer.startOrSplit,
        [other('Change…', widget.onChange)],
      ),
      RunPhase.running when hasSplits => (
        'Split',
        null,
        timer.startOrSplit,
        [
          other(
            'Undo split',
            timer.times.isEmpty ? null : timer.undo,
            Icons.undo,
          ),
          other('Stop', timer.stop),
        ],
      ),
      RunPhase.running => ('Stop', null, timer.stop, const <Widget>[]),
      RunPhase.finished when widget.onPost != null => (
        'Post in a channel…',
        Icons.send_outlined,
        widget.onPost!,
        [again, close],
      ),
      RunPhase.stopped when hasBetter => (
        timer.fasterSplits.length == 1
            ? 'Keep the best split'
            : 'Keep the best splits',
        null,
        timer.keepBestSplits,
        [other('Throw it away', widget.open.close), again, goOn],
      ),
      RunPhase.stopped => ('Again', Icons.repeat, timer.again, [goOn, close]),
      RunPhase.finished => ('Again', Icons.repeat, timer.again, [close]),
    };
    final isForThumb =
        widget.isPhone &&
        (timer.phase == RunPhase.ready || timer.phase == RunPhase.running);
    final first = FilledButton(
      key: const ValueKey('first'),
      style: isForThumb
          ? FilledButton.styleFrom(minimumSize: const Size.fromHeight(72))
          : null,
      onPressed: onMain,
      child: _Words(main, icon, size: isForThumb ? 22 : null),
    );
    if (hasLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [first, ...others],
      );
    }
    // Beside two others, the words about a channel would not fit in one line.
    final isLong = onMain == widget.onPost;
    if (!widget.isPhone && !isLong && others.length < 3) {
      return Row(
        spacing: 10,
        children: [
          Expanded(child: first),
          ...others,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        first,
        if (others.length < 3)
          Row(
            spacing: 10,
            children: [for (final one in others) Expanded(child: one)],
          )
        else
          Wrap(spacing: 10, runSpacing: 10, children: others),
      ],
    );
  }
}

/// What stands on a button.
class _Words extends StatelessWidget {
  const _Words(this.text, this.icon, {this.size});

  final String text;
  final IconData? icon;
  final double? size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    spacing: 8,
    children: [
      if (icon case final icon?) Icon(icon, size: 18),
      Flexible(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: size),
        ),
      ),
    ],
  );
}
