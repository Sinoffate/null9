import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart' show Muted;
import '../screens/menu_parts.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'shelf.dart';
import 'shelf_parts.dart';
import 'shelf_picture.dart';
import 'shelf_windows.dart';
import 'shelves.dart';

void addGame(BuildContext context, Session session, String serverId) =>
    unawaited(
      showShelfWindow(
        context,
        session,
        serverId,
        GameWindow(session: session, serverId: serverId),
      ),
    );

/// What else an editor can do with the shelf.
class ShelfMenu extends StatelessWidget {
  const ShelfMenu({super.key, required this.session, required this.serverId});

  final Session session;
  final String serverId;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      MenuRow(
        icon: Icons.restore_from_trash_outlined,
        text: 'Recently taken off',
        onPressed: () => unawaited(
          showShelfWindow(
            context,
            session,
            serverId,
            TakenOffWindow(session: session, serverId: serverId),
          ),
        ),
      ),
    ],
    builder: (context, menu, _) => IconButton(
      tooltip: 'More for the game shelf',
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      icon: const Icon(Icons.more_horiz),
    ),
  );
}

/// The games on the shelf of a server.
class ShelfView extends StatelessWidget {
  const ShelfView({
    super.key,
    required this.session,
    required this.serverId,
    required this.isConnected,
  });

  final Session session;
  final String serverId;
  final bool isConnected;

  @override
  Widget build(BuildContext context) {
    final shelves = session.shelves;
    final shelf = shelves.of(serverId);
    final problem = shelves.problemOf(serverId);
    if (shelf == null && problem != null) {
      return Padding(
        padding: context.palette.page(top: 12),
        child: Align(
          alignment: Alignment.topLeft,
          child: Note(
            text: problem.message,
            action: OutlinedButton(
              onPressed: () => unawaited(shelves.load(serverId)),
              child: const Text('Try again'),
            ),
          ),
        ),
      );
    }
    if (shelf != null && shelf.games.isEmpty) {
      return SingleChildScrollView(
        padding: context.palette.page(top: 24),
        child: shelf.canEdit
            ? ShelfState(
                icon: Icons.collections_bookmark_outlined,
                title: 'No games on the shelf yet',
                text:
                    'A place for how to join, mods, maps and rules, so that '
                    'nobody has to ask twice.',
                button: FilledButton.icon(
                  onPressed: isConnected
                      ? () => addGame(context, session, serverId)
                      : null,
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text('Add a game'),
                ),
              )
            // The last one that they could see is gone. The tab goes with it.
            : const ShelfState(
                icon: Icons.menu_book_outlined,
                title: 'Nothing here yet',
              ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final room = MediaQuery.textScalerOf(context).scale(1);
        final columns = switch (box.maxWidth / room) {
          < 520 => 1,
          < 860 => 2,
          < 1300 => 3,
          _ => 4,
        };
        final games = shelf?.games;
        final cards = <Widget>[
          if (games == null)
            for (var i = 0; i < columns * 2; i++)
              GrayShape(height: columns == 1 ? 76 : 230)
          else
            for (final game in games)
              _GameCard(
                key: ValueKey(game.id),
                game: game,
                isRow: columns == 1,
                onTap: () => shelves.open(serverId, ShelfPlace(game.id)),
              ),
        ];
        return CustomScrollView(
          key: PageStorageKey('shelf $serverId'),
          slivers: [
            SliverPadding(
              padding: context.palette.page(top: 12),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (!isConnected && games != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ShelfConnection(
                          time: timeOf(context, shelves.loadedAt(serverId)!),
                        ),
                      ),
                    ),
                  if (games == null)
                    SliverToBoxAdapter(
                      child: Semantics(label: 'Loading the game shelf'),
                    ),
                  SliverList.builder(
                    itemCount: (cards.length / columns).ceil(),
                    itemBuilder: (context, row) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 12,
                          children: [
                            for (var i = 0; i < columns; i++)
                              Expanded(
                                child:
                                    cards.elementAtOrNull(row * columns + i) ??
                                    const SizedBox(),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _GameCard extends StatelessWidget {
  const _GameCard({
    super.key,
    required this.game,
    required this.isRow,
    required this.onTap,
  });

  final ListedGame game;

  /// Whether the picture stands beside the name, as on a phone.
  final bool isRow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final titles = game.sections.map((section) => section.title).join(', ');
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: isRow
          ? MainAxisAlignment.center
          : MainAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          StreamerScope.safeText(context, game.name),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: context.palette.heading(18),
        ),
        if (titles.isNotEmpty)
          Text(
            StreamerScope.safeText(context, titles),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: context.palette.muted),
          )
        else
          const Muted('Nothing here yet'),
      ],
    );
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: ShelfCard(
          onTap: onTap,
          child: isRow
              ? Row(
                  spacing: 14,
                  children: [
                    ShelfPicture(
                      name: game.name,
                      picture: game.picture,
                      width: 84,
                      letterSize: 24,
                    ),
                    Expanded(child: words),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    ShelfPicture(
                      name: game.name,
                      picture: game.picture,
                      shape: 2.3,
                    ),
                    words,
                  ],
                ),
        ),
      ),
    );
  }
}
