import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'cost.dart';

/// Everything the app asks of a Null9 server about shared costs.
///
/// Each call throws an [ApiException] when it does not work out. Someone who is not on a list
/// gets [ApiProblem.notFound], as for one that does not exist.
abstract interface class CostApi {
  /// The lists of a channel that the person is on or was asked to join.
  Future<List<CostTitle>> lists(String channelId);

  /// Starts a list and asks [people] to join. Answers with its id.
  Future<String> start(
    String channelId, {
    required String name,
    required String currency,
    required List<String> people,
  });

  Future<CostList> show(String listId);
  Future<void> rename(String listId, String name);
  Future<void> delete(String listId);

  /// Says yes to being asked.
  Future<void> join(String listId);
  Future<void> ask(String listId, String userId);

  /// Takes someone off, or the person themselves. That also says no to being asked.
  Future<void> takeOff(String listId, String userId);

  /// Ends what is open between this person and people who left.
  Future<void> letGo(String listId);

  /// The costs, or those after the one with the id [before].
  Future<CostEntries> entries(String listId, {String? before, int? limit});

  /// Writes a cost down. Doing it again with the same [nonce] adds nothing.
  Future<void> write(String listId, CostDraft cost, {required String nonce});

  /// Changes a cost, if nobody changed it since [version]. Otherwise it fails with
  /// [ApiProblem.conflict].
  Future<void> change(
    String listId,
    String entryId,
    CostDraft cost, {
    required int version,
  });

  Future<void> remove(String listId, String entryId);

  /// Says that a cost is not right.
  Future<void> object(String listId, String entryId, String words);

  /// Takes that back.
  Future<void> agree(String listId, String entryId);

  Future<CostPayments> payments(String listId, {String? before, int? limit});

  /// Says that [from] gave money to [to]. Doing it again with the same [nonce] adds nothing.
  Future<void> pay(
    String listId, {
    required String from,
    required String to,
    required int amount,
    required String nonce,
  });

  /// Says that the money arrived.
  Future<void> receive(String listId, String paymentId);

  /// Takes a payment back, or says that it has not arrived.
  Future<void> removePayment(String listId, String paymentId);
}

class HttpCostApi implements CostApi {
  const HttpCostApi(this._ask);

  final Ask _ask;

  static Map<String, String> _page(String? before, int? limit) => {
    'before': ?before,
    'limit': ?limit?.toString(),
  };

  @override
  Future<List<CostTitle>> lists(String channelId) => readAnswer(
    _ask('GET', '/channels/$channelId/costs'),
    (json) => listOf(json['lists'], CostTitle.fromJson),
  );

  @override
  Future<String> start(
    String channelId, {
    required String name,
    required String currency,
    required List<String> people,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/costs',
      body: {'name': name, 'currency': currency, 'people': people},
    ),
    (json) => json['id'] as String,
  );

  @override
  Future<CostList> show(String listId) =>
      readAnswer(_ask('GET', '/costs/$listId'), CostList.fromJson);

  @override
  Future<void> rename(String listId, String name) =>
      _ask('PATCH', '/costs/$listId', body: {'name': name});

  @override
  Future<void> delete(String listId) => _ask('DELETE', '/costs/$listId');

  @override
  Future<void> join(String listId) => _ask('PUT', '/costs/$listId/join');

  @override
  Future<void> ask(String listId, String userId) =>
      _ask('PUT', '/costs/$listId/people/$userId');

  @override
  Future<void> takeOff(String listId, String userId) =>
      _ask('DELETE', '/costs/$listId/people/$userId');

  @override
  Future<void> letGo(String listId) => _ask('POST', '/costs/$listId/let-go');

  @override
  Future<CostEntries> entries(String listId, {String? before, int? limit}) =>
      readAnswer(
        _ask('GET', '/costs/$listId/entries', query: _page(before, limit)),
        (json) => (
          entries: listOf(json['entries'], CostEntry.fromJson),
          hasMore: json['has_more'] as bool,
        ),
      );

  @override
  Future<void> write(String listId, CostDraft cost, {required String nonce}) =>
      _ask(
        'POST',
        '/costs/$listId/entries',
        body: {...cost.toJson(), 'nonce': nonce},
      );

  @override
  Future<void> change(
    String listId,
    String entryId,
    CostDraft cost, {
    required int version,
  }) => _ask(
    'PUT',
    '/costs/$listId/entries/$entryId',
    body: {...cost.toJson(), 'version': version},
  );

  @override
  Future<void> remove(String listId, String entryId) =>
      _ask('DELETE', '/costs/$listId/entries/$entryId');

  @override
  Future<void> object(String listId, String entryId, String words) => _ask(
    'PUT',
    '/costs/$listId/entries/$entryId/objection',
    body: {if (words.isNotEmpty) 'words': words},
  );

  @override
  Future<void> agree(String listId, String entryId) =>
      _ask('DELETE', '/costs/$listId/entries/$entryId/objection');

  @override
  Future<CostPayments> payments(String listId, {String? before, int? limit}) =>
      readAnswer(
        _ask('GET', '/costs/$listId/payments', query: _page(before, limit)),
        (json) => (
          payments: listOf(json['payments'], CostPayment.fromJson),
          hasMore: json['has_more'] as bool,
        ),
      );

  @override
  Future<void> pay(
    String listId, {
    required String from,
    required String to,
    required int amount,
    required String nonce,
  }) => _ask(
    'POST',
    '/costs/$listId/payments',
    body: {'from': from, 'to': to, 'amount': amount, 'nonce': nonce},
  );

  @override
  Future<void> receive(String listId, String paymentId) =>
      _ask('PUT', '/costs/$listId/payments/$paymentId/received');

  @override
  Future<void> removePayment(String listId, String paymentId) =>
      _ask('DELETE', '/costs/$listId/payments/$paymentId');
}
