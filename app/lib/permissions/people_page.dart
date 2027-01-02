import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'person_menu.dart';
import 'place_roles.dart';
import 'ranks.dart';
import 'timeouts.dart';

/// Everyone on the server, with what can be done about each of them.
class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key, required this.session, this.userId});

  final Session session;

  /// Whom the keyboard starts at.
  final String? userId;

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  final _search = TextEditingController();

  static const _most = 100;

  static Future<void> _nothing() async {}

  Session get _session => widget.session;

  /// The row of the person that the keyboard starts at.
  final _start = FocusNode();

  @override
  void initState() {
    super.initState();
    if (widget.userId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _start.context;
      if (row == null) return;
      _start.requestFocus();
      unawaited(Scrollable.ensureVisible(row, alignment: 0.5));
    });
  }

  /// Opens someone's history. Null for those who may not see it.
  VoidCallback? _opening(String userId, String? name) {
    final place = HistoryPlace(userId, name: name);
    return _session.mayOpen(place)
        ? () => ServerNavigation.of(context)(place)
        : null;
  }

  @override
  void dispose() {
    _start.dispose();
    _search.dispose();
    super.dispose();
  }

  Widget _people(
    List<Timeout> timeouts, [
    Future<void> Function() reload = _nothing,
  ]) {
    final wanted = _search.text.trim().toLowerCase();
    final found = [
      for (final member in _session.members)
        if (member.displayName.toLowerCase().contains(wanted) ||
            member.username.contains(wanted))
          member,
    ];
    final until = {
      for (final timeout in timeouts) timeout.userId: timeout.until,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final member in found.take(_most)) _person(member, until),
        if (found.isEmpty) const Text('Nobody has that name.'),
        if (found.length > _most)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Muted(
              'And ${found.length - _most} more. Type a name to find them.',
            ),
          ),
        for (final timeout in timeouts)
          // Someone who left stays timed out, in case they come back.
          if (_session.memberOf(timeout.userId) == null)
            _Line(
              focus: widget.userId == timeout.userId ? _start : null,
              onTap: _opening(timeout.userId, null),
              leading: const Icon(Icons.schedule),
              title: 'Someone who left',
              detail: [
                'Timed out until ${momentText(context, timeout.until)}',
                if (timeout.reason.isNotEmpty) timeout.reason,
              ].join('. '),
              trailing: OutlinedButton(
                onPressed: () async {
                  final isDone = await attempt(
                    context,
                    _session,
                    () => _session.api.permissions.endTimeout(
                      _session.serverId!,
                      timeout.userId,
                    ),
                  );
                  if (isDone) await reload();
                },
                child: const Text('End timeout'),
              ),
            ),
      ],
    );
  }

  Widget _person(Member member, Map<String, DateTime> until) {
    final roles = [for (final role in _session.rolesOf(member.id)) role.name];
    final isOwner = member.id == _session.server!.ownerId;
    return _Line(
      focus: widget.userId == member.id ? _start : null,
      onTap: _opening(member.id, member.displayName),
      leading: PersonPicture(id: member.id, name: member.displayName, size: 32),
      title: member.id == _session.account.id
          ? '${member.displayName} (you)'
          : member.displayName,
      detail: [
        member.username,
        if (isOwner) 'Owner',
        if (roles.isNotEmpty) listed(roles),
        ..._session.placeRoleTexts(member.id),
        if (until[member.id] case final end?)
          'Timed out until ${momentText(context, end)}',
      ].join('. '),
      trailing: PersonMenu(session: _session, userId: member.id),
    );
  }

  Widget _bans({required bool mayUndo}) {
    final server = _session.server!;
    return Loaded(
      load: () => _session.api.permissions.bans(server.id),
      // A ban takes someone off the member list, which comes without a number.
      version: (server.seq, _session.memberCount),
      builder: (context, bans, reload) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 28),
          const SectionTitle('Banned'),
          if (bans.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Nobody'),
            ),
          for (final ban in bans)
            _Line(
              focus: widget.userId == ban.userId ? _start : null,
              onTap: _opening(ban.userId, ban.username),
              leading: const Icon(Icons.block),
              title: ban.username,
              detail: [
                momentText(context, ban.createdAt),
                if (ban.bannedBy case final by?) 'By ${_session.nameOf(by)}',
                if (ban.until case final until?)
                  'Ends ${momentText(context, until)}',
                if (ban.reason.isNotEmpty) ban.reason,
              ].join('. '),
              trailing: !mayUndo
                  ? const SizedBox.shrink()
                  : OutlinedButton(
                      onPressed: () async {
                        final isDone = await attempt(
                          context,
                          _session,
                          () => _session.api.permissions.undoBan(
                            server.id,
                            ban.userId,
                          ),
                        );
                        if (isDone) await reload();
                      },
                      child: Text(
                        'Undo',
                        semanticsLabel: 'Undo the ban of ${ban.username}',
                      ),
                    ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final server = _session.server!;
    final may = server.permissions.contains;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: 360,
            child: LabelledField(
              label: 'Find by name',
              controller: _search,
              onChanged: (_) => setState(() {}),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (may('time_out_members'))
          Loaded(
            initial: const <Timeout>[],
            load: () => _session.api.permissions.timeouts(server.id),
            version: server.seq,
            builder: (_, timeouts, reload) => _people(timeouts, reload),
          )
        else
          _people(const []),
        if (may('view_bans')) _bans(mayUndo: may('undo_bans')),
      ],
    );
  }
}

/// Something with a picture, a name, small print and one thing to do.
class _Line extends StatelessWidget {
  const _Line({
    required this.leading,
    required this.title,
    required this.detail,
    required this.trailing,
    this.onTap,
    this.focus,
  });

  final Widget leading;
  final String title;
  final String detail;
  final Widget trailing;

  /// Opens the history of the person, if the viewer may see it.
  final VoidCallback? onTap;
  final FocusNode? focus;

  @override
  Widget build(BuildContext context) => switch (onTap) {
    null => _row(context),
    final onTap => InkWell(
      focusNode: focus,
      onTap: onTap,
      child: _row(context),
    ),
  };

  Widget _row(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 60),
    padding: const EdgeInsets.symmetric(vertical: 6),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: context.palette.line)),
    ),
    child: Row(
      spacing: 14,
      children: [
        leading,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Muted(detail),
            ],
          ),
        ),
        trailing,
      ],
    ),
  );
}
