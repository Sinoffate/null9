import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/file_saver.dart';
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../tasks/task.dart' show longestTask;
import '../tasks/task_fields.dart';
import '../tasks/tasks_view.dart' show taskIcon;
import '../theme/palette.dart';
import 'incident.dart';
import 'incident_parts.dart';
import 'incident_words.dart';
import 'timeline_entries.dart';
import 'write_up.dart';
import 'write_up_draft.dart';

/// Has the person write what happened in [channel]. [incident] is over once that is posted or
/// saved, and not before.
Future<void> writeItUp(
  BuildContext context,
  Session session,
  Channel channel,
  Incident incident, {
  FileSaver saver = const SystemFileSaver(),
}) => showCallWindow<void>(
  context,
  _WriteUpWindow(
    session: session,
    settings: CallPlaces.of(context).settings,
    serverId: session.serverId!,
    channel: channel,
    incident: incident,
    saver: saver,
  ),
  keepsCall: true,
);

class _WriteUpWindow extends StatefulWidget {
  const _WriteUpWindow({
    required this.session,
    required this.settings,
    required this.serverId,
    required this.channel,
    required this.incident,
    required this.saver,
  });

  final Session session;
  final Settings settings;
  final String serverId;

  /// The text channel where people sorted it out.
  final Channel channel;
  final Incident incident;
  final FileSaver saver;

  @override
  State<_WriteUpWindow> createState() => _WriteUpWindowState();
}

class _WriteUpWindowState extends State<_WriteUpWindow> {
  late final WriteUpDraft _draft = _session.incidents.drafts.putIfAbsent(
    widget.incident.id,
    () =>
        WriteUpDraft()
          ..channelId = widget.settings.choice<String>(_lastChannel),
  );
  late final _text = TextEditingController(text: _draft.text);

  /// How long it took changes each minute.
  late final Timer _minutes;

  /// The channel whose people are known or asked for.
  String? _asked;
  bool _isBusy = false;
  WriteUpProblem? _problem;

  Session get _session => widget.session;
  String get _lastChannel => 'incidents.posted_in.${widget.serverId}';

