import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'channels_page.dart' show PlaceName;
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'ranks.dart';

/// Roles that someone holds in one channel or group only.
extension PlaceRoles on Session {
  /// Where the person may give someone a role that counts only there.
  List<Place> placesToGiveIn(String userId) => [
    for (final place in visiblePlaces)
      if (mayGiveSomeIn(place, userId)) place,
  ];

  /// The channel or group in a sentence.
  String whereText(Place place) => switch (nameOfPlace(place)) {
    null => place.isGroup ? 'its group' : 'a channel',
    final name when place.isGroup => '$name and the channels that follow it',
    final name => name,
  };

  /// "Channel Admin in Lounge", for each role that someone holds in one place only.
  List<String> placeRoleTexts(String userId) => [
    for (final held in placeRoles)
      if (held.userId == userId)
        '${roleName(held.roleId)} in ${nameOfPlace(held.place) ?? 'a group'}',
  ];

  /// Who stands below and above the role [held] in its place, in words.
  String rankText(PlaceRole held) {
    final rank = rankIn(held.place, held.userId);
    List<String> names(bool Function(Role role) test) => [
      for (final role in server!.roles)
        if (test(role)) roleName(role.id),
    ];
    final below = names((role) => role.position < rank);
    final above = names((role) => role.position > rank);
    return [
      'Ranks here above ${below.isEmpty ? 'nobody' : listed(below)}',
      if (above.isNotEmpty) 'and below ${listed(above)}',
    ].join(', ');
  }
}

/// Asks for a person, a role and one of [places], and says what that gives before it is
/// saved. True once it is done.
Future<bool> givePlaceRole(
  BuildContext context,
  Session session, {
  required List<Place> places,
  String? userId,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) =>
          _GiveDialog(session: session, places: places, userId: userId),
    ) ??
    false;

/// Says what [held] gave, and takes it away. True once it is done.
Future<bool> takePlaceRole(
  BuildContext context,
  Session session,
  PlaceRole held,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final api = session.api.permissions;
  final serverId = session.serverId!;
  final RoleEffect effect;
  try {
    effect = await api.tryPlaceRole(serverId, held, isGiven: false);
  } on ApiException catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text(problemText(session, error))),
    );
    return false;
  }
  if (!context.mounted) return false;
  final name = session.nameOf(held.userId);
  final role = session.roleName(held.roleId);
  final (gained, lost) = _changes(session, effect);
  return askFirst(
    context,
    session,
    title: 'Take $role from $name?',
    text: [
      'It counts only in ${session.whereText(held.place)}.',
      if (lost.isNotEmpty) '$name can no longer: $lost.',
      if (gained.isNotEmpty) '$name can again: $gained.',
      if (lost.isEmpty && gained.isEmpty)
        'What $name can do there stays the same.',
    ].join(' '),
    action: 'Take away',
    onAction: () async {
      await api.setPlaceRole(serverId, held, isGiven: false);
      await session.reload();
    },
  );
}

/// What the one person in [effect] gains and loses, in words.
(String, String) _changes(Session session, RoleEffect effect) {
  final person = effect.people.firstOrNull;
  if (person == null) return ('', '');
  return (session.changeWords(person.gained), session.changeWords(person.lost));
}

class _GiveDialog extends StatefulWidget {
  const _GiveDialog({
    required this.session,
    required this.places,
    required this.userId,
  });

  final Session session;
  final List<Place> places;
  final String? userId;

  @override
  State<_GiveDialog> createState() => _GiveDialogState();
}

class _GiveDialogState extends State<_GiveDialog> {
  late String? _userId = widget.userId;
  late Place _place = widget.places.first;
  String? _roleId;

  /// What the server says about the choice in it.
  (PlaceRole, RoleEffect)? _effect;
  String? _problem;

  Session get _session => widget.session;

