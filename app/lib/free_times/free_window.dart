import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../events/event_clock.dart';
import '../events/plan_window.dart';
import '../profiles/person_picture.dart';
import '../permissions/parts.dart';
import '../permissions/ranks.dart';
import '../screens/call_places.dart';
import '../screens/page_tab.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../times/moment.dart' show writeMoment;
import 'free_look.dart';
import 'free_times.dart';
import 'free_words.dart';
import 'own_times.dart';
import 'time_grid.dart';
import 'time_list.dart';

/// Shows when people are free, and lets this person say when they are.
Future<void> showFreeTimes(
  BuildContext context,
  Session session,
  Message message, {
  bool showsEveryone = false,

  /// Whether the half hours stand in a list, with words for each.
  bool isList = false,
}) => showCallWindow(
  context,
  FreeWindow(
    session: session,
    message: message,
    showsEveryone: showsEveryone,
    isList: isList,
  ),
);

class FreeWindow extends StatefulWidget {
  const FreeWindow({
    super.key,
    required this.session,
    required this.message,
    required this.showsEveryone,
    required this.isList,
  });

  final Session session;
  final Message message;
  final bool showsEveryone;
  final bool isList;

  @override
  State<FreeWindow> createState() => _FreeWindowState();
}

class _FreeWindowState extends State<FreeWindow> {
  late final OwnTimes _own;
  late bool _isEveryone = widget.showsEveryone;

  /// What a press marks.
  FreeMark _tool = FreeMark.free;

  /// The marks before the stroke that goes on now, and what it marks.
  Marks _before = const [];
  FreeMark _stroke = FreeMark.free;

  /// The time that the person chose. Null for the best one.
  Stretch? _chosen;
  bool _showsAll = false;

  Session get _session => widget.session;
  String get _channelId => widget.message.channelId;

  @override
  void initState() {
    super.initState();
    _own = _session.ownTimes.open(widget.message.id);
    _session.channelPeople.show(_channelId);
  }

  @override
  void dispose() {
    _session.channelPeople.hide(_channelId);
    _session.ownTimes.close(_own);
    super.dispose();
  }

  /// Those who are still here. The server deletes the answer of someone who left.
  FreeTimes _withoutGone(FreeTimes times) {
    if (_session.membersState == null) return times;
    return FreeTimes(
      title: times.title,
      days: times.days,
      endsAt: times.endsAt,
      event: times.event,
      areAnswersDeleted: times.areAnswersDeleted,
      version: times.version,
      answers: [
        for (final answer in times.answers)
          if (_session.memberOf(answer.id) != null) answer,
      ],
    );
  }

  /// A stroke that begins on what it would mark takes that away.
  void _begin(Iterable<Slot> slots) {
    _before = _own.marks;
    _stroke = slots.every((slot) => _before[slot.day][slot.at] == _tool)
        ? FreeMark.not
        : _tool;
  }

  void _mark(DayTable table, Slot from, Slot to, {required bool isNew}) {
    if (isNew) _begin([from]);
    _own.mark(marked(_before, TimeGrid.between(table, from, to), _stroke));
  }

  void _markMany(List<Slot> slots) {
    _begin(slots);
    _own.mark(marked(_before, slots, _stroke));
  }

  Future<void> _save() async {
    if (await _own.save() && mounted) setState(() => _isEveryone = true);
  }

  Future<void> _cannot() {
    _own.mark(noMarks(_own.times!.days));
    return _save();
  }

