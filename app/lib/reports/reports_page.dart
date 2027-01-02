import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_list.dart';
import '../permissions/models.dart';
import '../permissions/navigation.dart';
import '../permissions/parts.dart';
import '../permissions/person_menu.dart';
import '../permissions/ranks.dart';
import '../permissions/timeouts.dart';
import '../profiles/person_picture.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../times/moment.dart';
import 'models.dart';
import 'report_window.dart' show InfoBox;

/// What people on a server reported, for those who handle it.
class ReportsPage extends StatefulWidget {
  const ReportsPage({
    super.key,
    required this.session,
    this.code,
    this.isClosed = false,
  });

  final Session session;

  /// The report to open at first, and whether it was closed.
  final String? code;
  final bool isClosed;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  Session get _session => widget.session;
  late String _serverId;
  late int _version;

  late bool _areClosed = widget.isClosed;
  late String? _chosen = widget.code;

  /// The report to look for, until the first list is there.
  late String? _sought = widget.code;

  /// The one that was not found.
  String? _missing;

  List<Report>? _reports;
  Map<String, LogPerson> _people = const {};
  bool _hasMore = false;
  String? _problem;

  /// Changes with each load, so that a late answer to an old one is dropped.
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _serverId = _session.serverId!;
    _version = _session.reports.versionOf(_serverId);
    _session.reports.addListener(_onNews);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(ReportsPage old) {
    super.didUpdateWidget(old);
    final serverId = _session.serverId;
    if (serverId == null || serverId == _serverId) return;
    _serverId = serverId;
    _version = _session.reports.versionOf(serverId);
    _startAgain();
  }

  @override
  void dispose() {
    _session.reports.removeListener(_onNews);
    super.dispose();
  }

  void _onNews() {
    final version = _session.reports.versionOf(_serverId);
    if (version == _version) return;
    _version = version;
    unawaited(_load());
  }

  void _startAgain() {
    setState(() {
      _chosen = _sought = _missing = null;
      _reports = null;
    });
    unawaited(_load());
  }

  /// Loads as many as are on screen, or one page [more].
  Future<void> _load({bool more = false}) async {
    final attempt = ++_attempt;
    final wanted = more ? 0 : _reports?.length ?? 0;
    final serverId = _serverId;
    setState(() => _problem = null);
    final found = [if (more) ...?_reports];
    final people = {if (more) ..._people};
    try {
      ReportPage page;
      do {
        page = await _session.api.reports.reports(
          serverId,
          areClosed: _areClosed,
          before: found.lastOrNull?.code,
        );
        if (!mounted || attempt != _attempt) return;
        found.addAll(page.reports);
        people.addAll(page.people);
      } while (page.hasMore &&
          (found.length < wanted ||
              _sought != null &&
                  !found.any((report) => report.code == _sought)));
      _session.reports.heard(serverId, page.newOnes);
      setState(() {
        if (_sought case final code?) {
          _missing = found.any((report) => report.code == code) ? null : code;
          _sought = null;
        }
        _reports = found;
        _people = people;
        _hasMore = page.hasMore;
      });
    } on ApiException catch (error) {
      if (!mounted || attempt != _attempt) return;
      setState(() => _problem = error.message);
    }
  }

  String _nameOf(String? id) => switch (id) {
    null => 'Deleted account',
    final id when id == _session.account.id => 'you',
    final id => _people[id]?.displayName ?? _session.nameOf(id),
  };

