import 'dart:async';

import 'package:null9/api/null9_api.dart';
import 'package:null9/reports/models.dart';
import 'package:null9/reports/report_api.dart';

import '../fake_null9_api.dart';

/// Answers with what a test sets here, and notes each request in the same log.
class FakeReportApi implements ReportApi {
  FakeReportApi(this._server);

  final FakeNull9Api _server;

  ReportReaders whoReads = ReportReaders.moderators;

  /// Thrown instead of saying who reads a report.
  ApiException? unknown;
  List<SentReport> mine = const [];
  ReportPage open = const ReportPage();
  ReportPage closed = const ReportPage();

  /// The answer to the next report that someone sends.
  SentReport answer = SentReport(
    code: 'K7QM',
    kind: ReportKind.message,
    createdAt: DateTime(2026, 12, 30, 14, 43),
  );

  /// Sending waits for this.
  Completer<void>? holdSending;

  /// Thrown by the next change only.
  ApiException? refusal;

  void _change(String what) {
    _server.check(what);
    if (refusal case final refusal?) {
      this.refusal = null;
      throw refusal;
    }
  }

  @override
  Future<ReportReaders> readers(String serverId, String userId) async {
    _server.check('readers of $userId');
    if (unknown case final unknown?) throw unknown;
    return whoReads;
  }

  @override
  Future<SentReport> send(
    String serverId,
    NewReport report, {
    required ReportReason reason,
    String words = '',
  }) async {
    _change('report ${report.toJson(reason, words)}');
    await holdSending?.future;
    return answer;
  }

  @override
  Future<List<SentReport>> sent(String serverId) async {
    _server.check('sent reports $serverId');
    return mine;
  }

  @override
  Future<ReportPage> reports(
    String serverId, {
    bool areClosed = false,
    String? before,
  }) async {
    _server.check(
      '${areClosed ? 'closed' : 'open'} reports${before == null ? '' : ' before $before'}',
    );
    return areClosed ? closed : open;
  }

  @override
  Future<void> setTaken(
    String serverId,
    String code, {
    required bool isTaken,
  }) async => _change('${isTaken ? 'take' : 'let go'} $code');

  @override
  Future<void> setHidden(
    String serverId,
    String code, {
    required bool isHidden,
  }) async => _change('${isHidden ? 'hide' : 'show'} $code');

  @override
  Future<void> passOn(
    String serverId,
    String code,
    ReportReason reason,
  ) async => _change('pass on $code ${reason.name}');

  @override
  Future<void> close(
    String serverId,
    String code, {
    required ReportOutcome outcome,
    String note = '',
    bool? deletesHidden,
  }) async =>
      _change('close $code ${outcome.name} "$note" deletes $deletesHidden');

  @override
  Future<void> reopen(String serverId, String code) async =>
      _change('reopen $code');
}
