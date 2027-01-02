import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'limit_fields.dart';
import 'limits.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'permission_search.dart';
import 'protection.dart';
import 'ranks.dart';
import 'role_change.dart';
import 'role_colour.dart';
import 'role_in_list.dart';
import 'role_look.dart';
import 'role_look_view.dart';
import 'role_people.dart';
import 'role_says.dart';

/// The roles of a server, and what one of them allows everywhere.
class RolesPage extends StatelessWidget {
  const RolesPage({super.key, required this.session, this.roleId});

  final Session session;
  final String? roleId;

  Future<void> _move(BuildContext context, Role role, int position) => attempt(
    context,
    session,
    () => session.api.permissions.updateRole(
      session.serverId!,
      role.id,
      position: position,
    ),
  );

  Widget _list(BuildContext context, Role? open) {
    final roles = session.server!.roles;
    final mine = session.myRank;
    final top = session.rolesOf(session.account.id).firstOrNull;
    final note = Container(
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border.symmetric(
          horizontal: BorderSide(color: context.palette.muted),
        ),
      ),
      child: Muted(
        session.isOwner
            ? 'You own this server, so you can change every role.'
            : top == null
            ? 'You have no role of your own, so you cannot change any.'
            : 'Your highest role is ${top.name}. You can change the roles '
                  'below.',
      ),
    );
    final count = session.memberCount;
    final held = <String, int>{};
    for (final member in session.members) {
      for (final id in member.roleIds) {
        held[id] = (held[id] ?? 0) + 1;
      }
    }
    Widget row(Role role) {
      final isBelow = role.position < mine;
      final people = peopleText(role.isEveryone ? count : held[role.id] ?? 0);
      return PickRow(
        title: session.roleName(role.id),
        detail: isBelow ? people : '$people, not below you',
        leading: Icon(
          isBelow ? Icons.person_outline : Icons.lock_outline,
          size: 20,
          color: context.palette.roleOnMain(role.color),
        ),
        isSelected: role.id == open?.id,
        onTap: () => ServerNavigation.of(context)(RolesPlace(role.id)),
        trailing: [
          if (isBelow && !role.isEveryone) ...[
            IconButton(
              tooltip: 'Move ${role.name} up',
              onPressed:
                  role.position + 1 < mine &&
                      role.position < roles.first.position
                  ? () => _move(context, role, role.position + 1)
                  : null,
              icon: const Icon(Icons.expand_less),
            ),
            IconButton(
              tooltip: 'Move ${role.name} down',
              onPressed: role.position > 1
                  ? () => _move(context, role, role.position - 1)
                  : null,
              icon: const Icon(Icons.expand_more),
            ),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (mine > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FilledButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => _MakeRoleDialog(session),
              ),
              child: const Text('Make a role'),
            ),
          ),
        for (final role in roles)
          if (role.position >= mine) row(role),
        note,
        for (final role in roles)
          if (role.position < mine) row(role),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final roles = session.server!.roles;
    final chosen = roleId == null ? null : session.roleOf(roleId!);
    final open =
        chosen ??
        roles.where((role) => role.position < session.myRank).firstOrNull ??
        roles.firstOrNull;
    return ListAndDetail(
      list: _list(context, open),
      detail: open == null
          ? null
          : _RoleEditor(key: ValueKey(open.id), session: session, role: open),
      isDetailChosen: chosen != null,
      backText: 'All roles',
      onBack: () => ServerNavigation.of(context)(const RolesPlace()),
    );
  }
}

class _RoleEditor extends StatefulWidget {
  const _RoleEditor({super.key, required this.session, required this.role});

  final Session session;
  final Role role;

  @override
  State<_RoleEditor> createState() => _RoleEditorState();
}

class _RoleEditorState extends State<_RoleEditor> {
  late final _name = TextEditingController(text: widget.role.name);

  /// Only what the person changed, so that a change by someone else in the
  /// meantime is not undone.
  final Map<String, RoleSays> _changes = {};
  final Map<RoleLimit, int?> _limits = {};

  /// Whether its people may give a permission to others.
  final Map<String, bool> _mayPass = {};
  final Map<Act, Set<String>?> _protection = {};
  Set<String>? _newGivers;
  ({Color? to})? _newColour;
  bool? _newHidden;
  bool _isBusy = false;

