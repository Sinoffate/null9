import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../free_times/free_words.dart' show clockText;
import '../incidents/incident_parts.dart' show brokenIcon;
import '../incidents/open_window.dart';
import '../permissions/names.dart' show restartGameServers;
import '../permissions/parts.dart';
import '../screens/menu_parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import 'game_address.dart';
import 'game_server.dart';
import 'game_server_watch.dart';
import 'game_server_windows.dart';
import 'game_server_words.dart';
import 'game_servers.dart';

import 'package:flutter/semantics.dart';

/// The game servers that the server on screen shows, in the order of the host's list.
class GameServersView extends StatelessWidget {
  const GameServersView({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final serverId = session.serverId;
    if (serverId == null) return const SizedBox.shrink();
    return GameServerWatch(
      all: session.gameServers,
      serverId: serverId,
      // As often as the game servers are asked.
      every: const Duration(seconds: 30),
      followsRestarts: true,
      builder: (context) => _list(context, serverId),
    );
  }

  Widget _list(BuildContext context, String serverId) {
    final all = session.gameServers;
    final panel = all.of(serverId);
    final problem = all.problemOf(serverId);
    if (panel == null && problem == null) {
      return const Center(child: Text('Loading the game servers…'));
    }
    final askedAt = panel?.askedAt;
    final isOld = panel != null && isOldNews(panel, all.clockOf(serverId));
    return ListView(
      padding: context.palette.page(),
      children: [
        for (final part in [
          if (problem != null)
            Note(
              title: 'The game servers could not be loaded.',
              text: '$problem The page tries again by itself.',
            )
          else if (isOld && askedAt != null)
            Note(
              title:
                  'No news of the game servers since '
                  '${clockText(context, askedAt)}',
              text:
                  "Null9 can't say whether they run. Whoever runs this server "
                  'can look at the machine.',
            )
          else if (askedAt != null)
            Align(
              alignment: Alignment.centerRight,
              child: _AskedAt(all: all, serverId: serverId, at: askedAt),
            ),
          if (panel != null && panel.gameServers.isEmpty)
            const Muted('This server shows no game servers.', size: 16),
          for (final one in panel?.gameServers ?? const <GameServer>[])
            GameServerCard(
              key: ValueKey(one.id),
              session: session,
              serverId: serverId,
              one: one,
            ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: part,
              ),
            ),
          ),
      ],
    );
  }
}

/// How long ago the game servers were asked. It counts up.
class _AskedAt extends StatefulWidget {
  const _AskedAt({required this.all, required this.serverId, required this.at});

  final GameServers all;
  final String serverId;
  final DateTime at;

  @override
  State<_AskedAt> createState() => _AskedAtState();
}

class _AskedAtState extends State<_AskedAt> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Muted(askedText(widget.at, widget.all.clockOf(widget.serverId)));
}

/// One game server, with what can be done.
class GameServerCard extends StatefulWidget {
  const GameServerCard({
    super.key,
    required this.session,
    required this.serverId,
    required this.one,
  });

  final Session session;
  final String serverId;
  final GameServer one;

  @override
  State<GameServerCard> createState() => _GameServerCardState();
}

class _GameServerCardState extends State<GameServerCard> {
  static const _broken =
      'This address does not work. Whoever runs this server can correct it';

  bool _isJoining = false;

  GameServers get _all => widget.session.gameServers;
  GameServer get _one => widget.one;
  GameAddress? get _address => GameAddress.parse(_one.join);

  @override
  void didUpdateWidget(GameServerCard old) {
    super.didUpdateWidget(old);
    // Said only to whoever asked for the restart. New numbers are not read out.
    if (!_all.isMine(widget.serverId, _one)) return;
    final before = old.one.lastRestart, now = _one.lastRestart;
    if (now?.hasWorked == null ||
        before?.at == now!.at && before?.hasWorked == now.hasWorked) {
      return;
    }
    _say(
      now.hasWorked!
          ? '${_one.name} runs again'
          : '${_one.name} did not restart',
    );
  }

  void _say(String words) => unawaited(
    SemanticsService.sendAnnouncement(
      View.of(context),
      words,
      TextDirection.ltr,
    ),
  );

