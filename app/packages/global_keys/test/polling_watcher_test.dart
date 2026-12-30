import 'package:fake_async/fake_async.dart';
import 'package:global_keys/global_keys.dart';
import 'package:global_keys/src/polling_watcher.dart';
import 'package:test/test.dart';

class FakeReader implements KeyReader {
  final down = <HoldTrigger>{};
  final asked = <HoldTrigger>{};
  var broken = false;
  var closed = false;

  @override
  bool isDown(HoldTrigger trigger) {
    if (broken) throw StateError('broken');
    asked.add(trigger);
    return down.contains(trigger);
  }

  @override
  void close() => closed = true;
}

void main() {
  void watching(
    void Function(FakeAsync, FakeReader, PollingWatcher, List<bool>) body,
  ) {
    fakeAsync((async) {
      final reader = FakeReader();
      final watcher = PollingWatcher(() => reader);
      final changes = <bool>[];
      watcher.changes.listen(changes.add);
      StartResult? result;
      watcher.start(HoldKey.f9).then((r) => result = r);
      async.flushMicrotasks();
      expect(result, isA<Watching>());
      body(async, reader, watcher, changes);
      watcher.stop();
      async.flushMicrotasks();
    });
  }

  const tick = Duration(milliseconds: 10);

  test('follows the chosen key and asks about no other', () {
    watching((async, reader, watcher, changes) {
      reader.down.addAll([HoldKey.f9, HoldKey.w]);
      async.elapse(tick * 5);
      reader.down.remove(HoldKey.w);
      async.elapse(tick * 5);
      expect(changes, [true]);
      reader.down.remove(HoldKey.f9);
      async.elapse(tick);
      expect(changes, [true, false]);
      expect(reader.asked, {HoldKey.f9});
    });
  });

  test('can leave out a key that is down already, until the next press', () {
    fakeAsync((async) {
      final reader = FakeReader()..down.add(HoldKey.f9);
      final watcher = PollingWatcher(() => reader);
      final changes = <bool>[];
      watcher.changes.listen(changes.add);
      watcher.start(HoldKey.f9, afterRelease: true);
      async.elapse(tick * 5);
      expect(changes, isEmpty);
      expect(watcher.isHeld, isFalse);
      reader.down.clear();
      async.elapse(tick);
      reader.down.add(HoldKey.f9);
      async.elapse(tick);
      expect(changes, [true]);
      watcher.stop();
    });
  });

  test('stopping while held closes', () {
    watching((async, reader, watcher, changes) {
      reader.down.add(HoldKey.f9);
      async.elapse(tick);
      watcher.stop();
      async.elapse(tick * 10);
      expect(changes, [true, false]);
      expect(reader.closed, isTrue);
    });
  });

  test('stopping right after starting leaves nothing running', () {
    fakeAsync((async) {
      final reader = FakeReader()..down.add(HoldKey.f9);
      final watcher = PollingWatcher(() => reader);
      watcher.start(HoldKey.f9);
      watcher.stop();
      async.elapse(tick * 10);
      expect(watcher.isHeld, isFalse);
      expect(async.periodicTimerCount, 0);
    });
  });

  test('closes and says so when the system stops answering', () {
    watching((async, reader, watcher, changes) {
      var lost = 0;
      watcher.lost.listen((_) => lost++);
      reader.down.add(HoldKey.f9);
      async.elapse(tick);
      reader.broken = true;
      async.elapse(tick * 10);
      expect(changes, [true, false]);
      expect(lost, 1);
    });
  });

  test('says so when the system can not be asked', () async {
    final watcher = PollingWatcher(() => throw StateError('no display'));
    final result = await watcher.start(HoldKey.f9);
    expect((result as CannotWatch).reason, CannotWatchReason.systemError);
    expect(watcher.isHeld, isFalse);
  });
}
