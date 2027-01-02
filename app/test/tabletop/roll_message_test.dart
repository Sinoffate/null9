import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/tabletop/roll_card.dart';

import '../permissions/open_app.dart';
import 'table_parts.dart';

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.nextRoll = rollOf('2d6+3', [5, 6], total: 14, whatFor: 'climbing');
  });

  final box = find.byType(TextField);
  String written(WidgetTester tester) =>
      tester.widget<TextField>(box).controller!.text;
  Future<void> write(WidgetTester tester, String text) async {
    await tester.enterText(box, text);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  }

  testDesktop('/roll sends what fell as a message', (tester) async {
    await it.open(tester);
    await write(tester, '/roll 2d6+3 climbing');
    expect(it.api.log, contains('send roll 2d6+3 climbing'));
    expect(written(tester), '');
    expect(find.text('Rolled 2d6+3 for climbing'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
    expect(find.byType(DieFace), findsNWidgets(2));
  });

  testDesktop('a mistake stands above the box, and the text stays', (
    tester,
  ) async {
    await it.open(tester);
    it.api.failure = const ApiException(
      ApiProblem.refused,
      'Write dice like 2d6+3 or 1d20.',
    );
    await write(tester, '/roll banana');
    expect(find.text('Write dice like 2d6+3 or 1d20.'), findsOneWidget);
    expect(written(tester), '/roll banana');
    await tester.enterText(box, '/roll 2d6');
    await tester.pumpAndSettle();
    expect(find.text('Write dice like 2d6+3 or 1d20.'), findsNothing);
  });

  testDesktop('the same roll sent again falls only once', (tester) async {
    await it.open(tester);
    it.api.failure = ApiException.offline;
    await write(tester, '/roll 2d6');
    it.api.failure = null;
    await write(tester, '/roll 2d6');
    await write(tester, '/roll 2d6');
    final nonces = it.api.rollNonces;
    expect(nonces, hasLength(3));
    expect(nonces[0], nonces[1]);
    expect(nonces[1], isNot(nonces[2]));
  });

  testDesktop('a roll can be deleted but not changed', (tester) async {
    await it.open(tester);
    await write(tester, '/roll 2d6+3');
    final tile = tester.widget<MessageTile>(find.byType(MessageTile));
    expect(tile.onEdit, isNull);
    expect(tile.onDelete, isNotNull);
  });

  testDesktop('is an ordinary message without the switch', (tester) async {
    it.settings.triesLater = false;
    await it.open(tester);
    await write(tester, '/roll 2d6');
    expect(it.api.log, contains('send /roll 2d6'));
  });

  testDesktop('without the switch, a roll is a line of text', (tester) async {
    await it.open(tester);
    await write(tester, '/roll 2d6+3');
    expect(find.byType(RollCard), findsOneWidget);
    it.settings.triesLater = false;
    await tester.pumpAndSettle();
    expect(find.byType(RollCard), findsNothing);
    expect(find.text('Rolled 2d6+3 climbing: 14'), findsOneWidget);
  });
}
