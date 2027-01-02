import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../files/file_list.dart' show sizeText;
import '../game_shelf/shelf.dart';
import '../game_shelf/shelf_parts.dart';
import '../game_shelf/shelf_words.dart';
import '../permissions/parts.dart' show Muted, askFirst, askName;
import '../screens/call_places.dart';
import '../screens/menu_parts.dart';
import '../screens/message_tile.dart' show timeOf;
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'save_exception.dart';
import 'unpack_save.dart' show lastPutAside;
import 'world.dart';
import 'world_transfers.dart';
import 'world_windows.dart';
import 'world_words.dart';

/// The shared worlds of a game: who has each, and what this person can do with it.
class WorldsCard extends StatelessWidget {
  const WorldsCard({
    super.key,
    required this.session,
    required this.game,
    required this.loadedAt,
  });

  final Session session;
  final ShelfGame game;

  /// When this was last like on the server. Null while there is a connection.
  final DateTime? loadedAt;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final transfers = WorldsScope.of(context);
    return ShelfCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text('Shared worlds', style: palette.heading(18)),
                ),
              ),
              if (game.canEdit &&
                  loadedAt == null &&
                  game.worlds.length < mostWorlds)
                IconButton(
                  tooltip: 'Add a shared world',
                  onPressed: () => addWorld(context, session, game),
                  icon: const Icon(Icons.add),
                ),
            ],
          ),
          for (final world in game.worlds) ...[
            Divider(height: 1, color: palette.line),
            WorldRow(
              key: ValueKey(world.id),
              session: session,
              game: game,
              world: world,
              transfers: transfers,
              loadedAt: loadedAt,
            ),
          ],
          if (transfers == null) const WorksOnComputers(),
        ],
      ),
    );
  }
}

/// Opens the window for a new shared world.
void addWorld(BuildContext context, Session session, ShelfGame game) =>
    unawaited(
      showCallWindow<void>(
        context,
        NewWorldWindow(
          session: session,
          game: game,
          transfers: WorldsScope.of(context),
        ),
      ),
    );

/// Says on a phone where the rest is.
class WorksOnComputers extends StatelessWidget {
  const WorksOnComputers({super.key});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 10,
    children: [
      Icon(Icons.computer, size: 18, color: context.palette.muted),
      const Expanded(
        child: Muted(
          'Taking a world and giving it back works in Null9 on a computer.',
        ),
      ),
    ],
  );
}

/// What a world is now, for this person on this device.
typedef _Now = ({
  IconData icon,
  String title,
  String? detail,
  Color? color,
  List<Widget> buttons,
});

class WorldRow extends StatelessWidget {
  const WorldRow({
    super.key,
    required this.session,
    required this.game,
    required this.world,
    required this.transfers,
    required this.loadedAt,
  });

  final Session session;
  final ShelfGame game;
  final World world;
  final WorldTransfers? transfers;
  final DateTime? loadedAt;

  bool get _isMine => world.taken?.by == session.account.id;

