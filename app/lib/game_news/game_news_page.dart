import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/ranks.dart';
import '../permissions/parts.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'game_news.dart';
import 'news_post.dart';
import 'news_window.dart';

/// The games whose news the server posts, and in which channels.
class GameNewsPage extends StatefulWidget {
  const GameNewsPage({super.key, required this.session});

  final Session session;

  @override
  State<GameNewsPage> createState() => _GameNewsPageState();
}

class _GameNewsPageState extends State<GameNewsPage> {
  /// No live update says what Steam answered.
  static const _every = Duration(seconds: 30);

  late final Timer _timer;
  bool _isBusy = false;

  Session get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(_every, (_) {
      // Nobody sees it then.
      final isSeen = switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
        _ => false,
      };
      if (isSeen) _load();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _load() {
    if (_session.serverId case final serverId?) {
      unawaited(_session.gameNews.load(serverId));
    }
  }

  String _nameOf(NewsGame game) => StreamerScope.safeText(context, game.name);

  Future<void> _takeOff(NewsGame game, {required bool isOn}) async {
    if (_isBusy) return;
    final messenger = ScaffoldMessenger.of(context);
    final name = _nameOf(game);
    final session = _session;
    final serverId = session.serverId!;
    Future<bool> attempt(Future<void> Function() change) async {
      try {
        await change();
        await session.gameNews.load(serverId);
        return true;
      } on ApiException catch (error) {
        messenger.showSnackBar(SnackBar(content: Text(error.message)));
        return false;
      }
    }

    setState(() => _isBusy = true);
    final isDone = await attempt(() => session.api.gameNews.remove(game.id));
    if (mounted) setState(() => _isBusy = false);
    if (!isDone || !messenger.mounted) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text('News of $name is off.'),
          duration: const Duration(seconds: 10),
          persist: false,
          // While the host has it off, the server adds nothing.
          action: isOn
              ? SnackBarAction(
                  label: 'Undo',
                  onPressed: () => unawaited(
                    attempt(
                      () => session.api.gameNews.add(
                        serverId,
                        appId: game.appId,
                        name: game.name,
                        channelId: game.channelId,
                        onlyUpdates: game.onlyUpdates,
                      ),
                    ),
                  ),
                )
              : null,
        ),
      );
  }

  Widget _add() => FilledButton.icon(
    onPressed: () => unawaited(showNewsWindow(context, _session)),
    icon: const Icon(Icons.add),
    label: const Text('Add a game'),
  );

  Widget _menu(NewsGame game, {required bool isOn}) => MenuAnchor(
    menuChildren: menuGroups([
      [
        MenuRow(
          icon: Icons.edit_outlined,
          text: 'Change…',
          onPressed: () =>
              unawaited(showNewsWindow(context, _session, before: game)),
        ),
        MenuRow(
          icon: Icons.open_in_new,
          text: 'Open it on Steam',
          onPressed: () => unawaited(openSteam(context, game.page)),
        ),
      ],
      [
        MenuRow(
          icon: Icons.delete_outline,
          text: 'Take it off',
          onPressed: () => unawaited(_takeOff(game, isOn: isOn)),
        ),
      ],
    ]),
    builder: (context, menu, _) => IconButton(
      tooltip: 'What to do with ${_nameOf(game)}',
      color: context.palette.muted,
      icon: const Icon(Icons.more_horiz),
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
    ),
  );

  Widget _game(NewsGame game, {required bool isOn}) {
    final palette = context.palette;
    final channel =
        _session.channelOf(game.channelId)?.name ?? 'a channel that is gone';
    final what = game.onlyUpdates
        ? 'only updates'
        : 'everything the maker announces';
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: palette.corners,
      ),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    _nameOf(game),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  _Sign(Icons.tag, '$channel, $what'),
                  if (isOn)
                    switch (game.works) {
                      true => const SizedBox.shrink(),
                      false => const _Sign(
                        Icons.warning_amber_rounded,
                        'The last answer from Steam did not work. It may be down, '
                        'or the number is no game.',
                        isProblem: true,
                      ),
                      null => const _Sign(
                        Icons.info_outline,
                        'Waits for the first answer from Steam',
                      ),
                    },
                ],
              ),
            ),
          ),
          _menu(game, isOn: isOn),
        ],
      ),
    );
  }

  List<Widget> _content() {
    final list = _session.gameNews.of(_session.serverId);
    final problem = _session.gameNews.problemOf(_session.serverId);
    return [
      if (problem != null)
        Note(
          text: problem,
          action: OutlinedButton(
            onPressed: _load,
            child: const Text('Try again'),
          ),
        ),
      if (list == null)
        if (problem == null) const Text('Loading…') else const SizedBox.shrink()
      else ...[
        if (!list.isOn)
          const Note(
            icon: Icons.info_outline,
            title: 'Turned off by the host.',
            text: 'Nothing new is posted. Your games stay here.',
          )
        else if (list.games.isEmpty)
          _NoGames(add: _add())
        else
          Align(alignment: Alignment.centerRight, child: _add()),
        for (final game in list.games) _game(game, isOn: list.isOn),
        if (list.isOn && list.games.isNotEmpty)
          const _Sign(
            Icons.info_outline,
            'This server asks Steam about these games, at most every 30 minutes. '
            'Steam sees the internet address of the server and which games they '
            'are. It learns nothing about people.',
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: _content(),
      ),
    ),
  );
}

/// A small line with a sign before it.
class _Sign extends StatelessWidget {
  const _Sign(this.icon, this.text, {this.isProblem = false});

  final IconData icon;
  final String text;
  final bool isProblem;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final colour = isProblem ? palette.danger : palette.muted;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: colour),
        ),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 14, color: colour)),
        ),
      ],
    );
  }
}

class _NoGames extends StatelessWidget {
  const _NoGames({required this.add});

  final Widget add;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(28),
    decoration: BoxDecoration(
      border: Border.all(color: context.palette.line),
      borderRadius: context.palette.corners,
    ),
    child: Column(
      spacing: 10,
      children: [
        Icon(newsIcon, size: 30, color: context.palette.muted),
        const SectionTitle('No games yet'),
        const Text(
          'Choose a game from Steam, and a channel for its news.',
          textAlign: TextAlign.center,
        ),
        add,
      ],
    ),
  );
}
