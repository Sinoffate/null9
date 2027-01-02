import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/limits.dart';
import '../permissions/parts.dart';
import '../permissions/ranks.dart';
import '../permissions/timeouts.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'models.dart';

/// Those who wait to be let in to the server on screen, the longest first.
class WaitingList extends StatefulWidget {
  const WaitingList({super.key, required this.session, required this.onNobody});

  final Session session;

  /// Called after a decision when nobody is left, to take the focus.
  final VoidCallback onNobody;

  @override
  State<WaitingList> createState() => _WaitingListState();
}

class _WaitingListState extends State<WaitingList> {
  late final String _serverId = _session.serverId!;
  late int _version = _session.newcomers.versionOf(_serverId);
  WaitingPeople? _waiting;
  String? _problem;
  int _attempt = 0;

  /// Those about whom this person decides right now.
  final _deciding = <String>{};

  /// The buttons that let each of them in.
  final _buttons = <String, FocusNode>{};

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _session.newcomers.addListener(_onNews);
    unawaited(_load());
  }

  @override
  void dispose() {
    _session.newcomers.removeListener(_onNews);
    for (final button in _buttons.values) {
      button.dispose();
    }
    super.dispose();
  }

  void _onNews() {
    final version = _session.newcomers.versionOf(_serverId);
    if (version == _version) return;
    _version = version;
    unawaited(_load());
  }

  Future<void> _load() async {
    final attempt = ++_attempt;
    WaitingPeople? found;
    String? problem;
    try {
      found = await _session.api.newcomers.waiting(_serverId);
    } on ApiException catch (error) {
      problem = error.message;
    }
    // A later one may have answered first.
    if (!mounted || attempt != _attempt) return;
    setState(() {
      _waiting = found ?? _waiting;
      _problem = problem;
    });
    if (found != null) _session.newcomers.heard(_serverId, found.count);
  }

  /// Takes someone off the list, and leads the focus on.
  Future<void> _decided(WaitingPerson person) async {
    final people = _waiting?.people ?? const [];
    final at = people.indexWhere((one) => one.id == person.id);
    final others = [
      for (final one in people)
        if (one.id != person.id) one,
    ];
    await _load();
    if (!mounted) return;
    final left = {for (final one in _waiting?.people ?? const []) one.id};
    final next = at < 0
        ? null
        : [
            ...others.skip(at),
            ...others.take(at).toList().reversed,
          ].where((one) => left.contains(one.id)).firstOrNull;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      next == null ? widget.onNobody() : _buttons[next.id]?.requestFocus();
    });
  }

  Future<void> _letIn(WaitingPerson person) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _deciding.add(person.id));
    try {
      await _session.api.newcomers.letIn(_serverId, person.id);
      messenger.showSnackBar(
        SnackBar(content: Text('${person.name} is in now.')),
      );
    } on ApiException catch (error) {
      // Another moderator may have been faster, which the sentence says.
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
    await _decided(person);
    if (mounted) setState(() => _deciding.remove(person.id));
  }

  Future<void> _refuse(WaitingPerson person) async {
    final isDone = await showDialog<bool>(
      context: context,
      builder: (_) =>
          _RefuseDialog(session: _session, serverId: _serverId, person: person),
    );
    if (mounted && (isDone ?? false)) return _decided(person);
    // What it said may be that someone else decided.
    if (mounted) await _load();
  }

  String _invite(WaitingPerson person) => switch (person.invitedBy) {
    null => 'With an invite',
    final id when id == _session.account.id => 'Your invite',
    final id => "${_session.nameOf(id)}'s invite",
  };

  Widget _person(WaitingPerson person) {
    final isDeciding = _deciding.contains(person.id);
    final question = StreamerScope.safeText(context, person.question);
    final answer = StreamerScope.safeText(context, person.answer);
    final words = MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            person.name,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          Muted(
            [
              '@${person.username}',
              _invite(person),
              momentText(context, person.askedAt),
            ].join(' · '),
          ),
          if (person.roleId case final roleId?)
            Muted('Gets the role ${_session.roleName(roleId)}'),
          if (question.isNotEmpty) Muted(question),
          if (answer.isNotEmpty)
            Text('“$answer”', style: const TextStyle(fontSize: 16))
          else if (question.isNotEmpty)
            const Muted('No answer'),
        ],
      ),
    );
    final buttons = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(
          onPressed: isDeciding ? null : () => unawaited(_refuse(person)),
          child: Text('Refuse…', semanticsLabel: 'Refuse ${person.name}'),
        ),
        FilledButton(
          focusNode: _buttons.putIfAbsent(person.id, FocusNode.new),
          onPressed: isDeciding ? null : () => unawaited(_letIn(person)),
          child: Text('Let in', semanticsLabel: 'Let ${person.name} in'),
        ),
      ],
    );
    final picture = PersonPicture(
      id: person.id,
      name: person.name,
      picture: person.picture,
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.palette.line)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final isWide = box.maxWidth >= 560 && !hasLargeText(context);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 14,
            children: [
              picture,
              Expanded(
                child: isWide
                    ? words
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 10,
                        children: [words, buttons],
                      ),
              ),
              if (isWide) buttons,
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _waiting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_problem case final problem?)
          Note(
            text: problem,
            action: OutlinedButton(
              onPressed: () => unawaited(_load()),
              child: const Text('Try again'),
            ),
          )
        else if (waiting == null)
          const Text('Loading…'),
        if (waiting != null) ...[
          if (waiting.people.isEmpty)
            const Text('Nobody is waiting.', style: TextStyle(fontSize: 16)),
          for (final person in waiting.people)
            KeyedSubtree(key: ValueKey(person.id), child: _person(person)),
          if (waiting.count > waiting.people.length)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Muted(
                'And ${waiting.count - waiting.people.length} more, who asked '
                'later.',
              ),
            ),
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Muted(
              "They don't learn who decided. A request that nobody answers is "
              'deleted after $daysToWait days.',
            ),
          ),
        ],
      ],
    );
  }
}