  _Now _now(BuildContext context) {
    final palette = context.palette;
    final transfers = this.transfers;
    final newest = world.newest;
    if (transfers?.workOn(world.id) case final work?) {
      return _working(context, transfers!, work);
    }
    if (world.taken case final taken? when !_isMine) {
      return (
        icon: Icons.people_outline,
        title: '${personOf(session, taken.by, taken.byName)} has it',
        detail: 'since ${shelfTimeWithin(context, taken.at)}',
        color: null,
        buttons: const [],
      );
    }
    if (world.taken case final taken?) {
      final since = 'since ${shelfTimeWithin(context, taken.at)}';
      if (transfers == null || !transfers.isHere(world)) {
        return (
          icon: Icons.computer,
          title: transfers == null
              ? 'You have it'
              : 'You have it on another computer',
          detail: transfers == null
              ? 'on your computer, $since'
              : '$since. Give it back there first',
          color: palette.accent,
          buttons: const [],
        );
      }
      return _here(context, transfers, since);
    }
    Widget take(String text) => FilledButton.icon(
      onPressed: () => unawaited(
        takeWorld(context, session, world: world, transfers: transfers!),
      ),
      icon: const Icon(Icons.download, size: 20),
      label: Text(text),
    );
    if (world.released case final released?) {
      return (
        icon: Icons.error_outline,
        title: '${released.byName ?? 'Someone'} released it',
        detail:
            '${shelfTime(context, released.at)}. What you played since is '
            'still in your folder',
        color: palette.danger,
        buttons: [
          if (transfers != null) ...[
            if (transfers.folderOf(world.id) != null)
              OutlinedButton.icon(
                onPressed: () => unawaited(
                  showCallWindow<void>(
                    context,
                    GiveWindow(
                      session: session,
                      worldId: world.id,
                      name: world.name,
                      transfers: transfers,
                      isCopy: true,
                    ),
                  ),
                ),
                icon: const Icon(Icons.upload, size: 20),
                label: const Text('Keep mine as a copy…'),
              ),
            take(newest == null ? 'Start it' : 'Take it'),
          ],
        ],
      );
    }
    if (newest == null) {
      return (
        icon: Icons.check_circle_outline,
        title: 'No save yet',
        detail: 'Whoever starts the world gives the first one',
        color: null,
        buttons: [if (transfers != null) take('Start it')],
      );
    }
    final words = saveWords(newest);
    return (
      icon: Icons.check_circle_outline,
      title: 'Free',
      detail:
          'Last played by ${makerOf(session, newest)}, '
          '${shelfTimeWithin(context, newest.madeAt)}'
          '${words == null ? '' : '. ${StreamerScope.safeText(context, words)}'}',
      color: null,
      buttons: [if (transfers != null) take('Take it')],
    );
  }

  _Now _working(
    BuildContext context,
    WorldTransfers transfers,
    WorldWork work,
  ) {
    final isMoving = work.size > 0;
    final moved = isMoving ? movedText(work.done, work.size) : null;
    final isComing = work.step == WorldStep.getting;
    final (icon, title) = switch (work) {
      _ when work.isStopping => (Icons.sync, 'Stopping'),
      _ when work.isWaiting => (Icons.sync, 'Waiting for the connection'),
      _ => switch (work.step) {
        WorldStep.getting => (Icons.download, 'Getting the save'),
        WorldStep.copying => (Icons.upload, 'Keeping yours as a copy'),
        WorldStep.giving ||
        WorldStep.leaving => (Icons.upload, 'Giving it back'),
      },
    };
    final more = work.isWaiting
        ? isComing || work.step == WorldStep.giving
              ? 'It goes on by itself, and you still have the world'
              : 'It goes on by itself'
        : isComing || work.step == WorldStep.leaving
        ? null
        : 'Leave the game closed until it is done';
    return (
      icon: icon,
      title: title,
      detail: [?moved, ?more].join('. '),
      color: context.palette.accent,
      buttons: [
        if (work.step != WorldStep.leaving && !work.isStopping)
          OutlinedButton(
            onPressed: () => unawaited(transfers.cancel(world.id)),
            child: Text(work.isWaiting ? 'Stop' : 'Cancel'),
          ),
      ],
    );
  }

