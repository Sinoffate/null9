import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/interfaces/front_page/front_page_interface.dart';
import 'package:null9/interfaces/front_page/paper.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/screens/trust_sign.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

Channel _text(String id, {int unread = 0, int mentions = 0}) => Channel(
  id: id,
  name: id,
  kind: ChannelKind.text,
  permissions: all,
  unread: unread,
  mentions: mentions,
);

Channel _voice(String id, {bool isMutedHere = false}) => Channel(
  id: id,
  name: id,
  kind: ChannelKind.voice,
  permissions: all,
  isMutedHere: isMutedHere,
);

CallPerson _person(
  String id, {
  bool isTalking = false,
  bool isEncrypted = true,
}) => CallPerson(
  id: '$id:1',
  name: id,
  isMe: id == 'ann',
  isMuted: false,
  isTalking: isTalking,
  isEncrypted: isEncrypted,
);

/// Words in the letters of a headline.
Finder _headline(String text) => find.byWidgetPredicate(
  (one) =>
      one is Text &&
      one.data == text &&
      one.style?.fontFamily == headlineFont.family,
);

void main() {
  late OpenApp it;

  setUpAll(() async {
    for (final font in [mastheadFont, headlineFont, labelFont]) {
      await font.load();
    }
    // The letters that tests have otherwise are far wider than the real ones.
    final letters = File('fonts/AtkinsonHyperlegibleNext.ttf');
    await (FontLoader(Palette.textFont)..addFont(
          Future.value(ByteData.sublistView(letters.readAsBytesSync())),
        ))
        .load();
  });
  setUp(() {
    it = OpenApp()..watcher = FakeWatcher();
    it.settings.interface = frontPageInterface.id;
    it.api.serverList = [
      serverWith().withChannels([
        _text('netcode'),
        _text('releases'),
        _text('raids', unread: 4, mentions: 1),
        _voice('workshop'),
        _voice('lounge'),
      ]),
    ];
  });

  void calls(Map<String, Map<String, Object>> calls) => it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': ['ann', 'tess', 'mako'],
    'calls': calls,
  });

  Future<void> join(
    WidgetTester tester,
    List<CallPerson> others, {
    Set<String> overdue = const {},
    List<RecordingSign> recordings = const [],
    bool maySpeak = true,
  }) async {
    if (it.session.callChannel == null) {
      await it.session.joinCall(it.session.channelHere('workshop')!);
    }
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      isMicrophoneOpen: maySpeak,
      isMuted: !maySpeak,
      maySpeak: maySpeak,
      notPrivate: null,
      overdue: overdue,
      recordings: recordings,
      people: [_person('ann'), ...others],
    );
    await tester.pumpAndSettle();
  }

  group('a headline', () {
    testDesktop('quotes the newest message, with who wrote it', (tester) async {
      it.api.post('netcode', 'an older one', by: 'mako');
      final newest = it.api.post('netcode', 'No gap **at all**.', by: 'mako');
      await it.open(tester);
      expect(_headline('No gap at all.'), findsOne);
      expect(find.textContaining('${newest.authorName}, '), findsOne);
      expect(_headline('an older one'), findsNothing);
    });

    testDesktop('is never made of a channel with notifications off', (
      tester,
    ) async {
      it.api
        ..post('netcode', 'quiet one', by: 'mako')
        ..post('raids', 'quiet two', by: 'mako')
        ..post('releases', 'told', by: 'mako')
        ..notifications = const NotificationSettings(
          channels: {
            'netcode': NotifyLevel.nothing,
            'raids': NotifyLevel.nothing,
          },
        );
      await it.open(tester);
      expect(_headline('told'), findsOne);
      expect(_headline('quiet one'), findsNothing);
      expect(_headline('quiet two'), findsNothing);
      // Both are still there: one is open, and the other is named.
      expect(find.text('quiet one', findRichText: true), findsWidgets);
      expect(find.text('More channels'), findsOne);
      expect(find.text('raids'), findsOne);
    });

    testDesktop('changes when someone writes, and when it is deleted', (
      tester,
    ) async {
      it.api.post('netcode', 'the old news', by: 'mako');
      await it.open(tester);
      final late = it.api.post('netcode', 'the late news', by: 'mako');
      it.live.event('message_created', 101, message: late);
      await tester.pumpAndSettle();
      expect(_headline('the late news'), findsOne);
      expect(_headline('the old news'), findsNothing);
      it.live.event(
        'message_updated',
        102,
        message: Message(
          id: late.id,
          channelId: late.channelId,
          seq: late.seq,
          authorId: late.authorId,
          authorName: late.authorName,
          body: '',
          nonce: late.nonce,
          createdAt: late.createdAt,
          isDeleted: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(_headline('the late news'), findsNothing);
      expect(_headline('the old news'), findsOne);
    });

    testDesktop('waits until it is known which channels are off', (
      tester,
    ) async {
      final hold = it.api.holdNotifications = Completer();
      it.api.post('netcode', 'maybe quiet', by: 'mako');
      await it.open(tester);
      expect(_headline('maybe quiet'), findsNothing);
      hold.complete();
      await tester.pumpAndSettle();
      expect(_headline('maybe quiet'), findsOne);
    });
  });

  group('the front picture', () {
    Future<void> open(WidgetTester tester, {int after = 3}) async {
      it.api.contents['p1'] = File('test/files/pictures/notes.png')
          .readAsBytesSync();
      it.api.post(
        'netcode',
        'look',
        by: 'mako',
        files: const [SharedFile(id: 'p1', name: 'notes.png', size: 100)],
      );
      for (var n = 0; n < after; n++) {
        it.api.post('netcode', 'message $n', by: 'mako');
      }
      await it.open(tester, size: const Size(1440, 1000));
      for (var turn = 0; turn < 10; turn++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    testDesktop('has the name of who sent it', (tester) async {
      await open(tester);
      expect(find.textContaining('Picture: '), findsOne);
    });

    testDesktop('does not stand right above the same picture', (tester) async {
      await open(tester, after: 0);
      expect(find.textContaining('Picture: '), findsNothing);
    });

    testDesktop('is not loaded for those who load pictures themselves', (
      tester,
    ) async {
      it.settings.setChoice('pictures.load', false);
      await open(tester);
      expect(find.textContaining('Picture: '), findsNothing);
      expect(it.api.log.where((line) => line.contains('p1')), isEmpty);
    });
  });

  testDesktop('unread channels come first and stay unread until opened', (
    tester,
  ) async {
    it.api
      ..post('raids', 'raid at nine', by: 'mako')
      ..post('releases', 'new build', by: 'mako');
    await it.open(tester);
    final unread = it.session.channelHere('raids')!.unread;
    expect(unread, greaterThan(0));
    expect(
      tester.getTopLeft(_headline('raid at nine')).dy,
      lessThan(tester.getTopLeft(_headline('new build')).dy),
    );
    expect(find.textContaining('$unread new, '), findsOne);
    await tapOn(tester, _headline('raid at nine'));
    expect(it.session.channelHere('raids')!.unread, 0);
    expect(find.textContaining(' new, '), findsNothing);
  });

  testDesktop('both editions are read in their own ink', (tester) async {
    it.api.post('netcode', 'plain words', by: 'mako');
    await it.open(tester);
    for (final (edition, paper) in [
      (null, Paper.night),
      ('Morning edition', Paper.day),
      ('Evening edition', Paper.night),
    ]) {
      if (edition != null) await tapOn(tester, find.text(edition));
      expect(_headline('plain words'), findsOne);
      for (final words in ['netcode', 'plain words']) {
        for (final one in find.text(words, findRichText: true).evaluate()) {
          final ink = switch (one.widget) {
            Text(:final style) => DefaultTextStyle.of(one).style.merge(style),
            RichText(:final text) => text.style!,
            _ => fail('What is $one?'),
          };
          expect(contrast(ink.color!, paper.sheet), greaterThan(4.5));
        }
      }
    }
  });

  testDesktop('comes with the time of day if the themes do', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.text('Morning edition'));
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    it.settings
      ..isTestVersion = true
      ..triesLater = true
      ..followsDay = true;
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp(r'^The .* Evening$')), findsOne);
    expect(find.textContaining(' edition'), findsNothing);

    // The choice from before is back.
    it.settings.followsDay = false;
    await tester.pumpAndSettle();
    expect(find.text('Evening edition'), findsOne);
  });

  group('the rooms', () {
    testDesktop('say who is there and who records, before joining', (
      tester,
    ) async {
      await it.open(tester);
      calls({
        'lounge': {
          'mako': {'recording': true},
        },
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('Walk in.'), findsOne);
      expect(find.text('Being recorded'), findsOne);
      expect(find.text('Off the air'), findsOne);
      expect(it.calls.joined, isNull);
      await tapOn(tester, find.text('lounge'));
      expect(it.session.callChannel?.id, 'lounge');
      expect(find.text('On the air'), findsOne);
    });
  });

  group('the call', () {
    testDesktop('is muted, deafened and left with one press', (tester) async {
      await it.open(tester);
      await join(tester, [_person('tess')]);
      Future<void> press(String text) =>
          tapOn(tester, find.widgetWithText(OutlinedButton, text));
      await press('Mute');
      expect(it.calls.state.value.isMuted, isTrue);
      expect(find.text('You are muted'), findsOne);
      await press('Unmute');
      expect(it.calls.state.value.isMuted, isFalse);
      await press('Deafen');
      expect(it.calls.state.value.isDeafened, isTrue);
      await press('Undeafen');
      await press('Leave');
      expect(it.calls.leaveCount, 1);
    });

    testDesktop('stays as it is through reading and changing the paper', (
      tester,
    ) async {
      it.api.post('raids', 'raid at nine', by: 'mako');
      await it.open(tester);
      await join(tester, [_person('tess')]);
      final before = it.calls.state.value;
      await tapOn(tester, _headline('raid at nine'));
      await tapOn(tester, find.text('Morning edition'));
      await tapOn(tester, find.text('Normal view'));
      expect(it.calls.state.value, same(before));
      expect(it.calls.leaveCount, 0);
    });

    testDesktop('stays muted after a moderator said so', (tester) async {
      it.api.serverList = [
        serverWith().withChannels([
          _text('netcode'),
          _voice('workshop', isMutedHere: true),
        ]),
      ];
      await it.open(tester);
      await join(tester, [_person('tess')], maySpeak: false);
      expect(find.text('Muted by a moderator'), findsWidgets);
      expect(find.widgetWithText(OutlinedButton, 'Mute'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Unmute'), findsNothing);
      final muted = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Muted'),
      );
      // Not as if the person had muted themselves.
      expect(
        muted.style!.foregroundColor!.resolve({WidgetState.disabled}),
        Paper.night.red,
      );
      await tester.tap(find.widgetWithText(OutlinedButton, 'Muted'));
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isMuted, isTrue);
    });

    testDesktop('says everything about everyone in it', (tester) async {
      await it.open(tester);
      calls({
        'workshop': {
          'ann': <String, Object>{},
          'tess': {'recording': true},
          'mako': <String, Object>{},
        },
      });
      await join(
        tester,
        [_person('tess', isTalking: true), _person('mako', isEncrypted: false)],
        overdue: {'mako:1'},
        recordings: const [RecordingSign(id: 't1', personId: 'tess:1')],
      );
      expect(find.text('Recording'), findsOne);
      expect(find.text(soundBlocked), findsOne);
      expect(find.text("Problem with mako's sound"), findsOne);
      expect(find.textContaining('is recording this call'), findsOne);
      expect(find.byIcon(Icons.graphic_eq), findsOne);
    });

    testDesktop('shows the whole sign of a recording in a small window', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: const Size(1024, 700));
      await join(
        tester,
        [
          for (var n = 0; n < 8; n++) _person('p$n'),
          _person('tess'),
          _person('mako', isEncrypted: false),
        ],
        overdue: {'mako:1'},
        recordings: const [RecordingSign(id: 't1', personId: 'tess:1')],
      );
      final sign = tester.getRect(
        find.textContaining('is recording this call'),
      );
      final mute = tester.getRect(
        find.widgetWithText(OutlinedButton, 'Mute').last,
      );
      expect(sign.bottom, lessThan(mute.top));
      // Two notices don't fit, and it says so.
      expect(find.text('More below').hitTestable(), findsOne);
      await tester.tap(find.text('More below'));
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isMuted, isFalse);
      // Those with a warning are listed before the others.
      expect(find.text('tess'), findsOne);
      expect(find.text('mako'), findsOne);
    });

    testDesktop('keeps those who talk in sight in a crowd', (tester) async {
      await it.open(tester, size: frontPageInterface.leastSize);
      await join(tester, [
        for (var n = 0; n < 24; n++) _person('p$n', isTalking: n == 23),
      ]);
      expect(tester.takeException(), isNull);
      expect(find.text('p23').hitTestable(), findsOne);
      // The rooms stay in view, and everyone can still be listed.
      expect(find.text('Rooms').hitTestable(), findsOne);
      expect(find.text('p20'), findsNothing);
      await tapOn(tester, find.text('and 22 more'));
      expect(find.text('p20'), findsOne);
      await tapOn(tester, find.text('Show fewer'));
      for (final text in ['Mute', 'Deafen', 'Share', 'Leave']) {
        expect(
          find.widgetWithText(OutlinedButton, text).hitTestable(),
          findsOne,
        );
      }
    });
  });
}
