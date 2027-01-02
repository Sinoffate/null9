import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'navigation.dart';
import 'parts.dart';
import 'person_menu.dart';
import 'timeouts.dart';

extension Lockdowns on Session {
  /// The lockdown of the server on screen. Null while there is none.
  Lockdown? get lockdown => triesNext ? server?.lockdown : null;

  /// Whether this person may start and end one.
  bool get mayLockDown => mayOpen(const LockdownPlace());

  /// Ends the lockdown for everyone.
  Future<void> endLockdown() async {
    await api.permissions.endLockdown(serverId!);
    await reload();
  }
}

/// Says above the server that a lockdown is on, and until when. Nobody can close it. Takes no
/// room without one.
class LockdownLine extends StatefulWidget {
  const LockdownLine({
    super.key,
    required this.session,
    required this.isOnPage,
    required this.onOpen,
  });

  final Session session;

  /// Whether the page about it is open, which says the same.
  final bool isOnPage;
  final VoidCallback onOpen;

  @override
  State<LockdownLine> createState() => _LockdownLineState();
}

class _LockdownLineState extends State<LockdownLine> {
  /// The server that had one when this was built last.
  String? _lockedId;

  /// Whether it is over on the server that is still on screen.
  bool _isOver = false;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final lockdown = session.lockdown;
    if (lockdown == null) {
      if (_lockedId != null) _isOver = _lockedId == session.serverId;
      _lockedId = null;
      return _isOver
          ? Semantics(
              container: true,
              liveRegion: true,
              label: 'The lockdown is over',
              child: const SizedBox(width: 1, height: 1),
            )
          : const SizedBox.shrink();
    }
    _lockedId = session.serverId;
    _isOver = false;
    if (widget.isOnPage) return const SizedBox.shrink();
    final palette = context.palette;
    final text = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: 'Lockdown until ${endText(context, lockdown.until)}. ',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          TextSpan(
            text: [
              'Nobody new can join.',
              if (lockdown.isReadOnly) 'Only moderators can write.',
            ].join(' '),
          ),
        ],
      ),
      style: TextStyle(fontSize: 15, color: palette.text),
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 5, 12, 5),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border(bottom: BorderSide(color: palette.warning, width: 2)),
      ),
      constraints: const BoxConstraints(minHeight: 44),
      child: LayoutBuilder(
        builder: (context, box) {
          final isWide =
              box.maxWidth / MediaQuery.textScalerOf(context).scale(1) >= 760;
          return Row(
            spacing: 12,
            children: [
              Icon(Icons.lock_outline, size: 20, color: palette.text),
              Expanded(
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  child: text,
                ),
              ),
              if (session.mayLockDown)
                if (isWide) ...[
                  OutlinedButton(
                    onPressed: widget.onOpen,
                    child: const Text('Who joined lately'),
                  ),
                  _EndButton(session),
                ] else
                  IconButton(
                    tooltip: 'Manage the lockdown',
                    color: palette.text,
                    onPressed: widget.onOpen,
                    icon: const Icon(Icons.chevron_right),
                  ),
            ],
          );
        },
      ),
    );
  }
}

class _EndButton extends StatelessWidget {
  const _EndButton(this.session);

  final Session session;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: () => unawaited(attempt(context, session, session.endLockdown)),
    child: const Text('End lockdown'),
  );
}

/// Takes the place of the message box for whoever can't write during a lockdown.
/// Shows without the switch for the next release too, because the server stops writing anyway.
class LockdownNote extends StatelessWidget {
  const LockdownNote(this.lockdown, {super.key});

  final Lockdown lockdown;

  @override
  Widget build(BuildContext context) => Note(
    icon: Icons.lock_outline,
    text:
        'Only moderators can write during the lockdown. It lasts until '
        '${endText(context, lockdown.until)} at most.',
  );
}