  Future<void> _copy(DateTime start) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: writeMoment(start)));
    if (messenger.mounted) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Copied. In a message, it says the time zone too.'),
        ),
      );
    }
  }

  Future<void> _plan(FreeTimes times, Stretch time) async {
    final day = times.days[time.day];
    final navigator = Navigator.of(context);
    final isPlanned = await showPlanWindow(
      context,
      _session,
      from: FoundTime(
        messageId: widget.message.id,
        times: times,
        start: day.at(time.from).toLocal(),
        end: day.at(time.to).toLocal(),
      ),
    );
    if (isPlanned && mounted) navigator.pop();
  }

  Widget _info(String text, {IconData icon = Icons.info_outline}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Icon(icon, size: 18, color: context.palette.muted),
      Expanded(child: Muted(text, size: 15)),
    ],
  );

  Widget _tools({required bool isBeside}) {
    final tools = [
      for (final mark in FreeMark.values.reversed)
        _ToolButton(
          mark: mark,
          isChosen: mark == _tool,
          onPressed: () => setState(() => _tool = mark),
        ),
    ];
    return isBeside || hasLargeText(context)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: tools,
          )
        : Row(
            spacing: 8,
            children: [for (final tool in tools) Expanded(child: tool)],
          );
  }

  List<Widget> _notes(DayTable table) => [
    if (!_own.isAnswered)
      _info(
        'Everyone who can see ${_channelName()} sees your answer, with your '
        'name.',
      ),
    for (final text in {
      for (final note in table.clockNotes) clockNoteText(context, note),
    })
      _info(text),
    if (_own.saveProblem case final problem?)
      Note(
        title: 'Your times are not saved yet.',
        text: problem,
        isBelow: true,
        action: OutlinedButton(
          onPressed: () => unawaited(_save()),
          child: const Text('Try again'),
        ),
      ),
  ];

  String _channelName() =>
      _session.channelHere(_channelId)?.name ?? 'this channel';

  String _markOf(Slot slot) =>
      markText(_own.marks[slot.day][slot.at]).toLowerCase();

  _Parts _yours(DayTable table, _Shape shape) {
    final marks = _own.marks;
    final isGrid = shape == _Shape.grid;
    final isBusy = _own.isSaving;
    return _Parts(
      main: switch (shape) {
        _Shape.grid => TimeGrid(
          table: table,
          labelOf: _markOf,
          cell: (_, slot) => MarkBox(marks[slot.day][slot.at]),
          onStroke: (from, to, {required isNew}) =>
              _mark(table, from, to, isNew: isNew),
          onMany: _markMany,
        ),
        _Shape.buttons => TimeButtons(
          table: table,
          labelOf: _markOf,
          look: (_, slot, time) =>
              MarkBox(marks[slot.day][slot.at], child: time),
          onPress: (slot) => _mark(table, slot, slot, isNew: true),
          onMany: _markMany,
        ),
        _Shape.list => MarkList(
          table: table,
          marks: marks,
          onMark: (slot, mark) => _own.mark(marked(_own.marks, [slot], mark)),
        ),
      },
      above: shape == _Shape.buttons ? _tools(isBeside: false) : null,
      beside: [
        if (isGrid) ...[
          const _Heading('Mark as'),
          _tools(isBeside: true),
          const Muted(
            'Drag over the grid. Pressing the name of a day or an hour marks '
            'all of it.',
            size: 15,
          ),
        ],
        ..._notes(table),
      ],
      before: OutlinedButton.icon(
        onPressed: isBusy ? null : () => unawaited(_cannot()),
        icon: const Icon(Icons.block, size: 18),
        label: const Text("I can't on any day"),
      ),
      actions: [
        FilledButton(
          onPressed: isBusy || _own.isAnswered && !_own.hasChanges
              ? null
              : () => unawaited(_save()),
          child: Text(isBusy ? 'Saving…' : 'Save'),
        ),
      ],
    );
  }

  /// Chooses from [from] to [to], on one day.
  void _choose(Slot from, Slot to) {
    final last = to.day == from.day ? to.at : from.at;
    setState(
      () => _chosen = from.at <= last
          ? Stretch(from.day, from.at, last + 1)
          : Stretch(from.day, last, from.at + 1),
    );
  }

  /// A press beside what is chosen makes it longer.
  void _chooseMore(Slot slot) {
    final chosen = _chosen;
    final isBeside =
        chosen != null &&
        chosen.day == slot.day &&
        (slot.at == chosen.to || slot.at == chosen.from - 1);
    setState(
      () => _chosen = !isBeside
          ? Stretch(slot.day, slot.at, slot.at + 1)
          : slot.at == chosen.to
          ? Stretch(slot.day, chosen.from, slot.at + 1)
          : Stretch(slot.day, slot.at, chosen.to),
    );
  }

  Widget _noAnswers(bool isOver) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          const Icon(freeIcon, size: 30),
          const Text(
            'No answers yet',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          if (!isOver) ...[
            const Muted('Whoever is first starts it.', size: 15),
            FilledButton(
              onPressed: () => setState(() => _isEveryone = false),
              child: const Text('Mark your times'),
            ),
          ],
        ],
      ),
    ),
  );

  _Parts _everyone(
    FreeTimes times,
    DayTable table,
    _Shape shape,
    DateTime now,
  ) {
    final days = times.days, answers = times.answers;
    if (times.areAnswersDeleted) {
      return _Parts(
        main: Muted(
          'This was for ${daysText(days)}. The answers are deleted.',
          size: 16,
        ),
      );
    }
    if (answers.isEmpty) return _Parts(main: _noAnswers(times.isOver(now)));
    final best = bestTimes(days, answers, now: now);
    final chosen = _chosen ?? best.firstOrNull;
    final counts = countsOf(days, answers);
    final most = counts
        .expand((day) => day)
        .fold(0, (most, one) => one.free > most ? one.free : most);
    String label(Slot slot) {
      final (:free, :ifNeedBe) = counts[slot.day][slot.at];
      return countText(free, ifNeedBe);
    }

    Widget box(Slot slot, [Widget? time]) => CountBox(
      counts[slot.day][slot.at],
      most: most,
      isChosen: chosen?.has(slot) ?? false,
      time: time,
    );
    final isGrid = shape == _Shape.grid;
    final hours = isGrid
        ? TimeGrid(
            table: table,
            labelOf: label,
            cell: (_, slot) => box(slot),
            onStroke: (from, to, {required isNew}) => _choose(from, to),
          )
        : TimeButtons(
            table: table,
            labelOf: label,
            look: (_, slot, time) => box(slot, time),
            onPress: _chooseMore,
          );
    final about = [
      ..._suits(times, best, chosen),
      if (chosen != null) ..._whoCan(times, chosen),
    ];
    final start = chosen == null ? null : days[chosen.day].at(chosen.from);
    final mayPlan =
        times.event == null &&
        start != null &&
        !start.isBefore(now) &&
        _session.showsEvents;
    return _Parts(
      main: isGrid
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Flexible(child: hours),
                const _Legend(),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                ...about,
                if (_showsAll) ...[
                  hours,
                  const _Legend(),
                ] else
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => setState(() => _showsAll = true),
                      child: const Text(
                        'Show all days and hours',
                        style: TextStyle(
                          fontSize: 16,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
                if (mayPlan && !_session.canPlanEvents) _needsPermission,
              ],
            ),
      beside: isGrid
          ? [...about, if (mayPlan && !_session.canPlanEvents) _needsPermission]
          : const [],
      actions: [
        if (start != null)
          OutlinedButton.icon(
            onPressed: () => unawaited(_copy(start)),
            icon: const Icon(Icons.copy_outlined, size: 18),
            label: const Text('Copy the time'),
          ),
        if (mayPlan && _session.canPlanEvents)
          FilledButton.icon(
            onPressed: () => unawaited(_plan(times, chosen!)),
            icon: const Icon(Icons.event_outlined, size: 18),
            label: Text(
              'Plan it for ${dayText(start).split(',').first}, '
              '${clockText(context, start)}…',
            ),
          ),
      ],
    );
  }

  Widget get _needsPermission => _info(
    'Only people with the permission to plan events can plan it.',
    icon: Icons.lock_outline,
  );

  List<Widget> _suits(FreeTimes times, List<Stretch> best, Stretch? chosen) {
    final days = times.days, answers = times.answers;
    if (best.isEmpty) {
      return [_info('No time to come is marked as free yet.')];
    }
    final first = WhoCan(answers, best.first);
    final isForAll = first.free.length + first.ifNeedBe == answers.length;
    return [
      if (!isForAll)
        _Block(
          title: 'No time suits all ${answers.length}',
          text:
              '${dayText(days[best.first.day].startsAt).split(',').first} from '
              '${clockText(context, days[best.first.day].at(best.first.from))} '
              'suits ${first.free.length}.',
        ),
      const _Heading('Suits most'),
      for (final time in best)
        _BestTime(
          title: timeText(context, days, time, withDate: true),
          text: _bestText(days, answers, time),
          isChosen: time == chosen,
          onPressed: () => setState(() => _chosen = time),
        ),
    ];
  }

  String _bestText(
    List<AskedDay> days,
    List<FreeAnswer> answers,
    Stretch time,
  ) {
    final who = WhoCan(answers, time);
    // A single one can be named, with their part.
    return switch (who.partly) {
      [final one] when !one.isWhole && one.when != null =>
        '${who.free.length} free, ${_nameOf(one.who)} '
            '${partText(context, days, time, one).replaceFirst('if need be, ', '')}'
            '${one.isIfNeedBe ? ' if need be' : ''}',
      _ => countText(who.free.length, who.ifNeedBe),
    };
  }

  String _nameOf(FreeAnswer answer) =>
      answer.id == _session.account.id ? 'you' : answer.name;

  Widget _person(FreeAnswer answer, {String? detail}) => MergeSemantics(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        PersonPicture(id: answer.id, name: answer.name, size: 24),
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: answer.id == _session.account.id ? 'You' : answer.name,
                  style: TextStyle(
                    color: context.palette.roleOnMain(
                      _session.colourRoleOf(answer.id)?.color,
                    ),
                  ),
                ),
                if (detail != null)
                  TextSpan(
                    text: '  $detail',
                    style: TextStyle(
                      fontSize: 14,
                      color: context.palette.muted,
                    ),
                  ),
              ],
            ),
            style: const TextStyle(fontSize: 15),
          ),
        ),
      ],
    ),
  );

  List<Widget> _whoCan(FreeTimes times, Stretch time) {
    final who = WhoCan(times.answers, time);
    final answered = {for (final answer in times.answers) answer.id};
    final missing = [
      for (final id in _session.channelPeople.of(_channelId) ?? <String>{})
        if (!answered.contains(id) && _session.memberOf(id) != null)
          id == _session.account.id ? 'you' : _session.nameOf(id),
    ]..sort();
    return [
      const Divider(height: 1),
      Semantics(
        liveRegion: true,
        child: _Heading(timeText(context, times.days, time)),
      ),
      Wrap(
        spacing: 24,
        runSpacing: 6,
        children: [for (final one in who.free) _person(one)],
      ),
      for (final one in who.partly)
        _person(one.who, detail: partText(context, times.days, time, one)),
      if (who.free.isEmpty && who.partly.isEmpty)
        const Muted('Nobody marked this time.', size: 15),
      if (missing.isNotEmpty) Muted('No answer yet from ${namesText(missing)}'),
    ];
  }

  _Shape _shape({required bool isPhone}) {
    if (widget.isList || MediaQuery.accessibleNavigationOf(context)) {
      return _Shape.list;
    }
    return isPhone || defaultTargetPlatform == TargetPlatform.android
        ? _Shape.buttons
        : _Shape.grid;
  }

  Widget _waiting(String text, {bool canTry = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: canTry
        ? Note(
            title: 'The answers could not be loaded.',
            text: text,
            action: OutlinedButton(
              onPressed: () => unawaited(_own.load()),
              child: const Text('Try again'),
            ),
          )
        : Center(child: Text(text)),
  );

  @override
  Widget build(BuildContext context) => EventClock(
    events: _session.events,
    builder: (context, now) => ListenableBuilder(
      listenable: Listenable.merge([_own, _session, _session.channelPeople]),
      builder: (context, _) {
        final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
        final loaded = _own.times;
        final times = loaded == null ? null : _withoutGone(loaded);
        final table = times == null ? null : DayTable(times.days);
        final shape = _shape(isPhone: isPhone);
        // Nobody can answer any more after the last day.
        final isEveryone = _isEveryone || (times?.isOver(now) ?? false);
        final _Parts parts;
        if (_own.isGone) {
          parts = _Parts(main: _waiting('Somebody deleted this question.'));
        } else if (times == null || table == null) {
          parts = _Parts(
            main: switch (_own.problem) {
              final problem? => _waiting(problem, canTry: true),
              null => _waiting('Loading…'),
            },
          );
        } else {
          parts = isEveryone
              ? _everyone(times, table, shape, now)
              : _yours(table, shape);
        }
        final tabs = times == null || _own.isGone || times.isOver(now)
            ? null
            : DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: context.palette.line),
                  ),
                ),
                child: Wrap(
                  children: [
                    PageTab(
                      text: 'Your times',
                      isOpen: !isEveryone,
                      onTap: () => setState(() => _isEveryone = false),
                    ),
                    PageTab(
                      text: 'Everyone',
                      isOpen: isEveryone,
                      onTap: () => setState(() => _isEveryone = true),
                    ),
                  ],
                ),
              );
        final title = titleOf(context, _session, widget.message);
        final by = widget.message.authorId == _session.account.id
            ? 'you'
            : widget.message.authorName;
        final about =
            'Asked by $by in ${_channelName()}. Times are in your time zone';
        return isPhone
            ? CallWindow(
                title: title,
                before: parts.before,
                actions: parts.actions,
                children: [
                  Muted(about),
                  ?tabs,
                  ?parts.above,
                  if (!isEveryone) ...parts.beside,
                  parts.main,
                  if (isEveryone) ...parts.beside,
                ],
              )
            : _WideWindow(
                title: title,
                about: about,
                tabs: tabs,
                parts: parts,
                isGrid: shape == _Shape.grid && parts.beside.isNotEmpty,
              );
      },
    ),
  );
}

