import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../activity/game_activity.dart' show tidyLine;
import '../api/null9_api.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'my_games.dart';

String _count(int games) => games == 1 ? '1 game' : '$games games';

/// Opens the person's games, to choose which of them others may compare with theirs.
Future<void> showMyGames(
  BuildContext context,
  Session session,
  Settings settings,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('My games'),
    content: SizedBox(
      width: 600,
      height: 640,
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
    return CustomScrollView(
      slivers: [
        SliverList.list(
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
        if (games != null)
          SliverList.builder(
            itemCount: games.length,
            itemBuilder: (_, index) {
              final entry = games[index];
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
        'list, and whoever runs it can read it. Nobody sees which store a game '
        'is from.',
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
              '${waiting == 1 ? 'it' : 'them'} on.',
          action: OutlinedButton(
            onPressed: _isBusy ? null : () => unawaited(_do(_mine.shareNew)),
            child: Text(waiting == 1 ? 'Share it' : 'Share all'),
          ),
        ),
      ],
      const SizedBox(height: 28),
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
      Row(
        spacing: 12,
        children: [
          Expanded(
            child: TextField(
              controller: _name,
              maxLength: 128,
              decoration: const InputDecoration(
                labelText: 'Name of a game',
                counterText: '',
              ),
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
    return Row(
      children: [
        Expanded(
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(game.name),
            subtitle: Text(
              [
                if (isNew) 'New',
                for (final source in sources)
                  switch (source) {
                    GameSource.steam => 'Installed with Steam',
                    GameSource.epic => 'Installed with Epic Games',
                    GameSource.byHand => 'Added by you',
                    GameSource.otherDevice => 'From another device',
                  },
              ].join(', '),
            ),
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
