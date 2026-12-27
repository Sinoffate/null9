import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/overdue.dart';

void main() {
  Duration at(int seconds) => Duration(seconds: seconds);

  test('says so only after a while', () {
    final overdue = Overdue();
    expect(overdue.update(['ben'], at(0)), isEmpty);
    expect(overdue.isWaiting, isTrue);
    expect(overdue.update(['ben', 'tess'], at(4)), isEmpty);
    expect(overdue.update(['ben', 'tess'], at(5)), {'ben'});
    expect(overdue.update(['ben', 'tess'], at(9)), {'ben', 'tess'});
  });

  test('starts anew once something worked', () {
    final overdue = Overdue();
    overdue.update(['ben'], at(0));
    expect(overdue.update([], at(4)), isEmpty);
    expect(overdue.isWaiting, isFalse);
    expect(overdue.update(['ben'], at(5)), isEmpty);
    expect(overdue.update(['ben'], at(10)), {'ben'});
    overdue.clear();
    expect(overdue.update(['ben'], at(11)), isEmpty);
  });
}
