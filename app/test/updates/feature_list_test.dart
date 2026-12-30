import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/message_body/message_body.dart' show OpenLink;
import 'package:null9/updates/feature_list.dart';
import 'package:null9/updates/updates_view.dart';

void main() {
  Future<void> open(WidgetTester tester, OpenLink openLink) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: UpdatesView(openLink: openLink)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester) async {
    final button = find.text('Open the feature list');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('opens the feature list only after the press', (tester) async {
    final opened = <Uri>[];
    await open(tester, (address) async {
      opened.add(address);
      return true;
    });
    expect(opened, isEmpty);

    await press(tester);
    expect(opened, [Uri.parse(featureListPage)]);
    expect(find.textContaining('did not open'), findsNothing);
  });

  testWidgets('gives the address when no browser opens', (tester) async {
    await open(tester, (_) async => false);
    await press(tester);
    expect(find.textContaining(featureListPage), findsOneWidget);

    await open(tester, (_) => throw PlatformException(code: 'none'));
    await press(tester);
    expect(find.textContaining(featureListPage), findsOneWidget);
  });
}