  void _tell(String words) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  }

  Future<void> _copy() async {
    final address = _address;
    if (address == null) return _tell(_broken);
    await Clipboard.setData(ClipboardData(text: '$address'));
    // Never the address itself, because someone may be sharing the screen.
    _tell(
      _one.isMinecraft
          ? 'Address copied. In Minecraft, choose Multiplayer, then Direct '
                'Connection, and paste it.'
          : 'Address copied',
    );
  }

  Future<void> _join() async {
    final address = _address;
    if (address == null) return _tell(_broken);
    setState(() => _isJoining = true);
    Uri? link;
    var isOpen = false, isFound = true;
    try {
      link = await address
          .steamLink(_all.lookUp)
          .timeout(const Duration(seconds: 10));
      if (link != null) isOpen = await _all.openLink(link);
    } on SocketException {
      isFound = false;
    } on TimeoutException {
      isFound = false;
    } on PlatformException {
      // Below.
    }
    if (!mounted) return;
    setState(() => _isJoining = false);
    if (!isFound) {
      // It can be this device's connection, too.
      _tell('Could not find this game server. Are you online? Try again');
    } else if (link == null) {
      _tell(_broken);
    } else if (!isOpen) {
      _tell('Steam did not open. Is it on this computer?');
    }
  }

  Future<void> _restart() async {
    final isAsked = await showRestartWindow(
      context,
      widget.session,
      widget.serverId,
      _one,
    );
    if (isAsked && mounted) _say('${_one.name} is restarting');
  }

  Widget? _button(BuildContext context, GameServerSays says) {
    if (_one.join == null || !says.canJoin) return null;
    final isOnPhone = Theme.of(context).platform == TargetPlatform.android;
    final canOpen = _address?.canOpenInSteam ?? true;
    return _one.opensInSteam && canOpen && !isOnPhone
        ? FilledButton.icon(
            onPressed: _isJoining ? null : _join,
            icon: const Icon(Icons.open_in_new, size: 20),
            label: Text('Join', semanticsLabel: 'Join ${_one.name} in Steam'),
          )
        : OutlinedButton.icon(
            onPressed: _copy,
            icon: const Icon(Icons.copy, size: 20),
            label: Text(
              'Copy address',
              semanticsLabel: 'Copy the address of ${_one.name}',
            ),
          );
  }

  Widget? _menu(BuildContext context, GameServerSays says) {
    final names = says.canJoin ? _one.playerNames : null;
    final mayRestart =
        _one.container != null &&
        (widget.session.server?.permissions.contains(restartGameServers) ??
            false);
    final isBroken =
        says.look == GameServerLook.bad ||
        says.look != GameServerLook.restarting &&
            _one.health == GameServerHealth.down;
    final maySayIt =
        isBroken &&
        widget.serverId == widget.session.serverId &&
        widget.session.mayOpenIncidents;
    if (_one.join == null && names == null && !mayRestart && !maySayIt) {
      return null;
    }
    final again = switch (_one.restartAgainAt) {
      final at? when at.isAfter(_all.clockOf(widget.serverId)) => at,
      _ => null,
    };
    return MenuAnchor(
      menuChildren: [
        if (_one.join != null) ...[
          MenuRow(icon: Icons.copy, text: 'Copy address', onPressed: _copy),
          MenuRow(
            icon: Icons.info_outline,
            text: 'Show address',
            onPressed: () => unawaited(
              showAddressWindow(context, _one, _address, onCopy: _copy),
            ),
          ),
        ],
        if (names != null)
          MenuRow(
            icon: Icons.people_outline,
            text: 'Who is playing',
            onPressed: () => unawaited(
              showPlayersWindow(context, widget.session, widget.serverId, _one),
            ),
          ),
        if (mayRestart) ...[
          if (_one.join != null || names != null) const MenuLine(),
          MenuRow(
            icon: Icons.restart_alt,
            text: again == null
                ? 'Restart…'
                : 'Restart…\nAgain from ${clockText(context, again)}',
            onPressed: says.canRestart && again == null
                ? () => unawaited(_restart())
                : null,
          ),
        ],
        if (maySayIt) ...[
          if (_one.join != null || mayRestart) const MenuLine(),
          MenuRow(
            icon: brokenIcon,
            text: 'Something broke…',
            onPressed: () => unawaited(
              saySomethingBroke(
                context,
                widget.session,
                line: '${oneLine(_one.name)} does not answer',
              ),
            ),
          ),
        ],
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'More for ${_one.name}',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: const Icon(Icons.more_horiz),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final says = gameServerSays(context, _all, widget.serverId, _one);
    final game = _one.game;
    final map = says.canJoin && _one.map != null ? oneLine(_one.map!) : '';
    final button = _button(context, says);
    final menu = _menu(context, says);
    String safe(String text) => StreamerScope.safeText(context, text);
    final muted = TextStyle(fontSize: 15, color: palette.muted);
    final about = MergeSemantics(
      child: Semantics(
        label: [
          _one.name,
          ?game,
          says.text,
          ?says.detail,
          if (map.isNotEmpty) 'Map: $map',
        ].map(safe).join(', '),
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text.rich(
              TextSpan(
                text: safe(_one.name),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
                children: [
                  if (game != null)
                    TextSpan(
                      text: '  ${safe(game)}',
                      style: muted.copyWith(fontWeight: FontWeight.normal),
                    ),
                ],
              ),
            ),
            Row(
              spacing: 8,
              children: [
                _Look(says.look),
                Flexible(
                  child: Text(
                    says.text,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            if (says.detail case final detail?) Text(detail, style: muted),
            if (map.isNotEmpty)
              Text(
                'Map: ${safe(map)}',
                style: muted,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 10, 14),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: palette.corners,
        ),
        child: LayoutBuilder(
          builder: (context, size) {
            final isNarrow = size.maxWidth < ReadingScope.room(context, 520);
            return Row(
              crossAxisAlignment: isNarrow
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              spacing: 10,
              children: [
                Expanded(
                  child: isNarrow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 10,
                          children: [about, ?button],
                        )
                      : about,
                ),
                if (!isNarrow) ?button,
                // Keeps the buttons in one column.
                menu ?? const SizedBox(width: 48),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The sign beside what a game server does. The words say the same.
class _Look extends StatelessWidget {
  const _Look(this.look);

  final GameServerLook look;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final (icon, colour) = switch (look) {
      GameServerLook.good => (Icons.check_circle_outline, palette.muted),
      GameServerLook.restarting => (Icons.restart_alt, palette.warning),
      GameServerLook.unsure => (Icons.help_outline, palette.danger),
      GameServerLook.bad => (Icons.warning_amber_rounded, palette.danger),
      GameServerLook.off => (Icons.stop_circle_outlined, palette.muted),
    };
    return Icon(icon, size: 20, color: colour);
  }
}