  /// The rows whose parts are shown.
  final Set<String> _open = {};
  final _search = TextEditingController();

  Session get _session => widget.session;
  Role get _role => widget.role;

  @override
  void didUpdateWidget(_RoleEditor old) {
    super.didUpdateWidget(old);
    if (_name.text == old.role.name) _name.text = _role.name;
  }

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  RoleSays _says(String permission) =>
      _changes[permission] ?? _role.says(permission);

  bool _has(String permission) => _says(permission).isAllowed;

  /// Whether roles can say always and never on this server.
  bool get _knowsFirm => _role.never != null;

  /// Whether roles on this server say who may act on them and give them.
  bool get _knowsPeople => _role.protection != null;

  bool _passes(String permission) =>
      _mayPass[permission] ?? !_role.ownOnly.contains(permission);

  Set<String>? _actors(Act act) =>
      _protection.containsKey(act) ? _protection[act] : _role.protection?[act];

  Set<String> get _givers => _newGivers ?? _role.givers;

  /// What the role would allow.
  Set<String> get _permissions => {
    for (final permission in {..._role.permissions, ..._changes.keys})
      if (_has(permission)) permission,
  };

  /// Those that its people would not be allowed to give to others.
  Set<String> get _ownOnly => {
    for (final permission in _permissions)
      if (!_passes(permission)) permission,
  };

  /// The acts about which something else was chosen.
  Map<Act, Set<String>?> get _newProtection => {
    for (final MapEntry(key: act, value: by) in _protection.entries)
      if (!_isSame(by, _role.protection?[act])) act: by,
  };

  static bool _isSame(Set<String>? one, Set<String>? other) =>
      one == null || other == null ? one == other : setEquals(one, other);

  void _forget() {
    _changes.clear();
    _limits.clear();
    _mayPass.clear();
    _protection.clear();
    _newGivers = null;
    _newColour = null;
    _newHidden = null;
  }

  bool get _isAdministrator =>
      _session.server!.permissions.contains('administrator');

  int? _limit(RoleLimit limit) =>
      _limits.containsKey(limit) ? _limits[limit] : _role.limits[limit.id];

  Color? get _colour => switch (_newColour) {
    (:final to) => to,
    null => _role.color,
  };

  bool? get _isHidden => _newHidden ?? _role.isHiddenInList;

  bool get _isChanged =>
      _name.text.trim() != _role.name ||
      _colour != _role.color ||
      _isHidden != _role.isHiddenInList ||
      _changes.entries.any(
        (change) => change.value != _role.says(change.key),
      ) ||
      _limits.entries.any(
        (entry) => entry.value != _role.limits[entry.key.id],
      ) ||
      !setEquals(_ownOnly, _role.ownOnly.intersection(_permissions)) ||
      !setEquals(_givers, _role.givers) ||
      _newProtection.isNotEmpty;

  /// The permissions about which something else was chosen.
  Map<String, RoleSays> get _newSays => {
    for (final MapEntry(:key, :value) in _changes.entries)
      if (value != _role.says(key)) key: value,
  };

  /// What the role would say with what was changed.
  RoleRules get _newRules {
    final changes = _newSays;
    // Also what this app has no words for, as it was.
    Set<String> among(Set<String> old, bool Function(RoleSays says) test) => {
      for (final permission in old)
        if (!changes.containsKey(permission)) permission,
      for (final MapEntry(:key, :value) in changes.entries)
        if (test(value)) key,
    };
    // What is no longer allowed leaves this list by itself.
    final keepsBack = !setEquals(
      _ownOnly,
      _role.ownOnly.intersection(_permissions),
    );
    return RoleRules(
      permissions: among(_role.permissions, (says) => says.isAllowed),
      always: among(_role.always, (says) => says == RoleSays.always),
      never: among(_role.never ?? const {}, (says) => says == RoleSays.never),
      ownOnly: keepsBack ? _ownOnly : null,
      givers: setEquals(_givers, _role.givers) ? null : _givers,
      protection: _newProtection,
    );
  }

