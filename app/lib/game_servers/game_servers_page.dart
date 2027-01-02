import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'game_server.dart';
import 'game_server_words.dart';

/// How to list game servers on the machine. Never taken from the network.
final gameServerGuide = Uri.https(
  'github.com',
  '/Sinoffate/null9/blob/main/docs/self-hosting.md',
).replace(fragment: 'show-your-game-servers');

/// Picks which game servers of the host's list a server shows.
class GameServersPage extends StatefulWidget {
  const GameServersPage({super.key, required this.session});

  final Session session;

  @override
  State<GameServersPage> createState() => _GameServersPageState();
}

class _GameServersPageState extends State<GameServersPage> {
  late final String _serverId = widget.session.serverId!;
  bool _isLoading = true;
  bool _isSaving = false;
  ApiException? _problem;

  /// Null where the host has not set any up.
  List<GameServerChoice>? _list;

  bool get _mayChoose => widget.session.account.isAdmin;

  @override
  void initState() {
    super.initState();
    // For anyone else it would only be refused.
    if (_mayChoose) unawaited(_load());
  }

  Future<void> _load() async {
    ApiException? problem;
    try {
      _list = await widget.session.api.gameServerChoices(_serverId);
    } on ApiException catch (error) {
      problem = error;
    }
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _problem = problem;
    });
  }

  Future<void> _set(GameServerChoice changed, bool isOn) async {
    setState(() => _isSaving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.session.api.chooseGameServers(_serverId, [
        for (final one in _list!)
          if (one.id == changed.id ? isOn : one.isChosen) one.id,
      ]);
    } on ApiException catch (error) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(problemText(widget.session, error))),
        );
      }
    }
    // It can also have changed elsewhere.
    await _load();
    unawaited(widget.session.gameServers.load(_serverId));
    if (mounted) setState(() => _isSaving = false);
  }

  Future<void> _openGuide() async {
    final messenger = ScaffoldMessenger.of(context);
    var isOpen = false;
    try {
      isOpen = await widget.session.gameServers.openLink(gameServerGuide);
    } on PlatformException {
      // The message below covers it.
    }
    if (isOpen) return;
    await Clipboard.setData(ClipboardData(text: '$gameServerGuide'));
    if (!messenger.mounted) return;
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Could not open a browser. The address is copied.'),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final name = widget.session.server?.name ?? 'this server';
    if (!_mayChoose) {
      return [
        _Box(
          icon: Icons.lock_outline,
          title: 'Whoever runs the machine chooses these',
          text: 'Ask them if one is missing on $name, or should not be here.',
        ),
      ];
    }
    if (_problem case final problem?) {
      return [
        problem.problem == ApiProblem.notFound
            ? const Note(
                text:
                    'This server is from before Null9 could show game servers. '
                    'Update it to do that here.',
              )
            : Note(
                text: problem.message,
                action: OutlinedButton(
                  onPressed: () => unawaited(_load()),
                  child: const Text('Try again'),
                ),
              ),
      ];
    }
    if (_isLoading) return const [Text('Loading…')];
    final list = _list;
    if (list == null || list.isEmpty) {
      return [
        _Box(
          icon: gameServersIcon,
          title: 'No game servers yet',
          text:
              'Null9 can show the game servers that run at your place. First '
              'write them in a list on the machine, then come back here.',
          action: FilledButton.icon(
            onPressed: _openGuide,
            icon: const Icon(Icons.open_in_new, size: 20),
            label: const Text('Open the guide'),
          ),
        ),
      ];
    }
    return [
      Note(
        icon: Icons.people_outline,
        text:
            'Every member of $name sees what you show here, with its address. '
            'Only roles with "Restart game servers" can restart one.',
      ),
      Column(
        children: [
          for (final one in list) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                one.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Text(
                [
                  ?one.game,
                  one.canRestart ? 'Can be restarted' : "Can't be restarted",
                  if (!one.isAsked) 'Says only whether it runs',
                ].join('. '),
                style: TextStyle(fontSize: 15, color: context.palette.muted),
              ),
              value: one.isChosen,
              onChanged: _isSaving
                  ? null
                  : (isOn) => unawaited(_set(one, isOn)),
            ),
            Divider(height: 1, color: context.palette.line),
          ],
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: _content(context),
      ),
    ),
  );
}

/// Says why there is nothing to pick.
class _Box extends StatelessWidget {
  const _Box({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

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
        Icon(icon, size: 30),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, color: context.palette.muted),
        ),
        ?action,
      ],
    ),
  );
}