/// Starts a lockdown of the server on screen, or changes the one that is on.
Future<void> showLockdownDialog(BuildContext context, Session session) =>
    showDialog<void>(
      context: context,
      builder: (_) => _LockdownDialog(session: session, old: session.lockdown),
    );

class _LockdownDialog extends StatefulWidget {
  const _LockdownDialog({required this.session, required this.old});

  final Session session;

  /// The one to change. Null to start one.
  final Lockdown? old;

  @override
  State<_LockdownDialog> createState() => _LockdownDialogState();
}

class _LockdownDialogState extends State<_LockdownDialog> {
  static const _choices = [10, 30, 60, 6 * 60, 24 * 60, 3 * 24 * 60];

  /// The end stays as it is.
  static const _asItIs = 0;

  late int _minutes = widget.old == null ? 60 : _asItIs;
  late bool _isReadOnly = widget.old?.isReadOnly ?? true;

  /// How many invites stop working for now. Null for someone who doesn't see them all.
  int? _invites;

  @override
  void initState() {
    super.initState();
    if (widget.old == null) unawaited(_countInvites());
  }

  Future<void> _countInvites() async {
    final session = widget.session;
    if (!session.server!.permissions.contains('manage_invites')) return;
    try {
      final all = await session.api.permissions.invites(session.serverId!);
      if (!mounted) return;
      setState(() => _invites = all.where((invite) => invite.isUsable).length);
    } on ApiException {
      // The window says it without a number.
    }
  }

  Future<void> _start() async {
    final session = widget.session;
    try {
      await session.api.permissions.startLockdown(
        session.serverId!,
        minutes: _minutes,
        isReadOnly: _isReadOnly,
      );
    } on ApiException catch (error) {
      // Someone else was first, so show theirs.
      if (error.problem == ApiProblem.conflict) await session.reload();
      rethrow;
    }
    await session.reload();
  }

  Future<void> _change(Lockdown old) async {
    final session = widget.session;
    await session.api.permissions.changeLockdown(
      session.serverId!,
      minutes: _minutes == _asItIs ? null : _minutes,
      isReadOnly: _isReadOnly == old.isReadOnly ? null : _isReadOnly,
    );
    await session.reload();
  }

  String _choice(int minutes) => minutes == _asItIs
      ? 'As it is, until ${endText(context, widget.old!.until)}'
      : '${minutesText(minutes)}, until '
            '${endText(context, DateTime.now().add(Duration(minutes: minutes)))}';

  @override
  Widget build(BuildContext context) {
    final old = widget.old;
    final name = widget.session.server?.name ?? 'the server';
    final isChanged =
        old == null || _minutes != _asItIs || _isReadOnly != old.isReadOnly;
    return ActionDialog(
      session: widget.session,
      title: old == null ? 'Start a lockdown' : 'Change the lockdown',
      action: old == null ? 'Start lockdown' : 'Save',
      onAction: !isChanged
          ? null
          : old == null
          ? _start
          : () => _change(old),
      children: [
        Text(
          'Nobody new can join $name until it ends. '
          '${switch (_invites) {
            1 => 'Its 1 invite stays, and works',
            final count? when count > 1 => 'Its $count invites stay, and work',
            _ => 'Invites stay, and work',
          }} again afterwards.',
          style: const TextStyle(fontSize: 16),
        ),
        Material(
          type: MaterialType.transparency,
          child: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _isReadOnly,
            title: const Text('Also stop writing'),
            subtitle: const Text(
              'Only people who may delete messages in a channel can write '
              'there. Calls go on. Permissions stay as they are.',
            ),
            onChanged: (value) => setState(() => _isReadOnly = value!),
          ),
        ),
        DropdownButtonFormField<int>(
          initialValue: _minutes,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'End it by itself after',
          ),
          items: [
            for (final minutes in [if (old != null) _asItIs, ..._choices])
              DropdownMenuItem(value: minutes, child: Text(_choice(minutes))),
          ],
          onChanged: (minutes) => setState(() => _minutes = minutes!),
        ),
        const Note(
          icon: Icons.info_outline,
          text:
              'Everyone sees that it is on and when it ends. You can end it '
              'earlier.',
        ),
      ],
    );
  }
}

