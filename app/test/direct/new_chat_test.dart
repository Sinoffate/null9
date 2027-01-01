import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/profiles/person_picture.dart';
import 'package:null9/profiles/profile_window.dart';

import 'direct_app.dart';

void main() {
  testDesktop('one person makes a conversation of two', (tester) async {
    final it = await openDirect(tester);
    await tapOn(tester, find.byTooltip('New conversation'));
    expect(find.text('@ann'), findsNothing);
    expect(find.text('@tess'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Find someone'),
      'ma',
    );
    await tester.pumpAndSettle();
    expect(find.text('@tess'), findsNothing);
    await tapOn(tester, find.text('@mako'));
    expect(find.text('Name of the group, if you like'), findsNothing);
    await tapOn(tester, find.text('Write to Mako'));
    expect(composer('Mako'), findsOneWidget);
    // Nobody hears of it before the first message.
    expect(it.direct!.log.where((one) => !one.startsWith('open')), isEmpty);
    expect(inList('Mako'), findsOneWidget);
  });

  testDesktop('there is only one with each person', (tester) async {
    late FakeChat old;
    final it = await openDirect(
      tester,
      chats: (direct) => [
        old = FakeChat(others: [mako], direct: direct),
      ],
    );
    await tapOn(tester, find.byTooltip('New conversation'));
    await tapOn(tester, find.text('@mako'));
    await tapOn(tester, find.text('Write to Mako'));
    expect(it.direct!.log, ['open ${old.key}']);
  });

  testDesktop('more make a group', (tester) async {
    final it = await openDirect(tester);
    await tapOn(tester, find.byTooltip('New conversation'));
    await tapOn(tester, find.text('@mako'));
    await tapOn(tester, find.text('@tess'));
    await tester.enterText(
      field('Name of the group, if you like'),
      'Raid leads',
    );
    await tapOn(tester, find.text('Start a group of 3'));
    expect(composer('Raid leads'), findsOneWidget);
    expect(it.direct!.started.single.others, [mako, tess]);
  });

  testDesktop('a group name ends where the others could not read it', (
    tester,
  ) async {
    final it = await openDirect(tester);
    await tapOn(tester, find.byTooltip('New conversation'));
    await tapOn(tester, find.text('@mako'));
    await tapOn(tester, find.text('@tess'));
    final name = field('Name of the group, if you like');
    await tester.enterText(name, 'n' * 101);
    // One flag to a person, and two characters to the library.
    await tester.enterText(name, '${'n' * 99}🇳🇱');
    await tapOn(tester, find.text('Start a group of 3'));
    expect(it.direct!.started.single.name, 'n' * 100);
  });

  testDesktop('someone who was chosen can be taken back', (tester) async {
    await openDirect(tester);
    await tapOn(tester, find.byTooltip('New conversation'));
    expect(isEnabled(tester, 'Write'), isFalse);
    await tapOn(tester, find.text('@mako'));
    await tapOn(tester, find.text('@tess'));
    await tapOn(tester, find.byTooltip('Leave out Mako'));
    expect(find.text('Write to Tess'), findsOneWidget);
  });

  testDesktop('a profile leads to the conversation', (tester) async {
    await openDirect(tester);
    await tapOn(
      tester,
      find
          .byWidgetPredicate(
            (widget) => widget is PersonPicture && widget.id == 'tess',
          )
          .first,
    );
    expect(find.byType(ProfileWindow), findsOneWidget);
    await tapOn(tester, find.text('Message'));
    expect(find.byType(ProfileWindow), findsNothing);
    expect(composer('Tess'), findsOneWidget);
  });

  testDesktop('nobody writes to themselves', (tester) async {
    await openDirect(tester);
    await tapOn(
      tester,
      find
          .byWidgetPredicate(
            (widget) => widget is PersonPicture && widget.id == 'ann',
          )
          .last,
    );
    expect(find.byType(ProfileWindow), findsOneWidget);
    expect(find.text('Message'), findsNothing);
  });

  testDesktop('the menu of a person leads there too', (tester) async {
    final it = OpenApp()..direct = FakeDirect();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    await it.openSettings(tester, 'People');
    await tapOn(tester, find.byTooltip('Options for Tess'));
    expect(find.text('Block'), findsOneWidget);
    await tapOn(tester, find.text('Message'));
    expect(composer('Tess'), findsOneWidget);
  });

  testDesktop('with the switch off, a profile has no such button', (
    tester,
  ) async {
    final it = OpenApp()..direct = FakeDirect();
    await it.open(tester);
    await tapOn(
      tester,
      find
          .byWidgetPredicate(
            (widget) => widget is PersonPicture && widget.id == 'tess',
          )
          .first,
    );
    expect(find.text('Message'), findsNothing);
    expect(find.text('Block'), findsNothing);
  });
}
