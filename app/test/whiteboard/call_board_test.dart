import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/cameras/camera_room.dart';
import 'package:null9/cameras/camera_tile.dart';
import 'package:null9/predictions/prediction_card.dart';
import 'package:null9/screens/voice_view.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/whiteboard/board.dart';
import 'package:null9/whiteboard/board_in_call.dart';
import 'package:null9/whiteboard/board_picture.dart';
import 'package:null9/whiteboard/board_surface.dart';
import 'package:null9/whiteboard/board_view.dart';
import 'package:null9/whiteboard/open_board.dart';

import '../permissions/open_app.dart';
import '../predictions/samples.dart' show predictionJson;
import '../voice_input/fake_watcher.dart';
import '../stream_windows/fake_windows.dart';

const _share = CallShare(
  id: 'share-tess',
  name: 'Tess',
  isMine: false,
  isEncrypted: true,
);

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.api.serverList = [
      serverWith(cameraLimits: const CameraLimits(maxCameras: 4)),
    ];
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  final large = find.byType(BoardView);
  final tile = find.byType(BoardTile);

  Future<void> presence(WidgetTester tester, {bool hasBoard = true}) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess'],
      'calls': {
        'room': {'ann': <String, Object>{}, 'tess': <String, Object>{}},
      },
      if (hasBoard)
        'boards': {
          'room': {'id': 'b1', 'name': 'Raid plan'},
        },
    });
    await tester.pumpAndSettle();
  }

  Future<void> join(
    WidgetTester tester, {
    Size size = desktop,
    bool hasBoard = true,
    String name = 'Raid plan',
  }) async {
    if (size != phone) it.watcher = FakeWatcher();
    await it.open(tester, size: size);
    await it.session.joinCall(it.session.channelHere('room')!);
    it.session.selectChannel('room');
    await presence(tester, hasBoard: hasBoard);
    if (hasBoard && it.boards.sockets.isNotEmpty) {
      it.boards
        ..push({
          'type': 'reset',
          'board': {
            'id': 'b1',
            'channel_id': 'room',
            'name': name,
            'opened_by': 'tess',
            'grid': false,
            'kept': false,
            'is_open': true,
            'background': null,
            'created_at': '2026-12-12T18:00:00Z',
          },
        })
        ..push({'type': 'ready'});
      await tester.pumpAndSettle();
    }
  }

  final address = find.textContaining('voice.example.org', findRichText: true);

  testDesktop('its name shows no address while someone streams', (
    tester,
  ) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    final windows = FakeWindows(tester);
    it.streamWindows = StreamWindows(windows);
    await join(tester, name: 'voice.example.org');
    expect(large, findsOneWidget);
    expect(find.text('(address hidden)'), findsOneWidget);
    expect(address, findsNothing);
    await tapOn(tester, find.byTooltip('More'));
    await tapOn(tester, find.text('Change the name…'));
    expect(address, findsNothing);
    await tapOn(tester, button('Cancel'));
    await tapOn(tester, find.byTooltip('Open in its own window'));
    expect(windows.log, ['open (address hidden)']);
    expect(address, findsNothing);
    await tapOn(tester, button('Show it here'));
    it.calls.cameras.all = [
      const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
    ];
    await tester.pumpAndSettle();
    await tapOn(tester, find.byType(CameraTile));
    expect(tile, findsOneWidget);
    expect(find.text('The server can read it'), findsOneWidget);
    expect(address, findsNothing);
    expect(find.bySemanticsLabel(RegExp('voice.example')), findsNothing);
  });

  Future<void> share(WidgetTester tester, List<CallShare> shares) async {
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: it.calls.state.value.people,
      shares: shares,
    );
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester) async {
    await tapOn(tester, button('Activities'));
    await tapOn(tester, find.text('Whiteboard'));
  }

  testDesktop('"Whiteboard" in "Activities" opens a new one', (tester) async {
    await join(tester, hasBoard: false);
    await start(tester);
    expect(find.byType(OpenBoardWindow), findsOneWidget);
    await tapOn(tester, button('Open'));
    expect(it.api.log, contains(startsWith('make board room')));
    await presence(tester);
    expect(large, findsOneWidget);
    expect(find.byType(VoiceView), findsOneWidget);
  });

  testDesktop(
    'the way to a new one leaves the call in reach, also while it opens',
    (tester) async {
      await join(tester, hasBoard: false);
      await start(tester);
      await tester.tap(button('Mute'));
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isMuted, isTrue);
      it.api.holdBoard = Completer();
      await tapOn(tester, button('Open'));
      await tester.tap(button('Deafen'));
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isDeafened, isTrue);
      expect(find.byType(OpenBoardWindow), findsOneWidget);
      it.api.holdBoard!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(OpenBoardWindow), findsNothing);
    },
  );

  testDesktop('a prediction is a sign beside the large board', (tester) async {
    it.api.serverList = [serverWith(hasPredictions: true)];
    await join(tester);
    it.live.push({
      'type': 'prediction_changed',
      'server_id': 's1',
      'channel_id': 'room',
      'prediction': predictionJson(),
    });
    await tester.pumpAndSettle();
    expect(large, findsOneWidget);
    expect(find.byType(PredictionCard), findsNothing);
    final sign = find.descendant(
      of: find.byType(VoiceView),
      matching: find.byType(PredictionSign),
    );
    await tapOn(tester, sign);
    expect(find.byType(PredictionCard), findsOneWidget);
  });

  testDesktop('is not there without the switch for later', (tester) async {
    it.settings.triesLater = false;
    await join(tester);
    expect(large, findsNothing);
    expect(tile, findsNothing);
    expect(it.boards.sockets, isEmpty);
  });

  testDesktop('whoever may not write can only open what is there', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(
        ownerId: 'zed',
        held: all.difference({'administrator', 'send_messages'}),
      ),
    ];
    await join(tester, hasBoard: false);
    await tapOn(tester, button('Activities'));
    bool mayStart() => tester
        .widget<MenuItemButton>(
          find.widgetWithText(MenuItemButton, 'Whiteboard'),
        )
        .enabled;
    expect(mayStart(), isFalse);
    await presence(tester);
    expect(mayStart(), isTrue);
  });

  testDesktop('is the large thing while nothing else is', (tester) async {
    await join(tester);
    expect(large, findsOneWidget);
    expect(
      find.text('Whoever runs this server can read this board'),
      findsOneWidget,
    );
    await presence(tester, hasBoard: false);
    expect(large, findsNothing);
    expect(it.boards.socket.isClosed, isTrue);
  });

  testDesktop('takes no place from a shared screen, and they change places', (
    tester,
  ) async {
    await join(tester, hasBoard: false);
    await share(tester, [_share]);
    await presence(tester);
    expect(large, findsNothing);
    expect(tile, findsOneWidget);
    await tapOn(tester, tile);
    expect(large, findsOneWidget);
    await tapOn(tester, find.text("Tess's screen"));
    expect(large, findsNothing);
    await start(tester);
    expect(large, findsOneWidget);
  });

  testDesktop(
    'stays large when someone starts to share, and with what is being '
    'written',
    (tester) async {
      await join(tester);
      await tapOn(tester, find.byTooltip('Text (T)'));
      await tester.tap(find.byType(BoardSurface));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(of: large, matching: find.byType(TextField)),
        'Nest',
      );
      await share(tester, [_share]);
      expect(large, findsOneWidget);
      expect(find.text('Nest'), findsOneWidget);
      it.calls.cameras.all = [
        const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
      ];
      await tester.pumpAndSettle();
      expect(find.byType(CameraRoom), findsOneWidget);
      expect(find.text('Nest'), findsOneWidget);
    },
  );

  testDesktop('outlives a short break of the connection, with two servers', (
    tester,
  ) async {
    final windows = FakeWindows(tester);
    it.streamWindows = StreamWindows(windows);
    it.api.serverList = [
      ...it.api.serverList,
      const ServerDetails(id: 's2', name: 'Friday raids', seq: 7),
    ];
    await join(tester);
    it.live.ready({'s1': 100, 's2': 7});
    await presence(tester);
    await tester.drag(find.byType(BoardSurface), const Offset(80, 40));
    await tester.pumpAndSettle();
    await tapOn(tester, find.byTooltip('Open in its own window'));
    final connection = it.boards.socket;
    it.live.drop();
    await tester.pump(const Duration(seconds: 30));
    it.live.ready({'s1': 100, 's2': 7});
    await tester.pumpAndSettle();
    it.live.push({
      'type': 'presence',
      'server_id': 's2',
      'online': ['ann'],
      'calls': <String, Object>{},
    });
    // Anything about the call makes it look again.
    await share(tester, [_share]);
    await share(tester, const []);
    expect(windows.opened, hasLength(1));
    expect(connection.isClosed, isFalse);
    await presence(tester);
    expect(windows.opened, hasLength(1));
    expect(it.boards.sockets, hasLength(1));
    await tapOn(tester, button('Show it here'));
    final undo = find.ancestor(
      of: find.byIcon(Icons.undo),
      matching: find.byType(IconButton),
    );
    expect(tester.widget<IconButton>(undo).onPressed, isNotNull);

    // After the next break the server has none any more.
    it.live.drop();
    await tester.pump(const Duration(seconds: 30));
    it.live.ready({'s1': 100, 's2': 7});
    await tester.pumpAndSettle();
    expect(large, findsOneWidget);
    await presence(tester, hasBoard: false);
    expect(large, findsNothing);
    expect(connection.isClosed, isTrue);
  });

  testDesktop('is large again after a large camera is turned off', (
    tester,
  ) async {
    await join(tester);
    it.calls.cameras.all = [
      const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
    ];
    await tester.pumpAndSettle();
    await tapOn(tester, find.byType(CameraTile));
    expect(large, findsNothing);
    expect(tile, findsOneWidget);
    it.calls.cameras.all = const [];
    await tester.pumpAndSettle();
    expect(large, findsOneWidget);
  });

  testDesktop('remembers the color and the width on this device', (
    tester,
  ) async {
    await join(tester);
    await tapOn(tester, find.byTooltip('Color and width: White, medium'));
    await tapOn(tester, find.byTooltip(BoardColour.red.title));
    await tapOn(tester, find.text(BoardWidth.thick.title));
    await presence(tester, hasBoard: false);
    await presence(tester);
    expect(find.byTooltip('Color and width: Red, thick'), findsOneWidget);
  });

  testDesktop('goes into a window of its own, and comes back', (tester) async {
    final windows = FakeWindows(tester);
    it.streamWindows = StreamWindows(windows);
    await join(tester);
    await tapOn(tester, find.byTooltip('Open in its own window'));
    expect(windows.log, ['open Raid plan']);
    expect(large, findsOneWidget);
    await tapOn(tester, button('Show it here'));
    expect(windows.log, ['open Raid plan', 'close']);
    expect(large, findsOneWidget);
    await tapOn(tester, find.byTooltip('Full screen'));
    expect(windows.log.last, 'open Raid plan in full screen');
    windows.askToClose(windows.opened.keys.single);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Full screen'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Open in its own window'));
    await presence(tester, hasBoard: false);
    expect(windows.opened, isEmpty);
  });

  testDesktop('says when the system opens no window', (tester) async {
    final windows = FakeWindows(tester)
      ..failure = PlatformException(code: 'no');
    it.streamWindows = StreamWindows(windows);
    await join(tester);
    await tapOn(tester, find.byTooltip('Open in its own window'));
    expect(find.text("The window couldn't be opened"), findsOneWidget);
    expect(large, findsOneWidget);
  });

  testDesktop('the command line opens it with /board', (tester) async {
    it.settings.interface = 'command_line';
    await join(tester);
    it.session.selectChannel('netcode');
    await tester.pumpAndSettle();
    expect(large, findsNothing);
    await tester.enterText(find.byType(TextField).last, '/board');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(large, findsOneWidget);
  });

  group('kept here', () {
    BoardDetails kept({bool isOpen = false, String name = 'Base layout'}) =>
        BoardDetails(
          id: 'k1',
          channelId: 'room',
          name: name,
          openedBy: 'ann',
          hasGrid: false,
          isKept: true,
          isOpen: isOpen,
          background: null,
          createdAt: DateTime(2026, 12, 12, 18),
        );

    testDesktop('has a button only once a board was kept', (tester) async {
      await join(tester, hasBoard: false);
      expect(find.byTooltip('Kept here'), findsNothing);
      await presence(tester);
      it.api.boardList['k1'] = (kept(), const []);
      await presence(tester, hasBoard: false);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(find.text('Base layout'), findsOneWidget);
    });

    testDesktop('opens one again in the call', (tester) async {
      it.api.boardList['k1'] = (kept(), const []);
      await join(tester, hasBoard: false);
      await share(tester, [_share]);
      await tapOn(tester, find.byTooltip('Kept here'));
      await tapOn(tester, button('Open'));
      expect(it.api.log, contains('open board k1'));
      it.api.boardList['k1'] = (kept(isOpen: true), const []);
      await presence(tester);
      expect(large, findsOneWidget);
      expect(find.byTooltip('Kept here'), findsNothing);
    });

    testDesktop('its windows leave the call in reach', (tester) async {
      it.api.boardList['k1'] = (kept(), const []);
      await join(tester, hasBoard: false);
      await tapOn(tester, find.byTooltip('Kept here'));
      await tapOn(tester, find.byType(BoardPreview));
      await tester.tap(button('Mute'));
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isMuted, isTrue);
      await tapOn(tester, button('Close'));
      await tapOn(tester, find.byTooltip('More about Base layout'));
      await tapOn(tester, find.text('Delete…'));
      await tester.tap(button('Deafen'));
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isDeafened, isTrue);
      expect(find.text('Delete this whiteboard?'), findsOneWidget);
    });

    testDesktop('shows no address while someone streams', (tester) async {
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      it.api.boardList['k1'] = (
        kept(name: 'voice.example.org'),
        [
          {
            'id': 't1',
            'user_id': 'tess',
            'kind': 'text',
            'color': 'white',
            'width': 'medium',
            'points': [100, 100],
            'words': 'Or friends.example.org#Abc123',
          },
        ],
      );
      await join(tester, hasBoard: false);
      await tapOn(tester, find.byTooltip('Kept here'));
      final said = find.bySemanticsLabel(RegExp('example.org'));
      expect(
        find.bySemanticsLabel(RegExp('address hidden.*Or .invite hidden')),
        findsOneWidget,
      );
      expect(address, findsNothing);
      expect(said, findsNothing);
      await tapOn(tester, find.byType(BoardPreview));
      expect(address, findsNothing);
      expect(said, findsNothing);
      await tapOn(tester, button('Close'));
      await tapOn(tester, find.byTooltip('More about (address hidden)'));
      await tapOn(tester, find.text('Delete…'));
      expect(address, findsNothing);
    });

    testDesktop('the side closes with the last one', (tester) async {
      it.api.boardList['k1'] = (kept(), const []);
      await join(tester, hasBoard: false);
      await tapOn(tester, find.byTooltip('Kept here'));
      await tapOn(tester, find.byTooltip('More about Base layout'));
      await tapOn(tester, find.text('Delete…'));
      await tapOn(tester, find.text('Delete it'));
      expect(find.text('Base layout'), findsNothing);
      expect(find.byTooltip('Kept here'), findsNothing);
    });
  });

  group('on a phone', () {
    testWidgets('has a page of its own, with the call below', (tester) async {
      await join(tester, size: phone);
      await tapOn(tester, find.text('In Staff room'));
      expect(large, findsNothing);
      await tapOn(tester, tile);
      expect(large, findsOneWidget);
      expect(find.text('Leave'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Back'));
      expect(large, findsNothing);
      expect(find.byType(VoiceView), findsOneWidget);
      expect(tile, findsOneWidget);
    });

    testWidgets('fills the screen, with the buttons of the call', (
      tester,
    ) async {
      await join(tester, size: phone);
      await tapOn(tester, find.text('In Staff room'));
      await tapOn(tester, tile);
      await tapOn(tester, find.byTooltip('Turn and fill the screen'));
      tester.view.physicalSize = phone.flipped;
      await tester.pumpAndSettle();
      const who = 'Whoever runs this server can read this board';
      expect(find.text(who), findsOneWidget);
      await tapOn(tester, find.byTooltip('Hide the tools'));
      expect(find.byTooltip('Pen (P)'), findsNothing);
      expect(find.text(who), findsOneWidget);
      await tapOn(tester, find.text('Deafen'));
      expect(find.text('Undeafen'), findsOneWidget);
      await tapOn(tester, find.text('Leave'));
      expect(large, findsNothing);
      expect(it.session.callChannel, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('"Activities" leads to it, and it closes with the board', (
      tester,
    ) async {
      await join(tester, size: phone);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Activities'));
      await tapOn(tester, find.text('Whiteboard'));
      expect(large, findsOneWidget);
      it.boards.push({'type': 'closed'});
      await tester.pumpAndSettle();
      expect(large, findsNothing);
      expect(find.byType(VoiceView), findsOneWidget);
    });
  });
}