  LookFrom _lookFrom() {
    final api = _session.api.permissions;
    final serverId = _session.serverId!;
    // Nothing else changes what its people see and do.
    final hasChanges = _newSays.isNotEmpty;
    return LookFrom(
      roleId: _role.id,
      hasChanges: hasChanges,
      load: (roleIds) async {
        if (!hasChanges) {
          return Compared.unchanged(await api.previewRoles(serverId, roleIds));
        }
        final effect = await api.tryRole(
          serverId,
          _role.id,
          _newRules,
          seeAs: roleIds,
        );
        return effect.seen ?? (throw ApiException.notNull9);
      },
    );
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    final name = _name.text.trim();
    // The page follows changes by others, so this may be newer than when it opened.
    final loaded = _role;
    final changes = _newSays;
    final rules = _newRules;
    final keepsBack = rules.ownOnly != null;
    final namesGivers = rules.givers != null;
    final protection = rules.protection;
    final givers = _givers;
    final isConfirmed = await confirmRoleChange(
      context,
      _session,
      opensAll: changes['view_channel'] == RoleSays.always,
      forbids: changes.values.contains(RoleSays.never),
      concernsOthers:
          protection.isNotEmpty ||
          givers.isNotEmpty &&
              (givers.difference(loaded.givers).isNotEmpty ||
                  rules.permissions.difference(loaded.permissions).isNotEmpty),
      roleName: _session.roleName(loaded.id),
      attempt: () => _session.api.permissions.tryRole(
        _session.serverId!,
        loaded.id,
        rules,
      ),
    );
    if (!isConfirmed) {
      if (mounted) setState(() => _isBusy = false);
      return;
    }
    // They count only together, or someone else's change in the meantime would mix with this.
    final sendsFirm =
        _knowsFirm &&
        changes.keys.any(
          (name) => changes[name]!.isFirm || loaded.says(name).isFirm,
        );
    final limits = {
      for (final MapEntry(:key, :value) in _limits.entries)
        if (value != _role.limits[key.id]) key.id: value,
    };
    try {
      await _session.api.permissions.updateRole(
        _session.serverId!,
        _role.id,
        name: name == _role.name ? null : name,
        permissions: changes.isEmpty ? null : rules.permissions,
        expected: changes.isEmpty ? null : loaded.permissions,
        always: sendsFirm ? rules.always : null,
        never: sendsFirm ? rules.never : null,
        expectedAlways: sendsFirm ? loaded.always : null,
        expectedNever: sendsFirm ? loaded.never : null,
        color: _colour == _role.color ? null : _newColour,
        isHiddenInList: _isHidden == _role.isHiddenInList ? null : _newHidden,
        limits: limits,
        expectedLimits: {for (final id in limits.keys) id: loaded.limits[id]},
        ownOnly: rules.ownOnly,
        expectedOwnOnly: keepsBack ? loaded.ownOnly : null,
        givers: rules.givers,
        expectedGivers: namesGivers ? loaded.givers : null,
        protection: protection,
        expectedProtection: {
          for (final act in protection.keys) act: loaded.protection?[act],
        },
      );
      await _session.reload();
      _forget();
      messenger.showSnackBar(const SnackBar(content: Text('Role saved.')));
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.conflict) {
        await _showAsItIsNow(messenger);
      } else {
        messenger.showSnackBar(
          SnackBar(content: Text(problemText(_session, error))),
        );
      }
    }
    if (mounted) setState(() => _isBusy = false);
  }

