import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/memories/memories.dart';

import '../permissions/open_app.dart';

void main() {
  MemoryTab tab(String name) => MemoryTab(
    name: name,
    icon: Icons.star_outline,
    build: (_, _, {required hasBar}) => Text('All $name'),
  );
  final photos = tab('Photos'), quotes = tab('Quotes');

  testDesktop('shows one tab at a time', (tester) async {
    final it = OpenApp();
    await it.open(tester);
    MemoryTab? selected;
    Widget page(List<MemoryTab> tabs) => MaterialApp(
      theme: Theme.of(tester.element(find.byType(Scaffold).first)),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => MemoriesView(
            session: it.session,
            tabs: tabs,
            selected: selected,
            onSelected: (tab) => setState(() => selected = tab),
            links: (
              showMessage: (_) {},
              openPicture: (_, {required isYearAgo}) {},
              changeGames: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(page([photos, quotes]));
    expect(find.text('All Photos'), findsOneWidget);
    await tapOn(tester, find.text('Quotes'));
    expect(find.text('All Photos'), findsNothing);
    expect(find.text('All Quotes'), findsOneWidget);

    // The server lost it.
    await tester.pumpWidget(page([photos]));
    await tester.pumpAndSettle();
    expect(find.text('All Photos'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
  });
}
