import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/share_allowance.dart';

void main() {
  late ShareAllowance allowance;
  setUp(() => allowance = ShareAllowance());

  void look(int delay, {double loss = 0, int times = 1}) {
    for (var i = 0; i < times; i++) {
      allowance.look(
        delay: Duration(milliseconds: delay),
        loss: loss,
        wanted: 8000,
      );
    }
  }

  test('starts low and soon allows everything while the voice is fine', () {
    expect(allowance.apply(8000), ShareAllowance.first);
    look(20);
    look(60, loss: 0.03, times: 4);
    expect(allowance.apply(8000), 8000);
  });

  test('allows less when the voice takes longer or gets lost', () {
    look(20, times: 10);
    look(150);
    final less = allowance.apply(8000);
    expect(less, lessThan(6000));
    look(20, loss: 0.2);
    expect(allowance.apply(8000), lessThan(less));
  });

  test('never goes below what still shows something', () {
    look(20);
    look(500, times: 4);
    look(500, loss: 0.5, times: 4);
    expect(allowance.apply(8000), ShareAllowance.least);
    expect(allowance.apply(100), 100);
  });

  test('allows more again, but slowly', () {
    look(20);
    look(200, times: 2);
    final less = allowance.apply(8000);
    look(20, times: 4);
    expect(allowance.apply(8000), less);
    look(20);
    expect(allowance.apply(8000), greaterThan(less));
    look(20, times: 120);
    expect(allowance.apply(8000), 8000);
  });

  test('is ready when a share starts, however the voice was before', () {
    allowance.rest(delay: const Duration(milliseconds: 20), loss: 0);
    allowance.rest(delay: const Duration(milliseconds: 400), loss: 0.2);
    look(400, loss: 0.2, times: 5);
    expect(allowance.apply(8000), 8000);
    look(600);
    expect(allowance.apply(8000), lessThan(8000));
    allowance.rest(delay: const Duration(milliseconds: 20), loss: 0);
    expect(allowance.apply(8000), ShareAllowance.first);
  });

  test('gets used to a connection that is always like this', () {
    look(20);
    look(300, loss: 0.1, times: 20);
    // With almost nothing sent, it can't be the share.
    look(300, loss: 0.1, times: 140);
    expect(allowance.apply(8000), 8000);
    look(500);
    expect(allowance.apply(8000), lessThan(8000));
  });
}
