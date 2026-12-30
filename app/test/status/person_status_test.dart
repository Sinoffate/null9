import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/status/person_status.dart';

import '../fake_null9_api.dart';

Json account(Map<String, Object?> more) => {
  'id': 'ann',
  'username': 'ann',
  'display_name': 'Ann',
  'is_admin': false,
  ...more,
};

void main() {
  test('reads what the server says', () {
    final status = Account.fromJson(
      account({
        'status': {
          'availability': 'do_not_disturb',
          'emoji': '🍜',
          'words': 'Lunch',
          'ends_at': '2027-01-02T13:00:00Z',
        },
      }),
    ).status;
    expect(status.availability, Availability.doNotDisturb);
    expect(status.line, '🍜 Lunch');
    expect(status.endsAt!.isUtc, isFalse);
    expect(PersonStatus.fromJson(status.toJson()), status);
    expect(status.toJson()['ends_at'], '2027-01-02T13:00:00.000Z');
  });

  test('knows an older server from someone without a status', () {
    final none = Account.fromJson(account({'status': null}));
    expect((none.hasStatuses, none.status), (true, const PersonStatus()));
    final older = Account.fromJson(account({}));
    expect((older.hasStatuses, older.status), (false, const PersonStatus()));
    final member = Member.fromJson({...account({}), 'role_ids': <String>[]});
    expect(member.status, const PersonStatus());
  });

  test('takes something that only a newer server knows as online', () {
    final status = PersonStatus.fromJson(const {
      'availability': 'on_the_moon',
      'emoji': '',
      'words': 'Hi',
    });
    expect(status.availability, Availability.online);
    expect(status.line, 'Hi');
  });

  test('counts characters as the server does', () {
    expect(PersonStatus.charactersIn('  é🍜 a '), 4);
  });

  test('a change of something else keeps the status', () {
    const status = PersonStatus(words: 'Hi');
    final changed = FakeNull9Api.ann.withStatus(status);
    expect((changed.status, changed.username), (status, 'ann'));
  });
}
