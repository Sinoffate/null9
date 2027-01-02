import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/timer/end_text.dart';

void main() {
  testWidgets('says the day only when it is another one', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    final now = DateTime(2027, 1, 2, 23, 50);
    String text(DateTime end, [DateTime? at]) =>
        'It ends ${endText(context, end, now: at ?? now)}.';

    expect(text(DateTime(2027, 1, 2, 23, 55)), 'It ends at 11:55 PM.');
    expect(text(DateTime(2027, 1, 3, 0, 15)), 'It ends tomorrow at 12:15 AM.');
    expect(
      text(DateTime(2027, 1, 4, 0, 15)),
      'It ends on Mon, Jan 4 at 12:15 AM.',
    );
    expect(
      text(DateTime(2027, 1, 2, 23, 59), DateTime(2027, 1, 3)),
      'It ends yesterday at 11:59 PM.',
    );
    // Over the end of a month.
    expect(
      text(DateTime(2027, 2, 1, 1), DateTime(2027, 1, 31, 22)),
      'It ends tomorrow at 1:00 AM.',
    );
  });
}
