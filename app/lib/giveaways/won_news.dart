import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/live_updates.dart';
import '../direct/direct_parts.dart';
import '../notifications/notification_settings.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'giveaway.dart';

/// Tells the person once about each thing that they won. It names neither the game nor the
/// key, because others can look at the screen.
class WonNews extends ChangeNotifier {
  WonNews(
    this._session, {
    required this._settings,
    required this._isReady,
    required this._isHeldBack,
    required this._notify,
    required this._clear,
  }) {
    _listening = [
      _session.giveawayNews.listen(_onNews),
      _session.lostChannels.listen(
        (id) => _dropWhere((one) => one.channelId == id),
      ),
    ];
  }

  final Session _session;
  final ValueListenable<NotificationSettings> _settings;

  /// Completes once [_settings] are known.
  final Future<void> Function() _isReady;

  /// Whether nothing may show now that others should not see.
  final bool Function() _isHeldBack;
  final void Function(WonNotice notice) _notify;
  final void Function(String messageId) _clear;
  late final List<StreamSubscription<void>> _listening;
  final List<WonNotice> _cards = [];
  bool _isDisposed = false;

  /// What to show in the app, the newest last.
  List<WonNotice> get cards => _isHeldBack() ? const [] : [..._cards];

  void _onNews(LiveUpdate update) {
    switch (update) {
      case LiveGiveawayWon():
        unawaited(_onWon(update));
      case LiveGiveawayOver(:final messageId):
        _dropWhere((one) => one.messageId == messageId);
      default:
    }
  }

  Future<void> _onWon(LiveGiveawayWon won) async {
    await _isReady();
    final channel = _session.loadedChannel(won.channelId);
    final server = _session.servers
        .where((one) => one.id == won.serverId)
        .firstOrNull;
    if (_isDisposed ||
        channel == null ||
        server == null ||
        _cards.any((one) => one.messageId == won.messageId)) {
      return;
    }
    final notice = WonNotice(
      messageId: won.messageId,
      channelId: channel.id,
      channelName: channel.name,
      serverName: server.name,
    );
    _cards.add(notice);
    notifyListeners();
    final level = _settings.value.levelFor(
      serverId: server.id,
      channelId: channel.id,
    );
    if (!_isHeldBack() &&
        !_settings.value.doNotDisturb &&
        level != NotifyLevel.nothing) {
      _notify(notice);
    }
  }

  /// The person knows of it now. So their other devices need not tell them.
  void opened(String messageId) {
    _session.giveaways.saw(messageId, hasKey: false);
    _dropWhere((one) => one.messageId == messageId);
  }

  /// To call when streamer mode may have changed.
  void refresh() => notifyListeners();

  void _dropWhere(bool Function(WonNotice one) test) {
    final gone = _cards.where(test).toList();
    if (gone.isEmpty) return;
    _cards.removeWhere(gone.contains);
    for (final one in gone) {
      _clear(one.messageId);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final subscription in _listening) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}

/// Says that the person won something, until they answer.
class WonCard extends StatelessWidget {
  const WonCard({super.key, required this.news, required this.onOpen});

  final WonNews news;
  final void Function(WonNotice won) onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: news,
    builder: (context, _) => Column(
      children: [
        for (final won in news.cards)
          Padding(
            padding: context.palette.notice,
            child: DirectCard(
              key: ValueKey(won.messageId),
              icon: Icons.key_outlined,
              title:
                  'You won something in '
                  '${StreamerScope.safeText(context, won.channelName)}',
              text: 'On ${StreamerScope.safeText(context, won.serverName)}',
              actions: [
                OutlinedButton(
                  onPressed: () => news.opened(won.messageId),
                  child: const Text('Later'),
                ),
                FilledButton(
                  onPressed: () {
                    news.opened(won.messageId);
                    onOpen(won);
                  },
                  child: const Text('Open'),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
