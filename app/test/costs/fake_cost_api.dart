import 'package:null9/api/null9_api.dart';
import 'package:null9/costs/cost.dart';
import 'package:null9/costs/cost_api.dart';

import '../fake_null9_api.dart';

/// One list of the fake server.
class FakeCostList {
  FakeCostList(this.id, this.channelId, this.name, this.currency, this.runBy);

  final String id;
  final String channelId;
  String name;
  final String currency;
  String runBy;

  /// Who is on it, and who was asked by whom.
  final List<String> joined = [];
  final Map<String, String> asked = {};

  /// The newest first.
  final List<CostEntry> entries = [];
  final List<CostPayment> payments = [];
  final Map<String, int> fromPeopleWhoLeft = {};
}

/// Keeps shared costs as the server does, and notes each request in the log of the whole
/// fake.
class FakeCostApi implements CostApi {
  FakeCostApi(this._server);

  final FakeNull9Api _server;
  final Map<String, FakeCostList> all = {};

  /// Thrown by every request about costs while it is set.
  ApiException? failure;

  /// Loses the answer to the next cost or payment after it was kept.
  bool losesAnswer = false;
  final Set<String> nonces = {};
  int pageSize = 50;
  int _count = 0;

  String get _ownId => _server.account.id;

  void _note(String what) {
    _server.check(what);
    if (failure case final failure?) throw failure;
  }

  String _nameOf(String id) =>
      _server.memberList.firstWhere((member) => member.id == id).displayName;

  FakeCostList _find(String id) {
    final list = all[id];
    if (list == null || !list.joined.contains(_ownId)) {
      throw const ApiException(ApiProblem.notFound, 'There is no such list.');
    }
    return list;
  }

  /// A list that [joined] are on. The first of them runs it.
  FakeCostList add(
    String name, {
    String channelId = 'netcode',
    List<String> joined = const ['ann', 'tess', 'mako'],
    Map<String, String> asked = const {},
    String currency = 'EUR',
  }) => all['l${++_count}'] =
      FakeCostList('l$_count', channelId, name, currency, joined.first)
        ..joined.addAll(joined)
        ..asked.addAll(asked);

  /// Someone writes down a cost for everyone on [list].
  CostEntry addCost(
    FakeCostList list,
    String what,
    int amount, {
    String by = 'ann',
    Map<String, int>? shares,
    DateTime? day,
    DateTime? repeatsOn,
    Map<String, String> objections = const {},
  }) {
    final entry = CostEntry(
      id: 'e${++_count}',
      version: 1,
      what: what,
      amount: amount,
      paidBy: by,
      writtenBy: by,
      day: day ?? DateTime(2026, 12, 29),
      repeatsOn: repeatsOn,
      shares: shares ?? equalParts(amount, list.joined, by),
      objections: objections,
    );
    list.entries.insert(0, entry);
    return entry;
  }

  CostPayment addPayment(
    FakeCostList list,
    int amount, {
    required String from,
    required String to,
    bool isReceived = false,
  }) {
    final payment = CostPayment(
      id: 'p${++_count}',
      from: from,
      to: to,
      amount: amount,
      day: DateTime(2026, 12, 30),
      isReceived: isReceived,
    );
    list.payments.insert(0, payment);
    return payment;
  }

  void objection(FakeCostList list, String entryId, String by, String? words) {
    final at = list.entries.indexWhere((entry) => entry.id == entryId);
    final old = list.entries[at];
    list.entries[at] = _with(
      old,
      objections: {...old.objections, by: ?words}
        ..removeWhere((id, _) => id == by && words == null),
    );
  }

  static CostEntry _with(
    CostEntry old, {
    required Map<String, String> objections,
  }) => CostEntry(
    id: old.id,
    version: old.version,
    what: old.what,
    amount: old.amount,
    paidBy: old.paidBy,
    writtenBy: old.writtenBy,
    day: old.day,
    repeatsOn: old.repeatsOn,
    wasChanged: old.wasChanged,
    shares: old.shares,
    objections: objections,
  );

