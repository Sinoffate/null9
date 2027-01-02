import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import 'models.dart';

/// What was typed for a quote and not sent yet.
class QuoteDraft {
  String body = '';
  String? userId;

  /// Null for today.
  DateTime? day;
}

class _Book {
  _Book(this.quotes, {required this.hasMore});

  List<Quote> quotes;
  bool hasMore;
}

/// The quote books of the servers that the person is on, and what they are told about quotes
/// of their own.
class QuoteBook extends ChangeNotifier {
  QuoteBook(this._api, {required this._isOn});

  final Null9Api _api;

  /// Whether the person sees any of this yet.
  final bool Function() _isOn;

  /// By server.
  final _books = <String, _Book>{};
  final _stale = <String>{};
  final _loading = <String>{};
  final _loadingOlder = <String, Future<void>>{};
  final _problems = <String, ApiException>{};
  final _drafts = <String, QuoteDraft>{};
  bool _isDisposed = false;

  /// Null before it has loaded.
  List<Quote>? of(String serverId) => _books[serverId]?.quotes;

  bool hasMore(String serverId) => _books[serverId]?.hasMore ?? false;

  /// Why the last try did not work out.
  ApiException? problemOf(String serverId) => _problems[serverId];

  /// Whether [load] would find anything new.
  bool isStale(String serverId) =>
      _stale.contains(serverId) || !_books.containsKey(serverId);

  /// What the person was typing for a server. It stays until they send it or throw it away.
  QuoteDraft draftFor(String serverId) => _drafts[serverId] ??= QuoteDraft();
  void dropDraft(String serverId) => _drafts.remove(serverId);

  String? _wanted;

  /// Makes the page of the book show the quote [id].
  void want(String id) {
    _wanted = id;
    notifyListeners();
  }

  /// The quote that the page has to show, once.
  String? takeWanted() {
    final wanted = _wanted;
    _wanted = null;
    return wanted;
  }