  /// Those that may be given there, and that the person does not hold there yet.
  List<Role> get _roles => [
    for (final role in _session.server?.roles ?? const <Role>[])
      if (_session.mayGiveIn(_place, role, _userId) &&
          (_userId == null ||
              !_session.placeRoles.contains(
                PlaceRole(_place, userId: _userId!, roleId: role.id),
              )))
        role,
  ];

  PlaceRole? get _choice => switch ((_userId, _roleId)) {
    (final userId?, final roleId?) => PlaceRole(
      _place,
      userId: userId,
      roleId: roleId,
    ),
    _ => null,
  };

  Future<void> _choose(VoidCallback change) async {
    setState(() {
      change();
      if (!_roles.any((role) => role.id == _roleId)) _roleId = null;
      _effect = null;
      _problem = null;
    });
    final choice = _choice;
    if (choice == null) return;
    (PlaceRole, RoleEffect)? effect;
    String? problem;
    try {
      effect = (
        choice,
        await _session.api.permissions.tryPlaceRole(
          _session.serverId!,
          choice,
          isGiven: true,
        ),
      );
    } on ApiException catch (error) {
      problem = problemText(_session, error);
    }
    // They may have chosen something else since.
    if (!mounted || _choice != choice) return;
    setState(() {
      _effect = effect;
      _problem = problem;
    });
  }

  Future<void> _give() async {
    await _session.api.permissions.setPlaceRole(
      _session.serverId!,
      _choice!,
      isGiven: true,
    );
    await _session.reload();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final userId = _userId;
    final roles = _roles;
    final name = userId == null ? null : session.nameOf(userId);
    final (choice, effect) = _effect ?? (null, null);
    return ActionDialog(
      session: session,
      title: widget.places.length == 1
          ? 'Give a role in ${session.nameOfPlace(_place)}'
          : 'Give a role in one place',
      action: 'Give the role',
      onAction: effect == null ? null : _give,
      children: [
        const Muted('It counts there and nowhere else.', size: 15),
        if (widget.userId == null)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () async {
                final picked = await pickPerson(
                  context,
                  session,
                  title: 'Who gets the role?',
                );
                if (picked != null) await _choose(() => _userId = picked);
              },
              icon: userId == null
                  ? const Icon(Icons.person_search_outlined)
                  : Avatar(id: userId, name: name!, size: 24),
              label: Text(name ?? 'Choose a person'),
            ),
          )
        else
          Text('To $name', style: const TextStyle(fontSize: 16)),
        if (widget.places.length > 1)
          DropdownButtonFormField<Place>(
            initialValue: _place,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Where'),
            items: [
              for (final place in widget.places)
                DropdownMenuItem(
                  value: place,
                  child: PlaceName(session, place),
                ),
            ],
            onChanged: (place) => _choose(() => _place = place!),
          ),
        if (_place.isGroup)
          const Muted('For all channels that follow the group'),
        DropdownButtonFormField<String>(
          // Other roles can be given elsewhere, and to someone else.
          key: ValueKey((_place, userId)),
          initialValue: _roleId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Role',
            helperText: 'Only roles below yours there, that you may give',
          ),
          items: [
            for (final role in roles)
              DropdownMenuItem(
                value: role.id,
                child: Text(role.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (id) => _choose(() => _roleId = id),
        ),
        if (choice != null && effect != null)
          ..._result(choice, effect, name!)
        else if (_choice != null && _problem == null)
          const Text('Loading…'),
        if (_problem case final problem?) Problem(problem),
      ],
    );
  }

