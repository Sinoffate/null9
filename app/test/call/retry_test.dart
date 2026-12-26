import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/retry.dart';

void main() {
  test('tries again until it works', () async {
    var tries = 0;
    await retryBriefly(() async {
      if (++tries < 3) throw StateError('not yet');
    });
    expect(tries, 3);
  });

  test('gives up with the last error', () async {
    var tries = 0;
    await expectLater(
      retryBriefly(() async => throw StateError('try ${++tries}')),
      throwsA(isA<StateError>().having((e) => e.message, 'message', 'try 5')),
    );
  });
}
