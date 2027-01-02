import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/predictions/ask_window.dart';
import 'package:null9/predictions/prediction_card.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/stream_view.dart';
import 'package:null9/screens/voice_view.dart';

import '../permissions/open_app.dart';
import 'samples.dart';

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
    it.api.serverList = [serverWith(hasPredictions: true)];
  });

  final card = find.byType(PredictionCard);
  final sign = find.byType(PredictionSign);
  final unfold = find.descendant(
    of: find.byType(StreamSide),
    matching: find.byIcon(Icons.expand_more),
  );
  final chat = find.descendant(
    of: find.byType(StreamSide),
    matching: find.byType(TextField),
  );

  void lacks(Set<String> gone) => it.api.serverList = [
    serverWith(
      hasPredictions: true,
      ownerId: 'zed',
      held: all.difference({'administrator', ...gone}),
    ),
  ];

  Future<void> hear(WidgetTester tester, Json prediction) async {
    it.live.push({
      'type': 'prediction_changed',
      'server_id': 's1',
      'channel_id': 'room',
      'prediction': prediction,
    });
    await tester.pumpAndSettle();
  }

  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await it.session.joinCall(it.session.channelHere('room')!);
    it.session.selectChannel('room');
    await tester.pumpAndSettle();
  }

  /// Something large stands on the page of the call then.
  Future<void> share(WidgetTester tester) async {
    await it.calls.startShare(
      const ShareSource(id: '0', name: 'Screen 1', kind: ShareKind.screen),
      frameRate: 30,
    );
    await tester.pumpAndSettle();
  }

  group('in a call', () {
    testDesktop('"Activities" asks, and only while none is running', (
      tester,
    ) async {
      await join(tester);
      await tapOn(tester, button('Activities'));
      await tapOn(tester, find.text('Prediction'));
      expect(find.byType(AskWindow), findsOneWidget);
      expect(find.text('Also for my stream'), findsNothing);
      // Nobody has to close it to be silent.
      await tapOn(tester, find.text('Mute'));
      expect(it.calls.state.value.isMuted, isTrue);
      expect(find.byType(AskWindow), findsOneWidget);
      for (final (at, text) in ['Who wins?', 'Red', 'Blue'].indexed) {
        await tester.enterText(
          find
              .descendant(
                of: find.byType(AskWindow),
                matching: find.byType(TextField),
              )
              .at(at),
          text,
        );
      }
      await tester.pumpAndSettle();
      await tapOn(tester, button('Ask'));
      expect(find.byType(AskWindow), findsNothing);
      expect(it.api.log.last, startsWith('ask room {question: Who wins?'));

      await hear(tester, predictionJson());
      await tapOn(tester, button('Activities'));
      expect(find.text('One is running'), findsOneWidget);
    });

    testDesktop('the menu says why someone can not ask', (tester) async {
      lacks({'send_messages'});
      await join(tester);
      await hear(tester, predictionJson());
      expect(
        find.text('You can see how it ends, but not guess.'),
        findsOneWidget,
      );
      expect(find.text('Call it off'), findsOneWidget);
      await hear(
        tester,
        closedJson({
          'ended': {'why': 'called_off', 'returned': true},
        }),
      );
      await tapOn(tester, button('Activities'));
      expect(find.text('You may not write in this channel'), findsOneWidget);
    });

    testDesktop('nothing is there before the release', (tester) async {
      it.settings.triesLater = false;
      await join(tester);
      await hear(tester, predictionJson());
      expect(card, findsNothing);
      expect(button('Activities'), findsNothing);
    });

    testDesktop('an older server has no predictions', (tester) async {
      it.api.serverList = [serverWith()];
      await join(tester);
      await hear(tester, predictionJson());
      expect(card, findsNothing);
      await tapOn(tester, button('Activities'));
      expect(find.text('Dice and turns'), findsOneWidget);
      expect(find.text('Prediction'), findsNothing);
    });

    testDesktop('the card stands above the people', (tester) async {
      await join(tester);
      await hear(tester, predictionJson());
      expect(
        find.descendant(of: find.byType(VoiceView), matching: card),
        findsOneWidget,
      );
      // The panel does not repeat it.
      expect(find.text('Open'), findsNothing);
      await tapOn(tester, find.text('5 to 10 minutes'));
      await tapOn(tester, button('Guess'));
      expect(it.api.log, contains('guess room p1 1 25'));
      await it.session.leaveCall();
      await tester.pumpAndSettle();
      expect(card, findsNothing);
    });

    testDesktop('beside a shared screen it is a sign that opens it', (
      tester,
    ) async {
      await join(tester);
      await hear(tester, predictionJson());
      await share(tester);
      expect(card, findsNothing);
      await tapOn(
        tester,
        find.descendant(of: find.byType(VoiceView), matching: sign),
      );
      expect(card, findsOneWidget);
      await hear(
        tester,
        closedJson({
          'ended': {'why': 'settled', 'right': 1, 'returned': false},
        }),
      );
      await tapOn(tester, find.byTooltip('Put the prediction away'));
      // The window goes with it.
      expect(card, findsNothing);
      expect(sign, findsNothing);
    });

    testDesktop('someone who reads another channel can open it', (
      tester,
    ) async {
      await join(tester);
      await hear(tester, predictionJson());
      it.session.selectChannel('netcode');
      await tester.pumpAndSettle();
      final bar = find.byType(CallBar);
      expect(
        find.descendant(
          of: bar,
          matching: find.textContaining('Prediction, 0:'),
        ),
        findsOneWidget,
      );
      await tapOn(tester, button('Open'));
      expect(card, findsOneWidget);
      await tapOn(tester, find.byTooltip('Close'));
      // Once they have guessed, it takes only a line.
      await hear(
        tester,
        predictionJson({
          'own': {'answer': 1, 'points': 25},
          'points': 75,
        }),
      );
      expect(button('Open'), findsNothing);
      expect(find.descendant(of: bar, matching: sign), findsOneWidget);
      // How it ended is for those who took part.
      await hear(
        tester,
        closedJson({
          'ended': {'why': 'called_off', 'returned': true},
        }),
      );
      expect(find.descendant(of: bar, matching: sign), findsNothing);
    });

    testDesktop('from another server it has the names of its own', (
      tester,
    ) async {
      it.api.serverList = [
        ...it.api.serverList,
        const ServerDetails(id: 's2', name: 'Friday raids', seq: 7),
      ];
      it.api.membersOn['s2'] = const [
        Member(id: 'mako', username: 'mako', displayName: 'Captain'),
      ];
      await join(tester);
      it.session.selectServer('s2');
      await tester.pumpAndSettle();
      await hear(
        tester,
        closedJson({
          'own': {'answer': 1, 'points': 25, 'gets': 50},
          'ended': {
            'why': 'settled',
            'right': 1,
            'returned': false,
            'best': [
              {'user_id': 'tess', 'gained': 60},
              {'user_id': 'ann', 'gained': 25},
            ],
          },
        }),
      );
      await tapOn(tester, sign);
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.text(text));
      expect(inCard('Mako asked'), findsOneWidget);
      expect(inCard('Tess'), findsOneWidget);
      expect(inCard('Ann (you)'), findsOneWidget);
    });

    testDesktop('whoever asked is told that it closed', (tester) async {
      await join(tester);
      it.session.selectChannel('netcode');
      await hear(tester, predictionJson({'started_by': 'ann'}));
      expect(button('Open'), findsNothing);
      await hear(tester, closedJson({'started_by': 'ann'}));
      expect(find.text('What happened?'), findsOneWidget);
      await tapOn(tester, button('Open'));
      await tapOn(tester, find.text('5 to 10 minutes'));
      await tapOn(tester, button('This happened'));
      await tapOn(tester, find.byTooltip('Close'));
      expect(button('Open'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      expect(it.api.log.last, 'settle room p1 1');
    });

    testWidgets('on a phone it stands above the people too', (tester) async {
      await join(tester, size: phone);
      await hear(tester, predictionJson());
      expect(button('Open'), findsOneWidget);
      await tapOn(tester, find.text('In Staff room'));
      expect(button('Open'), findsNothing);
      expect(card, findsOneWidget);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Activities'));
      expect(find.text('One is running'), findsOneWidget);
    });
  });

  group('beside a stream', () {
    ShareDevice device(String user) => ShareDevice(
      identity: '$user:1',
      deviceKey: 'key',
      name: nameOf(user),
      trust: DeviceTrust.notVerified,
    );

    final beside = predictionJson({'in_call': false, 'stream_id': 'hills'});

    Future<void> openStream(
      WidgetTester tester, {
      Size size = desktop,
      String by = 'mako',
    }) async {
      it.api.posted.add(
        Message(
          id: 'hills',
          channelId: 'room',
          seq: 102,
          authorId: by,
          authorName: nameOf(by),
          body: 'Mako digs deeper',
          nonce: 'n',
          createdAt: DateTime.now(),
          isStream: true,
        ),
      );
      await it.open(tester, size: size);
      it.live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': ['ann', 'mako'],
        'calls': <String, Object?>{},
        'streams': {
          'room': {
            'hills': {'user_id': by, 'watch_group': 'g'},
          },
        },
      });
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Streams').first);
      await tapOn(tester, find.byIcon(Icons.chat_bubble_outline).first);
      if (by == 'ann') {
        it.calls.streaming.state.value = const StreamState(
          phase: StreamPhase.live,
          channelId: 'room',
          streamId: 'hills',
          isEncrypted: true,
        );
        it.calls.watching.state.value = WatchState(
          own: OwnShareState(
            channelId: 'room',
            streamId: 'hills',
            viewers: [device('mako')],
          ),
        );
      } else {
        it.calls.watching.state.value = WatchState(
          watched: [
            WatchedShare(
              id: 1,
              channelId: 'room',
              userId: by,
              streamId: 'hills',
              name: nameOf(by),
              phase: WatchPhase.watching,
              sharer: device(by),
              viewers: [device('ann')],
              hasPicture: true,
            ),
          ],
        );
      }
      await tester.pumpAndSettle();
    }

    testDesktop('it stands above the chat, and folds', (tester) async {
      await openStream(tester);
      await tester.enterText(chat, 'No way');
      await hear(tester, beside);
      expect(
        find.descendant(of: find.byType(StreamSide), matching: card),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(chat).dy,
        // With much in it, the card scrolls in its own part.
        greaterThan(
          tester
              .getBottomLeft(
                find
                    .ancestor(
                      of: card,
                      matching: find.byType(SingleChildScrollView),
                    )
                    .first,
              )
              .dy,
        ),
      );
      await tapOn(tester, find.text('Under 5 minutes'));
      await tapOn(tester, button('Guess'));
      expect(it.api.log, contains('guess room p1 0 25'));
      await tapOn(tester, find.byTooltip('Fold the prediction'));
      expect(card, findsNothing);
      // It stays so when there is news.
      await hear(tester, {...beside, 'guessed': 5});
      expect(card, findsNothing);
      await tapOn(tester, unfold);
      expect(card, findsOneWidget);
      expect(find.text('No way'), findsOneWidget);
    });

    testDesktop('with the chat closed, a sign leads to it', (tester) async {
      await openStream(tester);
      await tapOn(tester, find.byTooltip('Close the chat'));
      await hear(tester, beside);
      expect(card, findsNothing);
      await tapOn(tester, sign);
      expect(card, findsOneWidget);
    });

    testWidgets('on a phone it waits as a line, and then takes the chat', (
      tester,
    ) async {
      await openStream(tester, size: phone);
      await tester.enterText(chat, 'No way');
      await hear(tester, beside);
      expect(card, findsNothing);
      expect(chat, findsOneWidget);
      await tapOn(tester, unfold);
      expect(card, findsOneWidget);
      expect(chat, findsNothing);
      await tapOn(tester, find.byTooltip('Fold the prediction'));
      expect(find.text('No way'), findsOneWidget);
    });

    testDesktop('it fits with little height and large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openStream(tester, size: const Size(900, 600));
      await hear(tester, beside);
      await tapOn(tester, unfold);
      expect(card, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testDesktop('whoever streams without a call asks the people who watch', (
      tester,
    ) async {
      await openStream(tester, by: 'ann');
      await tapOn(tester, button('Activities'));
      expect(find.text('For everyone who watches'), findsOneWidget);
      expect(find.text('Dice and turns'), findsNothing);
      await tapOn(tester, find.text('Prediction'));
      expect(
        tester.widget<AskWindow>(find.byType(AskWindow)),
        isA<AskWindow>()
            .having((one) => one.isInCall, 'in the call', isFalse)
            .having((one) => one.streamId, 'stream', 'hills'),
      );
      await tapOn(tester, button('Cancel'));
      await hear(tester, {
        ...closedJson(),
        'in_call': false,
        'stream_id': 'hills',
        'started_by': 'ann',
      });
      expect(find.text('What happened?'), findsOneWidget);
      expect(button('Open'), findsNothing);
      // With the chat closed, the panel about the stream leads to it.
      await tapOn(tester, find.text('netcode').first);
      it.session.closeThread();
      await tester.pumpAndSettle();
      expect(button('Activities'), findsOneWidget);
      await tapOn(tester, button('Open'));
      expect(card, findsOneWidget);
    });

    testDesktop('in a call, the menu of the call has it', (tester) async {
      await openStream(tester, by: 'ann');
      await it.session.joinCall(it.session.channelHere('room')!);
      it.session.selectChannel('room');
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Staff room').first);
      await tapOn(tester, button('Activities'));
      await tapOn(tester, find.text('Prediction'));
      expect(find.text('Also for my stream'), findsOneWidget);
    });
  });
}