  @override
  void initState() {
    super.initState();
    _session.incidents.show(widget.incident.id);
    _session.channelPeople
      ..addListener(_onPeople)
      ..show(widget.channel.id);
    _ask(_target?.id);
    _minutes = Timer.periodic(
      const Duration(minutes: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _session.incidents.hide(widget.incident.id);
    _ask(null);
    _session.channelPeople
      ..removeListener(_onPeople)
      ..hide(widget.channel.id);
    _minutes.cancel();
    _text.dispose();
    super.dispose();
  }

  /// Where it can be posted. Nobody reads it where it was sorted out.
  List<Channel> get _channels => [
    for (final channel
        in _session.loadedServer(widget.serverId)?.channels ??
            const <Channel>[])
      if (channel.kind == ChannelKind.text &&
          channel.may('send_messages') &&
          _session.incidentOf(channel) == null &&
          !_session.needsForm(channel))
        channel,
  ];

  /// Null if none is picked, or if the last one is gone.
  Channel? get _target =>
      _channels.where((channel) => channel.id == _draft.channelId).firstOrNull;

  void _ask(String? channelId) {
    if (channelId == _asked) return;
    final old = _asked;
    _asked = channelId;
    if (channelId != null) _session.channelPeople.show(channelId);
    if (old != null) _session.channelPeople.hide(old);
  }

  /// Nobody can have a task in a channel that they can't see.
  void _onPeople() {
    final seers = switch (_asked) {
      final id? => _session.channelPeople.of(id),
      null => null,
    };
    setState(() {
      if (seers == null) return;
      for (final task in _draft.tasks) {
        if (!task.isMade && !seers.contains(task.person?.id)) {
          task.person = null;
        }
      }
    });
  }

  void _pick(Channel channel) {
    _draft.channelId = channel.id;
    _ask(channel.id);
    _onPeople();
  }

  /// How many more people read it in [target]. Null while that is not known.
  int? _newReaders(Channel target) {
    final people = _session.channelPeople;
    final there = people.of(target.id);
    final here = people.of(widget.channel.id);
    return there == null || here == null ? null : there.difference(here).length;
  }

  bool _hasFailed(Channel target) =>
      _session.channelPeople.hasFailed(target.id) ||
      _session.channelPeople.hasFailed(widget.channel.id);

  Future<void> _do(Future<bool> Function() what) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    WriteUpProblem? problem;
    var isDone = false;
    try {
      isDone = await what();
    } on WriteUpProblem catch (error) {
      problem = error;
    }
    final isTooLate = problem?.step == WriteUpStep.over;
    if (isTooLate) _session.incidents.changed(widget.incident.id);
    // Nothing is left to do with it then, also if this breaks once more.
    if (isDone || isTooLate && _draft.isPosted) {
      _session.incidents.drafts.remove(widget.incident.id);
    }
    if (!mounted) return;
    if (isDone) return Navigator.pop(context);
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  Future<void> _post(Channel target) => _do(() async {
    _draft.channelId = target.id;
    await _draft.post(_session, widget.channel, widget.incident);
    widget.settings.setChoice(_lastChannel, target.id);
    return true;
  });

  Future<void> _save(IncidentTimeline timeline) {
    final has24Hours = MediaQuery.alwaysUse24HourFormatOf(context);
    return _do(
      () => _draft.save(
        _session,
        widget.channel,
        timeline,
        widget.saver,
        has24Hours: has24Hours,
      ),
    );
  }

  Future<void> _addTask() async {
    final task = await showCallWindow<LeftTask>(
      context,
      _TaskWindow(session: _session, channel: _target),
      keepsCall: true,
    );
    if (task != null && mounted) setState(() => _draft.tasks.add(task));
  }

  Widget _fact(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      Icon(icon, size: 18),
      Flexible(child: Text(text)),
    ],
  );

  Widget _task(LeftTask task) {
    final muted = context.palette.muted;
    return Row(
      spacing: 10,
      children: [
        const Icon(taskIcon, size: 18),
        Expanded(child: Text(task.title)),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 140),
          child: Text(
            task.person?.name ?? 'Nobody has it',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: muted),
          ),
        ),
        if (task.isMade)
          const SizedBox(width: 48, height: 48)
        else
          IconButton(
            tooltip: 'Leave out "${task.title}"',
            onPressed: _isBusy
                ? null
                : () => setState(() => _draft.tasks.remove(task)),
            icon: const Icon(Icons.close, size: 18),
          ),
      ],
    );
  }

  Widget? _readers(Channel target) {
    final count = _newReaders(target);
    final text = switch (count) {
      0 => null,
      1 => "1 person who can't see this channel will read it",
      final count? => "$count people who can't see this channel will read it",
      null when _hasFailed(target) =>
        "People who can't see this channel may read it",
      null => 'Looking who can read it there…',
    };
    if (text == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        liveRegion: true,
        child: Row(
          spacing: 8,
          children: [
            const Icon(Icons.visibility_outlined, size: 18),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }

  Widget _wentWrong(
    WriteUpProblem problem, {
    required VoidCallback? again,
    required VoidCallback? save,
  }) {
    if (problem.step == WriteUpStep.over) {
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: StateCard(
          icon: brokenIcon,
          title: problem.message,
          text: _draft.isPosted
              ? 'Yours is posted too, so there are two write-ups now.'
              : _draft.isSettled
              ? 'Yours may be posted too, because the connection broke off.'
              : 'Nothing was posted. You can still save yours as a file.',
          isLive: true,
        ),
      );
    }
    final (title, more) = switch (problem.step) {
      WriteUpStep.message => (
        'The write-up was not posted',
        ' Your text is kept here.',
      ),
      WriteUpStep.tasks => (
        'The write-up is posted, but not all tasks are made',
        '',
      ),
      WriteUpStep.file => ('The file could not be saved', ''),
      WriteUpStep.end => (
        _draft.isPosted
            ? 'The write-up is posted, but this is still open'
            : 'The file is saved, but this is still open',
        '',
      ),
      WriteUpStep.over => (problem.message, ''),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: StateCard(
        icon: brokenIcon,
        title: title,
        text: '${problem.message}$more',
        isLive: true,
        actions: [
          FilledButton(onPressed: again, child: const Text('Try again')),
          if (problem.step == WriteUpStep.message)
            OutlinedButton.icon(
              onPressed: save,
              icon: const Icon(Icons.download, size: 18),
              label: const Text('Save as a file'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_session, _session.incidents]),
    builder: (context, _) => _window(context),
  );

  Widget _window(BuildContext context) {
    final palette = context.palette;
    final incident = widget.incident;
    final timeline = _session.incidents.of(incident.id);
    final target = _target;
    final inCharge = (timeline?.incident ?? incident).inChargeName;
    final now = DateTime.now();
    final isOver = timeline?.incident.isOver ?? false;
    // Someone else can be faster while this one still writes.
    final other = timeline == null || _isBusy || _draft.isSettled
        ? null
        : _session.endedByOther(timeline);
    final problem = other == null
        ? _problem
        : WriteUpProblem(
            WriteUpStep.over,
            '$other already said that it works again',
          );
    final isReady =
        !_isBusy &&
        !(isOver && problem?.step == WriteUpStep.over) &&
        target != null &&
        (_newReaders(target) != null || _hasFailed(target));
    final post = isReady ? () => unawaited(_post(target)) : null;
    final save = _isBusy || timeline == null
        ? null
        : () => unawaited(_save(timeline));
    final again = switch (problem?.step) {
      WriteUpStep.file => save,
      WriteUpStep.end when !_isBusy && !_draft.isPosted => () => unawaited(
        _do(() async {
          await _draft.endSaved(_session, incident);
          return true;
        }),
      ),
      _ => post,
    };
    return CallWindow(
      title: 'It works again',
      width: 550,
      before: OutlinedButton.icon(
        onPressed: save,
        icon: const Icon(Icons.download, size: 18),
        label: const Text('Save as a file'),
      ),
      atTop: IconButton(
        tooltip: 'Save as a file',
        onPressed: save,
        icon: const Icon(Icons.download),
      ),
      actions: [
        OutlinedButton(
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          child: const Text('Not yet'),
        ),
        FilledButton(onPressed: post, child: const Text('Post it')),
      ],
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 18,
              runSpacing: 8,
              children: [
                _fact(
                  Icons.schedule,
                  spanText(
                    incident.beganAt,
                    timeline?.incident.endedAt ?? now,
                    now: now,
                    saysToday: false,
                    has24Hours: MediaQuery.alwaysUse24HourFormatOf(context),
                  ),
                ),
                if (inCharge != null)
                  _fact(leadingIcon, '$inCharge was in charge'),
              ],
            ),
            const FieldLabel('What happened'),
            Semantics(
              label: 'What happened',
              child: TextField(
                controller: _text,
                autofocus: true,
                enabled: !_isBusy,
                minLines: 2,
                maxLines: 10,
                textCapitalization: TextCapitalization.sentences,
                keyboardType: TextInputType.multiline,
                inputFormatters: const [TaskLimit(longestText)],
                onChanged: (text) => _draft.text = text,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.only(left: 14, right: 6),
              constraints: const BoxConstraints(minHeight: 44),
              decoration: BoxDecoration(
                border: Border.all(color: palette.line),
                borderRadius: palette.corners,
              ),
              child: Row(
                spacing: 10,
                children: [
                  const Icon(timelineIcon, size: 18),
                  Expanded(
                    child: Text(switch (timeline?.entries.length) {
                      null => 'The timeline',
                      1 => 'The timeline, 1 entry',
                      final count => 'The timeline, $count entries',
                    }),
                  ),
                  TextButton(
                    onPressed: timeline == null
                        ? null
                        : () => unawaited(
                            showCallWindow<void>(
                              context,
                              _EntriesWindow(
                                session: _session,
                                channel: widget.channel,
                                incidentId: incident.id,
                              ),
                              keepsCall: true,
                            ),
                          ),
                    child: const Text('Change'),
                  ),
                ],
              ),
            ),
            const FieldLabel('What is left to do'),
            for (final task in _draft.tasks) _task(task),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: _isBusy ? null : () => unawaited(_addTask()),
                child: const Text('Add a task'),
              ),
            ),
            const FieldLabel('Post it in'),
            FieldMenu(
              label: 'Post it in',
              value: target?.name ?? 'Pick a channel',
              // It can't be in two places.
              isEnabled: !_isBusy && !_draft.isSettled,
              children: [
                for (final channel in _channels)
                  MenuRow(
                    icon: Icons.tag,
                    text: channel.name,
                    onPressed: () => _pick(channel),
                  ),
              ],
            ),
            if (target != null) ?_readers(target),
            if (problem != null) _wentWrong(problem, again: again, save: save),
          ],
        ),
      ],
    );
  }
}

