import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/channel_look.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';

Channel _channel(
  String id, {
  String? name,
  bool isVoice = false,
  Set<String> held = all,
  String? group,
  String? emoji,
  bool isTakenOut = false,
  Temporary? temporary,
}) => Channel(
  id: id,
  name: name ?? id,
  kind: isVoice ? ChannelKind.voice : ChannelKind.text,
  permissions: held,
  groupId: group,
  emoji: emoji,
  isTakenOut: isTakenOut,
  temporary: temporary,
);

ServerDetails _server({
  List<Channel>? channels,
  Set<String> held = all,
  DateTime? timedOutUntil,
  bool hasGroup = false,
}) => ServerDetails(
  id: 's1',
  name: 'nullHybrid',
  seq: 100,
  ownerId: 'x',
  timedOutUntil: timedOutUntil,
  permissions: held,
  roles: roles,
  groups: [if (hasGroup) Group(id: 'staff', name: 'Staff', permissions: held)],
  channels: channels ?? _usual(),
);

List<Channel> _usual({Set<String> held = all}) => [
  _channel('lounge', isVoice: true, held: held),
  _channel('den', isVoice: true, held: held),
  _channel('netcode', held: held),
  _channel('roadmap', held: held),
];

/// Channels in the list keep what they show until something in it changes. These are the
/// changes that must reach a channel that is already on screen.
void main() {
  late OpenApp it;
  var seq = 1000;
  setUp(() => it = OpenApp()..api.serverList = [_server()]);

  ListButton row(WidgetTester tester, String name) => tester
      .widgetList<ListButton>(
        find.descendant(
          of: find.byType(ChannelList),
          matching: find.byType(ListButton),
        ),
      )
      .singleWhere((row) => row.text == name);
  String label(WidgetTester tester, String name) => row(tester, name).label!;
  List<String> menu(WidgetTester tester, String name) => [
    for (final group in row(tester, name).menu)
      for (final action in group) action.spoken,
  ];

  Future<void> change(WidgetTester tester, ServerDetails server) {
    it.api.serverList = [server];
    it.live.event('server_updated', ++seq);
    return tester.pumpAndSettle();
  }

  Future<void> say(WidgetTester tester, String channel, {String text = 'Hi'}) {
    final sent = it.api.post(channel, text, by: 'vee');
    it.live.event('message_created', ++seq, message: sent);
    return tester.pumpAndSettle();
  }

  /// Says who is in the calls.
  Future<void> tell(
    WidgetTester tester,
    Map<String, Map<String, Map<String, Object>>> calls,
  ) {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess', 'mako'],
      'calls': calls,
    });
    return tester.pumpAndSettle();
  }

  Finder caller(String label) => find.bySemanticsLabel(RegExp('^$label'));

  testDesktop('a channel that did not change is not built again', (
    tester,
  ) async {
    await it.open(tester);
    final names = ['lounge', 'den', 'netcode', 'roadmap'];
    Map<String, ListButton> rows() => {
      for (final name in names) name: row(tester, name),
    };
    void expectSame(Map<String, ListButton> before, {String? but}) {
      for (final name in names) {
        expect(
          row(tester, name),
          name == but ? isNot(same(before[name])) : same(before[name]),
          reason: name,
        );
      }
    }

    var before = rows();
    it.presence(['ann', 'tess', 'vee']);
    await tester.pumpAndSettle();
    expectSame(before);

    await tell(tester, {
      'lounge': {'tess': <String, Object>{}},
    });
    expectSame(before, but: 'lounge');

    await tell(tester, {});
    before = rows();
    await say(tester, 'roadmap');
    expectSame(before, but: 'roadmap');
  });

  testDesktop('unread messages and mentions show, and go once read', (
    tester,
  ) async {
    await it.open(tester);
    await say(tester, 'roadmap');
    expect(label(tester, 'roadmap'), 'roadmap, text channel, 1 unread');
    await say(tester, 'roadmap', text: 'Look, <@ann>');
    expect(label(tester, 'roadmap'), contains('2 unread'));
    await tapOn(tester, find.text('roadmap'));
    expect(label(tester, 'roadmap'), 'roadmap, text channel');
    expect(row(tester, 'roadmap').isSelected, isTrue);
    expect(row(tester, 'netcode').isSelected, isFalse);
  });

  testDesktop('who is in a call shows, with what protects people', (
    tester,
  ) async {
    await it.open(tester);
    Future<void> tess([Map<String, Object> is_ = const {}]) => tell(tester, {
      'den': {'tess': is_},
    });

    await tess();
    expect(caller(r'Tess, in den$'), findsOneWidget);
    await tess({'self_muted': true});
    expect(caller(r'Tess, in den, muted$'), findsOneWidget);
    await tess({'self_muted': true, 'deafened': true});
    expect(caller(r'Tess, in den, muted and deafened$'), findsOneWidget);
    await tess({'muted': true});
    expect(caller(r'Tess, in den, muted by a moderator$'), findsOneWidget);
    await tess({'recording': true});
    expect(caller(r'Tess, in den, recording this call$'), findsOneWidget);
    expect(label(tester, 'den'), contains('being recorded'));
    await tess();
    expect(caller(r'Tess, in den$'), findsOneWidget);
    expect(label(tester, 'den'), isNot(contains('being recorded')));

    // From one call to the other, and out.
    await tell(tester, {
      'lounge': {
        'tess': {'recording': true},
      },
    });
    expect(caller('Tess, in den'), findsNothing);
    expect(caller('Tess, in lounge, recording'), findsOneWidget);
    expect(label(tester, 'lounge'), contains('being recorded'));
    expect(label(tester, 'den'), isNot(contains('being recorded')));
    await tell(tester, {});
    expect(caller('Tess, in'), findsNothing);
    expect(label(tester, 'lounge'), isNot(contains('being recorded')));
  });

  testDesktop("this person's own call shows in every voice channel", (
    tester,
  ) async {
    await it.open(tester);
    expect(row(tester, 'lounge').tip, 'Join lounge');
    expect(row(tester, 'den').tip, 'Join den');
    await tapOn(tester, find.text('lounge'));
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      people: [],
      notPrivate: null,
    );
    await tester.pumpAndSettle();
    expect(label(tester, 'lounge'), contains('you are in this call'));
    expect(row(tester, 'lounge').tip, 'Show lounge');
    expect(row(tester, 'den').tip, 'Move to den');

    await tester.runAsync(it.session.leaveCall);
    await tester.pumpAndSettle();
    expect(label(tester, 'lounge'), isNot(contains('you are in')));
    expect(row(tester, 'lounge').tip, 'Join lounge');
    expect(row(tester, 'den').tip, 'Join den');
  });

  testDesktop('what someone may do in a channel follows the server', (
    tester,
  ) async {
    await it.open(tester);
    expect(menu(tester, 'netcode'), contains('Settings for netcode'));
    expect(row(tester, 'netcode').deleter, isNotNull);

    const less = {'view_channel', 'send_messages'};
    await change(
      tester,
      _server(
        channels: _usual(held: less),
        held: less,
      ),
    );
    for (final name in ['den', 'netcode']) {
      expect(menu(tester, name), isNot(contains('Settings for $name')));
      expect(row(tester, name).deleter, isNull);
    }
    expect(row(tester, 'den').tip, 'Show den');

    await change(tester, _server());
    expect(row(tester, 'den').tip, 'Join den');
    expect(menu(tester, 'netcode'), contains('Settings for netcode'));

    await change(
      tester,
      _server(timedOutUntil: DateTime.now().add(const Duration(days: 1))),
    );
    expect(row(tester, 'den').tip, 'Show den');
    await change(tester, _server());
    expect(row(tester, 'den').tip, 'Join den');

    await change(
      tester,
      _server(
        channels: [
          _usual().first,
          _channel('den', isVoice: true, isTakenOut: true),
        ],
      ),
    );
    expect(row(tester, 'den').tip, 'Show den');
    expect(find.text('netcode'), findsNothing);
  });

  testDesktop('names, pictures and places follow the server', (tester) async {
    await it.open(tester);
    expect(menu(tester, 'netcode'), isNot(contains('Move netcode up')));
    expect(menu(tester, 'netcode'), contains('Move netcode down'));
    expect(menu(tester, 'netcode'), isNot(contains('Move netcode to a group')));

    // Another order, with the same channels.
    final [lounge, den, netcode, roadmap] = it.api.serverList.first.channels;
    await change(tester, _server(channels: [lounge, den, roadmap, netcode]));
    expect(menu(tester, 'netcode'), contains('Move netcode up'));
    expect(menu(tester, 'netcode'), isNot(contains('Move netcode down')));

    // The same ones, and a first group.
    await change(
      tester,
      _server(channels: [lounge, den, roadmap, netcode], hasGroup: true),
    );
    expect(menu(tester, 'netcode'), contains('Move netcode to a group'));

    await change(
      tester,
      _server(
        channels: [
          lounge,
          den,
          _channel('netcode', name: 'network', emoji: '🦊'),
        ],
      ),
    );
    expect(find.text('netcode'), findsNothing);
    expect(label(tester, 'network'), 'network, text channel');
    expect((row(tester, 'network').leading! as ChannelIcon).emoji, '🦊');
  });

  testDesktop('text channels are muted one by one, or all at once', (
    tester,
  ) async {
    const less = {'view_channel', 'send_messages'};
    it.api.serverList = [
      _server(
        channels: _usual(held: less),
        held: less,
      ),
    ];
    it.api.notifications = const NotificationSettings(
      mutes: (servers: {}, channels: {}),
    );
    await it.open(tester);
    Future<void> choose(String where, String what) async {
      await tester.tap(
        find.descendant(
          of: find.byType(ChannelList),
          matching: find.text(where),
        ),
        buttons: 2,
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text(what));
    }

    const muted = 'notifications muted';
    expect(menu(tester, 'den').join(), isNot(contains('ute')));
    await choose('roadmap', 'Mute notifications');
    expect(it.api.log, contains('mute roadmap true'));
    expect(label(tester, 'roadmap'), contains(muted));
    expect(label(tester, 'netcode'), isNot(contains(muted)));
    expect(menu(tester, 'netcode'), contains('Mute notifications of netcode'));

    // Someone who may change nothing gets this too.
    await choose('Text', 'Mute all text channels');
    expect(it.api.log, contains('mute s1 true'));
    expect(label(tester, 'netcode'), contains(muted));
    expect(label(tester, 'den'), isNot(contains(muted)));
    await choose('netcode', 'Unmute all text channels');
    expect(label(tester, 'netcode'), isNot(contains(muted)));
    expect(label(tester, 'roadmap'), contains(muted));
    await choose('roadmap', 'Unmute notifications');
    expect(label(tester, 'roadmap'), isNot(contains(muted)));
  });

  testDesktop('an older server offers no mutes', (tester) async {
    await it.open(tester);
    expect(menu(tester, 'netcode').join(), isNot(contains('ute ')));
  });

  testDesktop('a channel can still be renamed in its place', (tester) async {
    await it.open(tester);
    await tester.tap(find.text('roadmap'), buttons: 2);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Rename'));
    final name = find.descendant(
      of: find.byType(ChannelList),
      matching: find.byType(TextField),
    );
    expect(name, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(name, findsNothing);
    // The focus is back in the row.
    expect(row(tester, 'roadmap').focusNode?.hasFocus, isTrue);
  });

  testDesktop('a channel takes another theme', (tester) async {
    await it.open(tester);
    final before = row(tester, 'den').colour;
    final look = Look.readyMade[1];
    it.settings.look = look;
    await tester.pumpAndSettle();
    expect(row(tester, 'den').colour, Palette.of(look).listMuted);
    expect(row(tester, 'den').colour, isNot(before));
  });

  for (final (count, text, most) in [
    (2, 1.0, 25),
    (120, 1.0, 51),
    (120, 2.0, 90),
  ]) {
    testDesktop(
      'The number of $count mentions is only as wide as it has to be, '
      'text $text',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        it.api.serverList = [
          ServerDetails(
            id: 's1',
            name: 'nullHybrid',
            seq: 100,
            ownerId: 'x',
            permissions: all,
            roles: roles,
            mentionedThreads: count,
            unreadThreads: count,
            channels: [
              Channel(
                id: 'netcode',
                name: 'netcode',
                kind: ChannelKind.text,
                permissions: all,
                unread: count,
                mentions: count,
              ),
            ],
          ),
        ];
        await it.open(tester);
        final badges = find.ancestor(
          of: find.descendant(
            of: find.byType(ChannelList),
            matching: find.text(count > 99 ? '99+' : '$count'),
          ),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.constraints ==
                    const BoxConstraints(minWidth: 22, minHeight: 22),
          ),
        );
        // On the channel and on the threads. Letters in tests are as wide as high.
        expect(badges, findsNWidgets(2));
        for (final badge in badges.evaluate()) {
          expect(badge.size!.width, inInclusiveRange(22, most));
        }
      },
    );
  }
}
