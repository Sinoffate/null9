import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../reports/models.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'history.dart';
import 'log_text.dart' show logPersonName;
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'person_menu.dart';
import 'protection.dart';
import 'ranks.dart';
import 'timeouts.dart';

/// What moderators did about one person, and the reports about them, the newest first. It adds
/// nothing up, and never says whether something was left out.
class PersonHistory extends StatefulWidget {
  const PersonHistory({
    super.key,
    required this.session,
    required this.userId,
    this.name,
  });

  final Session session;
  final String userId;

  /// For someone who is not on the server, until the server says who that is.
  final String? name;

  @override
  State<PersonHistory> createState() => _PersonHistoryState();
}

class _PersonHistoryState extends State<PersonHistory> {
  late final String _serverId = _session.serverId!;
  late Object _version = _versionNow;

  HistoryKind _kind = HistoryKind.everything;
  HistoryMember? _member;

  /// The ban that is on now, for someone who is not on the server.
  Ban? _ban;
  Map<String, LogPerson> _people = const {};
  List<HistoryEvent>? _events;
  bool _hasMore = false;
  bool _isBusy = false;
  String? _problem;
  bool _isRefused = false;

  /// Changes with each load, so that a late answer to an old one is dropped.
  int _attempt = 0;

  Session get _session => widget.session;

  Object get _versionNow => (
    _session.server?.seq,
    _session.memberCount,
    _session.reports.versionOf(_serverId),
  );

