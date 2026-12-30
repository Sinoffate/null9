import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct/direct_messages.dart';

import 'direct_app.dart';

void main() {
  testDesktop('nothing shows while the switch is off', (tester) async {
    final it = OpenApp()..direct = FakeDirect();
    it.settings.isTestVersion = true;
    it.direct!.add(FakeChat(others: [tess], direct: it.direct!, unread: 2));
    await it.open(tester);
    expect(find.text('Direct messages'), findsNothing);
    expect(find.text('Threads'), findsOneWidget);
    expect(it.session.direct, isNull);

    it.settings.triesNext = true;
    await tester.pumpAndSettle();
    expect(find.text('Direct messages'), findsOneWidget);
    expect(inList('Tess'), findsOneWidget);
  });

  testDesktop('nothing shows in an app without private messages', (
    tester,
  ) async {
    final it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    await it.open(tester);
    expect(find.text('Direct messages'), findsNothing);
  });

  testDesktop('a server without them shows nothing', (tester) async {
    await openDirect(
      tester,
      before: (it) => it.direct!.access = DirectAccess.notOnServer,
    );
    expect(find.text('Direct messages'), findsNothing);
  });

  testDesktop(
    'the unread ones and the three used last stand above the channels',
    (tester) async {
      const more = [
        DirectPerson(id: 'a', name: 'Orrin', username: 'orrin'),
        DirectPerson(id: 'b', name: 'Priya', username: 'priya'),
      ];
      final it = await openDirect(
        tester,
        chats: (direct) => [
          for (final person in [mako, tess, vee, ...more])
            FakeChat(
              others: [person],
              direct: direct,
              unread: person == more.last ? 2 : 0,
            ),
        ],
      );
      for (final name in ['Mako', 'Tess', 'Vee', 'Priya']) {
        expect(inList(name), findsOneWidget, reason: name);
      }
      expect(inList('Orrin'), findsNothing);
      expect(inList('2'), findsOneWidget);

      await tapOn(tester, find.text('All conversations'));
      expect(find.text('Orrin'), findsOneWidget);
      expect(find.text('Mako'), findsNWidgets(2));
      await tester.enterText(field('Find a conversation'), 'orr');
      await tester.pumpAndSettle();
      expect(find.text('Orrin'), findsOneWidget);
      expect(find.text('Mako'), findsOneWidget, reason: 'only in the list');

      await tapOn(tester, find.text('Orrin'));
      expect(composer('Orrin'), findsOneWidget);
      // The one on screen stands in the list too.
      expect(inList('Orrin'), findsOneWidget);
      expect(it.direct!.log, contains('open ${it.direct!.chats[3].key}'));
    },
  );

  testDesktop('folded, the heading has the number of unread messages', (
    tester,
  ) async {
    final it = await openDirect(
      tester,
      chats: (direct) => [
        FakeChat(others: [tess], direct: direct, unread: 2),
        FakeChat(others: [mako], direct: direct, unread: 3),
      ],
    );
    await tapOn(tester, find.text('Direct messages'));
    expect(inList('Tess'), findsNothing);
    expect(inList('5'), findsOneWidget);
    it.direct!.chats.first.change(() => it.direct!.chats.first.unread = 0);
    await tester.pumpAndSettle();
    expect(inList('3'), findsOneWidget);
    await tapOn(tester, find.text('Direct messages'));
    expect(inList('Tess'), findsOneWidget);
  });

  testDesktop('a group without a name is called after its people', (
    tester,
  ) async {
    await openDirect(
      tester,
      chats: (direct) => [
        FakeChat(others: [mako, tess], direct: direct, isGroup: true),
        FakeChat(
          others: [mako, vee],
          direct: direct,
          isGroup: true,
          name: 'Raid leads',
        ),
      ],
    );
    expect(inList('Mako and Tess'), findsOneWidget);
    expect(inList('Raid leads'), findsOneWidget);
  });

  testDesktop('requests stand apart, without a name in the list', (
    tester,
  ) async {
    await openDirect(
      tester,
      chats: (direct) => [
        FakeChat(others: [vee], direct: direct, state: DirectState.request),
        FakeChat(others: [tess], direct: direct),
      ],
    );
    expect(inList('Vee'), findsNothing);
    expect(inList('Requests'), findsOneWidget);
    expect(inList('1'), findsOneWidget);
    await tapOn(tester, find.text('Requests'));
    await tapOn(tester, find.text('Vee'));
    expect(find.text('Vee wants to write to you'), findsOneWidget);
  });

  testDesktop('a channel takes the place of a conversation', (tester) async {
    await openDirect(
      tester,
      chats: (direct) => [
        FakeChat(others: [tess], direct: direct),
      ],
    );
    await tapOn(tester, inList('Tess'));
    expect(composer('Tess'), findsOneWidget);
    expect(composer('netcode'), findsNothing);
    await tapOn(tester, find.text('netcode').first);
    expect(composer('Tess'), findsNothing);
    expect(composer('netcode'), findsOneWidget);
  });

  testWidgets('on a phone, back leads from a conversation to the list', (
    tester,
  ) async {
    await openDirect(
      tester,
      size: phone,
      chats: (direct) => [
        FakeChat(others: [tess], direct: direct),
      ],
    );
    await tapOn(tester, inList('Tess'));
    expect(composer('Tess'), findsOneWidget);
    expect(inList('Tess'), findsNothing);
    await tapOn(tester, find.byTooltip('Back'));
    expect(inList('Tess'), findsOneWidget);

    await tapOn(tester, find.text('All conversations'));
    await tapOn(tester, find.text('Tess'));
    expect(composer('Tess'), findsOneWidget);
    // The button of the phone does the same.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('All conversations'), findsOneWidget);
    expect(composer('Tess'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(inList('Tess'), findsOneWidget);
  });

  testDesktop('without a safe place for keys, it says what to install', (
    tester,
  ) async {
    await openDirect(
      tester,
      before: (it) => it.direct!.access = DirectAccess.noKeyStore,
    );
    await tapOn(tester, find.text('What is missing'));
    expect(find.text('Private messages need a key store'), findsOneWidget);
    expect(find.byTooltip('New conversation'), findsNothing);
  });

  testDesktop('a screen reader hears how much is unread', (tester) async {
    final semantics = tester.ensureSemantics();
    await openDirect(
      tester,
      chats: (direct) => [
        FakeChat(others: [tess], direct: direct, unread: 2),
      ],
    );
    expect(find.bySemanticsLabel('Tess, 2 unread'), findsOneWidget);
    await tapOn(tester, find.text('Direct messages'));
    expect(find.bySemanticsLabel('Direct messages, 2 unread'), findsOneWidget);
    semantics.dispose();
  });
}
