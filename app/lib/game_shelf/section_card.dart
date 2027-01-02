import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show askFirst;
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'covered_field.dart';
import 'shelf.dart';
import 'shelf_parts.dart';
import 'shelf_windows.dart';
import 'shelf_words.dart';
import 'shelves.dart';
import 'versions_window.dart';

/// One section on the page of a game.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.session,
    required this.game,
    required this.section,
    required this.uncovered,
    required this.canEdit,
  });

  final Session session;
  final ShelfGame game;
  final ShelfSection section;
  final Uncovered uncovered;

  /// Whether the person can change it now.
  final bool canEdit;

  List<List<Widget>> _menu(BuildContext context) {
    final api = session.api.shelf;
    final serverId = game.serverId;
    final at = game.sections.indexOf(section);
    void move(String? after) => unawaited(
      changeShelf(
        context,
        session,
        serverId,
        () => api.placeSection(section.id, after: after),
      ),
    );
    return [
      [
        MenuRow(
          icon: Icons.edit_outlined,
          text: 'Edit',
          onPressed: () => session.shelves.open(
            serverId,
            ShelfPlace(game.id, sectionId: section.id, isWriting: true),
          ),
        ),
        MenuRow(
          icon: Icons.lock_outline,
          text: 'Who can read it',
          onPressed: () => unawaited(
            showShelfWindow(
              context,
              session,
              serverId,
              AudienceWindow.ofSection(
                session: session,
                game: game,
                section: section,
              ),
            ),
          ),
        ),
        if (at > 0)
          MenuRow(
            icon: Icons.expand_less,
            text: 'Move up',
            onPressed: () => move(at > 1 ? game.sections[at - 2].id : null),
          ),
        if (at < game.sections.length - 1)
          MenuRow(
            icon: Icons.expand_more,
            text: 'Move down',
            onPressed: () => move(game.sections[at + 1].id),
          ),
        MenuRow(
          icon: Icons.history,
          text: 'Earlier versions',
          onPressed: () => unawaited(
            showShelfWindow(
              context,
              session,
              serverId,
              VersionsWindow(session: session, game: game, section: section),
            ),
          ),
        ),
      ],
      [
        MenuRow(
          icon: Icons.delete_outline,
          text: 'Delete…',
          isHarmful: true,
          onPressed: () => unawaited(
            askFirst(
              context,
              session,
              title: 'Delete "${section.title}"?',
              text:
                  'Nobody can read it then. People who may edit the shelf can '
                  'bring it back for 30 days.',
              action: 'Delete it',
              onAction: () async {
                await api.deleteSection(section.id);
                await session.shelves.load(serverId);
              },
            ),
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final roles = session.server?.roles ?? const [];
    final closed = closedText(roles, section.roleIds);
    final title = StreamerScope.safeText(context, section.title);
    final small = TextStyle(fontSize: 14, color: palette.muted);
    final names = shelfRoles(roles, section.roleIds ?? const []);
    final lock = closed == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(Icons.lock_outline, size: 16, color: palette.muted),
              Flexible(child: Text(closed, style: small)),
            ],
          );
    return ShelfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Semantics(
                      container: true,
                      header: true,
                      label: closed == null
                          ? null
                          : '$title, ${closed[0].toLowerCase()}'
                                '${closed.substring(1)}',
                      excludeSemantics: closed != null,
                      child: Text(title, style: palette.heading(18)),
                    ),
                    if (lock != null)
                      if (names.length > 2)
                        TextButton(
                          onPressed: () => unawaited(
                            showCallWindow<void>(
                              context,
                              CallWindow(
                                title: 'Who can read "$title"',
                                close: 'Close',
                                children: [
                                  for (final name in names)
                                    Text(
                                      name,
                                      style: const TextStyle(fontSize: 16),
                                    ),
                                ],
                              ),
                              keepsCall: true,
                            ),
                          ),
                          child: lock,
                        )
                      else
                        ExcludeSemantics(child: lock),
                  ],
                ),
              ),
              if (canEdit)
                MenuAnchor(
                  menuChildren: menuGroups(_menu(context)),
                  builder: (context, menu, _) => IconButton(
                    tooltip: 'More for $title',
                    onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                    icon: const Icon(Icons.more_horiz),
                  ),
                ),
            ],
          ),
          SectionBody(
            session: session,
            place: section.id,
            text: section.text,
            fields: section.fields,
            files: section.files,
            uncovered: uncovered,
            author: section.change.byName,
          ),
        ],
      ),
    );
  }
}
