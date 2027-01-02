import '../state/session.dart';
import 'models.dart';
import 'names.dart';
import 'ranks.dart';

/// What decided [reason], for the person called [name]. [heldIn] is where they hold a role that
/// they hold in one place only, if that is known.
String reasonText(
  Session session,
  Reason reason, {
  required String name,
  required String? groupId,
  Place? heldIn,
}) {
  final result = reason.isAllowed ? 'Allowed' : 'Denied';
  String inGroup(String id) =>
      'in the group ${session.groupOf(id)?.name ?? 'it follows'}';
  final where = groupId == null ? 'in this channel' : inGroup(groupId);
  final whereHeld = switch (heldIn) {
    null => where,
    Place(isGroup: true, :final id) => inGroup(id),
    _ => 'here',
  };
  final roles = listed(reason.roleIds.map(session.roleName));
  final theRoles = reason.roleIds.length == 1
      ? 'the role $roles'
      : 'the roles $roles';
  return switch (reason.decidedBy) {
    'owner' => '$name owns this server',
    'administrator' => 'Administrator, through $theRoles',
    'cannot_view' => '$name cannot see this channel',
    'closed' => 'What broke is over, so nobody can write here',
    'timeout' => '$name is timed out',
    'lockdown' => 'Only moderators can write during the lockdown',
    'mute' => 'A moderator muted $name here',
    'camera_stop' => "A moderator stopped $name's camera here",
    'removal' => 'A moderator took $name out of the call here',
    'override_for_person' => '$result for $name $where',
    'override_for_roles' => '$result for $theRoles $where',
    'override_for_everyone' => '$result for everyone $where',
    'never' => 'Never, because of $theRoles',
    'always' => 'Always allowed by $theRoles',
    'role_held_here' =>
      'Allowed by $theRoles, which $name holds only $whereHeld',
    'roles' when reason.roleIds.isEmpty => "None of $name's roles allow it",
    'roles' => 'Allowed by $theRoles',
    _ => 'The server decided this',
  };
}
