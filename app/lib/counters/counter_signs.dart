import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import '../screens/sign_row.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'counter_row.dart';
import 'counter_words.dart';
import 'counters_scope.dart';
import 'counting.dart';

const _gap = 8.0;

/// The counters of a voice channel as signs on one line. Those that don't fit are behind the
/// last one.
class CounterSigns extends StatelessWidget {
  const CounterSigns({
    super.key,
    required this.session,
    required this.channel,
    required this.counters,
  });

  final Session session;
  final Channel channel;
  final List<Counter> counters;

  /// What "20 more" needs, so that whatever stands beside the counters can leave it free.
  static double leastWidth(BuildContext context) =>
      _moreWidth(context, Counter.mostInChannel);

  static double _moreWidth(BuildContext context, int count) =>
      _widthOf(context, '$count more') + 2 * CallSign.inset;

  static double _widthOf(BuildContext context, String text) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(CallSign.textStyle),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width.ceilToDouble() + 1;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final counts = _canCount(session, channel);
    return LayoutBuilder(
      builder: (context, box) {
        double around(Counter counter) => _CounterSign.widthAround(
          context,
          _widthOf(context, '${counter.number}'),
          counts: counts,
        );
        final widths = [
          for (final counter in counters)
            around(counter) +
                min(
                  _CounterSign.widestName,
                  _widthOf(context, counterName(context, counter)),
                ),
        ];
        final shown = <double>[];
        var left = box.maxWidth;
        for (final (i, width) in widths.indexed) {
          final others = widths.length - i - 1;
          final more = others == 0 ? 0 : _gap + _moreWidth(context, others);
          // The first one rather gets a shorter name than no place.
          final fits = i == 0
              ? min(width, max(left - more, around(counters[i]) + 32))
              : width;
          if (fits + more > left) break;
          shown.add(fits);
          left -= fits + _gap;
        }
        final rest = counters.skip(shown.length).toList();
        return Row(
          spacing: _gap,
          children: [
            for (final (i, width) in shown.indexed)
              SizedBox(
                key: ValueKey(counters[i].id),
                width: width,
                child: _CounterSign(
                  session: session,
                  channel: channel,
                  counter: counters[i],
                ),
              ),
            if (rest.isNotEmpty)
              CallSign(
                key: const ValueKey('more'),
                text: '${rest.length} more',
                label: '${rest.length} more counters',
                builder: (_, close) => _Opened(
                  session: session,
                  channel: channel,
                  ids: {for (final counter in rest) counter.id},
                  close: close,
                ),
              ),
          ],
        );
      },
    );
  }
}

bool _canCount(Session session, Channel channel) =>
    mayCount(channel) && session.liveStatus.value.isConnected;

class _CounterSign extends StatefulWidget {
  const _CounterSign({
    required this.session,
    required this.channel,
    required this.counter,
  });

  final Session session;
  final Channel channel;
  final Counter counter;

  /// A longer name is cut off. It is whole in what opens.
  static const widestName = 180.0;

  static double _button(BuildContext context) =>
      MediaQuery.sizeOf(context).width < phoneWidth ? 44 : 36;

  /// What a sign needs beside its name.
  static double widthAround(
    BuildContext context,
    double number, {
    required bool counts,
  }) =>
      2 * CallSign.inset +
      18 +
      2 * CallSign.spacing +
      number +
      (counts ? _button(context) + 2 : 0);

  @override
  State<_CounterSign> createState() => _CounterSignState();
}

class _CounterSignState extends State<_CounterSign>
    with Counting<_CounterSign> {
  @override
  Session get session => widget.session;
  @override
  Counter get counter => widget.counter;

  Future<void> _more() async {
    final messenger = ScaffoldMessenger.of(context);
    final problem = await press(CounterStep.more);
    if (problem == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(problem)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CallSign(
      leading: const Icon(counterIcon, size: 18),
      name: counterName(context, counter),
      text: '${counter.number}',
      label: counterInWords(context, session, counter),
      action: !_canCount(session, widget.channel)
          ? null
          : IconButton(
              tooltip: 'One more: ${counterName(context, counter)}',
              style: IconButton.styleFrom(
                fixedSize: Size.square(_CounterSign._button(context)),
                minimumSize: Size.zero,
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: palette.text,
                backgroundColor: palette.selection,
                shape: RoundedRectangleBorder(borderRadius: palette.corners),
              ),
              icon: const Icon(Icons.add, size: 18),
              onPressed: counter.number < Counter.most
                  ? () => unawaited(_more())
                  : null,
            ),
      builder: (_, close) => _Opened(
        session: session,
        channel: widget.channel,
        ids: {counter.id},
        close: close,
      ),
    );
  }
}

/// What a press on a sign opens: the counters with these [ids].
class _Opened extends StatelessWidget {
  const _Opened({
    required this.session,
    required this.channel,
    required this.ids,
    required this.close,
  });

  final Session session;
  final Channel channel;
  final Set<String> ids;
  final VoidCallback close;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session.counters,
    builder: (context, _) {
      final counters = [
        for (final one in session.counters.of(channel.id) ?? const <Counter>[])
          if (ids.contains(one.id)) one,
      ];
      if (counters.isEmpty) return const Muted('Someone removed this counter.');
      final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          for (final counter in counters)
            CounterRow(
              key: ValueKey(counter.id),
              session: session,
              channel: channel,
              counter: counter,
              hasFrame: false,
              opensMenu: !isPhone || ids.length > 1,
              menuGroup: CallSign.groupOf(context),
              before: close,
            ),
        ],
      );
    },
  );
}