class _RefuseDialog extends StatefulWidget {
  const _RefuseDialog({
    required this.session,
    required this.serverId,
    required this.person,
  });

  final Session session;
  final String serverId;
  final WaitingPerson person;

  @override
  State<_RefuseDialog> createState() => _RefuseDialogState();
}

class _RefuseDialogState extends State<_RefuseDialog> {
  bool _bans = false;

  @override
  Widget build(BuildContext context) {
    final WaitingPerson(:id, :name) = widget.person;
    final server = widget.session.detailsOf(widget.serverId);
    final mayBan = server?.permissions.contains('ban_members') ?? false;
    // Someone's roles can limit for how long they may ban.
    final longest = server?.limits?[RoleLimit.ban.id];
    return ActionDialog(
      session: widget.session,
      title: 'Refuse $name?',
      action: 'Refuse',
      isHarmful: true,
      onAction: () => _bans && mayBan
          ? widget.session.api.permissions.ban(
              widget.serverId,
              id,
              minutes: longest,
            )
          : widget.session.api.newcomers.refuse(widget.serverId, id),
      children: [
        if (mayBan)
          Material(
            type: MaterialType.transparency,
            child: RadioGroup<bool>(
              groupValue: _bans,
              onChanged: (bans) => setState(() => _bans = bans!),
              child: Column(
                children: [
                  const RadioListTile<bool>(
                    contentPadding: EdgeInsets.zero,
                    value: false,
                    title: Text('Refuse'),
                    subtitle: Text(_askAgain),
                  ),
                  RadioListTile<bool>(
                    contentPadding: EdgeInsets.zero,
                    value: true,
                    title: const Text('Refuse and ban'),
                    subtitle: Text(
                      longest == null
                          ? "They can't ask again, also not with another "
                                'invite.'
                          : "They can't ask again for ${minutesText(longest)}, "
                                'also not with another invite.',
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          const Text(_askAgain, style: TextStyle(fontSize: 16)),
        Muted(
          'They read that ${server?.name ?? 'the server'} did not let them in, '
          'without a reason.',
        ),
      ],
    );
  }

  static const _askAgain =
      'They can ask again after $daysAfterRefusal days, if they still have an '
      'invite.';
}
