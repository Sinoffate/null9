import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/finding/find_box.dart';
import 'package:null9/finding/mark.dart';
import 'package:null9/screens/page_header.dart';
import 'package:null9/theme/reading.dart';

import '../permissions/open_app.dart';
import 'whole_app.dart';

/// Presses everything that the search can find, and checks that it leads to the right page,
/// with the setting in sight and a frame around it.
Future<void> _pressAll(WidgetTester tester) async {
  final list = tester.widget<FindList>(find.byType(FindList));
  final wrong = <String>[];
  final names = <String>{};
  for (final one in list.all()) {
    // Another test presses what is in the help.
    if (one.open == null || one.isAnswer) continue;
    final what = '${one.place}: ${one.name}';
    if (!names.add('$what ${one.isPage}')) wrong.add('$what is there twice');
    one.open!();
    await tester.pumpAndSettle();
    final header = tester.widget<PageHeader>(find.byType(PageHeader));
    if (header.title != one.place) wrong.add('$what opens ${header.title}');
    final page = tester.state<MarkedPageState>(find.byType(MarkedPage));
    // Some pages load a part of what they show.
    for (var i = 0; i < 4 && !one.isPage && page.frame == null; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
    }
    final frame = page.frame;
    if (one.isPage) {
      if (frame != null) wrong.add('$what has a frame');
      continue;
    }
    final room = Offset.zero & tester.getSize(find.byType(MarkedPage));
    if (frame == null) {
      wrong.add('$what is not on the page');
    } else if (!room.contains(frame.topLeft)) {
      wrong.add('$what is out of sight, $frame in $room');
    }
  }
  expect(names, isNotEmpty);
  expect(wrong, isEmpty);
}

void main() {
  const both = TargetPlatformVariant({
    TargetPlatform.linux,
    TargetPlatform.android,
  });
  setUpAll(Reading.loadFont);

  testWidgets('each result of Null9 leads to its setting', (tester) async {
    await openWholeApp(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await _pressAll(tester);
  }, variant: both);

  testWidgets('each result of a server leads to its setting', (tester) async {
    await openWholeApp(tester);
    await tapOn(tester, find.text('Server settings'));
    await _pressAll(tester);
  }, variant: both);
}