  /// Drops what the person changed: they chose it for a role that is different now.
  Future<void> _showAsItIsNow(ScaffoldMessengerState messenger) async {
    await _session.reload();
    if (mounted) {
      _forget();
      _name.text = _session.roleOf(_role.id)?.name ?? _role.name;
    }
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'Someone else changed this role, so yours was not saved. This is how it '
          'is now.',
        ),
      ),
    );
  }

  Future<void> _delete() async {
    final open = ServerNavigation.of(context);
    final serverId = _session.serverId!;
    final isDone = await askFirst(
      context,
      _session,
      title: 'Delete ${_role.name}?',
      text:
          'Everyone who has it loses what it allows, in the whole server and in '
          'every channel. This cannot be undone.',
      action: 'Delete role',
      onAction: () async {
        await _session.api.permissions.deleteRole(serverId, _role.id);
        await _session.reload();
      },
    );
    if (isDone) open(const RolesPlace());
  }

  bool _mayGive(PermissionInfo permission) =>
      _session.giveable.contains(permission.name);

  /// Why it can't be allowed, whoever asks. Those who may give this role could otherwise use it
  /// to give themselves more.
  String? _barrier(PermissionInfo permission) =>
      _givers.isNotEmpty &&
          givingPermissions.contains(permission.name) &&
          !_has(permission.name)
      ? 'Not while other roles may give this one'
      : null;

  /// Whether the person may choose something else for it. Only administrators take away what
  /// is always allowed.
  bool _maySet(PermissionInfo permission) =>
      _mayGive(permission) &&
      (_isAdministrator || _says(permission.name) != RoleSays.always);

  void _set(Iterable<PermissionInfo> permissions, RoleSays says) =>
      setState(() {
        for (final permission in permissions) {
          if (says.isAllowed && _barrier(permission) != null) continue;
          _changes[permission.name] = says.fits(permission)
              ? says
              : RoleSays.allow;
          if (says.isAllowed) _keepToMine(permission);
        }
      });

  /// The server lets nobody allow something with a higher limit than their own.
  void _keepToMine(PermissionInfo permission) {
    for (final limit in RoleLimit.of(permission.name)) {
      final own = _session.server!.limits?[limit.id];
      final now = _limit(limit);
      if (own != null && (now == null || now > own)) _limits[limit] = own;
    }
  }

  /// The limits in the row of a permission. None on a server that is too old for them.
  List<RoleLimit> _limitsOf(PermissionInfo permission) => [
    if (_session.server!.limits != null) ...RoleLimit.of(permission.name),
  ];

  /// What the row says of its limits while it is closed.
  String? _limitsInShort(Iterable<PermissionInfo> permissions) {
    final set = [
      for (final permission in permissions)
        for (final limit in _limitsOf(permission))
          if (_limit(limit) case final most?) limit.atMost(most),
    ];
    return set.isEmpty ? null : set.join(', ');
  }

  void _toggle(String row) =>
      setState(() => _open.contains(row) ? _open.remove(row) : _open.add(row));

  /// Null stands for some of them.
  Widget _box(
    String about,
    bool? value, {
    required void Function()? onPressed,
  }) => Semantics(
    label: about,
    value: value == null ? 'partly' : null,
    child: Checkbox(
      tristate: value == null,
      value: value,
      onChanged: onPressed == null ? null : (_) => onPressed(),
    ),
  );

  Widget _permission(PermissionInfo permission, bool mayChange) {
    final mayGive = _mayGive(permission);
    final says = _says(permission.name);
    final has = says.isAllowed;
    final hasChoices = _knowsFirm && RoleSays.never.fits(permission);
    final limits = _limitsOf(permission);
    final isOpen = _open.contains(permission.name);
    final barrier = _barrier(permission);
    final detail = [
      ?mayChange && !mayGive
          ? _session.notGiveable(permission.name)
          : mayChange && barrier != null
          ? barrier
          : mayChange && !_maySet(permission)
          ? 'Only administrators can change this'
          : permission.detail,
      ?_limitsInShort([permission]),
    ].join('. ');
    final row = PermissionRow(
      title: permission.onServer,
      detail: detail.isEmpty ? null : detail,
      keepsBeside: true,
      isOpen: limits.isEmpty && !hasChoices ? null : isOpen,
      onOpen: () => _toggle(permission.name),
      control: says.isFirm
          ? FirmSign(says)
          : _box(
              permission.onServer,
              has,
              onPressed: mayChange && !_isBusy && mayGive && barrier == null
                  ? () => _set([
                      permission,
                    ], has ? RoleSays.notSet : RoleSays.allow)
                  : null,
            ),
    );
    if (limits.isEmpty && !hasChoices || !isOpen) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        if (hasChoices)
          RoleChoices(
            permission: permission,
            value: says,
            refusal: (says) => says.isAllowed && barrier != null
                ? barrier
                : says == RoleSays.always && !_isAdministrator
                ? 'Only administrators can choose this'
                : null,
            onChanged: mayChange && !_isBusy && _maySet(permission)
                ? (says) => _set([permission], says)
                : null,
          ),
        if (_knowsPeople && hasChoices)
          Padding(
            padding: const EdgeInsets.only(left: 28, bottom: 8),
            child: Material(
              type: MaterialType.transparency,
              child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: has && _passes(permission.name),
                title: const Text(
                  'May give this to others',
                  style: TextStyle(fontSize: 16),
                ),
                subtitle: Muted(
                  !has
                      ? 'Only for what this role allows'
                      : _permissions.any(givingPermissions.contains)
                      ? 'In roles and channels that they may change'
                      : 'Counts only with permission to change or give roles, or '
                            'to change channels',
                ),
                onChanged: has && mayChange && !_isBusy && mayGive
                    ? (mayPass) =>
                          setState(() => _mayPass[permission.name] = mayPass!)
                    : null,
              ),
            ),
          ),
        if (limits.isNotEmpty)
          LimitFields(
            session: _session,
            limits: limits,
            valueOf: _limit,
            isAllowed: has,
            onChanged: mayChange && !_isBusy
                ? (limit, most) => setState(() => _limits[limit] = most)
                : null,
          ),
      ],
    );
  }

  Widget _row(PermissionGroup row, bool mayChange) {
    if (!row.hasParts) return _permission(row.parts.single, mayChange);
    final count = row.parts.length;
    final allowed = row.parts.where((part) => _has(part.name)).length;
    final never = row.parts
        .where((part) => _says(part.name) == RoleSays.never)
        .length;
    final mine = [...row.parts.where(_mayGive)];
    // The box leaves never and always as they are.
    final free = [
      ...mine.where(
        (part) => !_says(part.name).isFirm && _barrier(part) == null,
      ),
    ];
    final settable = [...row.parts.where(_maySet)];
    final isOpen = _open.contains(row.title);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PermissionRow(
          title: row.title,
          detail: [
            [
              row.isHeading || never > 0 || allowed > 0 && allowed < count
                  ? '$allowed of $count allowed'
                  : '$count parts',
              if (never > 0) '$never never',
            ].join(', '),
            if (mayChange && mine.isEmpty)
              _session.notGiveable(row.parts.first.name)
            else if (mayChange && mine.length < count)
              'You can give ${mine.length} of them'
            else
              ?row.detail,
            if (!isOpen) ?_limitsInShort(row.parts),
          ].join('. '),
          keepsBeside: true,
          isOpen: isOpen,
          onOpen: () => _toggle(row.title),
          control: row.isHeading
              ? null
              : _box(
                  row.title,
                  allowed == count
                      ? true
                      : allowed == 0
                      ? false
                      : null,
                  onPressed: mayChange && !_isBusy && free.isNotEmpty
                      // From some of them, the first press allows the rest.
                      ? () => _set(
                          free,
                          free.every((part) => _has(part.name))
                              ? RoleSays.notSet
                              : RoleSays.allow,
                        )
                      : null,
                ),
        ),
        if (isOpen)
          Padding(
            padding: const EdgeInsets.only(left: 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Nobody should set recording by setting something else.
                if (_knowsFirm &&
                    mayChange &&
                    !row.isHeading &&
                    settable.isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: _setAll(row, settable),
                  ),
                for (final part in row.parts) _permission(part, mayChange),
              ],
            ),
          ),
      ],
    );
  }

  Widget _setAll(PermissionGroup row, List<PermissionInfo> parts) =>
      PopupMenuButton<RoleSays>(
        tooltip: 'Set all parts of: ${row.title}',
        enabled: !_isBusy,
        onSelected: (says) => _set(parts, says),
        itemBuilder: (_) => [
          for (final says in RoleSays.values)
            if (parts.any(says.fits) &&
                (says != RoleSays.always || _isAdministrator))
              PopupMenuItem(
                value: says,
                child: Row(
                  spacing: 10,
                  children: [Icon(says.icon, size: 18), Text(says.word)],
                ),
              ),
        ],
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Text('Set all to…', style: TextStyle(fontSize: 15)),
              Icon(Icons.arrow_drop_down, size: 20),
            ],
          ),
        ),
      );

  Widget _section(PermissionSection section, bool mayChange) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionTitle(section.title),
      for (final row in _session.permissionRows)
        if (row.section == section) _row(row, mayChange),
    ],
  );

  Future<void> _copy() async {
    final copied = await showDialog<_Copied>(
      context: context,
      builder: (_) => _CopyRoleDialog(
        session: _session,
        role: _role,
        says: _says,
        limitNow: _limit,
        isHandedOut: _givers.isNotEmpty,
      ),
    );
    if (copied == null || !mounted) return;
    setState(() {
      _changes.addAll(copied.permissions);
      _limits.addAll(copied.limits);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mayChange = _role.position < _session.myRank;
    Widget column(List<PermissionSection> sections) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [for (final section in sections) _section(section, mayChange)],
    );
    const left = [PermissionSection.messages, PermissionSection.calls];
    const right = [PermissionSection.people, PermissionSection.server];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 20,
      children: [
        LabelledField(
          label: 'Role name',
          controller: _name,
          isEnabled: mayChange && !_isBusy,
          onChanged: (_) => setState(() {}),
        ),
        if (!mayChange)
          const Muted('You can only change roles below your highest one.')
        else if (_role.isEveryone)
          const Muted('Everyone on the server has this role.'),
        if (!_role.isEveryone)
          RoleColourPicker(
            colour: _colour,
            exampleName: _session.account.displayName,
            onChanged: mayChange && !_isBusy
                ? (colour) => setState(() => _newColour = (to: colour))
                : null,
          ),
        if (!_role.isEveryone)
          if (_isHidden case final isHidden?)
            RoleInListSwitch(
              isHidden: isHidden,
              onChanged: mayChange && !_isBusy
                  ? (isHidden) => setState(() => _newHidden = isHidden)
                  : null,
            ),
        Row(
          spacing: 12,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: PermissionSearch(
                    controller: _search,
                    onChanged: () => setState(() {}),
                  ),
                ),
              ),
            ),
            if (mayChange && _session.server!.roles.length > 1)
              OutlinedButton(
                onPressed: _isBusy ? null : _copy,
                child: const Text('Copy from…'),
              ),
          ],
        ),
        if (!knownPermissions.containsAll(_role.permissions) ||
            !knownPermissions.containsAll(_session.server!.permissions))
          const Muted(
            "This server has settings that this version of the app can't show. "
            'They stay as they are.',
          ),
        if (_search.text.trim().isNotEmpty)
          FoundPermissions(
            rows: _session.permissionRows,
            text: _search.text,
            rowOf: (permission) => _permission(permission, mayChange),
          )
        else
          LayoutBuilder(
            builder: (context, box) => box.maxWidth < 640
                ? column([...left, ...right])
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 32,
                    children: [
                      Expanded(child: column(left)),
                      Expanded(child: column(right)),
                    ],
                  ),
          ),
        if (_knowsPeople && _search.text.trim().isEmpty) ...[
          WhoCanAct(
            session: _session,
            role: _role,
            valueOf: _actors,
            onChanged: mayChange && !_isBusy
                ? (act, by) => setState(() => _protection[act] = by)
                : null,
          ),
          if (!_role.isEveryone)
            WhoCanGive(
              session: _session,
              role: _role,
              givers: _givers,
              permissions: _permissions,
              onChanged: mayChange && !_isBusy
                  ? (givers) => setState(() => _newGivers = givers)
                  : null,
            ),
        ],
        if (mayChange)
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 10,
            children: [
              if (!_role.isEveryone)
                OutlinedButton(
                  onPressed: _isBusy ? null : _delete,
                  child: const Text('Delete role'),
                ),
              if (_session.mayLookAs(_role.id))
                SeeItLikeThis(from: _isBusy ? null : _lookFrom)
              else if (_session.mayOpen(PreviewPlace(Subject.role(_role.id))))
                OutlinedButton(
                  onPressed: () => ServerNavigation.of(context)(
                    PreviewPlace(Subject.role(_role.id)),
                  ),
                  child: Text('Preview as ${_session.roleName(_role.id)}'),
                ),
              FilledButton(
                onPressed: _isBusy || !_isChanged ? null : _save,
                child: const Text('Save'),
              ),
            ],
          ),
      ],
    );
  }
}

