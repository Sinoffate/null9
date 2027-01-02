import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/costs/cost.dart';
import 'package:null9/costs/cost_api.dart';
import 'package:null9/costs/cost_words.dart';
import 'package:null9/costs/money.dart';

void main() {
  test('an amount is written as its currency asks', () {
    expect(money(123450, 'EUR'), '€1,234.50');
    expect(money(-5, 'EUR'), '€0.05');
    expect(money(1234567, 'JPY'), '¥1,234,567');
    expect(money(1500, 'KWD'), 'KWD 1.500');
    expect(money(1000, 'XYZ'), 'XYZ 10.00');
    expect(plainMoney(7, 'USD'), '0.07');
  });

  test('a typed amount is read, or nothing if it could mean two', () {
    expect(readMoney(' 12.5 ', 'EUR'), 1250);
    expect(readMoney('12,50', 'EUR'), 1250);
    expect(readMoney('46', 'EUR'), 4600);
    expect(readMoney('1500', 'JPY'), 1500);
    for (final typed in ['', '-1', '1.000', '1,234.50', '12.', '€5', '1e3']) {
      expect(readMoney(typed, 'EUR'), isNull, reason: typed);
    }
    expect(readMoney('12.5', 'JPY'), isNull);
    expect(readMoney('99999999999', 'EUR'), isNull);
    for (final amount in [1, 99, 100, 1533, mostMoney]) {
      for (final code in ['EUR', 'JPY', 'KWD']) {
        expect(readMoney(plainMoney(amount, code), code), amount);
      }
    }
  });

  test('the country suggests a currency', () {
    expect(currencyOf('DE'), 'EUR');
    expect(currencyOf('US'), 'USD');
    expect(currencyOf(null), 'EUR');
    expect(currencyInWords('EUR'), 'euro');
    expect(currencyInWords('XYZ'), 'XYZ');
    expect({for (final one in currencies) one.code}, hasLength(23));
  });

  test('equal parts add up, and the rest goes to whoever paid', () {
    expect(equalParts(1000, ['a', 'b', 'c'], 'b'), {
      'a': 333,
      'b': 334,
      'c': 333,
    });
    expect(equalParts(1001, ['a', 'b', 'c'], 'z'), {
      'a': 334,
      'b': 334,
      'c': 333,
    });
    expect(equalParts(5, [], 'a'), isEmpty);
  });

  test('a cost is the same when it is written down again', () {
    CostEntry entry(Map<String, int> shares) => CostEntry(
      id: 'e',
      version: 1,
      what: 'Pizza',
      amount: 1000,
      paidBy: 'a',
      day: DateTime(2026, 12, 29),
      repeatsOn: DateTime(2027, 1, 29),
      shares: shares,
    );
    expect(entry({'a': 334, 'b': 333, 'c': 333}).draft().toJson(), {
      'what': 'Pizza',
      'amount': 1000,
      'paid_by': 'a',
      'shared_by': [
        {'user_id': 'a'},
        {'user_id': 'b'},
        {'user_id': 'c'},
      ],
      'day': '2026-12-29',
      'monthly': true,
    });
    final json = entry({'a': 900, 'b': 100}).draft(isMonthly: false).toJson();
    expect(json['shared_by'], [
      {'user_id': 'a', 'amount': 900},
      {'user_id': 'b', 'amount': 100},
    ]);
    expect(json['monthly'], isFalse);
  });

  test('names stand in a sentence', () {
    expect(namesInWords(['Mako']), 'Mako');
    expect(namesInWords(['Mako', 'Tess', 'Ben']), 'Mako, Tess and Ben');
  });

  group('the server', () {
    final asked = <(String, String, Object?, Map<String, String>?)>[];
    Object? answer;
    final api = HttpCostApi((method, path, {body, query}) async {
      asked.add((method, path, body, query));
      return answer;
    });
    setUp(() {
      asked.clear();
      answer = null;
    });

    test('tells of the lists and of one of them', () async {
      answer = {
        'lists': [
          {
            'id': 'l1',
            'channel_id': 'c1',
            'name': 'Friday',
            'currency': 'EUR',
            'asked_by': 'ann',
            'asked_by_name': 'Ann',
            'people': [
              {'user_id': 'ann', 'name': 'Ann'},
            ],
          },
        ],
      };
      final list = (await api.lists('c1')).single;
      expect(list.has('ann'), isTrue);
      expect(list.has('tess'), isFalse);
      expect(list.askedByName, 'Ann');

      answer = {
        'id': 'l1',
        'channel_id': 'c1',
        'name': 'Friday',
        'currency': 'EUR',
        'run_by': 'ann',
        'people': [
          {
            'user_id': 'ann',
            'name': 'Ann',
            'joined': true,
            'balance': 500,
            'from_people_who_left': -20,
          },
        ],
        'transfers': [
          {'from': 'tess', 'to': 'ann', 'amount': 500},
        ],
        'waiting': [
          {
            'id': 'p1',
            'from': 'tess',
            'to': 'ann',
            'amount': 300,
            'day': '2026-12-30',
            'received': false,
          },
        ],
      };
      final whole = await api.show('l1');
      expect(whole.person('ann')!.fromPeopleWhoLeft, -20);
      expect(whole.transfers.single.amount, 500);
      expect(whole.waiting.single.day, DateTime(2026, 12, 30));

      answer = {
        'entries': [
          {
            'id': 'e1',
            'version': 2,
            'what': '',
            'amount': 500,
            'paid_by': 'ann',
            'written_by': null,
            'day': '2026-12-29',
            'repeats_on': '2027-01-29',
            'was_changed': true,
            'shares': [
              {'user_id': 'ann', 'amount': 500},
            ],
            'objections': [
              {'user_id': 'tess', 'words': 'No'},
            ],
          },
        ],
        'has_more': true,
      };
      final (:entries, :hasMore) = await api.entries('l1', before: 'e0');
      expect(hasMore, isTrue);
      expect(entries.single.counts, isFalse);
      expect(entries.single.objections, {'tess': 'No'});
      expect(entries.single.repeatsOn, DateTime(2027, 1, 29));
      expect(asked.last.$2, '/costs/l1/entries');
      expect(asked.last.$4, {'before': 'e0'});
    });

    test('gets each change', () async {
      answer = {'id': 'l9'};
      expect(
        await api.start('c1', name: 'Friday', currency: 'EUR', people: ['b']),
        'l9',
      );
      await api.pay('l1', from: 'a', to: 'b', amount: 5, nonce: 'n');
      await api.object('l1', 'e1', '');
      await api.object('l1', 'e1', 'No');
      await api.takeOff('l1', 'a');
      await api.letGo('l1');
      expect(
        [for (final (method, path, body, _) in asked) '$method $path $body'],
        [
          'POST /channels/c1/costs '
              '{name: Friday, currency: EUR, people: [b]}',
          'POST /costs/l1/payments {from: a, to: b, amount: 5, nonce: n}',
          'PUT /costs/l1/entries/e1/objection {}',
          'PUT /costs/l1/entries/e1/objection {words: No}',
          'DELETE /costs/l1/people/a null',
          'POST /costs/l1/let-go null',
        ],
      );
    });

    test('sends something against doing it twice', () async {
      final cost = CostDraft(
        what: 'Pizza',
        amount: 1,
        paidBy: 'a',
        parts: const {'a': null},
        day: DateTime(2026, 12, 29, 23, 59),
      );
      await api.write('l1', cost, nonce: 'n');
      await api.change('l1', 'e1', cost, version: 3);
      final [first, second] = [for (final one in asked) one.$3! as Json];
      expect((first['nonce'], first['day']), ('n', '2026-12-29'));
      expect(second['version'], 3);
    });
  });
}
