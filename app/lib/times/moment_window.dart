import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../theme/palette.dart';
import 'moment.dart';
import 'moment_sign.dart';

/// Lets someone choose a day and a time. [from] is the one to change. [typed] is what they
/// wrote as the time of day already.
Future<DateTime?> chooseMoment(
  BuildContext context, {
  DateTime? from,
  String? typed,
}) {
  final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
  Widget build(BuildContext context) =>
      _MomentWindow(isPhone: isPhone, from: from, typed: typed ?? '');
  return isPhone
      ? Navigator.of(context)
            .push(MaterialPageRoute(fullscreenDialog: true, builder: build))
      : showDialog(context: context, builder: build);
}

class _MomentWindow extends StatefulWidget {
  const _MomentWindow({
    required this.isPhone,
    required this.from,
    required this.typed,
  });

  final bool isPhone;
  final DateTime? from;
  final String typed;

  @override
  State<_MomentWindow> createState() => _MomentWindowState();
}

class _MomentWindowState extends State<_MomentWindow> {
  static const _shownDays = 14;

  final _clock = TextEditingController();

  /// Days have no zone here. Each is midnight in UTC, so that none is longer than another.
  late DateTime _day;

  /// The first one on screen.
  late DateTime _first;
  bool _isStarted = false;

  bool get _has24Hours => MediaQuery.alwaysUse24HourFormatOf(context);

  static DateTime _dayOf(DateTime moment) {
    final local = moment.toLocal();
    return DateTime.utc(local.year, local.month, local.day);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isStarted) return;
    _isStarted = true;
    final now = DateTime.now();
    final start =
        widget.from ??
        // The next full hour.
        DateTime(now.year, now.month, now.day, now.hour + 1);
    _show(start);
    if (widget.typed.isNotEmpty) _clock.text = widget.typed;
    _clock.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _show(DateTime moment) {
    final local = moment.toLocal();
    _goTo(_dayOf(moment));
    _clock.text = clockWords(local.hour, local.minute, has24Hours: _has24Hours);
  }

  void _goTo(DateTime day) {
    _day = day;
    final country = View.of(context).platformDispatcher.locale.countryCode;
    final passed = (day.weekday - firstWeekday(country)) % 7;
    _first = day.subtract(Duration(days: passed));
  }

  void _press(DateTime Function(DateTime today) dayFrom) =>
      setState(() => _goTo(dayFrom(_dayOf(DateTime.now()))));

  Future<void> _pickClock() async {
    final now = readClock(_clock.text);
    final time = await showTimePicker(
      context: context,
      initialTime: now == null
          ? TimeOfDay.now()
          : TimeOfDay(hour: now.hour, minute: now.minute),
    );
    if (time == null || !mounted) return;
    _clock.text = clockWords(time.hour, time.minute, has24Hours: _has24Hours);
  }

  String get _months {
    final last = _first.add(const Duration(days: _shownDays - 1));
    final from = monthNames[_first.month - 1];
    final to = monthNames[last.month - 1];
    // No year, if it is the one that everybody thinks of.
    final now = DateTime.now().year;
    final year = _first.year == now || last.year == now ? '' : ' ${last.year}';
    return from == to ? '$from$year' : '$from and $to$year';
  }

  ({DateTime moment, ClockChange change})? get _chosen {
    final clock = readClock(_clock.text);
    return clock == null ? null : atClock(_day, clock.hour, clock.minute);
  }

  /// Reads the field anew, because Enter can come faster than a frame.
  void _add() {
    if (_chosen case (:final moment, change: _)) Navigator.pop(context, moment);
  }