  Widget _tabs() => SegmentedButton<bool>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(value: false, label: Text('Open')),
      ButtonSegment(value: true, label: Text('Done')),
    ],
    selected: {_areClosed},
    onSelectionChanged: (chosen) {
      _areClosed = chosen.single;
      _startAgain();
    },
  );

  Widget _list(Report? open) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      Align(alignment: Alignment.centerLeft, child: _tabs()),
      if (_problem case final problem?)
        Note(
          text: problem,
          action: OutlinedButton(
            onPressed: _load,
            child: const Text('Try again'),
          ),
        ),
      if (_reports case final reports?) ...[
        if (_missing case final code?)
          Note(
            text:
                'Report $code is not in this list any more. Someone may have '
                'closed it, opened it again or passed it on.',
          ),
        if (reports.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _areClosed ? 'No report was closed lately.' : 'No open reports.',
              style: const TextStyle(fontSize: 16),
            ),
          ),
        for (final report in reports)
          _ReportCard(
            report: report,
            about: _aboutReport(_session, report, _nameOf),
            taker: report.takenBy == null ? null : _nameOf(report.takenBy),
            isSelected: report.code == open?.code,
            onTap: () => setState(() => _chosen = report.code),
          ),
        if (_hasMore)
          OutlinedButton(
            onPressed: () => unawaited(_load(more: true)),
            child: const Text('Show older ones'),
          ),
        Muted(
          'Reports about you, or about people who rank above you, are not '
          'listed here.${_areClosed ? ' A report is deleted 90 days after it '
                    'was closed.' : ''}',
        ),
      ] else if (_problem == null)
        const Text('Loading…'),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final reports = _reports ?? const <Report>[];
    final chosen = reports
        .where((report) => report.code == _chosen)
        .firstOrNull;
    return LayoutBuilder(
      builder: (context, box) {
        final open =
            chosen ?? (box.maxWidth >= 760 ? reports.firstOrNull : null);
        return ListAndDetail(
          list: _list(open),
          detail: open == null
              ? null
              : _ReportDetail(
                  // Another one starts with its picture covered.
                  key: ValueKey(open.code),
                  session: _session,
                  serverId: _serverId,
                  report: open,
                  nameOf: _nameOf,
                  reload: _load,
                ),
          isDetailChosen: chosen != null,
          backText: 'All reports',
          onBack: () => setState(() => _chosen = null),
        );
      },
    );
  }
}

/// "Message from Dax in off-topic".
String _aboutReport(
  Session session,
  Report report,
  String Function(String? id) nameOf,
) {
  final name = nameOf(report.userId);
  final place = switch (report.channelId) {
    final id? => ' in ${session.channelOf(id)?.name ?? 'a deleted channel'}',
    null => '',
  };
  return switch (report.kind) {
    ReportKind.message => 'Message from $name$place',
    ReportKind.file => 'File from $name$place',
    ReportKind.person when report.channelId != null =>
      '$name, in the call$place',
    ReportKind.person => '$name, as a person',
    ReportKind.privateMessage => 'Private messages from $name',
  };
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.report,
    required this.about,
    required this.taker,
    required this.isSelected,
    required this.onTap,
  });

  final Report report;
  final String about;

  /// Who works on it.
  final String? taker;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final state = report.isClosed
        ? report.outcome?.title
        : taker == null
        ? 'New'
        : taker == 'you'
        ? 'You have it'
        : '$taker has it';
    final isNew = !report.isClosed && taker == null;
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: isSelected ? palette.selection : palette.panel,
        borderRadius: palette.corners,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      report.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (state != null) _Sign(state, isLoud: isNew),
                  ],
                ),
                Text(about, style: const TextStyle(fontSize: 15)),
                Muted(
                  '${momentText(context, report.createdAt)} · '
                  'Report ${report.code}',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Sign extends StatelessWidget {
  const _Sign(this.text, {required this.isLoud});

  final String text;
  final bool isLoud;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: isLoud ? palette.accent : palette.main,
        borderRadius: palette.corners,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: isLoud ? palette.onAccent : palette.text,
        ),
      ),
    );
  }
}

/// One report, with what can be done about it.
class _ReportDetail extends StatelessWidget {
  const _ReportDetail({
    super.key,
    required this.session,
    required this.serverId,
    required this.report,
    required this.nameOf,
    required this.reload,
  });

  final Session session;
  final String serverId;
  final Report report;
  final String Function(String? id) nameOf;
  final Future<void> Function() reload;

