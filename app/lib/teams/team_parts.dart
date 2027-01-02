import 'package:material_ui/material_ui.dart';

import '../permissions/ranks.dart';
import '../profiles/person_picture.dart';
import '../state/session.dart';
import '../theme/palette.dart';

/// How someone is called among the people of a call.
String nameAmong(Session session, String id) => id == session.account.id
    ? '${session.account.displayName} (you)'
    : session.nameOf(id, serverId: session.callServerId);

/// A picture and a name in the colour of its role.
class TeamName extends StatelessWidget {
  const TeamName({super.key, required this.session, required this.id});

  final Session session;
  final String id;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 10,
    children: [
      PersonPicture(id: id, name: nameAmong(session, id), size: 26),
      Expanded(
        child: Text(
          nameAmong(session, id),
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16,
            color: context.palette.roleOnMain(session.colourRoleOf(id)?.color),
          ),
        ),
      ),
    ],
  );
}

/// Columns of the same width and height beside each other, or below each other where there
/// is no room.
class TeamColumns extends StatelessWidget {
  const TeamColumns({
    super.key,
    required this.children,
    this.isNarrow = false,
    this.perRow = 3,
  });

  final List<Widget> children;
  final bool isNarrow;
  final int perRow;

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: _gap,
    children: isNarrow
        ? children
        : [
            for (var at = 0; at < children.length; at += perRow)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: _gap,
                  children: [
                    for (var next = at; next < at + perRow; next++)
                      if (next < children.length)
                        Expanded(child: children[next])
                      else if (children.length > perRow)
                        const Spacer(),
                  ],
                ),
              ),
          ],
  );
}