  Widget _calendar(DateTime today) {
    final days = [
      for (var n = 0; n < _shownDays; n++) _first.add(Duration(days: n)),
    ];
    final small = TextStyle(fontSize: 13, color: context.palette.muted);
    void move(int by) =>
        setState(() => _first = _first.add(Duration(days: by * _shownDays)));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _months,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Two weeks earlier',
              icon: const Icon(Icons.keyboard_arrow_up),
              onPressed: () => move(-1),
            ),
            IconButton(
              tooltip: 'Two weeks later',
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: () => move(1),
            ),
          ],
        ),
        // Each day says its name to a screen reader.
        ExcludeSemantics(
          child: Row(
            children: [
              for (final day in days.take(7))
                Expanded(
                  child: Text(
                    weekdayName(day).substring(0, 3),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    softWrap: false,
                    style: small,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        for (final from in const [0, 7])
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                for (final day in days.skip(from).take(7))
                  Expanded(
                    child: _Day(
                      day: day,
                      today: today,
                      isChosen: day == _day,
                      isPhone: widget.isPhone,
                      onPressed: () => setState(() => _day = day),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final today = _dayOf(DateTime.now());
    final chosen = _chosen;
    final moment = chosen?.moment;
    final add = moment == null ? null : _add;

    final taken = moment?.toLocal();
    final note = switch (chosen?.change) {
      null =>
        'Write a time, such as ${clockWords(18, 0, has24Hours: _has24Hours)}.',
      ClockChange.none => null,
      ClockChange.skipped =>
        'The clocks go forward then. This will be '
            '${clockWords(taken!.hour, taken.minute, has24Hours: _has24Hours)}.',
      ClockChange.repeated =>
        'The clocks go back then, so this time comes twice. This will be the first of '
            'the two.',
    };
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => _press((today) => today),
              child: const Text('Today'),
            ),
            OutlinedButton(
              onPressed: () =>
                  _press((today) => today.add(const Duration(days: 1))),
              child: const Text('Tomorrow'),
            ),
            OutlinedButton(
              onPressed: () => setState(
                () => _show(DateTime.now().add(const Duration(hours: 1))),
              ),
              child: const Text('In 1 hour'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _calendar(today),
        const SizedBox(height: 12),
        LabelledField(
          label: 'Time',
          controller: _clock,
          autofocus: !widget.isPhone,
          onSubmitted: add,
          button: IconButton(
            tooltip: 'Choose on a clock',
            icon: const Icon(Icons.schedule),
            onPressed: () => unawaited(_pickClock()),
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(note, style: const TextStyle(fontSize: 14)),
            ),
          ),
        if (moment != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.main,
              borderRadius: palette.corners,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(
                  'Your message will say',
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
                MomentSign(moment),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          'You choose it in your time zone, and everyone reads it in theirs. Nobody sees '
          'which one is yours.',
          style: TextStyle(fontSize: 14, height: 1.4, color: palette.muted),
        ),
      ],
    );
    final title = widget.from == null ? 'Add a time' : 'Change the time';
    final cancel = OutlinedButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    );
    final done = FilledButton(
      onPressed: add,
      child: Text(widget.from == null ? 'Add it' : 'Change it'),
    );
    if (widget.isPhone) {
      return Scaffold(
        appBar: AppBar(
          leading: const BackButton(),
          title: Text(title, style: palette.heading(20)),
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: content,
                ),
              ),
              Divider(height: 1, color: palette.line),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  spacing: 10,
                  children: [
                    Expanded(child: cancel),
                    Expanded(child: done),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(title, style: palette.heading(20))),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      scrollable: true,
      content: SizedBox(width: 392, child: content),
      actions: [cancel, done],
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({
    required this.day,
    required this.today,
    required this.isChosen,
    required this.isPhone,
    required this.onPressed,
  });

  final DateTime day;
  final DateTime today;
  final bool isChosen;
  final bool isPhone;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colours = Theme.of(context).colorScheme;
    final isToday = day == today;
    return Semantics(
      selected: isChosen,
      child: TextButton(
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: Size(0, isPhone ? 48 : 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: isChosen ? colours.primary : null,
          foregroundColor: isChosen
              ? colours.onPrimary
              : day.isBefore(today)
              ? palette.muted
              : palette.text,
          side: isToday && !isChosen ? BorderSide(color: palette.text) : null,
        ),
        onPressed: onPressed,
        child: Text(
          '${day.day}',
          maxLines: 1,
          semanticsLabel:
              '${isToday ? 'Today, ' : ''}${weekdayName(day)}, '
              '${dayInWords(day, withYear: true)}',
        ),
      ),
    );
  }
}
