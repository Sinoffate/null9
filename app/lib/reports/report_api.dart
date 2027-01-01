import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'models.dart';

/// Everything about reports that the app asks of a server. Each call throws an
/// [ApiException] when it does not work out.
abstract interface class ReportApi {
  /// Who would read a report about someone, unless its reason is for the host.
  Future<ReportReaders> readers(String serverId, String userId);

  Future<SentReport> send(
    String serverId,
    NewReport report, {
    required ReportReason reason,
    String words = '',
  });

  /// The last ones that this person sent.
  Future<List<SentReport>> sent(String serverId);

  /// The open or closed ones, the newest first, or those after the code [before].
  Future<ReportPage> reports(
    String serverId, {
    bool areClosed = false,
    String? before,
  });
  Future<void> setTaken(String serverId, String code, {required bool isTaken});
  Future<void> setHidden(
    String serverId,
    String code, {
    required bool isHidden,
  });

  /// Gives it to whoever runs the server. Nobody in the app sees it afterwards.
  Future<void> passOn(String serverId, String code, ReportReason reason);

  /// [deletesHidden] says what becomes of a hidden message. Null if nothing is hidden.
  Future<void> close(
    String serverId,
    String code, {
    required ReportOutcome outcome,
    String note = '',
    bool? deletesHidden,
  });
  Future<void> reopen(String serverId, String code);
}

class HttpReportApi implements ReportApi {
  const HttpReportApi(this._ask);

  final Ask _ask;

  static String _all(String serverId) => '/servers/$serverId/reports';
  static String _one(String serverId, String code) =>
      '${_all(serverId)}/${Uri.encodeComponent(code)}';

  @override
  Future<ReportReaders> readers(String serverId, String userId) => readAnswer(
    _ask('GET', '${_all(serverId)}/readers', query: {'user_id': userId}),
    (json) => ReportReaders.values.byName(json['readers'] as String),
  );

  @override
  Future<SentReport> send(
    String serverId,
    NewReport report, {
    required ReportReason reason,
    String words = '',
  }) => readAnswer(
    _ask('POST', _all(serverId), body: report.toJson(reason, words)),
    SentReport.fromJson,
  );

  @override
  Future<List<SentReport>> sent(String serverId) =>
      readAnswers(_ask('GET', '${_all(serverId)}/sent'), SentReport.fromJson);

  @override
  Future<ReportPage> reports(
    String serverId, {
    bool areClosed = false,
    String? before,
  }) => readAnswer(
    _ask(
      'GET',
      _all(serverId),
      query: {'closed': '$areClosed', 'before': ?before},
    ),
    ReportPage.fromJson,
  );

  @override
  Future<void> setTaken(
    String serverId,
    String code, {
    required bool isTaken,
  }) => _ask(isTaken ? 'PUT' : 'DELETE', '${_one(serverId, code)}/taken');

  @override
  Future<void> setHidden(
    String serverId,
    String code, {
    required bool isHidden,
  }) => _ask(isHidden ? 'PUT' : 'DELETE', '${_one(serverId, code)}/hidden');

  @override
  Future<void> passOn(String serverId, String code, ReportReason reason) =>
      _ask(
        'POST',
        '${_one(serverId, code)}/pass-on',
        body: {'reason': reason.name},
      );

  @override
  Future<void> close(
    String serverId,
    String code, {
    required ReportOutcome outcome,
    String note = '',
    bool? deletesHidden,
  }) => _ask(
    'POST',
    '${_one(serverId, code)}/close',
    body: {
      'outcome': outcome.name,
      'note': note,
      if (deletesHidden != null) 'hidden': deletesHidden ? 'delete' : 'show',
    },
  );

  @override
  Future<void> reopen(String serverId, String code) =>
      _ask('POST', '${_one(serverId, code)}/reopen');
}
