import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';

/// Messages keep what they show until something in it changes. These are all the changes
/// that must reach a message that is already on screen.
void main() {
  late OpenApp opened;
  late Message message;
  var seq = 1000;

  setUp(() => opened = OpenApp());

  Future<void> open(WidgetTester tester, String body, {String by = 'tess'}) {
    message = opened.api.post('netcode', body, by: by);
    return opened.open(tester);
  }

  Future<void> event(WidgetTester tester, String kind, {Message? message}) {
    opened.live.event(kind, ++seq, message: message);
    return tester.pumpAndSettle();
  }

  Future<void> changeServer(WidgetTester tester, ServerDetails server) {
    opened.api.serverList = [server];
    return event(tester, 'server_updated');
  }

  Future<void> changePeople(WidgetTester tester, List<Member> people) {
    opened.api.memberList = people;
    return event(tester, 'member_updated');
  }

  final tile = find.byType(MessageTile);
  Finder shown(String text) =>
      find.descendant(of: tile, matching: find.textContaining(text));

  Future<void> openMenu(WidgetTester tester, {String? about}) async {
    await tapOn(
      tester,
      find.descendant(of: tile, matching: find.byTooltip('Message options')),
    );
    if (about != null) {
      await tapOn(tester, find.widgetWithText(SubmenuButton, about));
    }
  }

  testDesktop('a message that did not change is not built again', (
    tester,
  ) async {
    await open(tester, 'Hello');
    final before = tester.widget(tile);

    opened.presence(['ann', 'tess', 'vee']);
    await tester.pumpAndSettle();
    expect(tester.widget(tile), same(before));

    final other = opened.api.post('roadmap', 'Elsewhere', by: 'vee');
    await event(tester, 'message_created', message: other);
    expect(tester.widget(tile), same(before));

    final next = opened.api.post('netcode', 'Next', by: 'vee');
    await event(tester, 'message_created', message: next);
    expect(tile, findsNWidgets(2));
    expect(tester.widgetList(tile), contains(same(before)));
  });

  testDesktop('a message stays when another arrives below it', (tester) async {
    await open(tester, 'Hello');
    final second = opened.api.post('netcode', 'Second', by: 'vee');
    await event(tester, 'message_created', message: second);
    Element of(Message message) => tester
        .elementList(tile)
        .singleWhere(
          (tile) => (tile.widget as MessageTile).message.id == message.id,
        );
    final before = [of(message), of(second)];
    final third = opened.api.post('netcode', 'Third', by: 'mako');
    await event(tester, 'message_created', message: third);
    expect(tile, findsNWidgets(3));
    expect([of(message), of(second)], before);
  });

  testDesktop('a message that is read at once is drawn once', (tester) async {
    await open(tester, 'Hello');
    var changes = 0;
    opened.session.addListener(() => changes++);
    for (final by in ['vee', 'ann']) {
      changes = 0;
      final next = opened.api.post('netcode', 'Next', by: by);
      await event(tester, 'message_created', message: next);
      expect(changes, 1, reason: by);
      expect(opened.session.channelHere('netcode')!.unread, 0);
      expect(opened.api.log.last, 'read netcode ${next.seq}');
    }
  });

  testDesktop('a message is only read once someone can see it', (tester) async {
    for (var n = 0; n < 40; n++) {
      opened.api.post('netcode', 'Old $n', by: 'vee');
    }
    await open(tester, 'Hello');
    int unread() => opened.session.channelHere('netcode')!.unread;
    Future<void> arrives() async {
      final next = opened.api.post('netcode', 'Next', by: 'vee');
      await event(tester, 'message_created', message: next);
    }

    Future<void> scroll(double by) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(find.byType(TimelineView)),
          scrollDelta: Offset(0, by),
        ),
      );
      await tester.pumpAndSettle();
    }

    // They read what came before.
    await scroll(-400);
    await arrives();
    expect(unread(), 1);
    await scroll(900);
    expect(unread(), 0);

    // They use another program, or the window is minimized or in the tray.
    const states = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    for (final (n, state) in states.indexed) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await arrives();
      // Nothing is drawn while the window is hidden.
      expect(unread(), n + 1, reason: state.name);
    }
    for (final state in [...states.reversed, AppLifecycleState.resumed]) {
      if (state == AppLifecycleState.paused) continue;
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pumpAndSettle();
    }
    expect(unread(), 0);
  });

  testDesktop('someone gets a role with a colour', (tester) async {
    await open(tester, 'Hello');
    Color? colour() => tester.widget<Text>(shown('Tess')).style?.color;
    final before = colour();

    await changeServer(
      tester,
      serverWith(
        roles: [
          for (final role in roles)
            role.id == 'lead'
                ? const Role(
                    id: 'lead',
                    name: 'Lead',
                    position: 3,
                    color: Color(0xffff3366),
                  )
                : role,
        ],
      ),
    );
    expect(colour(), before);

    await changePeople(tester, [
      for (final person in people)
        person.id == 'tess'
            ? const Member(
                id: 'tess',
                username: 'tess',
                displayName: 'Tess',
                roleIds: {'lead'},
              )
            : person,
    ]);
    final palette = tester.element(tile).palette;
    expect(colour(), palette.roleOnMain(const Color(0xffff3366)));
    expect(colour(), isNot(before));
  });

  testDesktop('a role gets a colour', (tester) async {
    await open(tester, 'Hello');
    await changeServer(
      tester,
      serverWith(
        roles: [
          for (final role in roles)
            role.id == 'builder'
                ? const Role(
                    id: 'builder',
                    name: 'Builder',
                    position: 1,
                    color: Color(0xff33cc66),
                  )
                : role,
        ],
      ),
    );
    expect(
      tester.widget<Text>(shown('Tess')).style?.color,
      tester.element(tile).palette.roleOnMain(const Color(0xff33cc66)),
    );
  });

  testDesktop('someone who is mentioned gets another name', (tester) async {
    const id = '00000000-0000-4000-8000-000000000001';
    Member called(String name) =>
        Member(id: id, username: 'kit', displayName: name);
    opened.api.memberList = [...people, called('Kit')];
    await open(tester, 'Ask <@$id> about it');
    Finder text(String text) => find.descendant(
      of: tile,
      matching: find.textContaining(text, findRichText: true),
    );
    expect(text('@Kit'), findsWidgets);
    await changePeople(tester, [...people, called('Violet')]);
    expect(text('@Violet'), findsWidgets);
    expect(text('@Kit'), findsNothing);
  });

  testDesktop('someone replies, and then gets another name', (tester) async {
    await open(tester, 'Hello');
    final reply = opened.api.post(
      'netcode',
      'Yes',
      by: 'vee',
      root: message.id,
    );
    await event(tester, 'message_created', message: reply);
    expect(shown('1 reply'), findsOneWidget);
    expect(shown('Last from Vee'), findsOneWidget);

    await changePeople(tester, [
      for (final person in people)
        person.id == 'vee'
            ? const Member(id: 'vee', username: 'vee', displayName: 'Violet')
            : person,
    ]);
    expect(shown('Last from Violet'), findsOneWidget);
  });

  testDesktop('a message is edited and gets a reaction', (tester) async {
    await open(tester, 'Hello');
    await event(
      tester,
      'message_updated',
      message: Message(
        id: message.id,
        channelId: 'netcode',
        seq: message.seq,
        authorId: 'tess',
        authorName: 'Tess',
        body: 'Hello all',
        nonce: message.nonce,
        createdAt: message.createdAt,
        isEdited: true,
        reactions: const [Reaction(emoji: '👍', count: 2)],
      ),
    );
    expect(shown('Hello all'), findsOneWidget);
    expect(shown('edited'), findsOneWidget);
    expect(shown('👍'), findsOneWidget);
  });

  testDesktop('the message above it goes, so it needs a name of its own', (
    tester,
  ) async {
    await open(tester, 'First', by: 'vee');
    final first = opened.api.post('netcode', 'Second', by: 'tess');
    await event(tester, 'message_created', message: first);
    final second = opened.api.post('netcode', 'Third', by: 'tess');
    await event(tester, 'message_created', message: second);
    MessageTile last() => tester
        .widgetList<MessageTile>(tile)
        .singleWhere((tile) => tile.message.id == second.id);
    expect(last().follows, isTrue);

    // Someone else wrote it after all, so what is under it stands alone.
    await event(
      tester,
      'message_updated',
      message: Message(
        id: first.id,
        channelId: 'netcode',
        seq: first.seq,
        authorId: deletedAccountId,
        authorName: 'Deleted account',
        body: '',
        nonce: first.nonce,
        createdAt: first.createdAt,
        isDeleted: true,
      ),
    );
    expect(last().follows, isFalse);
  });

  // A menu is built again when someone points at its message, so these changes arrive while
  // it is open.
  group('In an open menu,', () {
    const few = {'view_channel', 'send_messages'};

    /// Changes only what the person may do in one channel.
    ServerDetails withChannel(
      ServerDetails server,
      String id,
      Set<String> permissions,
    ) => server.withChannels([
      for (final channel in server.channels)
        channel.id == id
            ? Channel(
                id: id,
                name: channel.name,
                kind: channel.kind,
                groupId: channel.groupId,
                permissions: permissions,
              )
            : channel,
    ]);

    testDesktop('the person may delete messages, and then no longer', (
      tester,
    ) async {
      final server = serverWith(ownerId: 'mako', held: few);
      opened.api.serverList = [server];
      await open(tester, 'Hello');
      await openMenu(tester);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);

      const more = {...few, 'manage_messages'};
      await changeServer(tester, withChannel(server, 'netcode', more));
      expect(find.text('Delete'), findsOneWidget);
      await changeServer(tester, server);
      expect(find.text('Delete'), findsNothing);
    });

    testDesktop('the person may do something on the whole server', (
      tester,
    ) async {
      final server = serverWith(held: few);
      opened.api.serverList = [server];
      await open(tester, 'Hello');
      await openMenu(tester);
      expect(find.byType(SubmenuButton), findsNothing);
      await changeServer(
        tester,
        serverWith(held: {...few, 'kick_members'})
            .withChannels(server.channels),
      );
      expect(find.widgetWithText(SubmenuButton, 'Tess'), findsOneWidget);
    });

    testDesktop('the server gets another name', (tester) async {
      await open(tester, 'Hello');
      await openMenu(tester, about: 'Tess');
      expect(find.text('Remove from nullHybrid'), findsOneWidget);
      final server = opened.api.serverList.single;
      await changeServer(
        tester,
        serverWith(name: 'Section').withChannels(server.channels),
      );
      expect(find.text('Remove from Section'), findsOneWidget);
    });

    testDesktop('the person becomes the owner', (tester) async {
      final server = serverWith(ownerId: 'mako');
      opened.api.serverList = [server];
      await open(tester, 'Hello');
      await openMenu(tester, about: 'Tess');
      expect(find.text('Remove from nullHybrid'), findsNothing);
      await changeServer(tester, serverWith().withChannels(server.channels));
      expect(find.text('Remove from nullHybrid'), findsOneWidget);
    });

    testDesktop('the person gets a role above the writer', (tester) async {
      opened.api.serverList = [serverWith(ownerId: 'mako')];
      await open(tester, 'Hello');
      await openMenu(tester, about: 'Tess');
      expect(find.text('Remove from nullHybrid'), findsNothing);
      await changePeople(tester, [
        for (final person in people)
          person.id == 'ann'
              ? const Member(
                  id: 'ann',
                  username: 'ann',
                  displayName: 'Ann',
                  roleIds: {'lead'},
                )
              : person,
      ]);
      expect(find.text('Remove from nullHybrid'), findsOneWidget);
    });

    testDesktop('the writer leaves the server', (tester) async {
      await open(tester, 'Hello');
      await openMenu(tester);
      expect(find.widgetWithText(SubmenuButton, 'Tess'), findsOneWidget);
      await changePeople(tester, [
        for (final person in people)
          if (person.id != 'tess') person,
      ]);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.byType(SubmenuButton), findsNothing);
    });

    testDesktop('the person may manage the roles of another channel', (
      tester,
    ) async {
      final server = serverWith(ownerId: 'mako', held: few);
      opened.api.serverList = [server];
      await open(tester, 'Hello');
      await openMenu(tester);
      expect(find.byType(SubmenuButton), findsNothing);
      const more = {...few, 'manage_roles'};
      await changeServer(tester, withChannel(server, 'roadmap', more));
      await tapOn(tester, find.widgetWithText(SubmenuButton, 'Tess'));
      expect(find.text('Why can they do this?'), findsOneWidget);
    });
  });

  testDesktop('the look of the app changes', (tester) async {
    await open(tester, 'Hello');
    final height = tester.getSize(shown('Hello')).height;
    final colour = tester.element(tile).palette.muted;
    opened.settings.look = opened.settings.look.copyWith(
      textSize: TextSize.large,
      background: const Color(0xFFFFFFFF),
      text: const Color(0xFF000000),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(shown('Hello')).height, greaterThan(height));
    final palette = tester.element(tile).palette;
    expect(palette.muted, isNot(colour));
    final time = find.descendant(of: tile, matching: find.byType(Text));
    expect(
      tester.widgetList<Text>(time).map((text) => text.style?.color),
      contains(palette.muted),
    );
  });
}
