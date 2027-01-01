import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/predictions/prediction.dart';
import 'package:null9/predictions/predictions.dart';

import '../fake_null9_api.dart';
import 'samples.dart';

const call = (channelId: 'c1', streamId: null);
const stream = (channelId: 'c1', streamId: 's1');

void main() {
  late FakeNull9Api api;
  late Predictions all;
  final ended = {
    'ended': {'why': 'called_off', 'returned': true},
  };

  setUp(() {
    api = FakeNull9Api();
    all = Predictions(api);
  });
  tearDown(() => all.dispose());

  /// Inside of `testWidgets`, where time stands still.
  Future<void> join(WidgetTester tester, {Prediction? running}) async {
    api.predictionsIn['c1'] = [?running];
    all.follow({call: true});
    await tester.pump();
  }

  testWidgets('loads what runs once the server knows this device', (
    tester,
  ) async {
    api.predictionsIn['c1'] = [read(predictionJson())];
    all.follow({call: false});
    await tester.pump();
    expect(api.log, isEmpty);
    all.follow({call: true});
    all.follow({call: true});
    await tester.pump();
    expect(api.log, ['predictions c1']);
    expect(all.inCall('c1')!.id, 'p1');
    expect(all.inCall('c2'), isNull);
    expect(all.onStream('s1'), isNull);
    all.follow({});
    expect(all.inCall('c1'), isNull);
  });

  testWidgets('one for the call and a stream stays while either does', (
    tester,
  ) async {
    await join(tester, running: read(predictionJson({'stream_id': 's1'})));
    all.follow({call: true, stream: true});
    await tester.pump();
    all.follow({stream: true});
    expect(all.onStream('s1')!.id, 'p1');
    all.follow({});
    expect(all.onStream('s1'), isNull);
  });

  testWidgets('news win over an older answer', (tester) async {
    api.holdPredictions = Completer();
    await join(tester, running: read(predictionJson()));
    all.onNews('c1', read(predictionJson(ended)));
    api.predictionsIn['c1'] = [];
    api.holdPredictions!.complete();
    await tester.pump();
    expect(api.log, ['predictions c1', 'predictions c1']);
    expect(all.inCall('c1')!.result, isNotNull);
  });

  testWidgets('one that ended stays until the next one, or until put away', (
    tester,
  ) async {
    await join(tester);
    final over = read(predictionJson(ended));
    all.onNews('c1', over);
    all.reload();
    await tester.pump();
    expect(all.inCall('c1'), over);
    all.onNews('c1', read(predictionJson({'id': 'p2'})));
    expect(all.inCall('c1')!.id, 'p2');
    // What still goes on can't be put away.
    all.putAway(all.inCall('c1')!);
    expect(all.inCall('c1')!.id, 'p2');
    all.onNews('c1', read(predictionJson({'id': 'p2', ...ended})));
    all.putAway(all.inCall('c1')!);
    expect(all.inCall('c1'), isNull);
  });

  testWidgets('asks again a little after a lost connection', (tester) async {
    await join(tester);
    api.log.clear();
    all.reconnected();
    await tester.pump();
    expect(api.log, hasLength(1));
    // Only now the server knows that this device is in the call.
    api.predictionsIn['c1'] = [read(predictionJson())];
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(all.inCall('c1'), isNotNull);
  });

  testWidgets('a result is sent only after the time to undo it', (
    tester,
  ) async {
    final closed = read(closedJson());
    await join(tester, running: closed);
    api.log.clear();
    all.settle(closed, 1);
    expect(all.waiting(closed)!.answer, 1);
    await tester.pump(const Duration(seconds: 9));
    all.undo(closed);
    expect(all.waiting(closed), isNull);
    await tester.pump(const Duration(seconds: 20));
    expect(api.log, isEmpty);

    all.settle(closed, 2);
    // Also if the person leaves the call meanwhile.
    all.follow({});
    await tester.pump(const Duration(seconds: 10));
    expect(api.log, ['settle c1 p1 2']);
    expect(all.waiting(closed), isNull);
  });

  testWidgets('calling it off takes the result back', (tester) async {
    final closed = read(closedJson());
    await join(tester, running: closed);
    api.log.clear();
    all.settle(closed, 1);
    expect(await all.callOff(closed), isNull);
    await tester.pump(const Duration(seconds: 20));
    expect(api.log, ['call off c1 p1']);
  });

  testWidgets('says what went wrong', (tester) async {
    final closed = read(closedJson());
    await join(tester, running: closed);
    api.failure = ApiException.offline;
    final problem = ApiException.offline.message;
    expect(await all.guess(closed, answer: 0, points: 5), problem);
    expect(await all.close(closed), problem);
    all.settle(closed, 1);
    await tester.pump(const Duration(seconds: 10));
    expect(all.problemWith(closed), problem);
    api.failure = null;
    all.settle(closed, 1);
    expect(all.problemWith(closed), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
