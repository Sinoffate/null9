import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart' show askFirst;
import '../screens/menu_parts.dart';
import '../screens/message_tile.dart' show timeOf;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'covered_field.dart';
import 'section_card.dart';
import 'shelf.dart';
import 'shelf_parts.dart';
import 'shelf_windows.dart';
import 'shelves.dart';

void writeNewSection(Session session, ShelfGame game) =>
    session.shelves.open(game.serverId, ShelfPlace(game.id, isWriting: true));

/// What can be done to a game. On a phone it also adds a section.
class GameMenu extends StatelessWidget {
  const GameMenu({
    super.key,
    required this.session,
    required this.game,
    required this.addsSection,
  });

  final Session session;
  final ShelfGame game;
  final bool addsSection;

  @override
  Widget build(BuildContext context) {
    final count = game.sections.length;
    return MenuAnchor(
      menuChildren: menuGroups([
        [
          if (addsSection)
            MenuRow(
              icon: Icons.add,
              text: 'Add a section',
              onPressed: () => writeNewSection(session, game),
            ),
          MenuRow(
            icon: Icons.edit_outlined,
            text: 'Name and picture',
            onPressed: () => unawaited(
              showShelfWindow(
                context,
                session,
                game.serverId,
                GameWindow(
                  session: session,
                  serverId: game.serverId,
                  game: game,
                ),
              ),
            ),
          ),
          MenuRow(
            icon: Icons.lock_outline,
            text: 'Who can see it',
            onPressed: () => unawaited(
              showShelfWindow(
                context,
                session,
                game.serverId,
                AudienceWindow.ofGame(session: session, game: game),
              ),
            ),
          ),
        ],
        [
          MenuRow(
            icon: Icons.delete_outline,
            text: 'Take off the shelf…',
            isHarmful: true,
            onPressed: () => unawaited(
              askFirst(
                context,
                session,
                title: 'Take ${game.name} off the shelf?',
                text: switch (count) {
                  0 => 'It can come back for 30 days.',
                  1 => 'It can come back for 30 days, with its section.',
                  _ =>
                    'It can come back for 30 days, with its $count sections.',
                },
                action: 'Take it off',
                onAction: () async {
                  await session.api.shelf.takeOffGame(game.id);
                  session.shelves.open(game.serverId, null);
                  await session.shelves.load(game.serverId);
                },
              ),
            ),
          ),
        ],
      ]),
      builder: (context, menu, _) => IconButton(
        tooltip: 'More for ${game.name}',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz),
      ),
    );
  }
}

/// The sections of one game.
class GameView extends StatefulWidget {
  const GameView({
    super.key,
    required this.session,
    required this.serverId,
    required this.place,
    required this.isConnected,
  });

  final Session session;
  final String serverId;
  final ShelfPlace place;
  final bool isConnected;

  @override
  State<GameView> createState() => _GameViewState();
}

class _GameViewState extends State<GameView> {
  final _uncovered = Uncovered();
  final _keys = <String, GlobalKey>{};

  /// The section to look at first. Null once it was in view.
  late String? _first = widget.place.sectionId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _uncovered.isStreaming = StreamerScope.hidesDetails(context);
  }

  @override
  void didUpdateWidget(GameView old) {
    super.didUpdateWidget(old);
    if (old.place != widget.place) _first = widget.place.sectionId;
  }

  @override
  void dispose() {
    _uncovered.dispose();
    super.dispose();
  }

  void _showFirst() {
    if (_first == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final there = _keys[_first]?.currentContext;
      if (!mounted || there == null) return;
      _first = null;
      unawaited(Scrollable.ensureVisible(there, alignment: 0.05));
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final shelves = session.shelves;
    final game = shelves.game(widget.place.gameId);
    final problem = shelves.problemOfGame(widget.place.gameId);
    final Widget body;
    if (game == null && problem != null && !problem.isPassing) {
      body = problem.problem == ApiProblem.notFound
          ? ShelfState(
              icon: Icons.info_outline,
              title: 'There is nothing here',
              text: 'It may have been deleted, or the link is wrong.',
              button: OutlinedButton(
                onPressed: () => shelves.open(widget.serverId, null),
                child: const Text('To the shelf'),
              ),
            )
          : Note(text: problem.message);
    } else if (game == null && problem != null) {
      body = Note(
        text: problem.message,
        action: OutlinedButton(
          onPressed: () => unawaited(shelves.loadGame(widget.place.gameId)),
          child: const Text('Try again'),
        ),
      );
    } else if (game == null) {
      body = Semantics(
        label: 'Loading the game',
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [GrayShape(height: 160), GrayShape(height: 110)],
        ),
      );
    } else if (game.sections.isEmpty) {
      body = game.canEdit
          ? ShelfState(
              icon: Icons.edit_outlined,
              title: 'Nothing written about ${game.name} yet',
              text: 'Most groups start with how to join.',
              button: FilledButton.icon(
                onPressed: widget.isConnected
                    ? () => writeNewSection(session, game)
                    : null,
                icon: const Icon(Icons.add, size: 20),
                label: const Text('Add a section'),
              ),
            )
          : const ShelfState(
              icon: Icons.menu_book_outlined,
              title: 'Nothing here yet',
            );
    } else {
      _showFirst();
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          for (final section in game.sections)
            SectionCard(
              key: _keys[section.id] ??= GlobalKey(),
              session: session,
              game: game,
              section: section,
              uncovered: _uncovered,
              canEdit: game.canEdit && widget.isConnected,
            ),
        ],
      );
    }
    return SingleChildScrollView(
      key: PageStorageKey(widget.place.gameId),
      padding: context.palette.page(top: 12),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (!widget.isConnected && game != null)
                ShelfConnection(
                  time: switch (shelves.loadedAt(widget.serverId)) {
                    final at? => timeOf(context, at),
                    null => 'the last time',
                  },
                ),
              body,
            ],
          ),
        ),
      ),
    );
  }
}