  /// From now on, what is here about a server may be out of date.
  void miss(String serverId) {
    if (isStale(serverId) &&
        !_loading.contains(serverId) &&
        !_problems.containsKey(serverId)) {
      return;
    }
    _stale.add(serverId);
    _problems.remove(serverId);
    notifyListeners();
  }

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _books.remove(serverId);
    _stale.remove(serverId);
    _problems.remove(serverId);
    _drafts.remove(serverId);
    _asked[serverId] = Object();
    _news.remove(serverId);
    notifyListeners();
  }

  /// Takes in a message that is new or has changed.
  void apply(String serverId, Message message) {
    final known = _books[serverId]?.quotes
        .where((one) => one.messageId == message.id)
        .firstOrNull;
    // One that is in the book as it is here changes nothing.
    if (known?.id != message.quoteId ||
        known != null && known.body != message.body) {
      miss(serverId);
    }
    if (_loading.contains(serverId) && message.quoteId != null) miss(serverId);
  }

  /// Gets the newest quotes, and as many older ones as were here before.
  Future<void> load(String serverId) async {
    if (!_loading.add(serverId)) return;
    _stale.remove(serverId);
    _problems.remove(serverId);
    final before = _books[serverId]?.quotes.length ?? 0;
    final book = _books[serverId];
    try {
      final quotes = <Quote>[];
      QuotePage page;
      do {
        page = await _api.quotes(serverId, before: quotes.lastOrNull);
        quotes.addAll(page.quotes);
      } while (page.hasMore && quotes.length < before);
      // The person left the server meanwhile.
      if (_isDisposed || _books[serverId] != book) return;
      _books[serverId] = _Book(quotes, hasMore: page.hasMore);
    } on ApiException catch (error) {
      _problems[serverId] = error;
    } finally {
      _loading.remove(serverId);
      notifyListeners();
    }
  }

  /// Gets the next older quotes. Throws an [ApiException].
  Future<void> loadOlder(String serverId) =>
      _loadingOlder[serverId] ??= _loadOlder(serverId)
          // Without the braces it would wait for itself.
          .whenComplete(() {
            _loadingOlder.remove(serverId);
          });

  Future<void> _loadOlder(String serverId) async {
    final book = _books[serverId];
    if (book == null || !book.hasMore) return;
    final page = await _api.quotes(serverId, before: book.quotes.last);
    // It was loaded again meanwhile.
    if (_isDisposed || _books[serverId] != book) return;
    book
      ..quotes = [...book.quotes, ...page.quotes]
      ..hasMore = page.hasMore;
    notifyListeners();
  }

  /// Loads as much as it takes to have the quote [id] here, if the book has it. Throws an
  /// [ApiException].
  Future<void> reach(String serverId, String id) async {
    if (isStale(serverId)) await load(serverId);
    if (_problems[serverId] case final problem?) throw problem;
    while (hasMore(serverId) && !of(serverId)!.any((one) => one.id == id)) {
      await loadOlder(serverId);
    }
  }

  // What the person is told

  final _news = <String, List<QuoteNews>>{};
  final _arrivals = StreamController<List<QuoteNews>>.broadcast();

  /// The last request for the news of each server, so that an older answer does not win.
  final _asked = <String, Object>{};

  /// What they closed or answered. The server may not know that yet.
  final _seen = <String>{};

  /// The oldest first.
  List<QuoteNews> get news => [for (final some in _news.values) ...some];

  /// Each of them once, when it gets here.
  Stream<List<QuoteNews>> get arrivals => _arrivals.stream;

  /// Takes in what the details of a server say.
  Future<void> hear(String serverId, QuoteSummary? summary) async {
    if (summary == null || !_isOn()) {
      if (_news.remove(serverId) != null) notifyListeners();
      return;
    }
    final asked = _asked[serverId] = Object();
    var questions = const <QuoteQuestion>[];
    var quotes = const <Quote>[];
    try {
      if (summary.questions > 0) {
        questions = await _api.quoteQuestions(serverId);
      }
      if (summary.newOnes > 0) {
        quotes = (await _api.quotes(serverId, onlyNew: true)).quotes;
      }
    } on ApiException {
      // The next connection asks again.
      return;
    }
    if (_isDisposed || _asked[serverId] != asked) return;
    final now = [
      for (final one in questions.reversed) QuoteNews.asked(serverId, one),
      for (final one in quotes.reversed)
        // A server that does not know the filter sends all of them.
        if (one.isNew) QuoteNews.saved(one),
    ].where((one) => !_seen.contains(one.id)).toList();
    final before = {for (final one in _news[serverId] ?? const []) one.id};
    final fresh = [
      for (final one in now)
        if (!before.contains(one.id)) one,
    ];
    if (now.isEmpty && before.isEmpty) return;
    _news[serverId] = now;
    if (fresh.isNotEmpty) _arrivals.add(fresh);
    notifyListeners();
  }

  void _drop(QuoteNews news) {
    _seen.add(news.id);
    _news[news.serverId]?.removeWhere((one) => one.id == news.id);
    notifyListeners();
  }

  /// The person knows of this quote now.
  Future<void> saw(QuoteNews news) async {
    _drop(news);
    // The server only takes note of all of them together.
    if (_news[news.serverId]?.any((one) => !one.isQuestion) ?? false) return;
    try {
      await _api.sawQuotes(news.serverId);
    } on ApiException {
      // They are told once more, at the next start.
    }
  }

  /// Says whether [question] may go into the book. Throws an [ApiException].
  Future<void> answer(QuoteNews question, {required bool yes}) async {
    try {
      await _api.answerQuote(question.id, yes: yes);
    } on ApiException catch (error) {
      // It ended, or another device answered. Saying no to that is as good.
      if (error.problem != ApiProblem.notFound) rethrow;
      _drop(question);
      if (yes) rethrow;
      return;
    }
    _drop(question);
  }

  /// Takes a quote out of the book, or a question back. Throws an [ApiException].
  Future<void> remove(String serverId, String id) async {
    try {
      await _api.removeQuote(id);
    } on ApiException catch (error) {
      // Someone else was faster.
      if (error.problem != ApiProblem.notFound) rethrow;
    }
    if (_isDisposed) return;
    if (_books[serverId] case final book?) {
      book.quotes = [
        for (final one in book.quotes)
          if (one.id != id) one,
      ];
    }
    for (final one in news.where((one) => one.id == id)) {
      _drop(one);
    }
    miss(serverId);
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_arrivals.close());
    super.dispose();
  }
}
