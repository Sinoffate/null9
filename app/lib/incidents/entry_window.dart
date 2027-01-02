import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../tasks/task_fields.dart';
import '../times/moment.dart';
import 'incident.dart';
import 'incident_parts.dart';
import 'incident_words.dart';

/// Has the person type what happened, and when.
Future<void> addEntry(
  BuildContext context,
  Session session,
  Incident incident,
) => showCallWindow<void>(
  context,
  _EntryWindow(session: session, incident: incident),
  keepsCall: true,
);

/// The same for an [entry] that they typed before.
Future<void> correctEntry(
  BuildContext context,
  Session session,
  Incident incident,
  TimelineEntry entry,
) => showCallWindow<void>(
  context,
  _EntryWindow(session: session, incident: incident, entry: entry),
  keepsCall: true,
);

/// The moment to send for a clock that showed [opened] and that nobody touched. Null for now.
DateTime? shownMoment(DateTime opened, {required DateTime now}) =>
    now.difference(opened) < const Duration(minutes: 1) &&
        now.minute == opened.minute
    ? null
    : opened;

class _EntryWindow extends StatefulWidget {
  const _EntryWindow({
    required this.session,
    required this.incident,
    this.entry,
  });

  final Session session;
  final Incident incident;
  final TimelineEntry? entry;

  @override
  State<_EntryWindow> createState() => _EntryWindowState();
}

class _EntryWindowState extends State<_EntryWindow> {
  late final _words = TextEditingController(text: widget.entry?.words);
  final _clock = TextEditingController();

  /// The day that someone picked. Null for the last time that the clock showed [_clock].
  late DateTime? _day = switch (widget.entry?.at) {
    final at? when !isSameDay(at, DateTime.now()) => DateUtils.dateOnly(at),
    _ => null,
  };
  late final String _firstClock;
  final _openedAt = DateTime.now();

  /// The entries from before a try whose answer got lost. Null if there was none.
  Set<String>? _before;
  bool _isReadyToShow = false;
  bool _isBusy = false;

  /// Whether the corrected entry is there, next to the old one.
  bool _isAdded = false;
  String? _problem;

  bool get _has24Hours => MediaQuery.alwaysUse24HourFormatOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isReadyToShow) return;
    _isReadyToShow = true;
    _clock.text = _firstClock = clockOf(
      widget.entry?.at ?? _openedAt,
      has24Hours: _has24Hours,
    );
  }

  @override
  void dispose() {
    _words.dispose();
    _clock.dispose();
    super.dispose();
  }

  /// The days to pick from, the last one first. Most things are over on the same day.
  List<DateTime> get _days {
    final today = DateUtils.dateOnly(DateTime.now());
    final first = DateUtils.dateOnly(widget.incident.beganAt);
    return [
      for (var ago = 0; ago < 30; ago++)
        if (DateUtils.addDaysToDate(today, -ago) case final day
            when !day.isBefore(first))
          day,
    ];
  }

  /// Null while the clock can't be read, or would be in the future.
  DateTime? get _at {
    final clock = readClock(_clock.text);
    if (clock == null) return null;
    DateTime on(DateTime day) =>
        DateTime(day.year, day.month, day.day, clock.hour, clock.minute);
    final now = DateTime.now();
    if (_day case final day?) {
      final at = on(day);
      return at.isAfter(now) ? null : at;
    }
    final today = on(now);
    return today.isAfter(now) ? on(DateUtils.addDaysToDate(now, -1)) : today;
  }

  bool get _isChanged => _clock.text != _firstClock || _day != null;

  bool get _isReady => !_isBusy && _words.text.trim().isNotEmpty && _at != null;

  Future<void> _add() async {
    if (!_isReady) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final incidents = widget.session.incidents;
    final id = widget.incident.id;
    final old = widget.entry;
    try {
      // The server has no way to change one, and this order loses nothing.
      if (!_isAdded) _isAdded = await _isThereAlready();
      if (!_isAdded) {
        final before = {...?incidents.of(id)?.entries.map((one) => one.id)};
        try {
          await incidents.addWords(
            id,
            _words.text.trim(),
            // To the second, unless someone wrote another time.
            at: _isChanged
                ? _at
                : old?.at ?? shownMoment(_openedAt, now: DateTime.now()),
          );
        } on ApiException catch (error) {
          if (error.problem == ApiProblem.offline) _before = before;
          rethrow;
        }
        _isAdded = true;
      }
      if (old != null) await incidents.removeEntry(id, old.id);
      if (mounted) Navigator.pop(context);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  /// Whether the last try worked after all, and only its answer got lost.
  Future<bool> _isThereAlready() async {
    final before = _before;
    if (before == null) return false;
    final session = widget.session;
    final (incident: _, :entries) = await session.api.incidents.show(
      widget.incident.id,
    );
    _before = null;
    return entries.any(
      (one) =>
          !before.contains(one.id) &&
          one.addedBy == session.account.id &&
          one.words == _words.text.trim(),
    );
  }

  Future<void> _pick() async {
    final now = readClock(_clock.text);
    final time = await showTimePicker(
      context: context,
      initialTime: now == null
          ? TimeOfDay.now()
          : TimeOfDay(hour: now.hour, minute: now.minute),
    );
    if (time == null || !mounted) return;
    setState(
      () => _clock.text = clockWords(
        time.hour,
        time.minute,
        has24Hours: _has24Hours,
      ),
    );
  }

  String _named(DateTime day) {
    final now = DateTime.now();
    return isSameDay(day, now)
        ? 'Today'
        : isSameDay(day, DateUtils.addDaysToDate(now, -1))
        ? 'Yesterday'
        : dayInWords(day, withYear: day.year != now.year);
  }

  @override
  Widget build(BuildContext context) {
    final at = _at;
    final days = _days;
    final isCorrected = widget.entry != null;
    return CallWindow(
      title: isCorrected ? 'Correct an entry' : 'Add an entry',
      actions: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isReady ? () => unawaited(_add()) : null,
          child: Text(isCorrected ? 'Save it' : 'Add it'),
        ),
      ],
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const FieldLabel('What happened'),
            Semantics(
              label: 'What happened',
              child: TextField(
                controller: _words,
                autofocus: true,
                enabled: !_isBusy && !_isAdded,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  FilteringTextInputFormatter.singleLineFormatter,
                  const TaskLimit(longestLine),
                ],
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => unawaited(_add()),
              ),
            ),
            const FieldLabel('When'),
            if (days.length > 1) ...[
              FieldMenu(
                label: 'Day',
                value: _named(at ?? _day ?? DateTime.now()),
                isEnabled: !_isBusy && !_isAdded,
                children: [
                  for (final day in days)
                    MenuRow(
                      icon: Icons.today_outlined,
                      text: _named(day),
                      onPressed: () => setState(() => _day = day),
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            Semantics(
              label: 'When',
              child: TextField(
                controller: _clock,
                enabled: !_isBusy && !_isAdded,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  suffixIcon: IconButton(
                    tooltip: 'Pick a time',
                    icon: const Icon(Icons.schedule),
                    onPressed: () => unawaited(_pick()),
                  ),
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => unawaited(_add()),
              ),
            ),
            if (at == null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Problem(
                  readClock(_clock.text) == null
                      ? 'Write a time, such as '
                            '${clockWords(18, 0, has24Hours: _has24Hours)}.'
                      : 'That is still to come.',
                ),
              )
            else if (days.length == 1 && !isSameDay(at, DateTime.now()))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('That was ${_named(at).toLowerCase()}.'),
              ),
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Problem(problem),
              ),
          ],
        ),
      ],
    );
  }
}
