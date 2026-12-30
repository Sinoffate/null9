import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/reactions/emoji.dart';
import 'package:null9/reactions/reaction_row.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

Reaction _reaction(int count, List<String> names, {bool mine = false}) =>
    Reaction(
      emoji: '👍',
      count: count,
      mine: mine,
      people: [for (final name in names) (id: name.toLowerCase(), name: name)],
    );

void main() {
  test('says who reacted', () {
    String who(Reaction reaction) => whoReacted(reaction, 'ann');
    expect(who(_reaction(1, ['Ben'])), 'Ben');
    expect(who(_reaction(2, ['Ben', 'Ann'], mine: true)), 'You and Ben');
    expect(who(_reaction(3, ['Ben', 'Cy', 'Di'])), 'Ben, Cy and Di');
    // The server names only the first few, and this person may not be one.
    final ten = [for (var n = 0; n < 10; n++) 'P$n'];
    expect(who(_reaction(10, ten)), endsWith('P8 and P9'));
    expect(who(_reaction(11, ten)), endsWith('P8 and 2 others'));
    expect(
      who(_reaction(11, ten, mine: true)),
      allOf(startsWith('You, P0'), endsWith('P9')),
    );
  });

  test('finds emoji by words, or takes the one that was typed', () {
    expect(findEmoji('').first, '👍');
    expect(findEmoji(' Rocket '), ['🚀']);
    expect(findEmoji('light idea'), ['💡']);
    expect(findEmoji('🦥'), ['🦥']);
    expect(findEmoji('👍🏽'), ['👍🏽']);
    expect(findEmoji('größe'), isEmpty);
    expect(emojiName('🚀'), 'rocket');
  });

  Future<List<(String, bool)>> show(
    WidgetTester tester, {
    required bool mayReact,
    required Reaction reaction,
    VoidCallback? onShowPeople,
  }) async {
    final changes = <(String, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: ReactionRow(
            reactions: [reaction],
            ownId: 'ann',
            mayReact: mayReact,
            onReact: (emoji, {required reacted, customId}) =>
                changes.add((emoji, reacted)),
            onAdd: () {},
            onShowPeople: onShowPeople ?? () {},
          ),
        ),
      ),
    );
    return changes;
  }

  testWidgets(
    'tells a screen reader what, how many, who and whether it is on',
    (tester) async {
      await show(
        tester,
        mayReact: true,
        reaction: _reaction(2, ['Ann', 'Ben'], mine: true),
      );
      expect(
        tester.getSemantics(find.text('👍 2')),
        isSemantics(
          label: '👍 2, from You and Ben',
          isButton: true,
          isToggled: true,
          hasTapAction: true,
        ),
      );
    },
  );

  testWidgets('without permission, only your own can be taken back', (
    tester,
  ) async {
    var changes = await show(
      tester,
      mayReact: false,
      reaction: _reaction(1, ['Ben']),
    );
    await tester.tap(find.text('👍 1'));
    expect(changes, isEmpty);
    expect(find.bySemanticsLabel('Add a reaction'), findsNothing);

    changes = await show(
      tester,
      mayReact: false,
      reaction: _reaction(1, ['Ann'], mine: true),
    );
    await tester.tap(find.text('👍 1'));
    expect(changes, [('👍', false)]);
  });

  testWidgets('holding a reaction down shows everyone', (tester) async {
    var isShown = false;
    await show(
      tester,
      mayReact: false,
      reaction: _reaction(1, ['Ben']),
      onShowPeople: () => isShown = true,
    );
    await tester.longPress(find.text('👍 1'));
    expect(isShown, isTrue);
  });
}