enum _Shape { grid, buttons, list }

/// What one tab puts into the window.
class _Parts {
  const _Parts({
    required this.main,
    this.above,
    this.beside = const [],
    this.before,
    this.actions = const [],
  });

  final Widget main;
  final Widget? above;
  final List<Widget> beside;
  final Widget? before;
  final List<Widget> actions;
}

class _WideWindow extends StatelessWidget {
  const _WideWindow({
    required this.title,
    required this.about,
    required this.tabs,
    required this.parts,
    required this.isGrid,
  });

  final String title;
  final String about;
  final Widget? tabs;
  final _Parts parts;

  /// Whether the grid scrolls by itself, with the rest beside it.
  final bool isGrid;

  @override
  Widget build(BuildContext context) {
    final beside = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: parts.beside,
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 980,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, style: windowTitle(context)),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Muted(about),
              const SizedBox(height: 8),
              ?tabs,
              const SizedBox(height: 14),
              Flexible(
                child: isGrid
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: parts.main),
                          const SizedBox(width: 24),
                          SizedBox(
                            width: 290,
                            child: SingleChildScrollView(child: beside),
                          ),
                        ],
                      )
                    : SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 14,
                          children: [
                            ?parts.above,
                            if (parts.beside.isNotEmpty) beside,
                            parts.main,
                          ],
                        ),
                      ),
              ),
              if (parts.before != null || parts.actions.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(
                  alignment: parts.before == null
                      ? WrapAlignment.end
                      : WrapAlignment.spaceBetween,
                  spacing: 10,
                  runSpacing: 10,
                  children: [?parts.before, ...parts.actions],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      text,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
    ),
  );
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => const Muted(
    'The number says how many are free. +1 is one more if need be.',
  );
}

