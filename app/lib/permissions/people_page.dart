import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../newcomers/waiting_list.dart';
import '../profiles/person_picture.dart';
import '../screens/page_tab.dart';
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
  const PeoplePage({super.key, required this.session});

  final Session session;

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

enum _Tab { members, waiting, banned }

class _PeoplePageState extends State<PeoplePage> {
  final _search = TextEditingController();
  final _waitingTab = FocusNode();

  /// Null until the person chose one, or someone waits.
  _Tab? _tab;

  static const _most = 100;

  static Future<void> _nothing() async {}

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _session.newcomers.addListener(_onWaiting);
    if (_session.mayLetIn) _session.newcomers.follow(_session.serverId!);
    _onWaiting();
  }

  int get _waiting =>
      _session.mayLetIn ? _session.newcomers.newOn(_session.serverId!) : 0;

  /// Those who wait come first, but never in place of what the person chose.
  void _onWaiting() {
    if (_session.server == null) return;
    if (_waiting > 0) _tab ??= _Tab.waiting;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _session.newcomers.removeListener(_onWaiting);
    _waitingTab.dispose();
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

  Widget _bans({required bool mayUndo, required bool hasTitle}) {
    final server = _session.server!;
    return Loaded(
      load: () => _session.api.permissions.bans(server.id),
      // A ban takes someone off the member list, which comes without a number.
      version: (server.seq, _session.memberCount),
      builder: (context, bans, reload) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasTitle) ...[
            const SizedBox(height: 28),
            const SectionTitle('Banned'),
          ],
          if (bans.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Nobody'),
            ),
          for (final ban in bans)
            _Line(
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
    final waiting = _waiting;
    final hasTabs =
        _session.mayLetIn &&
        (server.newcomerChecks!.needsApproval || waiting > 0);
    final tab = switch (_tab) {
      _ when !hasTabs => null,
      null => _Tab.members,
      _Tab.banned when !may('view_bans') => _Tab.members,
      final tab => tab,
    };
    void open(_Tab tab) => setState(() => _tab = tab);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasTabs) ...[
          Wrap(
            spacing: 8,
            children: [
              PageTab(
                text: 'Members',
                isOpen: tab == _Tab.members,
                onTap: () => open(_Tab.members),
              ),
              PageTab(
                text: MediaQuery.sizeOf(context).width < phoneWidth
                    ? 'Waiting'
                    : 'Waiting to join',
                count: waiting,
                counted: '$waiting waiting to join',
                focusNode: _waitingTab,
                isOpen: tab == _Tab.waiting,
                onTap: () => open(_Tab.waiting),
              ),
              if (may('view_bans'))
                PageTab(
                  text: 'Banned',
                  isOpen: tab == _Tab.banned,
                  onTap: () => open(_Tab.banned),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        ...switch (tab) {
          _Tab.waiting => [
            WaitingList(session: _session, onNobody: _waitingTab.requestFocus),
          ],
          _Tab.banned => [_bans(mayUndo: may('undo_bans'), hasTitle: false)],
          _Tab.members => _members(server),
          null => [
            ..._members(server),
            if (may('view_bans'))
              _bans(mayUndo: may('undo_bans'), hasTitle: true),
          ],
        },
      ],
    );
  }

  List<Widget> _members(ServerDetails server) => [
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
    if (server.permissions.contains('time_out_members'))
      Loaded(
        initial: const <Timeout>[],
        load: () => _session.api.permissions.timeouts(server.id),
        version: server.seq,
        builder: (_, timeouts, reload) => _people(timeouts, reload),
      )
    else
      _people(const []),
  ];
}

/// Something with a picture, a name, small print and one thing to do.
class _Line extends StatelessWidget {
  const _Line({
    required this.leading,
    required this.title,
    required this.detail,
    required this.trailing,
  });

  final Widget leading;
  final String title;
  final String detail;
  final Widget trailing;

  @override
  Widget build(BuildContext context) => Container(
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