/// What to take over from another role.
typedef _Copied = ({
  Map<String, RoleSays> permissions,
  Map<RoleLimit, int?> limits,
});

/// Asks which role to take over, and says what that changes. Answers with the changes, which
/// are not saved yet.
class _CopyRoleDialog extends StatefulWidget {
  const _CopyRoleDialog({
    required this.session,
    required this.role,
    required this.says,
    required this.limitNow,
    required this.isHandedOut,
  });

  final Session session;
  final Role role;

  /// What [role] says now, with what was changed on the page.
  final RoleSays Function(String permission) says;
  final int? Function(RoleLimit limit) limitNow;

  /// Whether other roles may give [role], so that it can't allow everything.
  final bool isHandedOut;

  @override
  State<_CopyRoleDialog> createState() => _CopyRoleDialogState();
}

class _CopyRoleDialogState extends State<_CopyRoleDialog> {
  Role? _from;

  Widget _line(IconData icon, String what, List<String> words) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [
      Icon(icon, size: 20),
      Expanded(
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '$what: ',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              TextSpan(text: words.join(', ')),
            ],
          ),
          style: const TextStyle(fontSize: 16),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final held = session.giveable;
    final name = session.roleName(widget.role.id);
    final from = _from;
    final changes = <String, RoleSays>{};
    final leftOut = <String>{};
    if (from != null) {
      for (final PermissionInfo(name: permission)
          in session.permissionRows.each) {
        final now = widget.says(permission), says = from.says(permission);
        if (says == now) continue;
        final needsAdministrator =
            now == RoleSays.always || says == RoleSays.always;
        final isBarred =
            widget.isHandedOut &&
            says.isAllowed &&
            givingPermissions.contains(permission);
        if (held.contains(permission) &&
            !isBarred &&
            (!needsAdministrator || held.contains('administrator'))) {
          changes[permission] = says;
        } else {
          leftOut.add(permission);
        }
      }
    }
    Set<String> becoming(bool Function(RoleSays now, RoleSays says) test) => {
      for (final MapEntry(:key, :value) in changes.entries)
        if (test(widget.says(key), value)) key,
    };
    final limits = <RoleLimit, int?>{};
    final heldBack = <String>[];
    if (from != null && session.server!.limits != null) {
      for (final limit in RoleLimit.values) {
        var most = from.limits[limit.id];
        final own = session.server!.limits![limit.id];
        final isTooMuch = own != null && (most == null || most > own);
        // Something that it now allows needs a limit that is not above their own.
        if (isTooMuch && (changes[limit.permission]?.isAllowed ?? false)) {
          most = own;
        } else if (isTooMuch) {
          if (most != widget.limitNow(limit)) heldBack.add(limit.title);
          continue;
        }
        if (most != widget.limitNow(limit)) limits[limit] = most;
      }
    }
    List<String> words(Set<String> names) =>
        session.wordsFor(names, isHere: false);
    final isSame = changes.isEmpty && limits.isEmpty;
    return AlertDialog(
      title: const Text('Copy from another role'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            DropdownButtonFormField<Role>(
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Copy what this role says',
              ),
              items: [
                for (final role in session.server!.roles)
                  if (role.id != widget.role.id)
                    DropdownMenuItem(
                      value: role,
                      child: Text(
                        session.roleName(role.id),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
              ],
              onChanged: (role) => setState(() => _from = role),
            ),
            if (from != null) ...[
              Text(
                isSame
                    ? 'Nothing will change in $name'
                    : 'This will change in $name',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              for (final (icon, what, names) in [
                (
                  Icons.check,
                  'Also allows',
                  becoming((now, to) => to == RoleSays.allow && !now.isAllowed),
                ),
                (
                  Icons.check,
                  'Still allows, unless a channel denies it',
                  becoming((now, to) => to == RoleSays.allow && now.isAllowed),
                ),
                (
                  Icons.close,
                  'No longer allows',
                  becoming((now, to) => to == RoleSays.notSet && now.isAllowed),
                ),
                (
                  Icons.remove,
                  'No longer says never',
                  becoming(
                    (now, to) => to == RoleSays.notSet && !now.isAllowed,
                  ),
                ),
                (
                  RoleSays.always.icon,
                  'Always allows',
                  becoming((_, to) => to == RoleSays.always),
                ),
                (
                  RoleSays.never.icon,
                  'Never allows',
                  becoming((_, to) => to == RoleSays.never),
                ),
              ])
                if (names.isNotEmpty) _line(icon, what, words(names)),
              if (leftOut.isNotEmpty)
                _line(
                  Icons.lock_outline,
                  'Left out, because it cannot be given here',
                  words(leftOut),
                ),
              if (limits.isNotEmpty)
                _line(Icons.speed, 'Limits', [
                  for (final MapEntry(:key, :value) in limits.entries)
                    '${key.title}: ${value == null ? 'not set' : key.inWords(value)}',
                ]),
              if (heldBack.isNotEmpty)
                _line(
                  Icons.lock_outline,
                  'Limits left as they are, because yours are lower',
                  heldBack,
                ),
            ],
            const Muted(
              'The name, the color, the place in the list, and who can act on or '
              'give the role are not copied. Nothing is saved until you press '
              'Save.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: isSame
              ? null
              : () => Navigator.pop(context, (
                  permissions: changes,
                  limits: limits,
                )),
          child: Text('Copy into $name'),
        ),
      ],
    );
  }
}

class _MakeRoleDialog extends StatefulWidget {
  const _MakeRoleDialog(this.session);

