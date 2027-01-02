import 'dart:async';

import 'package:flutter/widgets.dart';

import 'game_server.dart';
import 'game_servers.dart';

/// Asks for the game servers of a server again and again while it is on screen, because they
/// have no live updates. Builds again with each answer, and as time goes by.
class GameServerWatch extends StatefulWidget {
  const GameServerWatch({
    super.key,
    required this.all,
    required this.serverId,
    required this.every,
    required this.builder,
    this.followsRestarts = false,
  });

  final GameServers all;
  final String serverId;
  final Duration every;
  final WidgetBuilder builder;

  /// Whether to look more often while one restarts.
  final bool followsRestarts;

  @override
  State<GameServerWatch> createState() => _GameServerWatchState();
}

class _GameServerWatchState extends State<GameServerWatch> {
  static const _soon = Duration(seconds: 10);

  late final Timer _timer;
  late final AppLifecycleListener _life;
  var _since = Duration.zero;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_soon, (_) => _tick());
    _life = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void didUpdateWidget(GameServerWatch old) {
    super.didUpdateWidget(old);
    if (old.serverId != widget.serverId) _load();
  }

  @override
  void dispose() {
    _timer.cancel();
    _life.dispose();
    super.dispose();
  }

  void _load() {
    _since = Duration.zero;
    unawaited(widget.all.load(widget.serverId));
  }

  bool get _restarts =>
      widget.all
          .of(widget.serverId)
          ?.gameServers
          .any(
            (one) =>
                one.container == GameContainer.restarting ||
                widget.all.askedFor(widget.serverId, one) != null,
          ) ??
      false;

  void _tick() {
    // Nobody sees it then.
    final isSeen = switch (WidgetsBinding.instance.lifecycleState) {
      null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    if (!isSeen) return;
    _since += _soon;
    if (_since >= widget.every || widget.followsRestarts && _restarts) {
      _load();
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.all,
    builder: (context, _) => widget.builder(context),
  );
}
