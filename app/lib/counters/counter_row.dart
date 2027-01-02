import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'counter_menu.dart';
import 'counter_words.dart';
import 'counters_scope.dart';
import 'counting.dart';

/// A counter with all there is to do with it.
class CounterRow extends StatefulWidget {
  const CounterRow({
    super.key,
    required this.session,
    required this.channel,
    required this.counter,
    this.hasFrame = true,
    this.opensMenu = true,
    this.menuGroup,
    this.before,
  });

  final Session session;
  final Channel channel;
  final Counter counter;

  /// Whether it stands on a background of its own.
  final bool hasFrame;

  /// Whether the rest is behind a button, and not below it.
  final bool opensMenu;

  /// Counts a press in the menu as one in this group of [TapRegion]s.
  final Object? menuGroup;

  /// Called before something from the menu opens.
  final VoidCallback? before;

  @override
  State<CounterRow> createState() => _CounterRowState();
}

class _CounterRowState extends State<CounterRow> with Counting<CounterRow> {
  /// How long it says what went wrong.
  static const _problemFor = Duration(seconds: 8);

  @override
  Session get session => widget.session;
  @override
  Counter get counter => widget.counter;

  /// Empty for an undo that came too late.
  String? _problem;
  Timer? _soon;
  bool _isBusy = false;

  @override
  void dispose() {
    _soon?.cancel();
    super.dispose();
  }

  Future<void> _press(CounterStep step) async {
    _soon?.cancel();
    setState(() {
      _problem = null;
      _isBusy = step == CounterStep.undo;
    });
    final problem = await press(step);
    if (!mounted) return;
    setState(() {
      _problem = problem;
      _isBusy = false;
    });
    if (problem == null) return;
    // Two presses can fail one after the other.
    _soon?.cancel();
    _soon = Timer(_problemFor, () => setState(() => _problem = null));
  }

  String get _problemText => switch (_problem!) {
    '' when counter.changedBy == session.account.id => 'Too late. Not undone',
    '' when counter.changedBy == null => 'Someone counted since. Not undone',
    '' => '${lastChangedBy(session, counter)} counted since. Not undone',
    final problem => problem,
  };

  Widget _step(CounterStep step, {required bool isOn}) {
    final palette = context.palette;
    final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
    final isMore = step == CounterStep.more;
    return IconButton(
      tooltip:
          '${isMore ? 'One more' : 'One less'}: '
          '${counterName(context, counter)}',
      style: IconButton.styleFrom(
        fixedSize: Size.square(isPhone ? 44 : 36),
        minimumSize: Size.zero,
        padding: EdgeInsets.zero,
        tapTargetSize: isPhone
            ? MaterialTapTargetSize.padded
            : MaterialTapTargetSize.shrinkWrap,
        foregroundColor: palette.text,
        backgroundColor: palette.selection,
        disabledBackgroundColor: palette.selection.withValues(alpha: 0.5),
        shape: RoundedRectangleBorder(borderRadius: palette.corners),
      ),
      icon: Icon(isMore ? Icons.add : Icons.remove, size: 18),
      onPressed: isOn ? () => unawaited(_press(step)) : null,
    );
  }

  Widget _below({required bool isConnected}) {
    final palette = context.palette;
    if (!isConnected) return const Muted('No connection. Last known number');
    if (_problem != null) {
      return Semantics(
        liveRegion: true,
        child: Text(
          _problemText,
          style: TextStyle(fontSize: 14, color: palette.danger),
        ),
      );
    }
    final mayUndo =
        mayCount(widget.channel) && counter.canBeUndoneBy(session.account.id);
    return Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ExcludeSemantics(
          child: Muted('Last: ${lastChangedBy(session, counter)}'),
        ),
        if (mayUndo)
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 24),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: palette.muted,
            ),
            onPressed: _isBusy
                ? null
                : () => unawaited(_press(CounterStep.undo)),
            icon: const Icon(Icons.undo, size: 14),
            label: Text(
              'Undo',
              semanticsLabel:
                  'Undo your last change of ${counterName(context, counter)}',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.normal,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: Listenable.merge([
        session.liveStatus,
        session.streams,
        CountersScope.of(context)?.kept,
        CountersScope.of(context)?.hotkeys,
      ]),
      builder: (context, _) {
        final isConnected = session.liveStatus.value.isConnected;
        final counts = isConnected && mayCount(widget.channel);
        final groups = counterMenu(
          context,
          session,
          widget.channel,
          counter,
          before: widget.before,
          overflowAxis: widget.opensMenu ? Axis.horizontal : Axis.vertical,
        );
        final row = Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Semantics(
                    label: counterInWords(context, session, counter),
                    excludeSemantics: true,
                    child: Text(
                      counterName(context, counter),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  _below(isConnected: isConnected),
                  if (CountersScope.of(context)?.kept?.problemOf(counter.id)
                      case final problem?)
                    Problem("The text file can't be written. $problem"),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (counts) _step(CounterStep.less, isOn: counter.number > 0),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: ExcludeSemantics(
                  child: Text(
                    '${counter.number}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
            if (counts)
              _step(CounterStep.more, isOn: counter.number < Counter.most),
            if (widget.opensMenu && groups.any((group) => group.isNotEmpty))
              _menu(groups),
          ],
        );
        final all = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Opacity(opacity: isConnected ? 1 : 0.6, child: row),
            if (!widget.opensMenu) ...[
              const SizedBox(height: 8),
              ...menuGroups(groups),
            ],
          ],
        );
        return widget.hasFrame
            ? Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                decoration: BoxDecoration(
                  color: palette.panel,
                  borderRadius: palette.corners,
                ),
                child: all,
              )
            : all;
      },
    );
  }

  Widget _menu(List<List<Widget>> groups) => MenuAnchor(
    menuChildren: [
      for (final row in menuGroups(groups))
        if (widget.menuGroup case final group?)
          TapRegion(groupId: group, child: row)
        else
          row,
    ],
    builder: (context, menu, _) => IconButton(
      tooltip: 'Options of ${counterName(context, counter)}',
      icon: const Icon(Icons.more_horiz),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
  );
}
