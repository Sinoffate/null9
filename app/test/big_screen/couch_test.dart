import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/big_screen/pads.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';
import 'couch.dart';

WatchedShare screenOfMako({
  WatchPhase phase = WatchPhase.watching,
  int id = 1,
  String? streamId = 'race',
  String name = 'Mako',
  WatchEnd? end,
}) => WatchedShare(
  id: id,
  channelId: 'lounge',
  userId: 'mako',
  name: name,
  phase: phase,
  end: end,
  hasPicture: phase == WatchPhase.watching,
  hasSound: true,
  streamId: streamId,
);

/// Has Mako stream in the lounge.
Future<void> stream(WidgetTester tester, Couch couch) async {
  final message = Message(
    id: 'race',
    channelId: 'lounge',
    seq: 101,
    authorId: 'mako',
    authorName: 'Mako',
    body: 'Racing in the hills',
    nonce: 'nonce',
    createdAt: DateTime.now(),
    isStream: true,
  );
  couch.it.api.posted.add(message);
  await couch.it.session.streams.load('s1');
  couch.it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': ['ann', 'mako'],
    'calls': <String, Object?>{},
    'streams': {
      'lounge': {
        'race': {'user_id': 'mako', 'watch_group': 'g'},
      },
    },
  });
  await tester.pumpAndSettle();
}

