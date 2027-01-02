import 'package:material_ui/material_ui.dart';

import '../game_servers/game_servers_view.dart';
import '../screens/page_header.dart';
import '../screens/page_tab.dart';
import '../shared_saves/world_transfers.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'game_view.dart';
import 'section_editor.dart';
import 'shelf_picture.dart';
import 'shelf_view.dart';
import 'shelf_words.dart';
import 'shelves.dart';

/// The page "Games": the shelf, the game servers, and the games that people have in common.
class GamesPage extends StatelessWidget {
  const GamesPage({
    super.key,
    required this.session,
    required this.inCommon,
    required this.hasWideHeader,
    this.worlds,
    this.onBack,
    this.onClose,
  });

  final Session session;

  /// The shared worlds of this computer. Null on a phone.
  final WorldTransfers? worlds;

  /// The last part of the page.
  final Widget inCommon;

  /// Whether the buttons fit beside the title with their words.
  final bool hasWideHeader;

  /// Leaves the page on a phone.
  final VoidCallback? onBack;

  /// Closes it on a computer.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => WorldsScope(
    worlds: worlds,
    child: ListenableBuilder(
      listenable: session.liveStatus,
      builder: (context, _) => ListenableBuilder(
        listenable: session.shelves,
        builder: (context, _) => _page(context),
      ),
    ),
  );

  Widget _page(BuildContext context) {
    final serverId = session.serverId!;
    final name = 'in ${session.server?.name ?? ''}';
    final shelves = session.shelves;
    final place = shelves.openOn(serverId);
    final isConnected = session.liveStatus.value.isConnected;
    final tab = session.gamesTab;
    final isOnShelf = tab == GamesTab.shelf;
    if (isOnShelf && place != null) {
      return _open(context, serverId, place, isConnected: isConnected);
    }
    final all = session.gamesTabs;
    final hasTabs = all.length > 1;
    final canEdit =
        isOnShelf && isConnected && (shelves.of(serverId)?.canEdit ?? false);
    // On a small phone with large text they take two lines.
    final tabs = Wrap(
      spacing: 4,
      children: [
        for (final one in all)
          PageTab(
            text: one.text,
            isOpen: one == tab,
            onTap: () => shelves.tab = one,
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: hasTabs ? 'Games' : tab.title,
          detail: hasTabs ? '' : name,
          beside: hasTabs && hasWideHeader ? tabs : null,
          onBack: onBack,
          actions: [
            if (canEdit) ...[
              if (hasWideHeader)
                OutlinedButton.icon(
                  onPressed: () => addGame(context, session, serverId),
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text('Add a game'),
                )
              else
                IconButton(
                  tooltip: 'Add a game',
                  onPressed: () => addGame(context, session, serverId),
                  icon: const Icon(Icons.add),
                ),
              ShelfMenu(session: session, serverId: serverId),
            ],
          ],
          onClose: onClose,
          closeTooltip: 'Close games',
        ),
        if (hasTabs && !hasWideHeader)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: context.palette.inset),
            child: tabs,
          ),
        Expanded(
          child: switch (tab) {
            GamesTab.shelf => ShelfView(
              session: session,
              serverId: serverId,
              isConnected: isConnected,
            ),
            GamesTab.servers => GameServersView(session: session),
            GamesTab.inCommon => inCommon,
          },
        ),
      ],
    );
  }

  Widget _open(
    BuildContext context,
    String serverId,
    ShelfPlace place, {
    required bool isConnected,
  }) {
    final shelves = session.shelves;
    final game = shelves.game(place.gameId);
    final isWriting = place.isWriting && game != null && game.canEdit;
    final name = game == null
        ? null
        : StreamerScope.safeText(context, game.name);
    final change = game?.lastChange;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: switch (name) {
            null => 'Game shelf',
            _ when !isWriting => name,
            _ when place.sectionId == null => 'New section for $name',
            _ => 'Edit a section of $name',
          },
          detail: isWriting || change == null
              ? ''
              : 'Changed ${shelfDay(change.at)} by '
                    '${shelfAuthor(session, change)}',
          leading: isWriting || game == null
              ? null
              : ShelfPicture(
                  name: game.name,
                  picture: game.picture,
                  width: hasWideHeader ? 76 : 60,
                  letterSize: 22,
                ),
          onBack: () => shelves.back(serverId),
          actions: [
            if (game != null && game.canEdit && !isWriting && isConnected) ...[
              if (hasWideHeader)
                OutlinedButton.icon(
                  onPressed: () => writeNewSection(session, game),
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text('Add a section'),
                ),
              GameMenu(
                session: session,
                game: game,
                addsSection: !hasWideHeader,
              ),
            ],
          ],
        ),
        Expanded(
          child: isWriting
              ? SectionEditor(
                  key: ValueKey((game.id, place.sectionId)),
                  session: session,
                  game: game,
                  sectionId: place.sectionId,
                  isConnected: isConnected,
                )
              : GameView(
                  key: ValueKey(place.gameId),
                  session: session,
                  serverId: serverId,
                  place: place,
                  isConnected: isConnected,
                ),
        ),
      ],
    );
  }
}
