import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../theme/palette.dart';
import 'activity_text.dart';
import 'game_activity.dart';
import 'game_sharing.dart';
import 'installed_games.dart';

/// Whether others see which game the person plays, and for which games. Has [above] too.
class ActivityPage extends StatelessWidget {
  const ActivityPage({
    super.key,
    required this.games,
    this.above,
    this.pickProgram = _pick,
  });

  /// Null where the app can't see which games run.
  final GameSharing? games;
  final Widget? above;

  /// Answers with the path of a program, or null if the person closed the window.
  final Future<String?> Function() pickProgram;

  static Future<String?> _pick() async =>
      (await openFile(confirmButtonText: 'Choose this game'))?.path;

  Future<void> _add(BuildContext context, GameSharing games) async {
    final path = await pickProgram();
    if (path == null || !context.mounted) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(path: path),
    );
    if (name != null) games.add(name, path);
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Material(
        type: MaterialType.transparency,
        child: switch (games) {
          final games? => ListenableBuilder(
            listenable: Listenable.merge([games, games.settings]),
            builder: (context, _) => _content(context, games),
          ),
          null => ListView(
            padding: context.palette.page(top: 12),
            children: [?above],
          ),
        },
      ),
    ),
  );

  Widget _content(BuildContext context, GameSharing games) {
    final muted = TextStyle(fontSize: 16, color: context.palette.muted);
    final found = games.games;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: context.palette.page(top: 12),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverList.list(
                children: [
                  if (above case final above?) ...[
                    above,
                    const SizedBox(height: 28),
                  ],
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Show others which game you play'),
                    subtitle: const Text(
                      'Only the games that you pick. While you are online, '
                      'people who share a server with you see its name, how '
                      'long you have played, and what the game says about '
                      'itself. Null9 looks for running games on '
                      'this computer, and the server keeps no record. This is '
                      'for this device only.',
                    ),
                    value: games.isOn,
                    onChanged: (isOn) => games.isOn = isOn,
                  ),
                  if (games.isOn) ...[
                    if (games.door != null)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Show what the game says too'),
                        subtitle: const Text(
                          'Such as the map or the size of your party. Games send '
                          'this to Discord, and while this is on, Discord may '
                          'miss it. If Discord was open first, it goes there '
                          'and not to Null9.',
                        ),
                        value: games.hasDetails,
                        onChanged: (has) => games.hasDetails = has,
                      ),
                    const SizedBox(height: 20),
                    const PageHeading('What others see now'),
                    const SizedBox(height: 12),
                    if (games.current case final current?)
                      ActivityPanel(activity: current)
                    else
                      Text('Nothing', style: muted),
                    const SizedBox(height: 28),
                    const PageHeading('Pick the games to show'),
                    const SizedBox(height: 4),
                    Text(
                      found == null
                          ? 'Looking for games…'
                          : 'From Steam and Epic Games, and those you add. Each '
                                'one that Null9 finds is off until you turn it on '
                                'here.',
                      style: muted,
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: OutlinedButton(
                        onPressed: () => _add(context, games),
                        child: const Text('Add a game'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (found != null && found.length > 1) ...[
                      _AllGamesRow(games: games, count: found.length),
                      const Divider(),
                    ],
                  ],
                ],
              ),
              if (games.isOn && found != null)
                SliverList.builder(
                  itemCount: found.length,
                  itemBuilder: (_, index) =>
                      _GameRow(games: games, game: found[index]),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Turns every game in the list on or off at once.
class _AllGamesRow extends StatelessWidget {
  const _AllGamesRow({required this.games, required this.count});

  final GameSharing games;
  final int count;

  @override
  Widget build(BuildContext context) {
    final picked = games.pickedCount;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('All games'),
      subtitle: Text(
        '$picked of $count are on. Games you install later start off.',
      ),
      value: picked == count,
      onChanged: (areOn) => games.setAllPicked(arePicked: areOn),
    );
  }
}

class _GameRow extends StatelessWidget {
  const _GameRow({required this.games, required this.game});

  final GameSharing games;
  final Game game;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(game.name),
          value: games.isPicked(game),
          onChanged: (isPicked) => games.setPicked(game, isPicked: isPicked),
        ),
      ),
      if (game.program != null)
        IconButton(
          tooltip: 'Remove ${game.name}',
          onPressed: () => games.remove(game),
          icon: const Icon(Icons.close),
        ),
    ],
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.path});

  final String path;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(
    text: widget.path
        .split(RegExp(r'[/\\]'))
        .last
        .replaceFirst(RegExp(r'\.exe$', caseSensitive: false), ''),
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    if (tidyLine(_name.text) case final name?) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('What is this game called?'),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _name,
        autofocus: true,
        maxLength: 128,
        decoration: const InputDecoration(
          labelText: 'Name that others see',
          counterText: '',
        ),
        onSubmitted: (_) => _done(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Add')),
    ],
  );
}