  List<Widget> _result(PlaceRole choice, RoleEffect effect, String name) {
    final (gained, lost) = _changes(_session, effect);
    final role = _session.roleOf(choice.roleId);
    final rank = [
      _session.rankIn(choice.place, choice.userId),
      role?.position ?? 0,
    ].reduce((a, b) => a > b ? a : b);
    final below = [
      for (final other in _session.server!.roles)
        if (other.position < rank) _session.roleName(other.id),
    ];
    final says = {...?role?.permissions, ...?role?.never};
    return [
      if (gained.isNotEmpty)
        _Fact(Icons.check, '$name will also be able to: ', gained),
      if (lost.isNotEmpty)
        _Fact(Icons.close, '$name will no longer be able to: ', lost),
      if (gained.isEmpty && lost.isEmpty)
        _Fact(Icons.remove, 'Nothing changes ', 'in what $name can do there'),
      _Fact(
        Icons.person_outline,
        'Ranks there above: ',
        '${listed(below)}. $name cannot act on anyone else.',
      ),
      if (forPlaces(says).length < says.length ||
          (role?.limits.isNotEmpty ?? false))
        const Muted('The rest of this role does not count there.'),
    ];
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.what, this.text);

  final IconData icon;
  final String what;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [
      Icon(icon, size: 18),
      Expanded(
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: what,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              TextSpan(text: text),
            ],
          ),
          style: const TextStyle(fontSize: 16),
        ),
      ),
    ],
  );
}

/// One role that someone holds only here, beside the list of them.
class PlaceRoleView extends StatelessWidget {
  const PlaceRoleView({super.key, required this.session, required this.held});

  final Session session;
  final PlaceRole held;

  @override
  Widget build(BuildContext context) {
    final role = session.roleOf(held.roleId);
    if (role == null) return const SizedBox.shrink();
    final kind = session.channelOf(held.place.id)?.kind;
    final fitting = {
      for (final permission in session.permissionRows.forPlace(kind).each)
        permission.name,
    };
    String words(Set<String> names) =>
        session.wordsFor(names.intersection(fitting), isHere: true).join(', ');
    final gives = words(role.permissions);
    final never = words(role.never ?? const {});
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        SectionTitle('${session.nameOf(held.userId)}, ${role.name}'),
        Muted('Only in ${session.whereText(held.place)}', size: 15),
        _Fact(
          Icons.check,
          'The role allows here: ',
          gives.isEmpty ? 'Nothing' : gives,
        ),
        if (never.isNotEmpty) _Fact(Icons.block, 'Never here: ', never),
        _Fact(Icons.person_outline, '', session.rankText(held)),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 10,
          children: [
            if (session.mayOpen(RolesPlace(role.id)))
              OutlinedButton(
                onPressed: () =>
                    ServerNavigation.of(context)(RolesPlace(role.id)),
                child: const Text('Open the role'),
              ),
            if (session.mayTakeIn(held))
              OutlinedButton(
                onPressed: () => takePlaceRole(context, session, held),
                child: const Text('Take this role away'),
              ),
          ],
        ),
      ],
    );
  }
}

/// The roles that one person holds in one place only, each with a way to take it away.
class PlaceRolesOfPerson extends StatelessWidget {
  const PlaceRolesOfPerson({
    super.key,
    required this.session,
    required this.userId,
  });

  final Session session;
  final String userId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final held = [
        for (final one in session.placeRoles)
          if (one.userId == userId) one,
      ];
      final places = session.placesToGiveIn(userId);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionTitle('Roles in one place'),
          for (final one in held)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          session.roleName(one.roleId),
                          style: const TextStyle(fontSize: 16),
                        ),
                        Muted('Only in ${session.whereText(one.place)}'),
                      ],
                    ),
                  ),
                  if (session.roleOf(one.roleId) case final role?
                      when session.mayTakeIn(one))
                    OutlinedButton(
                      onPressed: () => takePlaceRole(context, session, one),
                      child: Text(
                        'Take away',
                        semanticsLabel:
                            'Take away ${role.name} in '
                            '${session.whereText(one.place)}',
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Muted(
            '${held.isEmpty ? 'None. ' : ''}'
            "Channels you can't see are not listed.",
          ),
          if (places.isNotEmpty) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () => givePlaceRole(
                  context,
                  session,
                  places: places,
                  userId: userId,
                ),
                child: const Text('Give a role in one place'),
              ),
            ),
          ],
        ],
      );
    },
  );
}
