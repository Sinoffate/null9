import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../activity/game_activity.dart' show tidyLine;
import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'models.dart';
import 'my_games.dart';
import 'steam_section.dart';

String _count(int games) => games == 1 ? '1 game' : '$games games';

/// Opens the person's games, to choose which of them others may compare with theirs.
Future<void> showMyGames(
  BuildContext context,
  Session session,
  Settings settings,
) async {
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('My games'),
      content: SizedBox(
        width: 600,
        height: 760,
        child: MyGamesList(session: session, settings: settings),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
  // It says whether the person shares any, and so whether they can stop.
  unawaited(session.loadAccount());
}

/// The part of the settings that leads there.
class MyGamesSection extends StatelessWidget {
  const MyGamesSection({
    super.key,
    required this.session,
    required this.settings,
  });

  final Session session;
  final Settings settings;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const PageHeading('Games in common'),
      const SizedBox(height: 4),
      const Muted(
        'Choose which of your games others can compare with theirs. This is off '
        'until you share a list.',
      ),
      const SizedBox(height: 12),
      OutlinedButton(
        onPressed: () => unawaited(showMyGames(context, session, settings)),
        child: const Text('My games'),
      ),
    ],
  );
}

/// The person's games, and which of them others may compare with theirs.
class MyGamesList extends StatefulWidget {
  const MyGamesList({super.key, required this.session, required this.settings});

  final Session session;
  final Settings settings;

  @override
  State<MyGamesList> createState() => _MyGamesListState();
}

