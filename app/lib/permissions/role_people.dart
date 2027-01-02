import 'package:material_ui/material_ui.dart';

import '../state/session.dart';
import '../theme/palette.dart';
import 'models.dart';
import 'names.dart';
import 'parts.dart';
import 'protection.dart';
import 'ranks.dart';

/// "Who can act on them": for each act, the roles whose people may do it to the people of
/// [role].
class WhoCanAct extends StatelessWidget {
  const WhoCanAct({
    super.key,
    required this.session,
    required this.role,
    required this.valueOf,
    required this.onChanged,
  });

  final Session session;
  final Role role;

  /// The ids of those roles. Null for everyone who ranks above.
  final Set<String>? Function(Act act) valueOf;

  /// Null for someone who may not change the role.
  final void Function(Act act, Set<String>? by)? onChanged;

  @override
  Widget build(BuildContext context) {
    final limited = [
      for (final act in Act.values)
        if (valueOf(act) != null) ...act.nouns,
    ];
    return _Closable(
      icon: Icons.shield_outlined,
      title: 'Who can act on them',
      detail: limited.isEmpty
          ? 'Anyone above this role'
          : 'Limited for ${listed(limited)}',
      children: [
        const Muted(
          'Whoever is chosen still has to rank above this role and have the '
          'permission. For whispers, only the permission counts. Someone with '
          'several roles is protected by each of them. The owner and '
          'administrators always can.',
        ),
        for (final act in Act.values) _row(act),
      ],
    );
  }

  Widget _row(Act act) {
    final chosen = valueOf(act);
    final anyone = act.goesByRank ? 'Anyone above' : 'Anyone';
    final words = chosen == null
        ? anyone
        : chosen.isEmpty
        ? 'Nobody'
        : [
            for (final other in session.server!.roles)
              if (chosen.contains(other.id)) session.roleName(other.id),
          ].join(', ');
    final mayChoose = session.giveable.containsAll(act.permissions);
    final onChanged = mayChoose ? this.onChanged : null;
    return PermissionRow(
      title: act.title,
      detail: this.onChanged != null && !mayChoose
          ? 'You cannot change this, because you may not give this permission'
          : null,
      control: _RoleMenu(
        about: act.title,
        text: words,
        entries: onChanged == null
            ? null
            : [
                CheckboxMenuButton(
                  value: chosen == null,
                  onChanged: (_) => onChanged(act, chosen == null ? {} : null),
                  child: Text(anyone),
                ),
                for (final other in session.server!.roles)
                  if (!other.isEveryone &&
                      (!act.goesByRank ||
                          other.position > role.position ||
                          (chosen?.contains(other.id) ?? false)))
                    CheckboxMenuButton(
                      value: chosen?.contains(other.id) ?? false,
                      closeOnActivate: false,
                      onChanged: (isIn) => onChanged(act, {
                        for (final id in chosen ?? const <String>{})
                          if (id != other.id) id,
                        if (isIn!) other.id,
                      }),
                      child: Text(other.name),
                    ),
              ],
      ),
    );
  }
}

/// "Who can give this role": other roles whose people may give [role].
class WhoCanGive extends StatelessWidget {
  const WhoCanGive({
    super.key,
    required this.session,
    required this.role,
    required this.givers,
    required this.permissions,
    required this.onChanged,
  });

  final Session session;
  final Role role;
  final Set<String> givers;

  /// What [role] allows, with what was changed on the page.
  final Set<String> permissions;

  /// Null for someone who may not change the role.
  final ValueChanged<Set<String>>? onChanged;

  /// Why nobody can be named, if so.
  String? get _problem {
    final strong = permissions.intersection(givingPermissions);
    if (strong.isNotEmpty) {
      final words = listed(session.wordsFor(strong, isHere: false));
      return 'You can name no role here while this one allows: $words.';
    }
    final others = [
      for (final other in session.server!.roles)
        if (other.givers.contains(role.id)) other.name,
    ];
    if (others.isNotEmpty) {
      return 'You can name no role here, because people with this one may give '
          '${listed(others)} themselves.';
    }
    if (onChanged != null &&
        !session.giveable.containsAll({
          'give_roles',
          ...role.permissions,
          ...?role.never,
        })) {
      return 'Only someone who may give this role can name others.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    final named = [
      for (final other in session.server!.roles)
        if (givers.contains(other.id)) other,
    ];
    final choices = [
      for (final other in session.server!.roles)
        if (other.position > role.position &&
            other.givers.isEmpty &&
            !givers.contains(other.id))
          other,
    ];
    final onChanged = problem == null ? this.onChanged : null;
    return _Closable(
      icon: Icons.key_outlined,
      title: 'Who can give this role',
      detail: named.isEmpty
          ? 'Anyone above it who may give all it allows'
          : 'Also the ${named.length == 1 ? 'role' : 'roles'} '
                '${listed([for (final other in named) other.name])}',
      children: [
        const Muted(
          'Anyone above this role who may give all it allows. These roles may '
          'give it too, but never to themselves:',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final other in named)
              InputChip(
                label: Text(other.name),
                deleteButtonTooltipMessage: 'Take ${other.name} off the list',
                onDeleted: onChanged == null
                    ? null
                    : () => onChanged({
                        for (final id in givers)
                          if (id != other.id) id,
                      }),
              ),
            if (named.isEmpty) const Text('None'),
            if (onChanged != null && choices.isNotEmpty)
              _RoleMenu(
                about: 'Who can give this role',
                text: 'Add a role',
                entries: [
                  for (final other in choices)
                    MenuItemButton(
                      onPressed: () => onChanged({...givers, other.id}),
                      child: Text(other.name),
                    ),
                ],
              ),
          ],
        ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Muted(problem),
          )
        else if (onChanged != null && choices.isEmpty && named.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Muted('There is no role above this one that could.'),
          ),
      ],
    );
  }
}

/// A button that says what is chosen and opens a menu. Without [entries], it can't be used.
class _RoleMenu extends StatelessWidget {
  const _RoleMenu({
    required this.about,
    required this.text,
    required this.entries,
  });

  final String about;
  final String text;
  final List<Widget>? entries;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: entries ?? const [],
    builder: (context, menu, _) => OutlinedButton(
      onPressed: entries == null
          ? null
          : () => menu.isOpen ? menu.close() : menu.open(),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(
              text,
              overflow: TextOverflow.ellipsis,
              semanticsLabel: '$about: $text',
            ),
          ),
          const Icon(Icons.expand_more, size: 18),
        ],
      ),
    ),
  );
}

/// A part of the page that starts closed, with a line that says what counts now.
class _Closable extends StatefulWidget {
  const _Closable({
    required this.icon,
    required this.title,
    required this.detail,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String detail;
  final List<Widget> children;

  @override
  State<_Closable> createState() => _ClosableState();
}

class _ClosableState extends State<_Closable> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _isOpen,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: palette.corners,
                onTap: () => setState(() => _isOpen = !_isOpen),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    spacing: 12,
                    children: [
                      Icon(widget.icon, size: 20, color: palette.muted),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Muted(widget.detail),
                          ],
                        ),
                      ),
                      Icon(
                        _isOpen ? Icons.expand_more : Icons.chevron_right,
                        size: 20,
                        color: palette.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_isOpen)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.children,
              ),
            ),
        ],
      ),
    );
  }
}
