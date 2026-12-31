import 'package:flutter_test/flutter_test.dart';
import 'package:null9/run_timer/run.dart';
import 'package:null9/run_timer/saved_runs.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

Duration s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

void main() {
  final run = Run(
    id: 'a',
    name: 'Lantern Road',
    splits: const ['Harbor', 'Bridge', 'Lamp'],
    bests: [s(10), s(20), s(30)],
  );

  group('best times', () {
    test('a new run has none, with splits or without', () {
      expect(Run(id: 'a', name: 'x', splits: const ['a', 'b']).bests, [
        null,
        null,
      ]);
      expect(Run(id: 'a', name: 'x').bests, [null]);
      expect(Run(id: 'a', name: 'x').best, isNull);
    });

    test('each split keeps the earliest time, whichever run it was in', () {
      final better = run.withTimes([s(9), s(21), s(29)]);
      expect(better.bests, [s(9), s(20), s(29)]);
      expect(better.best, s(29));
    });

    test('a run that stopped early leaves the later splits alone', () {
      expect(run.withTimes([s(9)]).bests, [s(9), s(20), s(30)]);
    });
  });

  group('the times stay in order', () {
    Run after(List<Duration?> bests, List<Duration> times) => Run(
      id: 'a',
      name: 'x',
      splits: const ['a', 'b', 'c'],
      bests: bests,
    ).withTimes(times);

    test('when a slower run fills in what moving a split dropped', () {
      final moved = Run(
        id: 'a',
        name: 'x',
        splits: const ['a', 'b', 'c'],
        bests: [s(50), s(100), s(150)],
      ).moveSplit(0, 1);
      final kept = moved.withTimes([s(120), s(130), s(200)]);
      // Whoever was done with the second at 100 was done with the first by then too.
      expect(kept.bests, [s(100), s(100), s(150)]);
      expect(Run.fromJson('a', kept.toJson()), kept);
    });

    test('also past a split without a time', () {
      final kept = after([null, null, s(100)], [s(120)]);
      expect(kept.bests, [s(100), null, s(100)]);
      expect(Run.fromJson('a', kept.toJson()), kept);
    });
  });

  group('changing the splits', () {
    test('a new one at the end has no best time', () {
      final more = run.addSplit('Hill');
      expect(more.splits, ['Harbor', 'Bridge', 'Lamp', 'Hill']);
      expect(more.bests, [s(10), s(20), s(30), null]);
    });

    test('the first one takes over the time of a plain stopwatch', () {
      final plain = Run(id: 'a', name: 'x', bests: [s(5)]);
      expect(plain.addSplit('End').bests, [s(5)]);
      expect(plain.addSplit('End').removeSplit(0).bests, [s(5)]);
    });

    test('removing one leaves the others their times', () {
      final fewer = run.removeSplit(1);
      expect(fewer.splits, ['Harbor', 'Lamp']);
      expect(fewer.bests, [s(10), s(30)]);
    });

    test('moving one drops only the times that it made wrong', () {
      final moved = run.moveSplit(0, 1);
      expect(moved.splits, ['Bridge', 'Harbor', 'Lamp']);
      expect(moved.bests, [null, s(20), s(30)]);
      expect(run.moveSplit(2, 1).splits, ['Harbor', 'Lamp', 'Bridge']);
      expect(run.moveSplit(2, 1).bests, [s(10), null, s(30)]);
      expect(run.moveSplit(1, 1), run);
    });

    test('a new name changes no time', () {
      final renamed = run.renameSplit(1, 'Ferry').rename('Any order');
      expect(renamed.name, 'Any order');
      expect(renamed.splits, ['Harbor', 'Ferry', 'Lamp']);
      expect(renamed.bests, run.bests);
      expect(renamed.id, run.id);
    });

    test('stops at 50', () {
      var full = Run(id: 'a', name: 'x');
      for (var i = 0; i < Run.maxSplits; i++) {
        expect(full.canAddSplit, isTrue);
        full = full.addSplit('$i');
      }
      expect(full.splits, hasLength(50));
      expect(full.canAddSplit, isFalse);
    });
  });

  group('on this device', () {
    late FakeSettingsStore store;
    Future<Settings> settings() async {
      final settings = Settings(store);
      await settings.load();
      return settings;
    }

    setUp(() => store = FakeSettingsStore());

    test('runs are there after a restart, by name', () async {
      final first = await settings();
      final plain = Run(id: 'b', name: 'any percent');
      first
        ..saveRun(run)
        ..saveRun(plain);
      await pumpEventQueue();
      expect((await settings()).runs, [plain, run]);
    });

    test(
      'saving one again replaces it, and deleting removes only it',
      () async {
        final kept = await settings();
        final other = Run(id: 'b', name: 'Other');
        kept
          ..saveRun(run)
          ..saveRun(other)
          ..saveRun(run.withTimes([s(1)]))
          ..deleteRun('b');
        expect(kept.runs, [
          run.withTimes([s(1)]),
        ]);
      },
    );

    test('a damaged run is left out, and the others stay', () async {
      final kept = await settings();
      kept.saveRun(run);
      for (final (i, text) in [
        'no json',
        '[]',
        '{"name":"x"}',
        '{"name":"x","splits":[1],"bests":[null]}',
        '{"name":"x","splits":${List.filled(51, '"a"')},'
            '"bests":${List.filled(51, null)}}',
      ].indexed) {
        kept.setChoice('runs.bad$i', text);
      }
      expect(kept.runs, [run]);
    });

    test('a run whose times are damaged keeps its splits', () {
      for (final bests in [
        null,
        <Object?>[],
        [1],
        ['1', 2],
        [-1, 2],
        [2, 1],
      ]) {
        expect(
          Run.fromJson('a', {
            'name': 'x',
            'splits': ['a', 'b'],
            'bests': bests,
          }),
          Run(id: 'a', name: 'x', splits: const ['a', 'b']),
          reason: '$bests',
        );
      }
    });
  });
}
