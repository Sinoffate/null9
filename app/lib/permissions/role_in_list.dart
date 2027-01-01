import 'package:material_ui/material_ui.dart';

import 'parts.dart';

/// Whether the people list puts people under a role.
class RoleInListSwitch extends StatelessWidget {
  const RoleInListSwitch({
    super.key,
    required this.isHidden,
    required this.onChanged,
  });

  final bool isHidden;

  /// Null when this person may not change it.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Hide in the people list'),
      subtitle: const Muted(
        'People who are online stand under their highest role that is not '
        'hidden. The color still counts, and profiles still show the role.',
      ),
      value: isHidden,
      onChanged: onChanged,
    ),
  );
}
