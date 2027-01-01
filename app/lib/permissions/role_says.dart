import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'names.dart';
import 'parts.dart';

/// What a role says about one permission. Never beats what any other role and any channel
/// says, also always. Neither changes anything for the owner and administrators.
enum RoleSays {
  allow('Allow', Icons.check),
  notSet('Not set', Icons.remove),
  never('Never', Icons.block),
  always('Always', Icons.done_all);

  const RoleSays(this.word, this.icon);

  final String word;
  final IconData icon;

  /// Whether the role by itself lets people do it.
  bool get isAllowed => this == allow || this == always;

  /// Whether a tick box can't show it.
  bool get isFirm => this == never || this == always;

  /// Whether a role can say this about [permission]. Always means the same as allow where no
  /// channel can deny it, and an administrator is above both.
  bool fits(PermissionInfo permission) => switch (this) {
    always => permission.fitsPlaces,
    never => permission.name != 'administrator',
    allow || notSet => true,
  };

  String _about(PermissionInfo permission) => switch (this) {
    allow when permission.fitsPlaces => 'Unless a channel denies it',
    allow => 'In the whole server',
    notSet => 'This role leaves it to their other roles',
    never when permission.fitsPlaces =>
      'They cannot, whatever another role or a channel allows',
    never => 'They cannot, whatever another role allows',
    always => 'In every channel, whatever the channel says',
  };
}

/// Never or always, where the tick box would be.
class FirmSign extends StatelessWidget {
  const FirmSign(this.says, {super.key});

  final RoleSays says;

  @override
  Widget build(BuildContext context) {
    final colour = says == RoleSays.never
        ? context.palette.danger
        : context.palette.text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        Icon(says.icon, size: 18, color: colour),
        Text(
          says.word,
          style: TextStyle(
            fontSize: 15,
            color: colour,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }
}

/// The choices for one permission, below its row.
class RoleChoices extends StatelessWidget {
  const RoleChoices({
    super.key,
    required this.permission,
    required this.value,
    required this.isAdministrator,
    required this.onChanged,
  });

  final PermissionInfo permission;
  final RoleSays value;

  /// Whether the person who chooses is one. Others can't choose always.
  final bool isAdministrator;

  /// Null for someone who may not change it.
  final ValueChanged<RoleSays>? onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: permission.onServer,
    child: Padding(
      padding: const EdgeInsets.only(left: 28, top: 4, bottom: 8),
      child: Material(
        type: MaterialType.transparency,
        child: RadioGroup<RoleSays>(
          groupValue: value,
          onChanged: (says) => onChanged?.call(says!),
          child: Column(
            children: [
              for (final says in RoleSays.values)
                if (says.fits(permission)) _choice(says),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _choice(RoleSays says) {
    final isRefused = says == RoleSays.always && !isAdministrator;
    return RadioListTile<RoleSays>(
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: says,
      enabled: onChanged != null && !isRefused,
      title: Text(
        says.word,
        style: TextStyle(
          fontSize: 16,
          fontWeight: says == value ? FontWeight.bold : null,
        ),
      ),
      subtitle: Muted(
        isRefused
            ? 'Only administrators can choose this'
            : says._about(permission),
      ),
    );
  }
}
