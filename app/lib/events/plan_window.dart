import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../free_times/free_times.dart';
import '../free_times/free_words.dart' show namesText;
import '../permissions/parts.dart';
import '../players/player_ask.dart';
import '../players/players_draft.dart';
import '../players/saved_spots.dart';
import '../profiles/person_picture.dart';
import '../random_id.dart';
import '../screens/call_places.dart';
import '../screens/mentions.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../times/moment.dart';
import 'event_words.dart';
import 'planned_event.dart';
import 'stream_plans.dart';

/// A time that people found together, to plan an event for it.
class FoundTime {
  const FoundTime({
    required this.messageId,
    required this.times,
    required this.start,
    required this.end,
  });

  /// The message that asked when people are free.
  final String messageId;

  /// With all answers.
  final FreeTimes times;
  final DateTime start, end;
}

/// Plans an event or a stream on the server on screen, or changes [before]. Answers whether the person did.
Future<bool> showPlanWindow(
  BuildContext context,
  Session session, {
  PlannedEvent? before,
  FoundTime? from,
  bool isStream = false,
}) async {
  final isDone = await showCallWindow<bool>(
    context,
    PlanWindow(
      session: session,
      before: before,
      from: from,
      isStream: before?.isStream ?? isStream,
    ),
    // That would lose what was typed.
    closesBeside: false,
  );
  return isDone ?? false;
}

class PlanWindow extends StatefulWidget {
  const PlanWindow({
    super.key,
    required this.session,
    this.before,
    this.from,
    this.isStream = false,
  });

  final Session session;

  /// Null for a new event.
  final PlannedEvent? before;
  final bool isStream;

  /// What people answered, if the event comes from that.
  final FoundTime? from;

  @override
  State<PlanWindow> createState() => _PlanWindowState();
}

class _PlanWindowState extends State<PlanWindow> {
  /// These are as on the server.
  static const _longestTitle = 100, _longestWords = 1000;
  static const _longestEvent = Duration(days: 7);
  static const _mostInSpots = 100;

  late final String _serverId = widget.session.serverId!;
  late final _title = TextEditingController(
    text:
        widget.before?.title ??
        switch (widget.from) {
          // Everyone reads it, wherever they are.
          final from? => withoutMomentMarks(
            readMentions(from.times.title, _session.usernameOf),
          ),
          null => null,
        },
  );
  late final _words = TextEditingController(text: widget.before?.words);
  late DateTime _start =
      widget.before?.startsAt ?? widget.from?.start ?? _firstStart();
  late DateTime? _end = widget.before?.endsAt ?? widget.from?.end;
  late String? _channelId = widget.before?.channelId ?? _firstChannel();

  /// The text channel to post it in. Null for none.
  late String? _postIn = widget.before?.post?.channelId;

  /// Empty without spots.
  late List<NewSpot> _spots = [..._spotsBefore];
  late final List<NewSpot> _spotsBefore = [
    for (final spot in widget.before?.spots ?? const <Spot>[])
      (id: spot.id, name: spot.name, places: spot.places),
  ];

  /// So that it is seen when the start passes while the window is open.
  late final Timer _clock;

  /// What was sent with [_nonce], so that trying the same again plans it once only.
  String? _sent;
  String _nonce = randomId();
  bool _isBusy = false;
  String? _problem;

  Session get _session => widget.session;
  bool get _isStream => widget.isStream;

  /// For a stream, those where this person may stream. The server decides for someone who
  /// changes that of another person.
  List<Channel> get _channels =>
      _isStream &&
          (widget.before == null ||
              widget.before!.madeBy == _session.account.id)
      ? channelsForStreamPlans(_session)
      : _session.channelsForEvents;

  /// Another one more would be too many.
  bool get _isFull =>
      _isStream && widget.before == null && hasMostStreamPlans(_session);
  DateTime get _now => _session.events.now();

  /// The next evening.
  DateTime _firstStart() {
    final now = _now;
    final isLate = now.hour >= 19;
    return DateTime(now.year, now.month, now.day + (isLate ? 1 : 0), 20);
  }

  /// The channel of the call that the person is in, or the first one.
  String? _firstChannel() {
    final channels = _channels;
    return (channels
                .where((one) => one.id == _session.callChannel?.id)
                .firstOrNull ??
            channels.firstOrNull)
        ?.id;
  }