void main() {
  for (final hasPad in [true, false]) {
    group(
      hasPad ? 'With only a gamepad' : 'With only the keys of a remote',
      () {
        late Couch couch;
        setUp(() => couch = Couch(hasPad: hasPad));

        testDesktop('someone joins a call and changes a volume', (
          tester,
        ) async {
          await couch.open(tester);
          expect(find.byType(ChannelList), findsNothing);
          expect(Couch.selected, startsWith('Workshop'));
          await couch.join(tester, 'Lounge');
          expect(couch.it.calls.joined, isNotNull);
          expect(couch.it.session.callChannel?.id, 'lounge');
          expect(find.text('In Lounge'), findsOne);

          couch.setPeople([
            Couch.person('ann', 'Ann'),
            Couch.person('tess', 'Tess', isTalking: true),
          ]);
          await tester.pumpAndSettle();
          await couch.go(tester, PadButton.right, 'Tess');
          await couch.press(tester, PadButton.select);
          expect(Couch.selected, 'Volume of Tess for you, 100%');
          for (var n = 0; n < 4; n++) {
            await couch.press(tester, PadButton.right);
          }
          expect(Couch.selected, 'Volume of Tess for you, 120%');
          expect(couch.it.calls.volumes['tess:1'], closeTo(1.2, 0.001));
          await couch.go(tester, PadButton.down, "Don't hear Tess");
          await couch.press(tester, PadButton.select);
          expect(couch.it.calls.volumes['tess:1'], 0);
          await couch.press(tester, PadButton.select);
          expect(couch.it.calls.volumes['tess:1'], closeTo(1.2, 0.001));
          // The selection comes back to where it was.
          await couch.press(tester, PadButton.back);
          expect(Couch.selected, startsWith('Tess'));
        });

        testDesktop('someone leaves with the panel of the call', (
          tester,
        ) async {
          await couch.open(tester);
          await couch.join(tester, 'Workshop');
          await couch.go(tester, PadButton.right, 'More');
          await couch.go(tester, PadButton.down, 'Leave');
          await couch.press(tester, PadButton.select);
          expect(couch.it.calls.leaveCount, 1);
          await Couch.settle(tester);
          expect(find.text('Voice channels'), findsOne);
          expect(Couch.selected, isNotNull);
        });

        testDesktop('someone watches a stream without joining voice', (
          tester,
        ) async {
          await couch.open(tester);
          await stream(tester, couch);
          await couch.go(tester, PadButton.up, 'Racing in the hills');
          await couch.press(tester, PadButton.select);
          final watching = couch.it.calls.watching;
          expect(watching.asked, ['watch lounge mako race']);
          watching.state.value = WatchState(watched: [screenOfMako()]);
          await tester.pumpAndSettle();
          expect(find.text('picture 1'), findsOne);
          expect(tester.getSize(find.byType(Scaffold).first).width, 1280);
          expect(Couch.selected, 'Volume of Mako\'s screen, 100%');
          await couch.press(tester, PadButton.down);
          expect(watching.asked.last, 'volume 1 0.95');

          // The controls go, and the first press only shows them.
          await tester.pump(const Duration(seconds: 6));
          await tester.pumpAndSettle();
          expect(find.text('Close').hitTestable(), findsNothing);
          final asked = watching.asked.length;
          await couch.press(tester, PadButton.left);
          expect(watching.asked, hasLength(asked));
          expect(find.text('Close').hitTestable(), findsOne);

          // Back hides them, and then closes the stream.
          await couch.press(tester, PadButton.back);
          expect(watching.asked, isNot(contains('close 1')));
          await couch.press(tester, PadButton.back);
          expect(watching.asked.last, 'close 1');
          watching.state.value = const WatchState();
          await tester.pumpAndSettle();
          expect(Couch.selected, startsWith('Racing in the hills'));
          expect(couch.it.calls.joined, isNull);
        });

        testDesktop('someone answers in the chat of a stream', (tester) async {
          await couch.open(tester);
          await stream(tester, couch);
          await couch.go(tester, PadButton.up, 'Racing in the hills');
          await couch.press(tester, PadButton.select);
          couch.it.calls.watching.state.value = WatchState(
            watched: [screenOfMako()],
          );
          await tester.pumpAndSettle();
          await couch.go(tester, PadButton.right, 'Say');
          await couch.press(tester, PadButton.select);
          expect(Couch.selected, 'Nice!');
          await couch.press(tester, PadButton.select);
          final sent = couch.it.api.posted.last;
          expect((sent.body, sent.threadRootId), ('Nice!', 'race'));
          expect(find.text('You wrote "Nice!"'), findsOne);
          await tester.pump(const Duration(seconds: 4));
        });

        testDesktop('someone gets to the normal view and to another server', (
          tester,
        ) async {
          await couch.open(tester);
          await couch.press(tester, PadButton.back);
          expect(Couch.selected, startsWith('Normal view'));
          await couch.go(tester, PadButton.down, 'Another server');
          await couch.press(tester, PadButton.select);
          await couch.go(tester, PadButton.down, 'Garden');
          await couch.press(tester, PadButton.select);
          await Couch.settle(tester);
          expect(couch.it.session.serverId, 's2');
          expect(find.textContaining('No voice channels yet'), findsOne);
          expect(Couch.selected, 'Look again');
          await couch.press(tester, PadButton.back);
          await couch.press(tester, PadButton.select);
          expect(couch.it.settings.interface, isNull);
          expect(find.byType(ChannelList), findsOne);
        });
      },
    );
  }

  group('The big screen', () {
    late Couch couch;
    setUp(() => couch = Couch());

    testDesktop('says why nobody can join a channel', (tester) async {
      await couch.open(tester);
      await couch.go(tester, PadButton.down, 'Raid night');
      expect(Couch.selected, contains('You may not join this one'));
      await couch.press(tester, PadButton.select);
      expect(couch.it.calls.joined, isNull);
      expect(Couch.selected, startsWith('Raid night'));
    });

    testDesktop('opens with the channel that was selected last', (
      tester,
    ) async {
      couch.it.settings.setChoice('big_screen.last.s1', 'room');
      await couch.open(tester);
      expect(Couch.selected, startsWith('Staff room'));
    });

    testDesktop('stops at an edge, and moves on while a direction is held', (
      tester,
    ) async {
      await couch.open(tester);
      await couch.press(tester, PadButton.up);
      expect(Couch.selected, startsWith('Workshop'));
      couch.pads.hold(PadButton.down);
      await tester.pump();
      expect(Couch.selected, startsWith('Lounge'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(Couch.selected, startsWith('Lounge'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(Couch.selected, startsWith('Raid night'));
      await tester.pump(const Duration(seconds: 2));
      expect(Couch.selected, startsWith('Staff room'));
      couch.pads.release(PadButton.down);
      await tester.pumpAndSettle();
    });

    testDesktop('mutes and deafens with one press on every page', (
      tester,
    ) async {
      await couch.open(tester);
      await couch.join(tester, 'Workshop');
      await couch.press(tester, PadButton.mute);
      expect(couch.it.calls.state.value.isMuted, isTrue);
      await couch.press(tester, PadButton.back);
      await couch.press(tester, PadButton.back);
      expect(find.text('Close Null9'), findsOne);
      await couch.press(tester, PadButton.mute);
      expect(couch.it.calls.state.value.isMuted, isFalse);
      await couch.press(tester, PadButton.deafen);
      expect(couch.it.calls.state.value.isDeafened, isTrue);
    });

    testDesktop('has the call beside a question, and never under it', (
      tester,
    ) async {
      await couch.open(tester);
      await couch.join(tester, 'Workshop');
      couch.setPeople([
        Couch.person('ann', 'Ann'),
        Couch.person('tess', 'Tess'),
      ]);
      await tester.pumpAndSettle();
      await couch.go(tester, PadButton.right, 'More');
      await couch.go(tester, PadButton.down, 'Encrypted');
      await couch.press(tester, PadButton.select);
      expect(find.byType(Dialog), findsOne);
      final window = tester.getRect(find.byType(Dialog));
      final leave = tester.getRect(find.text('Leave'));
      expect(window.right, lessThan(leave.left));
      expect(find.text('Leave').hitTestable(), findsOne);
      // From the question, "right" leads to it.
      await couch.go(tester, PadButton.right, 'Encrypted');
      await couch.go(tester, PadButton.down, 'Mute');
      await couch.press(tester, PadButton.select);
      expect(couch.it.calls.state.value.isMuted, isTrue);
      expect(find.byType(Dialog), findsOne);
      await couch.press(tester, PadButton.back);
      expect(find.byType(Dialog), findsNothing);
    });

    testDesktop('keeps what matters over a stream that fills the screen', (
      tester,
    ) async {
      await couch.open(tester);
      await couch.join(tester, 'Lounge');
      couch.it.calls.watching.state.value = WatchState(
        watched: [screenOfMako(streamId: null)],
      );
      couch.it.calls.state.value = couch.it.calls.state.value;
      // As the button in a window of the app does it.
      await stream(tester, couch);
      await couch.press(tester, PadButton.back);
      await couch.go(tester, PadButton.up, 'Racing');
      couch.it.calls.watching.state.value = WatchState(
        watched: [screenOfMako()],
      );
      await couch.press(tester, PadButton.select);
      couch.setPeople(
        [
          Couch.person('ann', 'Ann'),
          Couch.person('vee', 'Vee', isTalking: true),
        ],
        recordings: const [RecordingSign(id: 'r', personId: 'vee:1')],
      );
      await Couch.settle(tester);
      expect(find.textContaining('Vee started recording'), findsOne);
      await couch.press(tester, PadButton.back);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      expect(find.text('Leave').hitTestable(), findsNothing);
      expect(find.text('Vee records'), findsOne);
      expect(find.bySemanticsLabel('Vee talking'), findsOne);
      expect(find.bySemanticsLabel('Opens when you speak'), findsOne);
      await couch.press(tester, PadButton.mute);
      expect(couch.it.calls.state.value.isMuted, isTrue);
      expect(find.bySemanticsLabel('You are muted'), findsWidgets);
      couch.setPeople([
        Couch.person('ann', 'Ann'),
        Couch.person('vee', 'Vee'),
      ], phase: CallPhase.reconnecting);
      await tester.pumpAndSettle();
      expect(find.text('Reconnecting'), findsOne);
      semantics.dispose();
    });

    testDesktop('leads back ten seconds after a stream ended', (tester) async {
      await couch.open(tester);
      await stream(tester, couch);
      await couch.go(tester, PadButton.up, 'Racing');
      final watching = couch.it.calls.watching;
      watching.state.value = WatchState(watched: [screenOfMako()]);
      await couch.press(tester, PadButton.select);
      watching.state.value = WatchState(
        watched: [screenOfMako(phase: WatchPhase.ended, end: WatchEnd.over)],
      );
      await tester.pumpAndSettle();
      expect(Couch.selected, 'Close');
      await tester.pump(const Duration(seconds: 9));
      expect(watching.asked, isNot(contains('close 1')));
      await tester.pump(const Duration(seconds: 2));
      expect(watching.asked.last, 'close 1');
    });

    testDesktop('goes to the next of several streams', (tester) async {
      await couch.open(tester);
      await stream(tester, couch);
      await couch.go(tester, PadButton.up, 'Racing');
      final watching = couch.it.calls.watching;
      watching.state.value = WatchState(
        watched: [
          screenOfMako(),
          screenOfMako(id: 2, name: 'Dax', streamId: 'other'),
        ],
      );
      await couch.press(tester, PadButton.select);
      expect(find.text('picture 1'), findsOne);
      await couch.go(tester, PadButton.right, 'Say');
      await couch.go(tester, PadButton.up, 'Which screen');
      await couch.press(tester, PadButton.right);
      expect(find.text('picture 2'), findsOne);
      expect(watching.preferred, 2);
      await tester.pump(const Duration(seconds: 4));
    });

    testDesktop('is not there before it is ready for everyone', (tester) async {
      couch.it.settings.triesLater = false;
      await couch.open(tester);
      expect(find.byType(ChannelList), findsOne);
    });

    for (final size in const [
      Size(960, 540),
      Size(1280, 800),
      Size(1920, 1080),
      Size(3440, 1440),
    ]) {
      testDesktop('fits a screen of $size, also with large text', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await couch.open(tester, size: size);
        await couch.join(tester, 'Workshop');
        couch.setPeople([
          for (final id in ['ann', 'tess', 'mako', 'vee', 'dax', 'orrin', 'lu'])
            Couch.person(id, 'Somebody called $id', isTalking: true),
        ]);
        await tester.pumpAndSettle();
        expect(find.textContaining('more below'), findsOne);
        await couch.go(tester, PadButton.right, 'Somebody');
        await couch.press(tester, PadButton.back);
        await couch.press(tester, PadButton.back);
        expect(tester.takeException()?.toStringDeep(), isNull);
      });
    }
  });
}