  /// Does something about the report. Loads it again also when that was refused, because
  /// someone else may have been faster.
  Future<void> _act(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
    } on ApiException catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(problemText(session, error))),
      );
    }
    await reload();
  }

  Future<void> _goTo(BuildContext context) async {
    final open = ServerNavigation.openMessageOf(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final message = await session.api.message(report.messageId!);
      await open?.call(message);
    } on ApiException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  Widget _copy(BuildContext context, String name) {
    final channel = session.channelOf(report.channelId)?.name;
    final hasMessage = report.messageId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (hasMessage && (report.body.isNotEmpty || report.files.isEmpty))
          _CopiedMessage(
            userId: report.userId,
            name: name,
            sentAt: report.sentAt,
            body: report.body,
          ),
        for (final file in report.files)
          _CopiedFile(
            session: session,
            file: file,
            name: name,
            isThere: report.isThere,
            isHidden: report.isHidden,
          ),
        if (hasMessage)
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Muted(
                  '${channel == null ? '' : 'In $channel. '}This is a copy '
                  'from when it was reported.'
                  '${report.isHidden
                      ? ' The message is hidden now.'
                      : report.isThere
                      ? ''
                      : ' The message is no longer there.'}',
                ),
              ),
              if (report.isThere &&
                  channel != null &&
                  ServerNavigation.openMessageOf(context) != null)
                TextButton(
                  onPressed: () => unawaited(_goTo(context)),
                  child: const Text('Go to it'),
                ),
            ],
          ),
        if (report.kind == ReportKind.privateMessage) ...[
          InfoBox(
            icon: Icons.warning_amber_rounded,
            parts: [
              (
                "From private messages. The server can't check that $name wrote "
                    'this. It is what the person who reported it sent.',
                false,
              ),
            ],
          ),
          if (report.excerpt.isNotEmpty)
            _Frame(
              children: [
                Muted('Sent as messages from $name'),
                for (final text in report.excerpt)
                  Text(
                    '“${StreamerScope.safeText(context, text)}”',
                    style: const TextStyle(fontSize: 16),
                  ),
              ],
            ),
        ],
      ],
    );
  }

  List<Widget> _actions(BuildContext context, String name) {
    final api = session.api;
    final server = session.server;
    final userId = report.userId;
    final channel = session.channelOf(report.channelId);
    final may = server?.permissions ?? const {};
    final mayHide =
        report.messageId != null &&
        (report.isThere || report.isHidden) &&
        (channel?.may('manage_messages') ?? false);
    final canReach =
        userId != null &&
        session.memberOf(userId) != null &&
        session.outranks(Subject.person(userId));
    final mayRemove = canReach && may.contains('kick_members');
    final mayBan = canReach && may.contains('ban_members');
    return [
      if (mayHide)
        _ActionRow(
          title: report.isHidden
              ? 'Show the message again'
              : 'Hide the message',
          detail: report.isHidden
              ? 'Without its reactions'
              : 'Nobody sees it, $name neither. You can show it again',
          control: OutlinedButton(
            onPressed: () => unawaited(
              _act(
                context,
                () => api.reports.setHidden(
                  serverId,
                  report.code,
                  isHidden: !report.isHidden,
                ),
              ),
            ),
            child: Text(report.isHidden ? 'Show it again' : 'Hide'),
          ),
        ),
      if (canReach && may.contains('time_out_members'))
        _ActionRow(
          title: 'Time out $name',
          detail: '$name can read, but not write or join calls',
          control: OutlinedButton(
            onPressed: () =>
                unawaited(showTimeoutDialog(context, session, userId)),
            child: const Text('Time out…'),
          ),
        ),
      if (mayRemove || mayBan)
        _ActionRow(
          title: mayRemove && mayBan
              ? 'Remove or ban $name'
              : mayBan
              ? 'Ban $name'
              : 'Remove $name',
          detail: 'From ${server!.name}',
          control: MenuAnchor(
            menuChildren: [
              if (mayRemove)
                MenuRow(
                  icon: Icons.person_remove_outlined,
                  text: 'Remove…',
                  isHarmful: true,
                  onPressed: () =>
                      unawaited(showRemoveDialog(context, session, userId)),
                ),
              if (mayBan)
                MenuRow(
                  icon: Icons.block,
                  text: 'Ban…',
                  isHarmful: true,
                  onPressed: () =>
                      unawaited(showBanDialog(context, session, userId)),
                ),
            ],
            builder: (context, menu, _) => OutlinedButton(
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              child: const Text('Choose…'),
            ),
          ),
        ),
      _ActionRow(
        title: 'Pass it on to whoever runs the server',
        detail:
            'For harm to a child or an intimate image. It leaves this list for '
            'everyone, you too.',
        control: OutlinedButton(
          onPressed: () async {
            final isDone = await showDialog<bool>(
              context: context,
              builder: (_) => _PassOnDialog(
                session: session,
                serverId: serverId,
                report: report,
              ),
            );
            if (isDone ?? false) await reload();
          },
          child: const Text('Pass on…'),
        ),
      ),
    ];
  }

  Widget _closed(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 8,
    children: [
      Text(
        '${report.outcome?.title ?? 'Closed'}. Closed by '
        '${nameOf(report.closedBy)}, ${momentText(context, report.closedAt!)}.',
        style: const TextStyle(fontSize: 16),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: OutlinedButton(
          onPressed: () => unawaited(
            _act(
              context,
              () => session.api.reports.reopen(serverId, report.code),
            ),
          ),
          child: const Text('Open it again'),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final name = nameOf(report.userId);
    final isMine = report.takenBy == session.account.id;
    final reports = session.api.reports;
    final take = report.isClosed || report.takenBy != null && !isMine
        ? null
        : FilledButton(
            style: isMine
                ? FilledButton.styleFrom(
                    backgroundColor: palette.selection,
                    foregroundColor: palette.listText,
                  )
                : null,
            onPressed: () => unawaited(
              _act(
                context,
                () => reports.setTaken(serverId, report.code, isTaken: !isMine),
              ),
            ),
            child: Text(isMine ? 'Let it go' : 'Take it'),
          );
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionTitle(report.title),
                  Muted(
                    'Report ${report.code} · '
                    '${momentText(context, report.createdAt)}'
                    '${report.takenBy == null
                        ? ''
                        : isMine
                        ? ' · You have it'
                        : ' · ${nameOf(report.takenBy)} has it'}',
                  ),
                ],
              ),
              ?take,
            ],
          ),
          if (report.kind == ReportKind.person)
            Text(
              _aboutReport(session, report, nameOf),
              style: const TextStyle(fontSize: 16),
            )
          else
            _copy(context, name),
          if (report.userId case final userId?
              when session.mayOpen(HistoryPlace(userId, name: name)))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => ServerNavigation.of(context)(
                  HistoryPlace(userId, name: name),
                ),
                icon: const Icon(Icons.history),
                label: Text('History of $name'),
              ),
            ),
          if (report.words.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                const Muted('What was added when it was reported'),
                for (final words in report.words)
                  Text(
                    StreamerScope.safeText(context, words),
                    style: const TextStyle(fontSize: 16),
                  ),
              ],
            ),
          if (report.note.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                const Muted('Note for other moderators'),
                Text(report.note, style: const TextStyle(fontSize: 16)),
              ],
            ),
          if (report.isClosed)
            _closed(context)
          else ...[
            Column(children: _actions(context, name)),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                onPressed: () async {
                  final isDone = await showDialog<bool>(
                    context: context,
                    builder: (_) => _CloseDialog(
                      session: session,
                      serverId: serverId,
                      report: report,
                    ),
                  );
                  if (isDone ?? false) await reload();
                },
                child: const Text('Close report…'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The button stays beside its text, so that all of them fit on a phone.
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.title,
    required this.detail,
    required this.control,
  });

  final String title;
  final String detail;
  final Widget control;

  @override
  Widget build(BuildContext context) => PermissionRow(
    title: title,
    detail: detail,
    control: control,
    // Large text needs the whole width.
    keepsBeside: MediaQuery.textScalerOf(context).scale(1) <= 1.3,
  );
}