  _Now _here(BuildContext context, WorldTransfers transfers, String since) {
    final palette = context.palette;
    final folder = transfers.folderOf(world.id)!;
    final openFolder = OutlinedButton.icon(
      onPressed: () => unawaited(transfers.places.openFolder(folder)),
      icon: const Icon(Icons.folder_outlined, size: 20),
      label: const Text('Open the folder'),
    );
    if (transfers.isMissing(world.id)) {
      return (
        icon: Icons.warning_amber_rounded,
        title: 'The save is not here yet',
        detail: 'You have the world $since',
        color: palette.danger,
        buttons: [
          FilledButton(
            onPressed: () => unawaited(transfers.tryAgain(world.id)),
            child: const Text('Get it again'),
          ),
          OutlinedButton(
            onPressed: () => unawaited(transfers.giveBackAsItWas(world.id)),
            child: const Text("I don't want it now"),
          ),
        ],
      );
    }
    if (transfers.isFolderGone(world.id)) {
      final aside = lastPutAside(folder);
      return (
        icon: Icons.warning_amber_rounded,
        title: 'Its folder is gone',
        detail:
            '${shownFolder(folder)} is not there any more'
            '${aside == null ? '' : '. Null9 put aside what was in it before'}',
        color: palette.danger,
        buttons: [
          FilledButton.icon(
            onPressed: () => unawaited(
              chooseFolder(context, worldId: world.id, transfers: transfers),
            ),
            icon: const Icon(Icons.folder_outlined, size: 20),
            label: const Text('Choose the folder…'),
          ),
          if (aside != null)
            OutlinedButton(
              onPressed: () => unawaited(transfers.places.openFolder(aside)),
              child: const Text('Open what was put aside'),
            ),
        ],
      );
    }
    final newest = world.newest;
    return (
      icon: Icons.check_circle_outline,
      title: 'You have it',
      detail:
          'S${since.substring(1)}'
          '${newest == null ? '' : '. The save from ${makerOf(session, newest)} is in your folder'}',
      color: palette.accent,
      buttons: [
        FilledButton.icon(
          onPressed: () => giveWorldBack(
            context,
            session,
            worldId: world.id,
            name: world.name,
            transfers: transfers,
          ),
          icon: const Icon(Icons.upload, size: 20),
          label: const Text('Give it back…'),
        ),
        openFolder,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final now = _now(context);
    final work = transfers?.workOn(world.id);
    final problem = transfers?.problemOf(world.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Row(
          children: [
            Expanded(
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(
                      StreamerScope.safeText(context, world.name),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Row(
                      spacing: 8,
                      children: [
                        Icon(now.icon, size: 18, color: now.color),
                        Flexible(
                          child: Text(
                            now.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: now.color,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (loadedAt case final at? when work == null)
                      Muted('As of ${timeOf(context, at)}. Connecting again')
                    else if (now.detail case final detail?
                        when detail.isNotEmpty)
                      Muted(detail),
                  ],
                ),
              ),
            ),
            WorldMenu(
              session: session,
              game: game,
              world: world,
              transfers: transfers,
              isConnected: loadedAt == null,
            ),
          ],
        ),
        if (work != null && work.size > 0)
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: work.done / work.size,
              color: palette.accent,
              backgroundColor: palette.line,
            ),
          ),
        if (now.buttons.isNotEmpty && (loadedAt == null || work != null))
          Wrap(spacing: 10, runSpacing: 10, children: now.buttons),
        if (problem != null)
          WorldProblemBox(
            session: session,
            world: world,
            problem: problem,
            transfers: transfers!,
          ),
      ],
    );
  }
}

/// What can be done with a world, next to what its row offers.
class WorldMenu extends StatelessWidget {
  const WorldMenu({
    super.key,
    required this.session,
    required this.game,
    required this.world,
    required this.transfers,
    required this.isConnected,
  });

  final Session session;
  final ShelfGame game;
  final World world;
  final WorldTransfers? transfers;
  final bool isConnected;

  Future<void> _change(Future<WorldPage> Function() change) async =>
      session.shelves.worldChanged(await change());

