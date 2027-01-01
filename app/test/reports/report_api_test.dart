import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/reports/models.dart';
import 'package:null9/reports/report_api.dart';

void main() {
  late List<(String, String, Json?, Map<String, String>?)> requests;
  Object? answer;
  late HttpReportApi api;

  setUp(() {
    requests = [];
    answer = null;
    api = HttpReportApi((method, path, {body, query}) async {
      requests.add((method, path, body, query));
      return answer;
    });
  });

  test('sends a report and reads how it stands', () async {
    answer = {
      'code': 'K7QM',
      'kind': 'person',
      'channel_id': null,
      'reason': 'other',
      'created_at': '2026-12-30T14:43:00.123Z',
      'state': 'taken',
      'is_new': false,
    };
    final sent = await api.send(
      's1',
      const NewReport.person('u1', channelId: 'c1'),
      reason: ReportReason.other,
      words: 'In the call',
    );
    expect(requests.single.$1, 'POST');
    expect(requests.single.$2, '/servers/s1/reports');
    expect(requests.single.$3, {
      'user_id': 'u1',
      'channel_id': 'c1',
      'reason': 'other',
      'words': 'In the call',
    });
    expect(sent.kind, ReportKind.person);
    expect(sent.progress, ReportProgress.taken);
    expect(sent.isNew, isFalse);
  });

  test('reads a page, also with what only a newer server knows', () async {
    answer = {
      'reports': [
        {
          'code': 'K7QM',
          'kind': 'file',
          'created_at': '2026-12-30T14:43:00Z',
          'reasons': ['spam', 'something_newer'],
          'words': ['Look'],
          'user_id': null,
          'channel_id': 'c1',
          'message_id': 'm1',
          'file_id': 'f1',
          'body': null,
          'sent_at': null,
          'files': [
            {'id': 'f1', 'name': 'a.png', 'size': 3},
          ],
          'excerpt': <String>[],
          'is_there': true,
          'is_hidden': false,
          'taken_by': null,
          'closed_at': '2026-12-30T15:00:00Z',
          'closed_by': 'u2',
          'outcome': 'not_enough',
          'note': 'Hm',
        },
      ],
      'has_more': true,
      'new': 4,
      'people': [
        {'id': 'u2', 'username': 'mako', 'display_name': 'Mako'},
      ],
    };
    final page = await api.reports('s1', areClosed: true, before: 'ZZZZ');
    expect(requests.single.$4, {'closed': 'true', 'before': 'ZZZZ'});
    expect(page.newOnes, 4);
    expect(page.hasMore, isTrue);
    expect(page.people['u2']!.displayName, 'Mako');
    final report = page.reports.single;
    expect(report.title, 'Spam or scam, Something else');
    expect(report.files.single.name, 'a.png');
    expect(report.outcome, ReportOutcome.notEnough);
    expect(report.isClosed, isTrue);
  });

  test('refuses an answer that says nothing it knows', () async {
    answer = {'readers': 'nobody'};
    await expectLater(api.readers('s1', 'u1'), throwsA(ApiException.notNull9));
  });

  test('closes, hides, takes and passes on', () async {
    await api.setTaken('s1', 'K7QM', isTaken: true);
    await api.setHidden('s1', 'K7QM', isHidden: false);
    await api.passOn('s1', 'K7QM', ReportReason.harmToChild);
    await api.close('s1', 'K7QM', outcome: ReportOutcome.acted);
    await api.close(
      's1',
      'K7QM',
      outcome: ReportOutcome.acted,
      deletesHidden: false,
    );
    await api.reopen('s1', 'K7QM');
    const one = '/servers/s1/reports/K7QM';
    expect(
      [for (final (method, path, body, _) in requests) (method, path, '$body')],
      [
        ('PUT', '$one/taken', 'null'),
        ('DELETE', '$one/hidden', 'null'),
        ('POST', '$one/pass-on', '{reason: harm_to_child}'),
        ('POST', '$one/close', '{outcome: acted, note: }'),
        ('POST', '$one/close', '{outcome: acted, note: , hidden: show}'),
        ('POST', '$one/reopen', 'null'),
      ],
    );
  });
}