/// Everything in the timeline, to correct an entry or leave it out.
class _EntriesWindow extends StatelessWidget {
  const _EntriesWindow({
    required this.session,
    required this.channel,
    required this.incidentId,
  });

  final Session session;
  final Channel channel;
  final String incidentId;

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'The timeline',
    close: 'Close',
    children: [
      ListenableBuilder(
        listenable: session.incidents,
        builder: (context, _) => switch (session.incidents.of(incidentId)) {
          final timeline? => TimelineEntries(
            session: session,
            channel: channel,
            timeline: timeline,
          ),
          null => const Text('The timeline could not be loaded.'),
        },
      ),
    ],
  );
}

/// Asks for something that is left to do. Nobody else hears of it before it is posted.
class _TaskWindow extends StatefulWidget {
  const _TaskWindow({required this.session, required this.channel});

  final Session session;

  /// Where the task will be. Null while no channel is picked.
  final Channel? channel;

  @override
  State<_TaskWindow> createState() => _TaskWindowState();
}

class _TaskWindowState extends State<_TaskWindow> {
  final _title = TextEditingController();
  TaskPerson _person;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _add() {
    final title = _title.text.trim();
    if (title.isNotEmpty) Navigator.pop(context, LeftTask(title, _person));
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Add a task',
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _title.text.trim().isEmpty ? null : _add,
        child: const Text('Add it'),
      ),
    ],
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const FieldLabel('What is to be done'),
          Semantics(
            label: 'What is to be done',
            child: TextField(
              controller: _title,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                FilteringTextInputFormatter.singleLineFormatter,
                const TaskLimit(longestTask),
              ],
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _add(),
            ),
          ),
          const FieldLabel('Who does it'),
          PersonField(
            session: widget.session,
            channel: widget.channel,
            person: _person,
            onChosen: (person) => setState(() => _person = person),
          ),
        ],
      ),
    ],
  );
}
