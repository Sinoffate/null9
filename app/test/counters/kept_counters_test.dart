import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/counters/kept_counters.dart';
import 'package:null9/state/counters.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../fake_call_service.dart';
import '../fake_null9_api.dart';
import '../fake_settings_store.dart';

void main() {
  const deaths = Counter(id: 'd', name: 'Deaths', number: 4);
  Counter at(int number, {String name = 'Deaths'}) =>
      Counter(id: 'd', name: name, number: number);

  late Directory home;
  late Settings settings;
  late Counters counters;
  late KeptCounters kept;

  KeptCounters make() => KeptCounters(
    settings,
    accountId: 'ann',
    counters: counters,
    documents: () async => home,
  );

  setUp(() async {
    home = await Directory.systemTemp.createTemp('counters');
    settings = Settings(FakeSettingsStore());
    counters = Counters(FakeNull9Api()..counterLists['c'] = [deaths]);
    kept = make();
    addTearDown(() => home.delete(recursive: true));
  });

  Future<void> settle() async {
    await kept.written;
    await pumpEventQueue();
    await kept.written;
  }

  String read(String name) =>
      File('${home.path}/Null9/$name').readAsStringSync();

  group('the name of a file', () {
    test('has only the letters and numbers of the counter', () {
      expect(counterFileName('Deaths', {}), 'Deaths.txt');
      expect(counterFileName('Boss 2: tries!', {}), 'Boss2tries.txt');
      expect(counterFileName('../../etc/passwd', {}), 'etcpasswd.txt');
      expect(counterFileName('Tode Übung', {}), 'TodeÜbung.txt');
    });

    test('is never empty, or one that Windows keeps for itself', () {
      expect(counterFileName('?!', {}), 'Counter.txt');
      expect(counterFileName('con', {}), 'Countercon.txt');
      expect(counterFileName('LPT1', {}), 'CounterLPT1.txt');
    });

    test('is not one that another counter has, whatever its case', () {
      expect(counterFileName('deaths', {'Deaths.txt'}), 'deaths2.txt');
      expect(
        counterFileName('Deaths', {'Deaths.txt', 'Deaths2.txt'}),
        'Deaths3.txt',
      );
    });
  });

  test('writes the file at once, and again at every change', () async {
    await kept.startFile('c', deaths, CounterFileText.nameAndNumber);
    await settle();
    expect(kept.fileOf('d')!.path, 'Documents/Null9/Deaths.txt');
    expect(read('Deaths.txt'), 'Deaths: 4');
    counters
      ..apply('c', [at(5)])
      ..apply('c', [at(6)]);
    await settle();
    expect(read('Deaths.txt'), 'Deaths: 6');
  });

  test('starts with what the counter says now', () async {
    counters.apply('c', [at(50)]);
    expect(await kept.startFile('c', deaths, CounterFileText.number), isNull);
    expect(read('Deaths.txt'), '50');
  });

  test('does not start for a counter that is gone', () async {
    counters.apply('c', const []);
    expect(
      await kept.startFile('c', deaths, CounterFileText.number),
      'Someone removed this counter.',
    );
    expect(kept.fileOf('d'), isNull);
    expect(Directory('${home.path}/Null9').existsSync(), isFalse);
  });

  test('forgets the names of counters that lost their keys', () {
    kept
      ..keepName('c', deaths)
      ..keepName('c', const Counter(id: 'w', name: 'Wins', number: 1))
      ..dropNamesWithout((id) => id == 'w');
    expect((kept.nameOf('d'), kept.nameOf('w')), (null, 'Wins'));
  });

  test('can hold only the number', () async {
    await kept.startFile('c', deaths, CounterFileText.number);
    await settle();
    expect(read('Deaths.txt'), '4');
  });

  test('keeps the file when the counter gets another name', () async {
    await kept.startFile('c', deaths, CounterFileText.nameAndNumber);
    counters.apply('c', [at(4, name: 'Falls\nand more')]);
    await settle();
    expect(read('Deaths.txt'), 'Falls and more: 4');
    expect(kept.nameOf('d'), 'Falls\nand more');
  });

  test('stops, and leaves the file as it is', () async {
    await kept.startFile('c', deaths, CounterFileText.number);
    await settle();
    kept.stopFile('d');
    counters.apply('c', [at(5)]);
    await settle();
    expect(kept.fileOf('d'), isNull);
    expect(read('Deaths.txt'), '4');
    expect(settings.choicesWith('counters.'), isEmpty);
  });

  test('goes on after a restart, once the numbers are there', () async {
    await kept.startFile('c', deaths, CounterFileText.number);
    await settle();
    kept.dispose();
    counters = Counters(FakeNull9Api()..counterLists['c'] = [at(9)]);
    kept = make();
    await settle();
    expect(read('Deaths.txt'), '9');
    expect(kept.nameOf('d'), 'Deaths');
  });

  test('another account does not go on with it', () async {
    await kept.startFile('c', deaths, CounterFileText.number);
    await settle();
    final other = KeptCounters(
      settings,
      accountId: 'ben',
      counters: counters,
      documents: () async => home,
    );
    expect(other.fileOf('d'), isNull);
    expect(other.nameOf('d'), isNull);
  });

  test(
    'says why a file could not be written, and tries at the next change',
    () async {
      final blocker = File('${home.path}/Null9')
        ..writeAsStringSync('in the way');
      await kept.startFile('c', deaths, CounterFileText.number);
      await settle();
      expect(kept.problemOf('d'), isNotEmpty);
      blocker.deleteSync();
      counters.apply('c', [at(5)]);
      await settle();
      expect(kept.problemOf('d'), isNull);
      expect(read('Deaths.txt'), '5');
    },
  );

  test('streamer mode keeps an invite in the name out of the file', () async {
    final mode = StreamerMode(
      settings,
      FakeCallService(),
      addressOf: () => 'voice.example.org',
    );
    addTearDown(mode.dispose);
    kept.dispose();
    kept = KeptCounters(
      settings,
      accountId: 'ann',
      counters: counters,
      documents: () async => home,
      streamerMode: mode,
    );
    final named = at(4, name: 'voice.example.org#abc123');
    await kept.startFile('c', named, CounterFileText.nameAndNumber);
    await settle();
    counters.apply('c', [named]);
    await settle();
    final file = kept.fileOf('d')!.name;
    // It can't be hidden later.
    expect(file, 'invitehidden.txt');
    expect(read(file), 'voice.example.org#abc123: 4');

    StreamerMode.setUse(settings, StreamerModeUse.always);
    await settle();
    expect(read(file), '(invite hidden): 4');
    counters.apply('c', [at(5, name: 'At voice.example.org')]);
    await settle();
    expect(read(file), 'At (address hidden): 5');
  });

  test('forgets a counter that was removed', () async {
    await kept.startFile('c', deaths, CounterFileText.number);
    await settle();
    counters.apply('c', []);
    await settle();
    expect(kept.fileOf('d'), isNull);
    expect(kept.nameOf('d'), isNull);
    expect(read('Deaths.txt'), '4');
  });

  test('keeps it when the numbers can not be loaded', () async {
    await kept.startFile('c', deaths, CounterFileText.number);
    await settle();
    counters.forget({'c'});
    await settle();
    expect(kept.fileOf('d'), isNotNull);
  });

  test('knows the name of a counter that has a hotkey', () {
    kept.keepName('c', deaths);
    expect(make().nameOf('d'), 'Deaths');
    expect(settings.nameOfCounter('d'), 'Deaths');
    kept.dropName('d');
    expect(make().nameOf('d'), isNull);
  });

  test('a counter without a hotkey still has its file', () async {
    kept.keepName('c', deaths);
    await kept.startFile('c', deaths, CounterFileText.number);
    kept.dispose();
    counters = Counters(FakeNull9Api());
    kept = make()..dropName('d');
    expect(kept.fileOf('d'), isNotNull);
    kept.stopFile('d');
    expect(kept.nameOf('d'), isNull);
  });

  test('a damaged setting counts as none', () {
    settings.setChoice('counters.ann', '[{"id": 3}, 7]');
    expect(make().nameOf('d'), isNull);
    settings.setChoice('counters.ann', '{');
    expect(make().nameOf('d'), isNull);
  });

  test('stops waiting for a channel when it is closed', () {
    fakeAsync((time) {
      kept
        ..startFile('c', deaths, CounterFileText.number)
        ..dispose();
      time.flushMicrotasks();
    });
  });
}