class _Frame extends StatelessWidget {
  const _Frame({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: context.palette.main,
      borderRadius: context.palette.corners,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: children,
    ),
  );
}

/// The text as it was, without any formatting or links to press.
class _CopiedMessage extends StatelessWidget {
  const _CopiedMessage({
    required this.userId,
    required this.name,
    required this.sentAt,
    required this.body,
  });

  final String? userId;
  final String name;
  final DateTime? sentAt;
  final String body;

  @override
  Widget build(BuildContext context) => _Frame(
    children: [
      Row(
        spacing: 8,
        children: [
          PersonPicture(
            id: userId ?? deletedAccountId,
            name: name,
            size: 28,
            opensProfile: userId != null,
          ),
          Expanded(
            // Large text puts the time on a line of its own.
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (sentAt case final time?) Muted(momentText(context, time)),
              ],
            ),
          ),
        ],
      ),
      if (body.isEmpty)
        const Muted('Its text was deleted with the account.')
      else
        SelectableText(
          StreamerScope.safeText(context, withoutMomentMarks(body)),
          style: const TextStyle(fontSize: 16),
        ),
    ],
  );
}

/// A reported file. A picture stays covered until someone asks for it, each time anew.
class _CopiedFile extends StatefulWidget {
  const _CopiedFile({
    required this.session,
    required this.file,
    required this.name,
    required this.isThere,
    required this.isHidden,
  });

  final Session session;
  final SharedFile file;
  final String name;
  final bool isThere;
  final bool isHidden;

  @override
  State<_CopiedFile> createState() => _CopiedFileState();
}

class _CopiedFileState extends State<_CopiedFile> {
  bool _isUncovered = false;