  Future<void> _delete(BuildContext context) async {
    final WorldPage page;
    try {
      page = await session.api.worlds.world(world.id);
    } on ApiException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
      return;
    }
    if (!context.mounted) return;
    final WorldPage(:saves, :copies) = page;
    String count(int number, String one, String more) =>
        number == 1 ? '1 $one' : '$number $more';
    final what = [
      if (saves.isNotEmpty) count(saves.length, 'save', 'saves'),
      if (copies.isNotEmpty) count(copies.length, 'copy', 'copies'),
    ].join(' and ');
    await askFirst(
      context,
      session,
      title: 'Delete ${world.name}?',
      text:
          '${what.isEmpty ? 'It has no saves yet.' : 'Its $what are deleted from the server for good.'} '
          "Folders on people's own computers stay.",
      action: 'Delete it',
      onAction: () async {
        await session.api.worlds.delete(world.id);
        await session.shelves.load(game.serverId);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final transfers = this.transfers;
    final folder = transfers?.folderOf(world.id);
    final isBusy = transfers?.workOn(world.id) != null;
    final taken = world.taken;
    final isMine = taken?.by == session.account.id;
    final isElsewhere =
        isMine && (transfers == null || !transfers.isHere(world));
    final api = session.api.worlds;
    return MenuAnchor(
      menuChildren: menuGroups([
        [
          MenuRow(
            icon: Icons.history,
            text: 'Saves',
            onPressed: isConnected
                ? () => unawaited(
                    showCallWindow<void>(
                      context,
                      SavesWindow(
                        session: session,
                        world: world,
                        transfers: transfers,
                      ),
                    ),
                  )
                : null,
          ),
          if (transfers != null && folder != null)
            MenuRow(
              icon: Icons.folder_outlined,
              text: 'Open the folder',
              onPressed: () => unawaited(transfers.places.openFolder(folder)),
            ),
          if (transfers != null)
            MenuRow(
              icon: Icons.folder_outlined,
              text: folder == null ? 'Choose the folder…' : 'Other folder…',
              onPressed: isBusy
                  ? null
                  : () => unawaited(
                      chooseFolder(
                        context,
                        worldId: world.id,
                        transfers: transfers,
                      ),
                    ),
            ),
          if (isElsewhere && isConnected)
            MenuRow(
              icon: Icons.chevron_left,
              text: 'Give it back without a new save…',
              onPressed: () => unawaited(
                askFirst(
                  context,
                  session,
                  title: 'Give ${world.name} back without a new save?',
                  text:
                      'The next person gets the save from before you took it. '
                      'What you played stays in the folder on your computer, '
                      'and can only become a copy.',
                  action: 'Give it back',
                  onAction: () =>
                      _change(() => api.giveBack(world.id, take: taken!.id)),
                ),
              ),
            ),
        ],
        if (game.canEdit && isConnected)
          [
            MenuRow(
              icon: Icons.edit_outlined,
              text: 'Name',
              onPressed: () => unawaited(
                askName(
                  context,
                  session,
                  title: 'Name of this world',
                  label: 'Name',
                  action: 'Save',
                  initial: world.name,
                  longest: longestWorldName,
                  onName: (name) => _change(
                    () => api.change(
                      world.id,
                      revision: world.revision,
                      name: name,
                    ),
                  ),
                ),
              ),
            ),
            MenuRow(
              icon: Icons.lock_outline,
              text: 'Who can take it',
              onPressed: () => unawaited(
                showCallWindow<void>(
                  context,
                  WorldAudienceWindow(
                    session: session,
                    game: game,
                    world: world,
                  ),
                ),
              ),
            ),
            if (taken != null && !isMine)
              MenuRow(
                icon: Icons.chevron_left,
                text: 'Release…',
                onPressed: () {
                  final name = personOf(session, taken.by, taken.byName);
                  unawaited(
                    askFirst(
                      context,
                      session,
                      title: 'Release ${world.name}?',
                      text:
                          '$name has had it since '
                          '${shelfTimeWithin(context, taken.at)}. Others can '
                          'then take the save from before that. What $name '
                          'gives back later becomes a copy.',
                      action: 'Release it',
                      onAction: () =>
                          _change(() => api.release(world.id, take: taken.id)),
                    ),
                  );
                },
              ),
            MenuRow(
              icon: Icons.delete_outline,
              text: 'Delete…',
              isHarmful: true,
              onPressed: () => unawaited(_delete(context)),
            ),
          ],
      ]),
      builder: (context, menu, _) => IconButton(
        tooltip: 'More for ${world.name}',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz),
      ),
    );
  }
}

/// Says what went wrong with a world, and what the person can do about it.
class WorldProblemBox extends StatelessWidget {
  const WorldProblemBox({
    super.key,
    required this.session,
    required this.world,
    required this.problem,
    required this.transfers,
  });

  final Session session;
  final World world;
  final WorldProblem problem;
  final WorldTransfers transfers;

