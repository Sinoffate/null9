import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/bingo/setup_window.dart';
import 'package:null9/saved_lists/saved_lists.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';
import '../pick_ban/shown.dart';
import 'games.dart';

void main() {
  late Settings settings;
  late List<(Map<String, Object?>, bool)> dealt;
  late String? refusal;
  bool? answer;

  setUp(() {
    settings = Settings(FakeSettingsStore());
    dealt = [];
    refusal = null;
    answer = null;
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = wide,
    double textScale = 1,
    BingoFor place = BingoFor.call,
  }) async {
    await show(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => answer = await setUpBingo(
            context,
            settings: settings,
            place: place,
            start: (plan) async {
              dealt.add((plan.toJson(), plan.isForStream));
              return refusal;
            },
          ),
          child: const Text('Open'),
        ),
      ),
      size: size,
      textScale: textScale,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, List<String> lines) async {
    await tester.enterText(find.byType(TextField).last, lines.join('\n'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  final deal = find.widgetWithText(FilledButton, 'Deal the cards');
  bool canDeal(WidgetTester tester) =>
      tester.widget<FilledButton>(deal).onPressed != null;
  final sixteen = [for (var i = 1; i <= 16; i++) 'Thing $i'];

  testWidgets('deals cards of 4 by 4 at first', (tester) async {
    await open(tester);
    expect(canDeal(tester), isFalse);
    await type(tester, sixteen);
    expect(find.text('16 of 100'), findsOneWidget);
    await tap(tester, deal);
    final (plan, isForStream) = dealt.single;
    expect(plan, {'title': '', 'size': 4, 'things': sixteen});
    expect(isForStream, isFalse);
    expect(answer, isTrue);
  });

  testWidgets('waits for enough lines, and says how many', (tester) async {
    await open(tester);
    await type(tester, things);
    expect(find.text('4 by 4 needs 16 lines. There are 12.'), findsOneWidget);
    expect(canDeal(tester), isFalse);
    await tap(tester, find.text('3 by 3'));
    expect(canDeal(tester), isTrue);
    await type(tester, [...things, 'a' * 41]);
    expect(find.textContaining('A line can have 40 letters.'), findsOneWidget);
    expect(canDeal(tester), isFalse);
  });

  testWidgets('says who can read the list', (tester) async {
    await open(tester);
    expect(
      find.textContaining(
        'Everyone who plays, and whoever runs this server, can read the list.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('offers the stream only to someone who streams', (tester) async {
    await open(tester);
    expect(find.text('Also for my stream'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answer, isFalse);

    await open(tester, place: BingoFor.callOrStream);
    await type(tester, sixteen);
    await tap(tester, find.text('Also for my stream'));
    await tap(tester, deal);
    expect(dealt.last.$2, isTrue);
    await open(tester, place: BingoFor.stream);
    expect(find.text('Also for my stream'), findsNothing);
    await tap(tester, deal);
    expect(dealt.last.$2, isTrue);
  });

  testWidgets('a list gets a title once, and is saved with a press then', (
    tester,
  ) async {
    await open(tester);
    await type(tester, sixteen);
    await tap(tester, find.text('Save the list'));
    await tester.enterText(find.byType(TextField).last, 'Bad horror films');
    await tester.pump();
    await tap(tester, find.widgetWithText(FilledButton, 'Save'));
    expect(find.text('Saved'), findsOneWidget);
    await type(tester, [...sixteen, 'One more']);
    await tap(tester, find.text('Save the list'));
    final saved = SavedLists(settings, 'bingo').all.single;
    expect(saved.title, 'Bad horror films');
    expect(saved.lines, hasLength(17));
    await tap(tester, deal);
    expect(dealt.single.$1['title'], 'Bad horror films');

    await open(tester);
    expect(find.text('Bad horror films'), findsOneWidget);
    expect(find.text('17 of 100'), findsOneWidget);
  });

  testWidgets('stays open and says why, when the server refuses', (
    tester,
  ) async {
    refusal = 'Something else is open.';
    await open(tester);
    await type(tester, sixteen);
    await tap(tester, deal);
    expect(find.text(refusal!), findsOneWidget);
    expect(answer, isNull);
    expect(canDeal(tester), isTrue);
  });

  testWidgets('a list is saved even if the window got narrower meanwhile', (
    tester,
  ) async {
    await open(tester);
    await type(tester, sixteen);
    await tap(tester, find.text('New list'));
    await tap(tester, find.text('Save with a title…'));
    tester.view.physicalSize = narrow;
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Ours');
    await tester.pump();
    await tap(tester, find.widgetWithText(FilledButton, 'Save'));
    expect(SavedLists(settings, 'bingo').all.single.title, 'Ours');
    expect(find.text('Ours'), findsOneWidget);
  });

  for (final (name, size, scale) in [
    ('a phone', narrow, 1.0),
    ('a phone with large text', narrow, 2.0),
    ('a small window', const Size(900, 560), 1.3),
  ]) {
    testWidgets('fits on $name', (tester) async {
      await open(
        tester,
        size: size,
        textScale: scale,
        place: BingoFor.callOrStream,
      );
      await type(tester, sixteen);
      await tap(tester, deal);
      expect(dealt, hasLength(1));
    });
  }
}
