import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/friends/friends.dart';
import 'package:null9/profiles/profile_window.dart';

import '../direct/direct_app.dart';

const _tess = Friend(id: 'tess', username: 'tess', displayName: 'Tess');
const _mako = Friend(id: 'mako', username: 'mako', displayName: 'Mako');
const _vee = Friend(id: 'vee', username: 'vee', displayName: 'Vee');
const _gone = Friend(id: 'gone', username: 'orrin', displayName: 'Orrin');

Future<OpenApp> _open(
  WidgetTester tester, {
  FriendLists? lists = const FriendLists(),
  Size size = desktop,
}) =>
    openDirect(tester, size: size, before: (it) => it.api.friendLists = lists);

Finder _row(String name) => find.byKey(ValueKey(name));
Finder _in(String id, Finder what) =>
    find.descendant(of: _row(id), matching: what);

void main() {
  testDesktop('nothing shows while the switch is off', (tester) async {
    final it = OpenApp()..api.friendLists = const FriendLists();
    it.settings.isTestVersion = true;
    await it.open(tester);
    expect(find.text('Friends'), findsNothing);
    expect(it.session.friends, isNull);
    expect(it.api.log, isNot(contains('friends')));
  });

  testDesktop('nothing shows on a server without friends', (tester) async {
    await _open(tester, lists: null);
    expect(find.text('Friends'), findsNothing);
  });

  testDesktop('friends work without private messages', (tester) async {
    final it = OpenApp()..api.friendLists = const FriendLists(friends: [_tess]);
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    await it.open(tester);
    await tapOn(tester, find.text('Friends'));
    expect(_row('tess'), findsOneWidget);
    expect(find.byTooltip('Message Tess'), findsNothing);
  });

  testDesktop('who is online comes first, and a message is one press away', (
    tester,
  ) async {
    final it = await _open(
      tester,
      lists: const FriendLists(friends: [_gone, _mako, _tess]),
    );
    it.presence(['ann', 'tess']);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Friends'));
    expect(find.text('Online, 1'), findsOneWidget);
    expect(find.text('Offline, 2'), findsOneWidget);
    double top(String id) => tester.getTopLeft(_row(id)).dy;
    expect(top('tess'), lessThan(top('mako')));
    expect(
      _in('gone', find.text('@orrin, on none of your servers')),
      findsOneWidget,
    );

    await tester.enterText(field('Find a friend'), 'orr');
    await tester.pumpAndSettle();
    expect(_row('gone'), findsOneWidget);
    expect(_row('tess'), findsNothing);
    await tester.enterText(field('Find a friend'), '');
    await tester.pumpAndSettle();

    await tapOn(tester, find.byTooltip('Message Tess'));
    expect(composer('Tess'), findsOneWidget);
  });

  testDesktop('a request shows as a number, and can be accepted or deleted', (
    tester,
  ) async {
    final it = await _open(tester);
    expect(find.text('Friends'), findsOneWidget);
    it.api.friendLists = const FriendLists(received: [_tess, _vee]);
    it.live.push({'type': 'friends_changed'});
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Friends, 2 requests'), findsOneWidget);

    await tapOn(tester, find.text('Friends'));
    // Accepting has to say what it allows.
    expect(find.textContaining('can write to each other'), findsOneWidget);
    expect(_in('tess', find.text('@tess, on nullHybrid')), findsOneWidget);

    it.api.friendLists = const FriendLists(friends: [_tess], received: [_vee]);
    await tapOn(tester, _in('tess', find.text('Accept')));
    expect(it.api.log, contains('add friend tess'));
    expect(find.text('Offline, 1'), findsOneWidget);

    it.api.friendLists = const FriendLists(friends: [_tess]);
    await tapOn(tester, _in('vee', find.text('Delete')));
    expect(it.api.log, contains('remove friend vee'));
    expect(_row('vee'), findsNothing);
  });

  testDesktop('one who was asked can be taken back', (tester) async {
    final it = await _open(tester, lists: const FriendLists(sent: [_mako]));
    await tapOn(tester, find.text('Friends'));
    expect(find.text('You asked, 1'), findsOneWidget);
    it.api.friendLists = const FriendLists();
    await tapOn(tester, find.text('Take back'));
    expect(it.api.log, contains('remove friend mako'));
    expect(find.textContaining('You have no friends here yet'), findsOneWidget);
  });

  testDesktop('several people can be asked at once', (tester) async {
    final it = await _open(tester, lists: const FriendLists(friends: [_vee]));
    await tapOn(tester, find.text('Friends'));
    await tapOn(tester, find.text('Add a friend'));
    final dialog = find.byType(AlertDialog);
    Finder inDialog(String text) =>
        find.descendant(of: dialog, matching: find.text(text));
    expect(inDialog('Vee'), findsNothing);
    await tapOn(tester, inDialog('Tess'));
    expect(inDialog('Ask Tess'), findsOneWidget);
    await tapOn(tester, inDialog('Mako'));
    await tapOn(tester, inDialog('Ask 2 people'));
    expect(it.api.log, containsAll(['add friend tess', 'add friend mako']));
    expect(dialog, findsNothing);
    expect(find.textContaining('You asked Tess'), findsOneWidget);
  });

  testDesktop('removing a friend asks first', (tester) async {
    final it = await _open(tester, lists: const FriendLists(friends: [_tess]));
    await tapOn(tester, find.text('Friends'));
    await tapOn(tester, _in('tess', find.byTooltip('Options for Tess')));
    await tapOn(tester, find.text('Remove friend'));
    expect(it.api.log, isNot(contains('remove friend tess')));
    it.api.friendLists = const FriendLists();
    await tapOn(tester, find.widgetWithText(FilledButton, 'Remove'));
    expect(it.api.log, contains('remove friend tess'));
    expect(_row('tess'), findsNothing);
  });

  testDesktop('the profile says what can be done', (tester) async {
    final it = await _open(tester);
    Future<void> shows(FriendLists lists, String text) async {
      it.api.friendLists = lists;
      it.live.push({'type': 'friends_changed'});
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(ProfileWindow),
          matching: find.text(text),
        ),
        findsOneWidget,
      );
    }

    showDialog<void>(
      context: tester.element(find.text('Friends')),
      builder: (_) => ProfileWindow(session: it.session, userId: 'tess'),
    ).ignore();
    await tester.pumpAndSettle();
    await shows(const FriendLists(), 'Add friend');
    await shows(const FriendLists(sent: [_tess]), 'Take back friend request');
    await shows(const FriendLists(friends: [_tess]), 'Remove friend');
    await shows(const FriendLists(received: [_tess]), 'Accept friend request');
    await tapOn(tester, find.text('Accept friend request'));
    expect(find.text('Be friends with Tess?'), findsOneWidget);
    expect(it.api.log, isNot(contains('add friend tess')));
    await tapOn(tester, find.widgetWithText(FilledButton, 'Accept'));
    expect(it.api.log, contains('add friend tess'));
  });

  testDesktop('someone who is blocked has no way to be added', (tester) async {
    final it = await _open(tester);
    it.api.whispers = const WhisperChoices(blocked: {'tess'});
    await it.session.loadWhisperChoices();
    showDialog<void>(
      context: tester.element(find.text('Friends')),
      builder: (_) => ProfileWindow(session: it.session, userId: 'tess'),
    ).ignore();
    await tester.pumpAndSettle();
    expect(find.text('Add friend'), findsNothing);
  });

  testWidgets('it works on a phone', (tester) async {
    final it = await _open(
      tester,
      size: phone,
      lists: const FriendLists(friends: [_mako], received: [_tess]),
    );
    await tapOn(tester, find.text('Friends'));
    expect(_in('tess', find.text('Accept')), findsOneWidget);
    expect(_in('mako', find.byTooltip('Message Mako')), findsOneWidget);
    expect(it.session.friends!.withPerson('mako'), Friendship.friends);
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.text('Accept'), findsNothing);
  });
}