  @override
  Future<List<CostTitle>> lists(String channelId) async {
    _note('costs of $channelId');
    return [
      for (final list in all.values)
        if (list.channelId == channelId &&
            (list.joined.contains(_ownId) || list.asked.containsKey(_ownId)))
          CostTitle(
            id: list.id,
            channelId: list.channelId,
            name: list.name,
            currency: list.currency,
            people: {for (final id in list.joined) id: _nameOf(id)},
            askedByName: switch (list.asked[_ownId]) {
              null => null,
              final by => _nameOf(by),
            },
          ),
    ];
  }

  @override
  Future<String> start(
    String channelId, {
    required String name,
    required String currency,
    required List<String> people,
  }) async {
    _note('start costs $name $currency $people');
    return add(
      name,
      channelId: channelId,
      currency: currency,
      joined: [_ownId],
      asked: {for (final id in people) id: _ownId},
    ).id;
  }

  @override
  Future<CostList> show(String listId) async {
    _note('costs $listId');
    final list = _find(listId);
    final balances = {for (final id in list.joined) id: 0};
    void move(String to, String from, int amount) {
      balances.update(to, (sum) => sum + amount);
      balances.update(from, (sum) => sum - amount);
    }

    for (final entry in list.entries.where((entry) => entry.counts)) {
      entry.shares.forEach((id, part) => move(entry.paidBy, id, part));
    }
    for (final payment in list.payments.where((one) => one.isReceived)) {
      move(payment.from, payment.to, payment.amount);
    }
    final open = {...balances};
    final transfers = <CostTransfer>[];
    for (final to in list.joined) {
      for (final from in list.joined) {
        final (gets, owes) = (open[to]!, -open[from]!);
        if (gets <= 0 || owes <= 0) continue;
        final amount = gets < owes ? gets : owes;
        transfers.add(CostTransfer(from: from, to: to, amount: amount));
        open[to] = gets - amount;
        open[from] = amount - owes;
      }
    }
    return CostList(
      id: list.id,
      channelId: list.channelId,
      name: list.name,
      currency: list.currency,
      runBy: list.runBy,
      people: [
        for (final id in list.joined)
          CostPerson(
            id: id,
            name: _nameOf(id),
            balance: balances[id]!,
            fromPeopleWhoLeft: list.fromPeopleWhoLeft[id] ?? 0,
          ),
        for (final id in list.asked.keys)
          CostPerson(id: id, name: _nameOf(id), hasJoined: false),
      ],
      transfers: transfers,
      waiting: [
        for (final payment in list.payments)
          if (!payment.isReceived) payment,
      ],
    );
  }

  @override
  Future<void> rename(String listId, String name) async {
    _note('rename costs $listId $name');
    _find(listId).name = name;
  }

  @override
  Future<void> delete(String listId) async {
    _note('delete costs $listId');
    _find(listId);
    all.remove(listId);
  }

  @override
  Future<void> join(String listId) async {
    _note('join costs $listId');
    final list = all[listId]!;
    list.asked.remove(_ownId);
    list.joined.add(_ownId);
  }

  @override
  Future<void> ask(String listId, String userId) async {
    _note('ask for costs $listId $userId');
    _find(listId).asked[userId] = _ownId;
  }

  @override
  Future<void> takeOff(String listId, String userId) async {
    _note('off costs $listId $userId');
    final list = all[listId]!;
    list.asked.remove(userId);
    list.joined.remove(userId);
    if (list.joined.isEmpty) all.remove(listId);
  }

  @override
  Future<void> letGo(String listId) async {
    _note('let go $listId');
    _find(listId).fromPeopleWhoLeft.remove(_ownId);
  }

  @override
  Future<CostEntries> entries(
    String listId, {
    String? before,
    int? limit,
  }) async {
    _note('entries $listId');
    final entries = _find(listId).entries;
    final from = before == null
        ? 0
        : entries.indexWhere((entry) => entry.id == before) + 1;
    final rest = entries.skip(from);
    final most = limit ?? pageSize;
    return (entries: rest.take(most).toList(), hasMore: rest.length > most);
  }

