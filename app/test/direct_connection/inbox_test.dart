import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct_connection/inbox.dart';

void main() {
  final half = Uint8List(Inbox.most ~/ 2 - 1024);

  test('takes no more than the limit while nobody reads', () {
    final inbox = Inbox();
    expect(inbox.add(half), isTrue);
    expect(inbox.add(half), isTrue);
    expect(inbox.add(half), isFalse);
  });

  test('takes no endless number of empty pieces', () async {
    final inbox = Inbox();
    final empty = Uint8List(0);
    var taken = 0;
    while (inbox.add(empty) && taken < 100000) {
      taken++;
    }
    expect(taken, inInclusiveRange(1000, 40000));
    final reader = inbox.pieces.listen((_) {});
    await pumpEventQueue(times: taken + 10);
    expect(inbox.add(half), isTrue);
    await reader.cancel();
  });

  test(
    'has room again for what was read, but not while reading is paused',
    () async {
      final inbox = Inbox();
      var read = 0;
      final reader = inbox.pieces.listen((piece) => read += piece.length);
      for (var i = 0; i < 10; i++) {
        expect(inbox.add(half), isTrue);
        await pumpEventQueue();
      }
      expect(read, 10 * half.length);
      reader.pause();
      expect(inbox.add(half), isTrue);
      expect(inbox.add(half), isTrue);
      await pumpEventQueue();
      expect(inbox.add(half), isFalse);
    },
  );
}
