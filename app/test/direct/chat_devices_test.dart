import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct/direct_messages.dart';

import 'chat_view_test.dart' show openChat;
import 'direct_app.dart';

const _code = '4821 0937 5560 7714 2093 8846 1111 2222 3333 4444 5555 6666';
final _new = deviceOf(tess, trust: DirectTrust.nobody, key: '2');

/// The window waits a moment, so that a late press is no answer.
Future<void> _waitASecond(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

void main() {
  group('a device that nobody confirmed', () {
    testDesktop('stops sending until the person decides', (tester) async {
      final (it, chat) = await openChat(tester);
      await tester.enterText(composer('Tess'), 'Half a');
      final said = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (
            message,
          ) async {
            final data = (message as Map)['data'] as Map;
            if (data['message'] case final String it) said.add(it);
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              null,
            ),
      );
      chat.change(() => chat.hold = HoldNewDevice([_new], maySendAnyway: true));
      await tester.pumpAndSettle();
      expect(find.text('Nobody confirmed this new device'), findsOneWidget);
      expect(find.textContaining("It says that it is Tess's"), findsOneWidget);
      expect(composer('Tess'), findsNothing);
      await tapOn(tester, find.text('Send anyway'));
      expect(it.direct!.log, ['send anyway']);
      expect(find.text('Half a'), findsOneWidget);
      expect(said, ['You can write to Tess now']);
    });

    testDesktop('leaves only the codes once they were compared before', (
      tester,
    ) async {
      final (it, chat) = await openChat(
        tester,
        hold: HoldNewDevice([_new], maySendAnyway: false),
        before: (chat) {
          chat
            ..devices = [...chat.devices, _new]
            ..codes['tess-2'] = (name: 'Tess', username: 'tess', code: _code);
        },
      );
      expect(find.text('Send anyway'), findsNothing);
      await tapOn(tester, find.text('Compare codes'));
      expect(find.text('Compare codes with Tess'), findsOneWidget);
      expect(find.text('Username tess'), findsOneWidget);
      expect(find.text('4821'), findsOneWidget);
      expect(isEnabled(tester, 'Codes match'), isFalse);
      await _waitASecond(tester);
      await tapOn(tester, find.text('Codes match'));
      expect(it.direct!.log, ['confirm tess-2']);
      expect(
        find.textContaining("This device of Tess's is verified."),
        findsOneWidget,
      );
      expect(chat.hold, isNotNull, reason: 'only the keys decide that');
    });

    testDesktop('in a group is named, and holds back all of it', (
      tester,
    ) async {
      await openChat(
        tester,
        isGroup: true,
        others: [mako, tess],
        hold: HoldNewDevice([_new], maySendAnyway: true),
      );
      expect(
        find.text('Nobody confirmed a new device of Tess'),
        findsOneWidget,
      );
      expect(composer('Raid leads'), findsNothing);
    });
  });

  group('someone who is back in a group', () {
    testDesktop('can be taken out by whoever runs it, or stay', (tester) async {
      final (it, _) = await openChat(
        tester,
        isGroup: true,
        others: [mako, tess],
        hold: const HoldReturned([tess]),
        before: (chat) => chat.runBy = 'ann',
      );
      expect(find.text('Tess is in this group again'), findsOneWidget);
      expect(composer('Raid leads'), findsNothing);
      await tapOn(tester, find.text('Take Tess out'));
      await tapOn(tester, find.text('Let them stay'));
      expect(it.direct!.log, ['take out tess', 'let stay tess']);
      expect(composer('Raid leads'), findsOneWidget);
    });

    testDesktop('can only be let in by the others', (tester) async {
      await openChat(
        tester,
        isGroup: true,
        others: [mako, tess],
        hold: const HoldReturned([tess]),
        before: (chat) => chat.runBy = 'mako',
      );
      expect(find.text('Take Tess out'), findsNothing);
      expect(find.textContaining('Mako can take them out.'), findsOneWidget);
    });
  });

  testDesktop('a code that changes has to be compared again', (tester) async {
    final (it, chat) = await openChat(
      tester,
      hold: HoldNewDevice([_new], maySendAnyway: false),
      before: (chat) => chat
        ..devices = [...chat.devices, _new]
        ..codes['tess-2'] = (name: 'Tess', username: 'tess', code: _code),
    );
    await tapOn(tester, find.text('Compare codes'));
    await _waitASecond(tester);
    chat.change(
      () => chat.codes['tess-2'] = (
        name: 'Tess',
        username: 'tess',
        code: _code.replaceAll('4821', '9999'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Codes match'), findsNothing);
    expect(find.text('Start again with a new code'), findsOneWidget);
    await tapOn(tester, find.text('Show the new code'));
    expect(find.text('9999'), findsOneWidget);
    expect(it.direct!.log, isEmpty);
  });

  testDesktop('codes that differ say what to do', (tester) async {
    await openChat(
      tester,
      hold: HoldNewDevice([_new], maySendAnyway: false),
      before: (chat) => chat
        ..devices = [...chat.devices, _new]
        ..codes['tess-2'] = (name: 'Tess', username: 'tess', code: _code),
    );
    await tapOn(tester, find.text('Compare codes'));
    await tapOn(tester, find.text('Codes differ'));
    expect(find.text('The codes differ'), findsOneWidget);
    expect(find.text('Compare once more'), findsOneWidget);
  });

  testDesktop('a quiet line leads to the devices', (tester) async {
    final (_, chat) = await openChat(
      tester,
      entries: [
        DirectNews(1, at(18, 40), DirectNewsKind.deviceConfirmed, by: 'tess'),
      ],
      before: (chat) => chat.devices = [
        ...chat.devices,
        deviceOf(tess, trust: DirectTrust.confirmed, key: '2'),
      ],
    );
    expect(chat.hold, isNull);
    expect(composer('Tess'), findsOneWidget);
    await tapOn(tester, find.text('Look closer'));
    expect(find.text('Details'), findsOneWidget);
    expect(find.text('confirmed by their other device'), findsOneWidget);
    expect(find.text('code not compared'), findsOneWidget);
  });

  group('details', () {
    testDesktop('list who can read it, with every device', (tester) async {
      final (it, chat) = await openChat(
        tester,
        before: (chat) => chat.devices = [
          ...chat.devices.take(1),
          deviceOf(tess, trust: DirectTrust.verified),
          _new,
        ],
      );
      await tapOn(tester, find.byTooltip('Details'));
      expect(find.text('Ann (you)'), findsOneWidget);
      expect(find.text('verified'), findsOneWidget);
      expect(find.text('not confirmed'), findsOneWidget);
      expect(
        find.textContaining('The server knows who is in this conversation'),
        findsOneWidget,
      );
      chat.codes['tess-2'] = (name: 'Tess', username: 'tess', code: _code);
      await tapOn(
        tester,
        find.byTooltip('Compare codes with this device').last,
      );
      expect(find.text('4821'), findsOneWidget);
      await tapOn(tester, find.text('Cancel'));

      await tapOn(tester, find.text('Notifications'));
      expect(it.direct!.log, ['notifies false']);
      await tapOn(tester, find.byTooltip('Close details'));
      expect(find.text('Details'), findsNothing);
    });

    testDesktop('empty a conversation here only', (tester) async {
      final (it, _) = await openChat(tester);
      await tapOn(tester, find.byTooltip('Details'));
      await tapOn(tester, find.text('Empty it on this device'));
      expect(find.textContaining('Tess keeps theirs'), findsOneWidget);
      await tapOn(tester, find.text('Empty it'));
      expect(it.direct!.log, ['empty']);
    });

    testDesktop('change a group', (tester) async {
      final (it, _) = await openChat(
        tester,
        isGroup: true,
        others: [mako, tess],
      );
      await tapOn(tester, find.byTooltip('Details'));
      expect(find.text('made this group'), findsOneWidget);
      await tapOn(tester, find.text('Rename the group'));
      await tester.enterText(field('Name of the group'), 'n' * 101);
      expect(find.text('n' * 100), findsOneWidget);
      await tester.enterText(field('Name of the group'), 'Leads');
      await tapOn(tester, find.text('Save'));

      await tapOn(tester, find.text('Add someone'));
      expect(find.text('Mako'), findsNWidgets(1), reason: 'in the group');
      await tapOn(tester, find.text('Vee'));
      await tapOn(tester, find.text('Add 1 person'));

      await tapOn(tester, find.byTooltip('Options for Tess'));
      await tapOn(tester, find.text('Take out of the group'));
      expect(find.textContaining('gets nothing new'), findsOneWidget);
      await tapOn(tester, find.text('Take out'));

      await tapOn(tester, find.text('Leave the group'));
      await tapOn(tester, find.text('Keep the messages on this device'));
      await tapOn(tester, find.text('Leave'));
      expect(it.direct!.log, [
        'rename Leads',
        'add vee',
        'take out tess',
        'leave, keeps true',
      ]);
    });

    testDesktop('let only whoever made the group take people out', (
      tester,
    ) async {
      await openChat(
        tester,
        isGroup: true,
        others: [mako, tess],
        before: (chat) => chat.runBy = 'tess',
      );
      await tapOn(tester, find.byTooltip('Details'));
      await tapOn(tester, find.byTooltip('Options for Mako'));
      expect(find.text('Take out of the group'), findsNothing);
      expect(find.text('Message'), findsOneWidget);
    });

    testWidgets('fill the screen of a phone', (tester) async {
      await openChat(tester, size: phone);
      await tapOn(tester, find.byTooltip('Details'));
      expect(composer('Tess'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(composer('Tess'), findsOneWidget);
    });
  });

  testDesktop('an unknown device of their own can only go or be compared', (
    tester,
  ) async {
    const unknown = DirectDevice(
      userId: 'ann',
      deviceKey: 'ann-9',
      trust: DirectTrust.nobody,
      isMine: true,
      name: 'Old phone',
    );
    final (it, chat) = await openChat(
      tester,
      hold: const HoldOwnDevice(unknown),
    );
    expect(
      find.text("A device that you don't know can read this conversation"),
      findsOneWidget,
    );
    expect(composer('Tess'), findsNothing);
    chat.codes['ann-9'] = (name: 'Ann', username: 'ann', code: _code);
    await tapOn(tester, find.text('Compare codes'));
    expect(find.text('Compare codes with “Old phone”'), findsOneWidget);
    expect(find.text('4821'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tapOn(tester, find.text('Codes match'));
    expect(it.direct!.log.last, 'confirm ann-9');
    expect(find.text('“Old phone” is confirmed as yours.'), findsOneWidget);
    await tapOn(tester, find.text('Done'));
    // It is said outside the conversation too.
    await tapOn(tester, find.text('netcode').first);
    await tapOn(tester, find.text('Look'));
    await tapOn(tester, find.text('Remove it'));
    expect(it.direct!.log.last, 'remove ann-9');
  });

  testDesktop('a group that broke a rule is not private any more', (
    tester,
  ) async {
    final (it, _) = await openChat(
      tester,
      isGroup: true,
      others: [mako, tess],
      hold: const HoldNotPrivate(),
    );
    expect(
      find.text('This conversation is not private any more'),
      findsOneWidget,
    );
    expect(find.text('Send anyway'), findsNothing);
    expect(find.text('Start a new one'), findsOneWidget);
    await tapOn(tester, find.text('Go on here'));
    expect(it.direct!.log.last, 'go on');
    expect(composer('Raid leads'), findsOneWidget);
  });
}