class _MyGamesListState extends State<MyGamesList> {
  late final _mine = MyGames(
    api: widget.session.api,
    settings: widget.settings,
    accountId: widget.session.account.id,
    findInstalled: widget.session.games?.findGames,
    steam: widget.session.steam,
  );
  final _name = TextEditingController();
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_do(_mine.load));
  }

  @override
  void dispose() {
    _name.dispose();
    _mine.dispose();
    super.dispose();
  }

  Future<void> _do(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    String? problem;
    try {
      await action();
    } on ApiException catch (error) {
      problem = error.message;
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  void _add() {
    final name = tidyLine(_name.text);
    if (name == null || _isBusy) return;
    _name.clear();
    unawaited(_do(() => _mine.addByHand(name)));
  }

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: ListenableBuilder(listenable: _mine, builder: _content),
  );

  Widget _content(BuildContext context, Widget? _) {
    final games = _mine.games;
    final wanted = _name.text.trim();
    final shown = wanted.isEmpty
        ? games
        : games?.where((one) {
            return one.game.folded.contains(foldedName(wanted));
          }).toList();
    return CustomScrollView(
      slivers: [
        // All of it stays while someone scrolls, such as what Steam said.
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_problem case final problem?) ...[
                Note(
                  text: problem,
                  action: games != null
                      ? null
                      : OutlinedButton(
                          onPressed: () => unawaited(_do(_mine.load)),
                          child: const Text('Try again'),
                        ),
                ),
                const SizedBox(height: 16),
              ],
              if (games != null)
                ..._top(context, games)
              else if (_problem == null)
                const Text('Looking for games…'),
            ],
          ),
        ),
        if (shown != null)
          SliverList.builder(
            itemCount: shown.length,
            itemBuilder: (_, index) {
              final entry = shown[index];
              return _GameRow(
                entry: entry,
                onPicked: _isBusy
                    ? null
                    : (isPicked) => unawaited(
                        _do(
                          () => _mine.setPicked(entry.game, isPicked: isPicked),
                        ),
                      ),
                onRemoved: _isBusy
                    ? null
                    : () =>
                          unawaited(_do(() => _mine.removeByHand(entry.game))),
              );
            },
          ),
      ],
    );
  }

  List<Widget> _top(BuildContext context, List<MyGame> games) {
    final isSharing = _mine.isSharing;
    final picked = _mine.picked, waiting = _mine.waiting;
    return [
      PageHeading(
        isSharing
            ? 'You share ${_count(picked)}'
            : 'Find games to play together',
      ),
      const SizedBox(height: 8),
      const Muted(
        'Share your games, and people who share a server with you can see which '
        'ones you have in common, if they share theirs too. By comparing often, '
        'someone could find out most of your shared list. The server keeps the '
        'list, and whoever runs it can read it. Null9 does not show others '
        'which store a game is from, but someone who sends made-up entries '
        'could find out who has it on Steam.',
      ),
      const SizedBox(height: 12),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: isSharing
            ? OutlinedButton(
                onPressed: _isBusy ? null : () => unawaited(_do(_mine.stop)),
                child: const Text('Stop sharing'),
              )
            : FilledButton(
                onPressed: _isBusy || picked == 0
                    ? null
                    : () => unawaited(_do(_mine.share)),
                child: Text(switch (picked) {
                  0 => 'Share these games',
                  1 => 'Share this game',
                  _ => 'Share these $picked games',
                }),
              ),
      ),
      if (waiting > 0) ...[
        const SizedBox(height: 16),
        Note(
          icon: Icons.new_releases_outlined,
          text:
              '${_count(waiting)} turned up since you shared your list. '
              'Nobody sees ${waiting == 1 ? 'it' : 'them'} until you turn '
              '${waiting == 1 ? 'it' : 'them'} on. A game that you left out on '
              'another device counts as new here.',
          action: OutlinedButton(
            onPressed: _isBusy ? null : () => unawaited(_do(_mine.shareNew)),
            child: Text(waiting == 1 ? 'Share it' : 'Share all'),
          ),
        ),
      ],
      const SizedBox(height: 20),
      const PageHeading('Your games'),
      const SizedBox(height: 4),
      Muted(
        [
          if (_mine.findsInstalled)
            'Null9 finds what Steam and Epic Games installed on this computer.'
          else
            'Null9 finds installed games on a computer, not on a phone.',
          'Add others by name, such as games on a console.',
          isSharing
              ? 'Others can compare the ones that are on.'
              : 'Turn off what you want to leave out. Nothing is shared yet.',
        ].join(' '),
      ),
      const SizedBox(height: 12),
      if (_mine.steam case final steam?) ...[
        SteamSection(steam: steam, onChanged: _mine.refresh),
        const SizedBox(height: 16),
      ],
      Row(
        spacing: 12,
        children: [
          Expanded(
            child: TextField(
              controller: _name,
              maxLength: 128,
              decoration: const InputDecoration(
                labelText: 'Find or add a game',
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _add(),
            ),
          ),
          OutlinedButton(
            onPressed: _isBusy ? null : _add,
            child: const Text('Add'),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (games.isEmpty) const Text('No games yet.'),
    ];
  }
}

class _GameRow extends StatelessWidget {
  const _GameRow({
    required this.entry,
    required this.onPicked,
    required this.onRemoved,
  });

  final MyGame entry;
  final void Function(bool isPicked)? onPicked;
  final VoidCallback? onRemoved;

  @override
  Widget build(BuildContext context) {
    final (:game, :sources, :isPicked, :isNew) = entry;
    final from = [
      if (isNew) 'new',
      for (final source in sources)
        switch (source) {
          GameSource.steam => 'installed with Steam',
          GameSource.epic => 'installed with Epic Games',
          GameSource.byHand => 'added by you',
          GameSource.steamAccount => 'on your Steam account',
          GameSource.elsewhere => 'shared, but not on this device',
        },
    ].join(', ');
    return Row(
      children: [
        Expanded(
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(game.name),
            subtitle: Text('${from[0].toUpperCase()}${from.substring(1)}'),
            value: isPicked,
            onChanged: onPicked,
          ),
        ),
        if (sources.contains(GameSource.byHand))
          IconButton(
            tooltip: 'Remove ${game.name}',
            onPressed: onRemoved,
            icon: const Icon(Icons.close),
          ),
      ],
    );
  }
}