/// Starts and ends a lockdown, and shows who joined lately, also when none is on.
class LockdownPage extends StatefulWidget {
  const LockdownPage({super.key, required this.session});

  final Session session;

  @override
  State<LockdownPage> createState() => _LockdownPageState();
}

class _LockdownPageState extends State<LockdownPage> {
  int _hours = 24;

  /// How many pages of people to show.
  int _pages = 1;

  Session get _session => widget.session;

  Future<JoinedPage> _load() async {
    final people = <Joined>[];
    var hasMore = true;
    for (var page = 0; page < _pages && hasMore; page++) {
      final next = await _session.api.permissions.joinedLately(
        _session.serverId!,
        hours: _hours,
        before: people.lastOrNull?.seq,
      );
      people.addAll(next.people);
      hasMore = next.hasMore && next.people.isNotEmpty;
    }
    return JoinedPage(people, hasMore: hasMore);
  }

  Widget _now(Lockdown? lockdown) {
    void open() => unawaited(showLockdownDialog(context, _session));
    if (lockdown == null) {
      return PermissionRow(
        title: 'No lockdown is on',
        detail:
            'Against a raid, it stops new people from joining, and writing too '
            'if you like.',
        control: FilledButton(
          onPressed: open,
          child: const Text('Start a lockdown…'),
        ),
      );
    }
    return PermissionRow(
      title: 'On until ${endText(context, lockdown.until)}',
      detail: [
        if (lockdown.startedBy case final by?)
          by == _session.account.id
              ? 'Started by you.'
              : 'Started by ${_session.nameOf(by)}.',
        lockdown.isReadOnly
            ? 'Joining is paused, and only moderators can write.'
            : 'Joining is paused.',
      ].join(' '),
      control: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton(onPressed: open, child: const Text('Change…')),
          _EndButton(_session),
        ],
      ),
    );
  }

  Widget _person(Joined joined) => Container(
    constraints: const BoxConstraints(minHeight: 60),
    padding: const EdgeInsets.symmetric(vertical: 6),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: context.palette.line)),
    ),
    child: Row(
      spacing: 14,
      children: [
        PersonPicture(id: joined.userId, name: joined.displayName, size: 32),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                joined.displayName,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Muted(
                [
                  '@${joined.username}',
                  momentText(context, joined.joinedAt),
                  switch (joined.invitedBy) {
                    null => 'Not known who invited them',
                    final id when id == _session.account.id => 'Your invite',
                    final id => "${_session.nameOf(id)}'s invite",
                  },
                ].join('. '),
              ),
            ],
          ),
        ),
        PersonMenu(session: _session, userId: joined.userId),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final server = _session.server!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _now(_session.lockdown),
        const SizedBox(height: 28),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 12,
          children: [
            const SectionTitle('Who joined lately'),
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(200),
              child: DropdownButtonFormField<int>(
                initialValue: _hours,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Since'),
                items: const [
                  DropdownMenuItem(value: 1, child: Text('Last hour')),
                  DropdownMenuItem(value: 24, child: Text('Last 24 hours')),
                  DropdownMenuItem(value: 7 * 24, child: Text('Last week')),
                ],
                onChanged: (hours) => setState(() {
                  _hours = hours!;
                  _pages = 1;
                }),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Loaded(
          load: _load,
          // Someone who leaves or is removed comes without a number.
          version: (
            server.id,
            server.seq,
            _session.memberCount,
            _hours,
            _pages,
          ),
          builder: (context, joined, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (joined.people.isEmpty)
                const Text(
                  'Nobody joined in this time.',
                  style: TextStyle(fontSize: 16),
                ),
              for (final person in joined.people) _person(person),
              if (joined.hasMore)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      onPressed: () => setState(() => _pages++),
                      child: const Text('Show more'),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