  (String, String) _words(BuildContext context) {
    final WorldProblem(:size, :free, :save) = problem;
    return switch (problem.trouble) {
      WorldTrouble.faster => switch (world.taken) {
        final taken? => () {
          final name = personOf(session, taken.by, taken.byName);
          return ('$name was faster', '$name has ${world.name} now.');
        }(),
        null => ('Someone was faster', 'It is free again now.'),
      },
      WorldTrouble.newerSave => (
        'There is a newer save',
        switch (world.newest) {
          final newest? =>
            '${personOf(session, newest.madeBy, newest.madeByName)} gave it '
                'back just now. Take it again if you want that one.',
          null => 'Look at it again first.',
        },
      ),
      WorldTrouble.saveRefused => (
        problem.reason == SaveProblem.tooLarge
            ? 'This save is too large to unpack'
            : 'Null9 did not unpack this save',
        '${refusalText(problem.reason, problem.name)} Nothing in your folder '
            'has changed.'
            '${save == null ? '' : ' The save is from ${makerOf(session, save)}, ${shelfTimeWithin(context, save.madeAt)}.'}'
            ' You no longer have the world.',
      ),
      WorldTrouble.damaged => (
        'The save arrived damaged',
        'Nothing in your folder has changed.',
      ),
      WorldTrouble.noSpace => (
        'Not enough space on this drive',
        'The save needs ${sizeText(size!)}, and ${sizeText(free!)} are free. '
            'Nothing was changed.',
      ),
      WorldTrouble.notWritten => (
        'Null9 could not write the files',
        'The game may still have one of them open, or the drive is full. '
            'Nothing in your folder has changed.',
      ),
      WorldTrouble.folderGone => (
        "That folder can't be used",
        'It is not there, or not for a world. Choose another one.',
      ),
      WorldTrouble.emptyFolder => (
        'The folder is empty',
        'There is nothing to give back. Maybe the game saves somewhere else.',
      ),
      WorldTrouble.busy => (
        'The game still writes into this folder',
        'Close it, then give the world back.',
      ),
      WorldTrouble.cantSend => (
        'Nothing was sent',
        "Something in the folder can't go along. "
            '${sendRefusalText(problem.reason, problem.name)}',
      ),
      WorldTrouble.tooLargeForServer => (
        'The save is too large for this server',
        'It has ${sizeText(size!)}'
            '${switch (session.server?.maxFileBytes) {
              final most? when most < size => ', and files can have up to ${sizeText(most)} here',
              _ => ', which is more than you can send here',
            }}. Whoever runs the server can raise that. Your files are safe in '
            'your folder.',
      ),
      WorldTrouble.released => (
        'You no longer have this world',
        'Nothing was sent. What you played is still in your folder.',
      ),
      WorldTrouble.other => (
        'That did not work out',
        problem.message ?? 'Try again.',
      ),
    };
  }

  Widget? _button(BuildContext context) => switch (problem.trouble) {
    WorldTrouble.saveRefused => OutlinedButton(
      onPressed: () => unawaited(
        showCallWindow<void>(
          context,
          SavesWindow(session: session, world: world, transfers: transfers),
        ),
      ),
      child: const Text('Look at older saves'),
    ),
    WorldTrouble.busy => OutlinedButton(
      onPressed: () => giveWorldBack(
        context,
        session,
        worldId: world.id,
        name: world.name,
        transfers: transfers,
        // Someone may have taken it away meanwhile.
        isCopy: !transfers.isHere(world),
      ),
      child: const Text('Try again'),
    ),
    WorldTrouble.folderGone || WorldTrouble.emptyFolder => OutlinedButton(
      onPressed: () => unawaited(
        chooseFolder(context, worldId: world.id, transfers: transfers),
      ),
      child: const Text('Choose the folder…'),
    ),
    WorldTrouble.tooLargeForServer when transfers.isHere(world) =>
      OutlinedButton(
        onPressed: () => unawaited(transfers.giveBackAsItWas(world.id)),
        child: const Text('Give it back without a new save'),
      ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (title, text) = _words(context);
    final button = _button(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
        decoration: BoxDecoration(
          color: palette.main,
          border: Border.all(color: palette.line),
          borderRadius: palette.corners,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Icon(Icons.warning_amber_rounded, size: 20),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Muted(text),
                    ?button,
                  ],
                ),
              ),
            ),
            IconButton(
              tooltip: 'Close',
              onPressed: () => transfers.dismiss(world.id),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}