  final Session session;

  @override
  State<_MakeRoleDialog> createState() => _MakeRoleDialogState();
}

class _MakeRoleDialogState extends State<_MakeRoleDialog> {
  final _name = TextEditingController();
  List<ReadyMadeRole> _offers = const [];
  ReadyMadeRole? _start;

  @override
  void initState() {
    super.initState();
    _loadOffers();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadOffers() async {
    try {
      final offers = await widget.session.api.permissions.readyMadeRoles();
      if (mounted) setState(() => _offers = offers);
    } on ApiException {
      // An empty role is still a good start.
    }
  }

  void _pick(ReadyMadeRole? start) => setState(() {
    if (_name.text.isEmpty || _name.text == _start?.name) {
      _name.text = start?.name ?? '';
    }
    _start = start;
  });

  Future<void> _make() async {
    final session = widget.session;
    final name = _name.text.trim();
    if (name.isEmpty) throw const FormatException('Give the role a name.');
    final server = session.server!;
    final permissions = {...?_start?.permissions}
        .intersection(session.giveable);
    await session.api.permissions.createRole(
      server.id,
      name: name,
      permissions: permissions,
      // The server lets nobody allow something with a higher limit than their own.
      limits: {
        for (final limit in RoleLimit.values)
          if (permissions.contains(limit.permission))
            limit.id: ?server.limits?[limit.id],
      },
    );
    await session.reload();
  }

  @override
  Widget build(BuildContext context) => ActionDialog(
    session: widget.session,
    title: 'Make a role',
    action: 'Make role',
    onAction: _make,
    children: [
      LabelledField(label: 'Role name', controller: _name, autofocus: true),
      if (_offers.isNotEmpty)
        Material(
          type: MaterialType.transparency,
          child: RadioGroup<ReadyMadeRole?>(
            groupValue: _start,
            onChanged: _pick,
            child: Column(
              children: [
                const RadioListTile<ReadyMadeRole?>(
                  contentPadding: EdgeInsets.zero,
                  value: null,
                  title: Text('Start with nothing allowed'),
                ),
                for (final offer in _offers)
                  RadioListTile<ReadyMadeRole?>(
                    contentPadding: EdgeInsets.zero,
                    value: offer,
                    title: Text('Start as ${offer.name}'),
                    subtitle: Text(
                      listed(
                        widget.session.wordsFor(
                          offer.permissions,
                          isHere: false,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      Muted(
        [
          'It starts at the bottom of the list. Give it to people afterwards.',
          if (_start case final start?
              when !widget.session.giveable.containsAll(start.permissions))
            'What you may not give to others is left out.',
        ].join(' '),
      ),
    ],
  );
}