  /// Whether this is the first time. The answer can get lost all the same.
  bool _isNew(String nonce) => nonces.add(nonce);

  void _answer() {
    if (!losesAnswer) return;
    losesAnswer = false;
    throw const ApiException(ApiProblem.offline, 'The connection broke.');
  }

  CostEntry _entry(
    FakeCostList list,
    CostDraft cost, {
    String? id,
    int version = 1,
    String? writtenBy,
  }) {
    final people = cost.parts.keys.toList();
    return CostEntry(
      id: id ?? 'e${++_count}',
      version: version,
      what: cost.what,
      amount: cost.amount,
      paidBy: cost.paidBy,
      writtenBy: writtenBy ?? _ownId,
      day: DateTime(cost.day.year, cost.day.month, cost.day.day),
      repeatsOn: cost.isMonthly
          ? DateTime(cost.day.year, cost.day.month + 1, cost.day.day)
          : null,
      wasChanged: id != null,
      shares: cost.parts.containsValue(null)
          ? equalParts(cost.amount, people, cost.paidBy)
          : {
              for (final MapEntry(:key, :value) in cost.parts.entries)
                key: value!,
            },
    );
  }

  @override
  Future<void> write(
    String listId,
    CostDraft cost, {
    required String nonce,
  }) async {
    _note('write cost $listId ${cost.what} ${cost.amount}');
    final list = _find(listId);
    if (_isNew(nonce)) list.entries.insert(0, _entry(list, cost));
    _answer();
  }

  @override
  Future<void> change(
    String listId,
    String entryId,
    CostDraft cost, {
    required int version,
  }) async {
    _note('change cost $entryId ${cost.what} ${cost.amount}');
    final list = _find(listId);
    final at = list.entries.indexWhere((entry) => entry.id == entryId);
    final old = list.entries[at];
    if (old.version != version) {
      throw const ApiException(
        ApiProblem.conflict,
        'Someone just changed this cost.',
      );
    }
    list.entries[at] = _entry(
      list,
      cost,
      id: entryId,
      version: version + 1,
      writtenBy: old.writtenBy,
    );
  }

  @override
  Future<void> remove(String listId, String entryId) async {
    _note('remove cost $entryId');
    _find(listId).entries.removeWhere((entry) => entry.id == entryId);
  }

  @override
  Future<void> object(String listId, String entryId, String words) async {
    _note('object $entryId "$words"');
    objection(_find(listId), entryId, _ownId, words);
  }

  @override
  Future<void> agree(String listId, String entryId) async {
    _note('agree $entryId');
    objection(_find(listId), entryId, _ownId, null);
  }

  @override
  Future<CostPayments> payments(
    String listId, {
    String? before,
    int? limit,
  }) async {
    _note('payments $listId');
    final payments = _find(listId).payments;
    final from = before == null
        ? 0
        : payments.indexWhere((one) => one.id == before) + 1;
    final rest = payments.skip(from);
    final most = limit ?? pageSize;
    return (payments: rest.take(most).toList(), hasMore: rest.length > most);
  }

  @override
  Future<void> pay(
    String listId, {
    required String from,
    required String to,
    required int amount,
    required String nonce,
  }) async {
    _note('pay $from $to $amount');
    final list = _find(listId);
    if (_isNew(nonce)) addPayment(list, amount, from: from, to: to);
    _answer();
  }

  @override
  Future<void> receive(String listId, String paymentId) async {
    _note('received $paymentId');
    final payments = _find(listId).payments;
    final at = payments.indexWhere((one) => one.id == paymentId);
    final old = payments[at];
    payments[at] = CostPayment(
      id: old.id,
      from: old.from,
      to: old.to,
      amount: old.amount,
      day: old.day,
      isReceived: true,
    );
  }

  @override
  Future<void> removePayment(String listId, String paymentId) async {
    _note('remove payment $paymentId');
    _find(listId).payments.removeWhere((one) => one.id == paymentId);
  }
}