class _Block extends StatelessWidget {
  const _Block({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.palette.line.withValues(alpha: 0.35),
      borderRadius: context.palette.corners,
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        const Icon(Icons.info_outline, size: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [_Heading(title), Muted(text, size: 15)],
          ),
        ),
      ],
    ),
  );
}

/// A frame around something to choose, thicker when it is chosen.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.isChosen,
    required this.onPressed,
    required this.child,
  });

  final bool isChosen;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      button: true,
      selected: isChosen,
      child: Material(
        type: MaterialType.transparency,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners,
          side: isChosen
              ? BorderSide(color: palette.warning, width: 2)
              : BorderSide(color: palette.muted),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.mark,
    required this.isChosen,
    required this.onPressed,
  });

  final FreeMark mark;
  final bool isChosen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => _Choice(
    isChosen: isChosen,
    onPressed: onPressed,
    child: Row(
      spacing: 8,
      children: [
        SizedBox.square(dimension: 20, child: MarkBox(mark)),
        Expanded(
          child: Text(
            markText(mark),
            style: TextStyle(
              fontSize: 15,
              fontWeight: isChosen ? FontWeight.bold : null,
            ),
          ),
        ),
      ],
    ),
  );
}

class _BestTime extends StatelessWidget {
  const _BestTime({
    required this.title,
    required this.text,
    required this.isChosen,
    required this.onPressed,
  });

  final String title;
  final String text;
  final bool isChosen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => _Choice(
    isChosen: isChosen,
    onPressed: onPressed,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        Muted(text),
      ],
    ),
  );
}
