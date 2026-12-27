import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'names.dart';
import 'navigation.dart';
import 'parts.dart';
import 'ranks.dart';
import 'role_colour.dart';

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
  final Map<String, bool> _changes = {};
  ({Color? to})? _newColour;
  bool _isBusy = false;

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
    super.dispose();
  }

  bool _has(String permission) =>
      _changes[permission] ?? _role.permissions.contains(permission);

  Color? get _colour => switch (_newColour) {
    (:final to) => to,
    null => _role.color,
  };

  bool get _isChanged =>
      _name.text.trim() != _role.name ||
      _colour != _role.color ||
      _changes.entries.any(
        (change) => change.value != _role.permissions.contains(change.key),
      );

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isBusy = true);
    final name = _name.text.trim();
    // The page follows changes by others, so this may be newer than when it opened.
    final loaded = _role.permissions;
    try {
      await _session.api.permissions.updateRole(
        _session.serverId!,
        _role.id,
        name: name == _role.name ? null : name,
        permissions: _changes.isEmpty
            ? null
            : {
                for (final permission in loaded)
                  if (_changes[permission] ?? true) permission,
                for (final MapEntry(:key, :value) in _changes.entries)
                  if (value) key,
              },
        expected: _changes.isEmpty ? null : loaded,
        color: _colour == _role.color ? null : _newColour,
      );
      await _session.reload();
      _changes.clear();
      _newColour = null;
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
      _changes.clear();
      _newColour = null;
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

  Widget _section(PermissionSection section, bool mayChange) {
    final held = _session.server!.permissions;
    final permissions = _session.known(
      allPermissions.where((permission) => permission.section == section),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(section.title),
        for (final permission in permissions)
          PermissionRow(
            title: permission.onServer,
            detail: mayChange && !held.contains(permission.name)
                ? 'You cannot give this, because you do not have it'
                : permission.detail,
            keepsBeside: true,
            control: Semantics(
              label: permission.onServer,
              child: Checkbox(
                value: _has(permission.name),
                onChanged:
                    mayChange && !_isBusy && held.contains(permission.name)
                    ? (value) =>
                          setState(() => _changes[permission.name] = value!)
                    : null,
              ),
            ),
          ),
      ],
    );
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
    await session.api.permissions.createRole(
      session.serverId!,
      name: name,
      permissions: {...?_start?.permissions}
          .intersection(session.server!.permissions),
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
                      listed([
                        for (final permission in allPermissions)
                          if (offer.permissions.contains(permission.name))
                            permission.onServer,
                      ]),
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
              when !widget.session.server!.permissions.containsAll(
                start.permissions,
              ))
            'What you may not do yourself is left out.',
        ].join(' '),
      ),
    ],
  );
}
