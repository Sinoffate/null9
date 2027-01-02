import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../activity/installed_games.dart';
import '../activity/pick_program.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'game_choices.dart';
import 'game_switcher.dart';

/// Asks for a game on this computer. Looks at what is installed only while it opens.
class GamePicker extends StatefulWidget {
  const GamePicker({super.key, required this.games, this.pickProgram});

  final GameSwitcher games;
  final PickProgram? pickProgram;

  @override
  State<GamePicker> createState() => _GamePickerState();
}

class _GamePickerState extends State<GamePicker> {
  /// Null until the look is over.
  List<Game>? _found;
  String _search = '';

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    var installed = const <Game>[];
    try {
      installed = await widget.games.findGames();
    } on Object {
      // They can still pick the program by hand.
    }
    if (!mounted) return;
    final all =
        {
          // As the list keeps them, or a game could stand here twice.
          for (final game in installed)
            ?GameChoices.fromJson(GameChoices(game).toJson())?.game,
          for (final one in widget.games.games) one.game,
        }.toList()..sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
    setState(() => _found = all);
  }

  Future<void> _pick() async {
    final game = await pickProgramAsGame(
      context,
      label: 'Name in your list',
      pickProgram: widget.pickProgram,
    );
    if (game != null && mounted) Navigator.pop(context, game);
  }

  String _whereOf(Game game) {
    if (widget.games.games.any((one) => one.game == game)) {
      return 'In your list';
    }
    // Steam keeps all its games in folders of this name.
    final folder = game.folder!.replaceAll(r'\', '/').toLowerCase();
    return folder.contains('/steamapps/common/') ? 'Steam' : 'Epic Games';
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    final found = _found
        ?.where((game) => game.name.toLowerCase().contains(_search))
        .toList();
    return AlertDialog(
      title: const Text('Which game?'),
      content: SizedBox(
        width: 420,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Find a game',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (text) =>
                  setState(() => _search = text.trim().toLowerCase()),
            ),
            Expanded(
              child: found == null || found.isEmpty
                  ? Text(
                      found == null
                          ? 'Looking for games…'
                          : 'No such game found. Pick its program below.',
                      style: muted,
                    )
                  : Material(
                      type: MaterialType.transparency,
                      child: ListView.builder(
                        itemCount: found.length,
                        itemBuilder: (context, index) {
                          final game = found[index];
                          final where = Text(_whereOf(game), style: muted);
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                            ),
                            leading: Avatar(
                              id: game.name,
                              name: game.name,
                              size: 32,
                            ),
                            title: Text(game.name),
                            subtitle: hasLargeText(context) ? where : null,
                            trailing: hasLargeText(context) ? null : where,
                            onTap: () => Navigator.pop(context, game),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        OutlinedButton.icon(
          onPressed: _pick,
          icon: const Icon(Icons.insert_drive_file_outlined, size: 18),
          label: const Text('Another program…'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
