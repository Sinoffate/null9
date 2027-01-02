import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tournaments/tournaments.dart' show KeptFresh;
import 'cost.dart';
import 'cost_api.dart';

/// A list of shared costs at one moment.
@immutable
class CostPage {
  const CostPage(
    this.list,
    this.entries, {
    required this.hasMore,
    required this.hasPayments,
    required this.at,
  });

  final CostList list;

  /// Those of the newest day first.
  final List<CostEntry> entries;
  final bool hasMore;

  /// Whether anyone ever paid something back.
  final bool hasPayments;

  /// When it was like this.
  final DateTime at;
}

/// The lists of shared costs that are on screen, kept up to date. Nobody but the people on a
/// list may notice that there is one, so nothing else ever says so.
class Costs extends ChangeNotifier {
  Costs(this._api);

  final CostApi _api;

  /// The lists that this person is on or was asked to join, by channel.
  late final titles = KeptFresh<List<CostTitle>>(_api.lists, notifyListeners);

  /// By their own id.
  late final lists = KeptFresh<CostPage>(_load, notifyListeners);

  /// How many costs to load at least of each list.
  final Map<String, int> _wanted = {};

  /// The channel whose lists someone looks at, so that nothing has to tell them.
  String? listed;

  Future<CostPage> _load(String listId) async {
    final at = DateTime.now();
    final (list, first, payments) = await _together(
      _api.show(listId),
      _api.entries(listId),
      _api.payments(listId, limit: 1),
    );
    final all = [...first.entries];
    var hasMore = first.hasMore;
    while (hasMore && all.length < (_wanted[listId] ?? 0)) {
      final next = await _api.entries(listId, before: all.last.id);
      if (next.entries.isEmpty) break;
      all.addAll(next.entries);
      hasMore = next.hasMore;
    }
    return CostPage(
      list,
      all,
      hasMore: hasMore,
      hasPayments: payments.payments.isNotEmpty,
      at: at,
    );
  }

  /// Waits for all three. Fails with the first problem itself, not with one around it.
  static Future<(A, B, C)> _together<A, B, C>(
    Future<A> a,
    Future<B> b,
    Future<C> c,
  ) async {
    await Future.wait<void>([a, b, c]);
    return (await a, await b, await c);
  }

  /// Loads older costs too.
  void more(String listId) {
    final now = lists[listId];
    if (now == null || !now.hasMore) return;
    _wanted[listId] = now.entries.length + 1;
    lists.changed(listId);
  }

  /// To call when something about a list changed, or whether this person is on it.
  void changed(String channelId, String listId) {
    titles.changed(channelId);
    lists.changed(listId);
  }

  /// To call when anything may have changed.
  void missed() {
    titles.allChanged();
    lists.allChanged();
  }

  @override
  void dispose() {
    titles.dispose();
    lists.dispose();
    super.dispose();
  }
}