  @override
  Widget build(BuildContext context) {
    final _CopiedFile(:file, :name, :isThere, :isHidden) = widget;
    if (!isThere) {
      return _Frame(
        children: [
          Text(file.name, style: const TextStyle(fontSize: 16)),
          Muted(
            isHidden
                ? '${sizeText(file.size)}. Nobody can open it while the message '
                      'is hidden.'
                : '${sizeText(file.size)}. This file was deleted.',
          ),
        ],
      );
    }
    if (_isUncovered) {
      return Align(
        alignment: Alignment.centerLeft,
        child: FileList(api: widget.session.api, files: [file], author: name),
      );
    }
    final isPicture = mayBePicture(file);
    return _Frame(
      children: [
        const Icon(Icons.visibility_off_outlined, size: 28),
        Text(
          '${isPicture ? 'Picture' : 'File'} from $name: ${file.name}',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16),
        ),
        const Text(
          'Reported pictures and files stay covered. It may be upsetting.',
          textAlign: TextAlign.center,
        ),
        Center(
          child: OutlinedButton(
            onPressed: () => setState(() => _isUncovered = true),
            child: const Text('Show it to me'),
          ),
        ),
      ],
    );
  }
}

class _PassOnDialog extends StatefulWidget {
  const _PassOnDialog({
    required this.session,
    required this.serverId,
    required this.report,
  });

  final Session session;
  final String serverId;
  final Report report;

  @override
  State<_PassOnDialog> createState() => _PassOnDialogState();
}

class _PassOnDialogState extends State<_PassOnDialog> {
  ReportReason? _reason;

  @override
  Widget build(BuildContext context) {
    final reason = _reason;
    final code = widget.report.code;
    return ActionDialog(
      session: widget.session,
      title: 'Pass on report $code?',
      action: 'Pass it on',
      isHarmful: true,
      onAction: reason == null
          ? null
          : () => widget.session.api.reports.passOn(
              widget.serverId,
              code,
              reason,
            ),
      children: [
        Text(
          'Only whoever runs the server can read it then. It leaves the list of '
          "every moderator and the owner, and you can't get it back."
          '${widget.report.isThere ? ' The message is hidden at once.' : ''}',
          style: const TextStyle(fontSize: 16),
        ),
        const Text('What is it?', style: TextStyle(fontSize: 14)),
        Material(
          type: MaterialType.transparency,
          child: RadioGroup<ReportReason>(
            groupValue: reason,
            onChanged: (reason) => setState(() => _reason = reason),
            child: Column(
              children: [
                for (final reason in ReportReason.values)
                  if (reason.isForHost)
                    RadioListTile<ReportReason>(
                      contentPadding: EdgeInsets.zero,
                      value: reason,
                      title: Text(reason.title),
                    ),
              ],
            ),
          ),
        ),
        const Muted(
          'It can take days until they read it. If someone is in danger, call '
          "your emergency number. Don't save the picture or send it to anyone.",
        ),
      ],
    );
  }
}

class _CloseDialog extends StatefulWidget {
  const _CloseDialog({
    required this.session,
    required this.serverId,
    required this.report,
  });

  final Session session;
  final String serverId;
  final Report report;

  @override
  State<_CloseDialog> createState() => _CloseDialogState();
}

class _CloseDialogState extends State<_CloseDialog> {
  late final _note = TextEditingController(text: widget.report.note);
  ReportOutcome? _outcome;
  bool? _deletes;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final outcome = _outcome;
    final isReady = outcome != null && (!report.isHidden || _deletes != null);
    return ActionDialog(
      session: widget.session,
      title: 'Close report ${report.code}',
      action: 'Close report',
      onAction: !isReady
          ? null
          : () => widget.session.api.reports.close(
              widget.serverId,
              report.code,
              outcome: outcome,
              note: _note.text.trim(),
              deletesHidden: report.isHidden ? _deletes : null,
            ),
      children: [
        _Choice(
          title: 'What did you do?',
          value: outcome,
          options: [
            for (final outcome in ReportOutcome.values)
              (outcome, outcome.title),
          ],
          onChanged: (outcome) => setState(() => _outcome = outcome),
        ),
        if (report.isHidden)
          _Choice(
            title: 'The message is hidden now',
            value: _deletes,
            options: const [
              (true, 'Delete it for everyone'),
              (false, 'Show it again'),
            ],
            onChanged: (deletes) => setState(() => _deletes = deletes),
          ),
        LabelledField(
          label: 'Note for other moderators',
          controller: _note,
          lines: 2,
        ),
        const InfoBox(
          icon: Icons.notifications_outlined,
          parts: [
            (
              'Whoever reported it reads only "It was looked at. Thank you."',
              false,
            ),
          ],
        ),
      ],
    );
  }
}

class _Choice<T extends Object> extends StatelessWidget {
  const _Choice({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String title;
  final T? value;
  final List<(T, String)> options;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: RadioGroup<T>(
      groupValue: value,
      onChanged: onChanged,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontSize: 14)),
          for (final (option, text) in options)
            RadioListTile<T>(
              contentPadding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              value: option,
              title: Text(text),
            ),
        ],
      ),
    ),
  );
}
