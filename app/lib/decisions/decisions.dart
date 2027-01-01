import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../tournaments/tournaments.dart' show KeptFresh;

/// What was decided in the channels that are on screen, kept up to date.
class Decisions extends ChangeNotifier {
  Decisions(this._api);

  final Null9Api _api;

  /// By channel, the newest decision first.
  late final lists = KeptFresh<DecisionPage>(_load, notifyListeners);

  /// How many to load at least of each channel.
  final Map<String, int> _wanted = {};

  Future<DecisionPage> _load(String channelId) async {
    var page = await _api.decisions(channelId);
    final all = [...page.decisions];
    while (page.hasMore && all.length < (_wanted[channelId] ?? 0)) {
      page = await _api.decisions(channelId, before: all.last.seq);
      all.addAll(page.decisions);
    }
    return DecisionPage(all, hasMore: page.hasMore);
  }

  /// Loads older ones too.
  void more(String channelId) {
    final now = lists[channelId];
    if (now == null || !now.hasMore) return;
    final wanted = now.decisions.length + 1;
    if (_wanted[channelId] == wanted) return;
    _wanted[channelId] = wanted;
    lists.changed(channelId);
  }

  /// To call when a message is different now.
  void onMessage(Message message) {
    final now = lists[message.channelId];
    if (now == null) return;
    final at = now.decisions.indexWhere((one) => one.message?.id == message.id);
    if (at < 0) return;
    // The server knows what is left of the line.
    if (message.isDeleted) return lists.changed(message.channelId);
    lists.put(
      message.channelId,
      DecisionPage([
        ...now.decisions.take(at),
        now.decisions[at].withMessage(message),
        ...now.decisions.skip(at + 1),
      ], hasMore: now.hasMore),
    );
  }

  @override
  void dispose() {
    lists.dispose();
    super.dispose();
  }
}
