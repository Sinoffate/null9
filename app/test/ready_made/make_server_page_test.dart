import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';

import '../permissions/open_app.dart';

Account _admin({bool knowsReadyMade = true}) => Account(
  id: 'ann',
  username: 'ann',
  displayName: 'Ann',
  isAdmin: true,
  knowsReadyMade: knowsReadyMade,
);

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp()..api.account = _admin();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  final entry = button('Make a server');

  Future<void> openAdder(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.byTooltip('Add a server'));
  }

  Future<void> choose(
    WidgetTester tester,
    String kind, {
    Size size = desktop,
  }) async {
    await openAdder(tester, size: size);
    await tapOn(tester, entry);
    await tester.enterText(field('Name of the server'), 'Night shift');
    await tapOn(tester, find.text(kind));
    await tapOn(tester, button('Next'));
  }

  Finder box(String name) => find.ancestor(
    of: find.text(name),
    matching: find.byType(CheckboxListTile),
  );
  List<Object?> sentNames(String list) => [
    for (final one in it.api.movedIn![list] as List)
      list == 'rows' ? one['channel']['name'] : one['name'],
  ];

  group('The way there', () {
    final oldWay = button('Make server');

    testDesktop('is the old one without the switch', (tester) async {
      it.settings.triesLater = false;
      await openAdder(tester);
      expect(entry, findsNothing);
      expect(oldWay, findsOneWidget);
    });

    testDesktop('is the old one if the server is too old', (tester) async {
      it.api.account = _admin(knowsReadyMade: false);
      await openAdder(tester);
      expect(entry, findsNothing);
      expect(oldWay, findsOneWidget);
    });

    testDesktop('is not there for who may not make servers', (tester) async {
      it.api.account = const Account(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
      );
      await openAdder(tester);
      expect(entry, findsNothing);
      expect(oldWay, findsNothing);
    });
  });

  testDesktop('"Next" says what is missing', (tester) async {
    await openAdder(tester);
    await tapOn(tester, entry);
    expect(find.text('Add a server'), findsNothing);
    await tapOn(tester, button('Next'));
    expect(find.text('Give the server a name.'), findsOneWidget);
    await tester.enterText(field('Name of the server'), 'Night shift');
    await tapOn(tester, button('Next'));
    expect(find.text('Choose what it is for.'), findsOneWidget);
    await tapOn(tester, find.text('A family'));
    await tapOn(tester, button('Next'));
    expect(find.text('Living room'), findsOneWidget);
    expect(it.api.log, isNot(contains('create server Night shift')));
  });

  testDesktop('makes what is ticked, with the new names', (tester) async {
    await choose(tester, 'A project');
    expect(find.text('Only Lead and Member'), findsNWidgets(4));
    expect(
      find.text('Reads and writes in welcome, chat and questions.'),
      findsOneWidget,
    );
    expect(find.textContaining('but you, the owner'), findsOneWidget);
    await tapOn(tester, box('Quiet work'));
    await tapOn(tester, find.byTooltip('Rename questions'));
    await tester.enterText(field('Name of the channel'), 'help');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      find.text('Reads and writes in welcome, chat and help.'),
      findsOneWidget,
    );

    await tapOn(tester, button('Make 6 channels and 3 roles'));
    expect(it.api.log, contains('create server Night shift'));
    expect(it.api.movedIn!['from'], 'ready_made');
    expect(sentNames('rows'), [
      'welcome', 'chat', 'help', 'decisions', 'finished work', 'Meetings', //
    ]);
    expect(sentNames('roles'), ['Lead', 'Member', 'Visitor']);
    expect(find.text('Night shift is ready'), findsOneWidget);
    // New people become members unless someone picks another role.
    await tapOn(tester, button('Make invite'));
    expect(it.api.log, contains(endsWith('as made-1')));
    await tapOn(tester, button('Done'));
    expect(find.text('Night shift is ready'), findsNothing);
  });

  testDesktop('the empty one is made as today', (tester) async {
    await choose(tester, 'Empty');
    await tapOn(tester, button('Make 2 channels'));
    expect(it.api.log, contains('create server Night shift'));
    expect(it.api.movedIn, isNull);
  });

  testDesktop('F2 renames, and Escape takes it back', (tester) async {
    await choose(tester, 'A family');
    Focus.of(
      tester.element(
        find.descendant(of: box('chat'), matching: find.text('chat')),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pumpAndSettle();
    await tester.enterText(field('Name of the channel'), 'photos');
    await tester.pumpAndSettle();
    expect(find.text('There is a channel "photos" already.'), findsNWidgets(2));
    expect(isEnabled(tester, 'Make 4 channels and 2 roles'), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(box('chat'), findsOneWidget);
    expect(isEnabled(tester, 'Make 4 channels and 2 roles'), isTrue);
  });

  testDesktop('"Back" keeps what was chosen', (tester) async {
    await choose(tester, 'A family');
    await tapOn(tester, box('shopping'));
    await tapOn(tester, button('Back'));
    await tapOn(tester, find.text('Gaming'));
    await tapOn(tester, button('Next'));
    await tapOn(tester, button('Back'));
    await tapOn(tester, find.text('A family'));
    await tapOn(tester, button('Next'));
    expect(button('Make 3 channels and 2 roles'), findsOneWidget);
  });

  testDesktop('says that an empty list still gives two channels', (
    tester,
  ) async {
    await choose(tester, 'A family');
    for (final name in ['chat', 'photos', 'shopping', 'Living room']) {
      await tapOn(tester, box(name));
    }
    expect(
      find.text(
        'Without any channel, you start with one for text and one for voice.',
      ),
      findsOneWidget,
    );
  });

  testDesktop('a refusal keeps every choice', (tester) async {
    await choose(tester, 'A family');
    await tapOn(tester, box('shopping'));
    it.api.failure = const ApiException(
      ApiProblem.conflict,
      'That does not fit.',
    );
    await tapOn(tester, button('Make 3 channels and 2 roles'));
    expect(find.textContaining('Nothing was made.'), findsOneWidget);
    it.api.failure = null;
    await tapOn(tester, button('Make 3 channels and 2 roles'));
    expect(sentNames('rows'), ['chat', 'photos', 'Living room']);
  });

  testDesktop('without an answer, it looks before it tries again', (
    tester,
  ) async {
    await choose(tester, 'A family');
    it.api.failure = ApiException.offline;
    await tapOn(tester, button('Make 4 channels and 2 roles'));
    it.api.failure = null;
    expect(
      find.textContaining('Everything was made, or nothing'),
      findsOneWidget,
    );
    expect(button('Try again'), findsOneWidget);
    await tapOn(tester, button('Look at the servers'));
    expect(button('Look at the servers'), findsNothing);
  });

  testDesktop('on a phone, the roles have a page of their own', (tester) async {
    await choose(tester, 'A project', size: phone);
    expect(find.text('Lead'), findsNothing);
    await tapOn(tester, find.text('Roles, 3'));
    await tapOn(tester, box('Visitor'));
    // The back gesture goes to the channels first, then to the questions.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Roles, 2'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('What is it for?'), findsOneWidget);
    await tapOn(tester, button('Next'));
    await tapOn(tester, button('Make it'));
    expect(sentNames('roles'), ['Lead', 'Member']);
  });
}
