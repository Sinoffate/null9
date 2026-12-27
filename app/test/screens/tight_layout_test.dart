import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/screens/microphone_note.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/stream_windows/stream_picture.dart';
import 'package:null9/theme/look.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp()..watcher = FakeWatcher());

  final chat = find.byType(TimelineView);
  Finder inChat(String text) =>
      find.descendant(of: chat, matching: find.text(text, findRichText: true));

  group('Messages of one person', () {
    void post(String body, {String by = 'mako', required int minute}) {
      final sent = it.api.post('netcode', body, by: by);
      it.api.posted.last = Message(
        id: sent.id,
        channelId: sent.channelId,
        seq: sent.seq,
        authorId: sent.authorId,
        authorName: sent.authorName,
        body: sent.body,
        nonce: sent.nonce,
        createdAt: DateTime(2026, 12, 26, 14, minute),
      );
    }

    testDesktop('stand under one name for five minutes', (tester) async {
      post('one', minute: 0);
      post('two', minute: 4);
      post('three', minute: 5);
      await it.open(tester);
      expect(inChat('Mako'), findsNWidgets(2));
      expect(
        tester.getTopLeft(inChat('two')).dy -
            tester.getBottomLeft(inChat('one')).dy,
        lessThan(8),
      );
      expect(
        tester.getTopLeft(inChat('one')).dx,
        tester.getTopLeft(inChat('two')).dx,
      );
    });

    testDesktop('get a name again after someone else', (tester) async {
      post('one', minute: 0);
      post('two', by: 'tess', minute: 0);
      post('three', minute: 1);
      await it.open(tester);
      expect(inChat('Mako'), findsNWidgets(2));
    });

    testDesktop('get a name again after one with replies', (tester) async {
      post('one', minute: 0);
      it.api.post('netcode', 'reply', by: 'tess', root: it.api.posted.last.id);
      post('two', minute: 1);
      await it.open(tester);
      expect(inChat('Mako'), findsNWidgets(2));
    });

    testDesktop('are never grouped for deleted accounts', (tester) async {
      it.api.memberList = [
        ...people,
        const Member(
          id: deletedAccountId,
          username: 'deleted',
          displayName: 'Deleted account',
        ),
      ];
      post('one', by: deletedAccountId, minute: 0);
      post('two', by: deletedAccountId, minute: 0);
      await it.open(tester);
      expect(inChat('Deleted account'), findsNWidgets(2));
    });

    testDesktop('say their time to a mouse and to a screen reader', (
      tester,
    ) async {
      post('one', minute: 0);
      post('two', minute: 4);
      await it.open(tester);
      double shown() => tester
          .widget<Opacity>(
            find.ancestor(
              of: inChat('2:04 PM'),
              matching: find.byType(Opacity),
            ),
          )
          .opacity;
      expect(shown(), 0);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(inChat('two')));
      addTearDown(mouse.removePointer);
      await tester.pumpAndSettle();
      expect(shown(), 1);
      expect(find.bySemanticsLabel('Mako, 2:04 PM'), findsOneWidget);
    });

    testWidgets('say their time in the menu on a phone', (tester) async {
      post('one', minute: 0);
      post('two', minute: 4);
      await it.open(tester, size: phone);
      await tapOn(tester, find.text('netcode'));
      await tapOn(tester, find.byTooltip('Message options').first);
      expect(find.text('Sent at 2:04 PM'), findsOneWidget);
    });

    testDesktop('do not get wider than is easy to read', (tester) async {
      post('word ' * 200, minute: 0);
      await it.open(tester, size: const Size(3440, 1400));
      expect(
        tester.getSize(inChat('word ' * 199 + 'word')).width,
        lessThan(761),
      );
    });
  });

  testDesktop('A username shows beside a name that is not the same', (
    tester,
  ) async {
    it.api.memberList = const [
      Member(id: 'ann', username: 'ann', displayName: 'Ann'),
      Member(id: 'mako', username: 'mako', displayName: 'Mako'),
      Member(id: 'vee', username: 'vee', displayName: 'Mako'),
    ];
    await it.open(tester);
    expect(find.text('@vee'), findsOneWidget);
    expect(find.text('@mako'), findsNothing);
    expect(find.byTooltip('Mako\n@mako'), findsOneWidget);
  });

  testDesktop('A person takes two lines with the roomy spacing', (
    tester,
  ) async {
    it.settings.look = Look.standard.copyWith(spacing: Spacing.roomy);
    await it.open(tester);
    expect(find.text('@mako'), findsOneWidget);
  });

  group('In a call', () {
    Future<void> call(
      WidgetTester tester, {
      String? talking,
      bool isShared = false,
      MicrophoneProblem? problem,
    }) async {
      it.calls.state.value = CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        microphoneProblem: problem,
        people: [
          for (final (id, name) in [
            ('ann', 'Ann'),
            ('tess', 'Tess'),
            ('mako', 'Mako'),
            ('vee', 'Vee'),
          ])
            CallPerson(
              id: '$id:1',
              name: name,
              isMe: id == 'ann',
              isMuted: false,
              isEncrypted: true,
              isTalking: id == talking,
            ),
        ],
        shares: [
          if (isShared)
            const CallShare(
              id: 'x',
              name: 'Mako',
              isMine: false,
              isEncrypted: true,
            ),
        ],
      );
      await tester.pumpAndSettle();
    }

    Future<void> open(WidgetTester tester, Size size) async {
      await it.open(tester, size: size);
      final room = it.session.server!.channels.firstWhere(
        (channel) => channel.kind == ChannelKind.voice,
      );
      it.session.selectChannel(room.id);
      await it.session.joinCall(room);
      await call(tester);
    }

    final menu = find.byTooltip('Options for Tess');

    testDesktop('people stand in rows of the same length and stay there', (
      tester,
    ) async {
      await open(tester, const Size(1280, 800));
      double top(String name) =>
          tester.getTopLeft(find.byTooltip('Options for $name')).dy;
      expect(top('Vee'), top('Mako'));
      expect(top('Mako'), greaterThan(top('Tess')));
      final before = tester.getRect(menu);
      await call(tester, talking: 'tess');
      expect(find.text('Talking'), findsOneWidget);
      expect(tester.getRect(menu), before);
    });

    for (final size in const [
      Size(1280, 720),
      Size(1440, 900),
      Size(3440, 1400),
    ]) {
      testDesktop(
        'a blocked microphone and people show with a screen at ${size.width}',
        (tester) async {
          await open(tester, size);
          await call(
            tester,
            isShared: true,
            problem: MicrophoneProblem.blocked,
          );
          final screen = tester.getRect(find.byType(StreamPicture));
          expect(screen.height, greaterThan(150));
          // In view, or a click would miss.
          for (final button in [find.text('Open settings'), menu]) {
            expect(button.hitTestable(), findsOneWidget);
          }
          expect(
            tester.getRect(find.byType(MicrophoneNote)).bottom,
            lessThan(screen.top),
          );
        },
      );
    }

    for (final (size, isBeside) in [
      (const Size(3440, 1400), true),
      (const Size(1280, 720), false),
    ]) {
      testDesktop(
        'they stand ${isBeside ? 'beside' : 'below'} a screen at ${size.width}',
        (tester) async {
          await open(tester, size);
          await call(tester, isShared: true);
          final screen = tester.getRect(find.byType(StreamPicture));
          expect(tester.getRect(menu).left > screen.right, isBeside);
          expect(tester.getRect(menu).top > screen.bottom, !isBeside);
        },
      );
    }
  });
}
