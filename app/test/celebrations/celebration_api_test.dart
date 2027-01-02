import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/celebrations/celebration.dart';
import 'package:null9/celebrations/celebration_api.dart';
import 'package:null9/celebrations/celebration_words.dart';
import 'package:null9/celebrations/http_celebration_api.dart';

void main() {
  final asked = <(String, String, Json?)>[];
  late Object? answer;
  late CelebrationApi api;

  setUp(() {
    asked.clear();
    answer = null;
    api = HttpCelebrationApi((method, path, {body, query}) async {
      asked.add((method, path, body));
      return answer;
    });
  });

  const coast = {
    'id': 'd1',
    'month': 12,
    'day': 30,
    'words': 'The day I moved to the coast',
  };

  test('reads what one has in a server', () async {
    answer = {
      'days': [coast],
      'celebrates_years': true,
      'is_on': true,
      'channel_id': null,
    };
    final own = await api.of('s1');
    expect(asked.single, ('GET', '/servers/s1/celebrations', null));
    expect((own.celebratesYears, own.isOn, own.channelId), (true, true, null));
    final day = own.days.single;
    expect(
      (day.id, day.month, day.day, day.words),
      ('d1', 12, 30, 'The day I moved to the coast'),
    );
  });

  test('sends a day without a year, and nothing else', () async {
    await api.addDay('s1', month: 2, day: 29, words: 'A day');
    final (method, path, body) = asked.single;
    expect((method, path), ('POST', '/servers/s1/celebrations/days'));
    expect(body, {'month': 2, 'day': 29, 'words': 'A day'});
  });

  test('takes things back', () async {
    await api.removeDay('s1', 'd1');
    await api.celebrateYears('s1', isOn: false);
    await api.takeOut('m1');
    expect(asked.map((one) => [one.$1, one.$2, one.$3]), [
      ['DELETE', '/servers/s1/celebrations/days/d1', null],
      [
        'PUT',
        '/servers/s1/celebrations/years',
        {'on': false},
      ],
      ['DELETE', '/messages/m1/celebration', null],
    ]);
  });

  Json celebrating({Object? month = 12, Object? day = 30}) => {
    'month': month,
    'day': day,
    'people': [
      {'user_id': 'vee', 'name': 'Vee', 'words': 'The coast', 'years': null},
      {'user_id': 'orrin', 'name': 'Orrin', 'words': null, 'years': 3},
      {'user_id': 'tess', 'name': 'Tess', 'words': null, 'years': 1},
    ],
  };

  test('reads who is celebrated, and says it in words', () {
    final all = Celebration.read(celebrating())!;
    expect((all.month, all.day, all.people.length), (12, 30, 3));
    expect(all.isAbout('vee'), isTrue);
    expect(all.isAbout('mako'), isFalse);
    expect(all.people.map((one) => whyCelebrated(one, 'Cozy')), [
      'The coast',
      '3 years in Cozy',
      '1 year in Cozy',
    ]);
    expect(
      celebrationText(all, 'Cozy'),
      'Celebrating today, 30 December\n'
      'Vee: The coast\nOrrin: 3 years in Cozy\nTess: 1 year in Cozy',
    );
  });

  test('a day that there is not is no celebration', () {
    for (final json in [
      null,
      'x',
      celebrating(month: 13),
      celebrating(month: 0),
      celebrating(month: 2, day: 30),
      celebrating(day: 0),
      celebrating(day: null),
    ]) {
      expect(Celebration.read(json), isNull, reason: '$json');
    }
    expect(Celebration.read(celebrating(month: 2, day: 29)), isNotNull);
  });

  test('a message keeps it when someone replies', () {
    Json message(String id, {String? root}) => {
      'id': id,
      'channel_id': 'c1',
      'seq': 1,
      'author_id': deletedAccountId,
      'author_name': 'Cozy',
      'body': 'Celebrating today: Vee.',
      'nonce': id,
      'created_at': root == null
          ? '2026-12-30T09:00:00Z'
          : '2026-12-30T10:00:00Z',
      'thread_root_id': root,
      'edited_at': null,
      'deleted': false,
      'reply_count': 0,
      'files': <Object>[],
      if (root == null) 'kind': 'celebration',
      if (root == null) 'celebration': celebrating(),
    };
    final root = Message.fromJson(message('m1'));
    final after = root.withReply(Message.fromJson(message('m2', root: 'm1')));
    expect(after.replyCount, 1);
    expect(after.celebration?.people.first.name, 'Vee');
  });

  test('nothing says what a day could be', () {
    final files = Directory('lib/celebrations').listSync().whereType<File>();
    expect(files, isNotEmpty);
    for (final file in files) {
      final text = file.readAsStringSync().toLowerCase();
      expect(text, isNot(contains('birth')), reason: file.path);
    }
  });
}