  @override
  void initState() {
    super.initState();
    _showPeople(_channelId, null);
    _clock = Timer.periodic(
      const Duration(seconds: 30),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _showPeople(null, _channelId);
    _clock.cancel();
    _title.dispose();
    _words.dispose();
    super.dispose();
  }

  /// Looks who can see one voice channel, and no longer who can see the other one.
  void _showPeople(String? channelId, String? before) {
    if (widget.from == null) return;
    if (channelId != null) _session.channelPeople.show(channelId);
    if (before != null) _session.channelPeople.hide(before);
  }

  void _choosePlace(String? id) => setState(() {
    _showPeople(id, _channelId);
    _channelId = id;
  });

  /// Who comes at once, because they said that they are free.
  Widget _comers(FreeTimes times, Channel? place) {
    final (:coming, :asked) = whoComes(times, _start, _end);
    final viewers = _session.channelPeople.of(place?.id ?? '');
    bool sees(FreeAnswer one) => viewers?.contains(one.id) ?? true;
    final there = coming.where(sees).toList();
    final others = [...coming, ...asked].where((one) => !sees(one)).length;
    final maybe = [
      for (final one in asked)
        if (sees(one)) one.id == _session.account.id ? 'you' : one.name,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(
          there.isEmpty
              ? 'Nobody said that they are free for all of this time.'
              : 'They are coming, because they said they can',
          style: const TextStyle(fontSize: 15),
        ),
        if (there.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final one in there)
                Tooltip(
                  message: one.name,
                  child: PersonPicture(
                    id: one.id,
                    name: one.name,
                    size: 30,
                    takesFocus: false,
                  ),
                ),
            ],
          ),
        Muted(
          [
            if (maybe.isNotEmpty)
              '${namesText(maybe)} can if need be, and can say yes on the event.',
            if (others > 0)
              "$others of those who can don't see ${place?.name}, so they are "
                  'not put down.',
            if (there.isNotEmpty) 'Everyone can say no on the event.',
          ].join(' '),
        ),
      ],
    );
  }

  Future<DateTime?> _pickDay(
    DateTime day, {
    required DateTime first,
    required DateTime last,
    required String help,
  }) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: day.isBefore(first)
          ? first
          : day.isAfter(last)
          ? last
          : day,
      firstDate: first,
      lastDate: last,
      helpText: help,
    );
    return picked == null || !mounted
        ? null
        : DateTime(picked.year, picked.month, picked.day, day.hour, day.minute);
  }

  Future<DateTime?> _pickTime(DateTime day, {required String help}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(day),
      helpText: help,
    );
    return picked == null || !mounted
        ? null
        : DateTime(day.year, day.month, day.day, picked.hour, picked.minute);
  }

  /// Moves the end along.
  void _setStart(DateTime? start) {
    if (start == null) return;
    setState(() {
      _end = _end?.add(start.difference(_start));
      _start = start;
    });
  }

  Future<void> _pickStartDay() async {
    final now = _now;
    _setStart(
      await _pickDay(
        _start,
        first: _start.isBefore(now) ? _start : now,
        last: DateTime(now.year, now.month, now.day + 364),
        help: 'Day',
      ),
    );
  }

  Future<void> _pickEndDay() async {
    final end = await _pickDay(
      _end!,
      first: _start,
      last: _start.add(_longestEvent),
      help: 'Day of the end',
    );
    if (end != null) setState(() => _end = end);
  }

  /// A time before the start is one on the next day.
  Future<void> _pickEndTime() async {
    final end = await _pickTime(_end!, help: 'Ends');
    if (end == null) return;
    setState(() {
      _end = end.isAfter(_start) || !DateUtils.isSameDay(end, _start)
          ? end
          : DateTime(end.year, end.month, end.day + 1, end.hour, end.minute);
    });
  }

  String? get _startProblem =>
      _start == widget.before?.startsAt || _start.isAfter(_now)
      ? null
      : 'This time has passed.';

  String? get _endProblem => switch (_end) {
    final end? when !end.isAfter(_start) => 'The end is before the start.',
    final end? when end.difference(_start) > _longestEvent =>
      'An event lasts up to 7 days.',
    _ => null,
  };

  bool get _hasSpots => !_isStream && _session.hasSpots;
  String? get _spotsProblem =>
      _spots.isEmpty ? null : spotsProblem(_spots, most: _mostInSpots);

  Future<void> _save() async {
    if (_isBusy) return;
    final plan = EventPlan(
      title: _title.text.trim(),
      words: _words.text.trim(),
      startsAt: _start,
      endsAt: _end,
      channelId: _channelId!,
      isStream: _isStream,
      fromMessage: widget.from?.messageId,
      postIn: _postIn,
      // Left out, it stays as it is, also where this person can't see it.
      setsPost: _postIn != widget.before?.post?.channelId,
      // The same for these. An older server doesn't know them.
      spots: listEquals(trimmedSpots(_spots), _spotsBefore)
          ? null
          : trimmedSpots(_spots),
    );
    final content = plan.toJson().toString();
    if (_sent != null && _sent != content) _nonce = randomId();
    _sent = content;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      if (widget.before case final before?) {
        await _session.events.change(_serverId, before.id, plan);
      } else {
        await _session.events.plan(_serverId, plan, nonce: _nonce);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _problem = error.message;
      });
    }
  }

  List<Widget> _fields(BuildContext context, List<Channel> channels) {
    final now = _now;
    final place = channels.where((one) => one.id == _channelId).firstOrNull;
    final end = _end;
    final before = widget.before?.post?.channelId;
    // It stays where it is, even if this person may no longer write there.
    final posts = [
      ..._session.channelsForPosts,
      if (_session.channelHere(before) case final channel?
          when !channel.may('send_messages'))
        channel,
    ];
    final postIn = posts.any((one) => one.id == _postIn) ? _postIn : null;
    return [
      if (_isFull)
        const Note(
          icon: Icons.info_outline,
          title: 'You have planned $mostStreamPlans streams.',
          text: 'That is the most at once. Call one off to plan another.',
        ),
      _TextPart(
        label: _isStream ? 'What do you want to stream?' : 'What',
        controller: _title,
        longest: _longestTitle,
        autofocus: widget.before == null,
      ),
      _Pair(
        _PickField(
          label: 'Day',
          value: dayText(_start, now),
          icon: Icons.calendar_today_outlined,
          onPressed: _pickStartDay,
        ),
        _PickField(
          label: 'Starts',
          value: timeOf(context, _start),
          icon: Icons.schedule,
          onPressed: () async =>
              _setStart(await _pickTime(_start, help: 'Starts')),
        ),
      ),
      if (_startProblem case final problem?) Problem(problem),
      if (_isStream)
        ...[]
      else if (end == null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () =>
                setState(() => _end = _start.add(const Duration(hours: 2))),
            icon: const Icon(Icons.add, size: 20),
            label: const Text('Add an end'),
          ),
        )
      else ...[
        _Pair(
          _PickField(
            label: 'Last day',
            value: dayText(end, now),
            icon: Icons.calendar_today_outlined,
            onPressed: _pickEndDay,
          ),
          _PickField(
            label: 'Ends',
            value: timeOf(context, end),
            icon: Icons.schedule,
            onPressed: _pickEndTime,
          ),
        ),
        if (_endProblem case final problem?) Problem(problem),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _end = null),
            icon: const Icon(Icons.close, size: 20),
            label: const Text('Remove the end'),
          ),
        ),
      ],
      DropdownButtonFormField<String>(
        key: ValueKey(place?.id),
        initialValue: place?.id,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: _isStream ? 'Channel' : 'Voice channel',
        ),
        items: [
          for (final one in channels)
            DropdownMenuItem(
              value: one.id,
              child: Text(one.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _choosePlace,
      ),
      if (!_isStream && posts.isNotEmpty)
        DropdownButtonFormField<String?>(
          key: ValueKey('post $postIn'),
          initialValue: postIn,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tell people in'),
          items: [
            const DropdownMenuItem(child: Text('Nobody')),
            for (final one in posts)
              DropdownMenuItem(
                value: one.id,
                child: Text(one.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (id) => setState(() => _postIn = id),
        ),
      if (_hasSpots)
        if (_spots.isEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _isBusy
                  ? null
                  : () => setState(
                      () => _spots = const [(id: null, name: '', places: 1)],
                    ),
              icon: const Icon(Icons.add, size: 20),
              label: const Text('Add spots'),
            ),
          )
        else
          SpotsPart(
            session: _session,
            game: _title.text,
            spots: _spots,
            most: _mostInSpots,
            isEnabled: !_isBusy,
            about: 'Anyone can come without a spot too',
            takenBy: {
              for (final spot in widget.before?.spots ?? const <Spot>[])
                spot.id: spot.people,
            },
            // Nobody loses theirs.
            onRemove:
                (widget.before?.spots ?? const <Spot>[]).any(
                  (spot) => spot.people.isNotEmpty,
                )
                ? null
                : () => setState(() => _spots = const []),
            onChanged: (spots) => setState(() => _spots = spots),
          ),
      if (_spotsProblem case final problem?) Problem(problem),
      if (widget.from case final from?) _comers(from.times, place),
      if (!_isStream)
        _TextPart(
          label: 'More about it',
          controller: _words,
          longest: _longestWords,
          lines: 3,
        ),
      Muted(
        'This is your time. Others see it in theirs.'
        '${place == null
            ? ''
            : _isStream
            ? ' Everyone who can see ${place.name} sees the plan, and whoever '
                  'runs this server can read it.'
            : ' Only people who can see ${place.name} '
                  'see the event.'}',
        size: 15,
      ),
      if (_problem case final problem?) Problem(problem),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _session,
      _session.events,
      _session.channelPeople,
      _title,
    ]),
    builder: (context, _) {
      final channels = _channels;
      final maySave =
          !_isBusy &&
          !_isFull &&
          _title.text.trim().isNotEmpty &&
          _startProblem == null &&
          _endProblem == null &&
          _spotsProblem == null &&
          areNamed(_spots) &&
          // The server on screen can change behind the window.
          _session.serverId == _serverId &&
          channels.any((one) => one.id == _channelId);
      final title = switch ((widget.before, _isStream)) {
        (null, false) => 'Plan an event',
        (null, true) => 'Plan a stream',
        (_, false) => 'Change the event',
        (_, true) => 'Change the stream',
      };
      final fields = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: _fields(context, channels),
      );
      final cancel = OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.from == null ? 'Cancel' : 'Back'),
      );
      final save = FilledButton(
        onPressed: maySave ? _save : null,
        child: Text(widget.before == null ? 'Plan it' : 'Save'),
      );
      if (MediaQuery.sizeOf(context).width >= phoneWidth) {
        return AlertDialog(
          title: Text(title),
          scrollable: true,
          content: SizedBox(width: 450, child: fields),
          actions: [cancel, save],
        );
      }
      return CallWindow(title: title, actions: [save], children: [fields]);
    },
  );
}