  @override
  void initState() {
    super.initState();
    _session.reports.addListener(_refresh);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(PersonHistory old) {
    super.didUpdateWidget(old);
    _refresh();
  }

  @override
  void dispose() {
    _session.reports.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (_version == _versionNow) return;
    _version = _versionNow;
    unawaited(_load());
  }

  /// Loads as many as are on screen, or one page [more].
  Future<void> _load({bool more = false}) async {
    final attempt = ++_attempt;
    final shown = _events ?? const <HistoryEvent>[];
    final wanted = shown.length + (more ? 1 : 0);
    final api = _session.api.permissions;
    setState(() {
      _isBusy = true;
      _problem = null;
      _isRefused = false;
    });
    var found = [if (more) ...shown];
    final people = {if (more) ..._people};
    var hasStartedAgain = false;
    try {
      HistoryPage page;
      var isCut = false;
      while (true) {
        final last = found.lastOrNull?.id;
        page = await api.history(
          _serverId,
          widget.userId,
          kind: _kind,
          before: last,
        );
        if (!mounted || attempt != _attempt) return;
        if (page.events.isEmpty && last != null && !hasStartedAgain) {
          // There were more a moment ago, so [last] is gone. That says nothing about the rest.
          hasStartedAgain = true;
          found = [];
          continue;
        }
        // Gone once more. There may still be older ones.
        isCut = page.events.isEmpty && last != null;
        found.addAll(page.events);
        people.addAll(page.people);
        if (!page.hasMore || found.length >= wanted) break;
      }
      final ban = page.member == null && _may('view_bans')
          ? (await api.bans(_serverId))
                .where((ban) => ban.userId == widget.userId)
                .firstOrNull
          : null;
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _isBusy = false;
        _member = page.member;
        _ban = ban;
        _people = people;
        _events = found;
        _hasMore = page.hasMore || isCut;
      });
    } on ApiException catch (error) {
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _isBusy = false;
        _isRefused = const {
          ApiProblem.forbidden,
          ApiProblem.notFound,
        }.contains(error.problem);
        _problem = error.message;
      });
    }
  }

  bool _may(String permission) =>
      _session.server?.permissions.contains(permission) ?? false;

  String _nameOf(String? id) => switch (id) {
    null => 'a deleted account',
    final id when id == _session.account.id => 'you',
    final id => logPersonName(_session, id, _people[id]),
  };

  String get _name =>
      _session.memberOf(widget.userId)?.displayName ??
      _people[widget.userId]?.displayName ??
      widget.name ??
      'Someone who left';

  Widget _person() {
    final username =
        _session.memberOf(widget.userId)?.username ??
        _people[widget.userId]?.username;
    final isHere = _session.memberOf(widget.userId) != null;
    final ban = isHere ? null : _ban;
    final until = ban?.until;
    return Row(
      spacing: 16,
      children: [
        PersonPicture(
          id: widget.userId,
          name: _name,
          size: 56,
          opensProfile: isHere,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The keyboard starts here, and a screen reader says whose page this is.
              Focus(autofocus: true, child: SectionTitle(_name)),
              if (username != null) Muted('@$username'),
              if (!isHere && _events != null)
                Muted(
                  [
                    'Not on ${_session.server!.name}',
                    if (ban != null)
                      until == null
                          ? 'Banned for good'
                          : 'Banned until ${momentText(context, until)}',
                  ].join('. '),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buttons() {
    final userId = widget.userId;
    final isHere = _session.memberOf(userId) != null;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (isHere && _session.mayAct(Act.timeOut, userId))
          OutlinedButton(
            onPressed: () async {
              await showTimeoutDialog(context, _session, userId);
              if (mounted) await _load();
            },
            child: const Text('Time out…'),
          ),
        if (isHere)
          PersonMenu(session: _session, userId: userId, hasHistory: false)
        else if (_ban != null && _may('undo_bans'))
          OutlinedButton(
            onPressed: () async {
              final isDone = await attempt(
                context,
                _session,
                () => _session.api.permissions.undoBan(_serverId, userId),
              );
              if (isDone && mounted) await _load();
            },
            child: const Text('Undo ban'),
          ),
      ],
    );
  }

  Widget _facts(HistoryMember member) {
    final roles = [
      for (final role in _session.rolesOf(widget.userId)) role.name,
    ];
    return Wrap(
      spacing: 28,
      runSpacing: 10,
      children: [
        for (final (title, text) in [
          ('Joined', dayInWords(member.joinedAt, withYear: true)),
          if (member.invitedBy case final by?)
            ('Invite', 'From ${_nameOf(by)}'),
          if (roles.isNotEmpty) ('Roles', listed(roles)),
        ])
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Muted(title),
                Text(text, style: const TextStyle(fontSize: 16)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _tabs() => SegmentedButton<HistoryKind>(
    showSelectedIcon: false,
    segments: [
      const ButtonSegment(
        value: HistoryKind.everything,
        label: Text('Everything'),
      ),
      ButtonSegment(
        value: HistoryKind.actions,
        label: Text(_may('view_bans') ? 'Timeouts and bans' : 'Timeouts'),
      ),
      const ButtonSegment(value: HistoryKind.reports, label: Text('Reports')),
    ],
    selected: {_kind},
    onSelectionChanged: (chosen) {
      _kind = chosen.single;
      _events = null;
      unawaited(_load());
    },
  );

  (IconData, String) _titleOf(HistoryEvent event) {
    final until = event.until;
    final how = switch (event.minutes) {
      final minutes? => ' for ${minutesText(minutes)}',
      null when until != null => ' until ${momentText(context, until)}',
      null => null,
    };
    return switch (event.kind) {
      'timeout_given' => (Icons.schedule, 'Timed out${how ?? ''}'),
      'timeout_ended' => (Icons.timer_off_outlined, 'Timeout ended early'),
      'member_kicked' => (
        Icons.person_remove_outlined,
        'Removed from the server',
      ),
      'member_banned' => (Icons.block, 'Banned${how ?? ' for good'}'),
      'member_unbanned' => (Icons.undo, 'Ban undone'),
      'report' => (
        Icons.flag_outlined,
        'Report: ${{for (final reason in event.report?.reasons ?? const <ReportReason>[]) reason.title}.join(', ')}',
      ),
      _ => (
        Icons.help_outline,
        'Something that this version of the app cannot name',
      ),
    };
  }

  /// "Message in off-topic".
  String _whatOf(HistoryReport report) {
    final place = switch (report.channelId) {
      final id? => ' in ${_session.channelOf(id)?.name ?? 'a deleted channel'}',
      null => '',
    };
    return switch (report.kind) {
      ReportKind.message => 'Message$place',
      ReportKind.file => 'File$place',
      ReportKind.person when report.channelId != null => 'In the call$place',
      ReportKind.person => 'About them as a person',
      ReportKind.privateMessage => 'Private messages',
    };
  }

  String _stateOf(HistoryReport report) => switch (report) {
    HistoryReport(:final outcome?) => outcome.title.toLowerCase(),
    HistoryReport(:final takenBy?) when takenBy == _session.account.id =>
      'you have it',
    HistoryReport(:final takenBy?) => '${_nameOf(takenBy)} has it',
    _ => 'nobody has it yet',
  };

  Widget _event(HistoryEvent event) {
    final (icon, title) = _titleOf(event);
    final report = event.report;
    final when = momentText(context, event.createdAt);
    final detail = report == null
        ? '$when, by ${_nameOf(event.actorId)}'
        : '$when · Report ${report.code}, ${_stateOf(report)}';
    final text = report != null
        ? _whatOf(report)
        : event.reason.isEmpty
        ? null
        : '“${StreamerScope.safeText(context, event.reason)}”';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.palette.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          Expanded(
            child: Semantics(
              container: true,
              label: ['$title, $detail', ?text].join('\n'),
              excludeSemantics: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 14,
                children: [
                  Icon(icon, size: 20, color: context.palette.muted),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (text != null)
                          Text(text, style: const TextStyle(fontSize: 16)),
                        Muted(detail),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (report != null && _session.mayOpen(const ReportsPlace()))
            TextButton(
              onPressed: () => ServerNavigation.of(context)(
                report.outcome == null
                    ? ReportsPlace(report.code)
                    : ReportsPlace.closed(report.code),
              ),
              child: Text('Open', semanticsLabel: 'Open report ${report.code}'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isRefused) return Text("You can't see the history of $_name.");
    final events = _events;
    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            LayoutBuilder(
              builder: (context, box) =>
                  box.maxWidth / ReadingScope.room(context) >= 520
                  ? Row(
                      spacing: 16,
                      children: [
                        Expanded(child: _person()),
                        _buttons(),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 12,
                      children: [_person(), _buttons()],
                    ),
            ),
            if (_member case final member?) _facts(member),
            // Without the reports, there is only one kind.
            if (_session.mayOpen(const ReportsPlace()))
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: _tabs(),
              ),
            if (events != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final event in events) _event(event),
                  if (events.isEmpty)
                    const Text(
                      'Nothing here that you can see.',
                      style: TextStyle(fontSize: 16),
                    ),
                ],
              ),
            if (_problem case final problem?)
              Note(
                text: problem,
                action: OutlinedButton(
                  onPressed: () => unawaited(_load()),
                  child: const Text('Try again'),
                ),
              )
            else if (events == null)
              const Text('Loading…')
            else if (_hasMore)
              OutlinedButton(
                onPressed: _isBusy ? null : () => unawaited(_load(more: true)),
                child: const Text('Show older'),
              ),
            const Muted(
              'You see only what your roles allow. Each entry is deleted when '
              'the log or the report is.',
            ),
          ],
        ),
      ),
    );
  }
}