/// Two fields side by side, or below each other in large text.
class _Pair extends StatelessWidget {
  const _Pair(this.first, this.second);

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => hasLargeText(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [first, second],
        )
      : Row(
          spacing: 12,
          children: [
            Expanded(child: first),
            Expanded(child: second),
          ],
        );
}

/// Looks like a field, and opens something to pick from.
class _PickField extends StatelessWidget {
  const _PickField({
    required this.label,
    required this.value,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final String value;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '$label, $value',
    excludeSemantics: true,
    onTap: onPressed,
    child: InkWell(
      borderRadius: context.palette.corners,
      onTap: onPressed,
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, suffixIcon: Icon(icon)),
        child: Text(
          value,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16),
        ),
      ),
    ),
  );
}

class _TextPart extends StatelessWidget {
  const _TextPart({
    required this.label,
    required this.controller,
    required this.longest,
    this.lines = 1,
    this.autofocus = false,
  });

  final String label;
  final TextEditingController controller;
  final int longest;
  final int lines;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    minLines: lines,
    maxLines: lines == 1 ? 1 : lines * 2,
    // The server counts characters in another way than people do.
    inputFormatters: [
      TextInputFormatter.withFunction(
        (old, now) => now.text.runes.length > longest ? old : now,
      ),
    ],
    decoration: InputDecoration(labelText: label, alignLabelWithHint: true),
  );
}
