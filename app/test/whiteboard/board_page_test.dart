import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/files/photo_details.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/whiteboard/board_page.dart';
import 'package:null9/whiteboard/board_room.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';
import '../voice_input/fake_microphone.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive server;
  late Session session;
  late BoardRoom room;
  late int closed;
  late _Picker picker;
  BoardDetails? board;

  Json details({
    String name = 'Raid plan',
    String openedBy = 'ann',
    bool isKept = false,
    String? background,
  }) => {
    'id': 'b1',
    'channel_id': 'workshop',
    'name': name,
    'opened_by': openedBy,
    'grid': false,
    'kept': isKept,
    'is_open': true,
    'background': background,
    'created_at': '2026-12-12T18:00:00Z',
  };

  setUp(() {
    api = FakeNull9Api();
    server = FakeLive();
    closed = 0;
    picker = _Picker();
    board = BoardDetails.fromJson(details());
    api.boardList['b1'] = (board!, const []);
  });

  /// Closes the board within the test, because its timers belong to that.
  void check(String what, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(what, (tester) async {
        await body(tester);
        await tester.pumpWidget(const SizedBox());
        room.dispose();
        session.dispose();
        await tester.pump(const Duration(seconds: 10));
      });

  Future<void> open(
    WidgetTester tester, {
    String openedBy = 'ann',
    bool isKept = false,
    String? background,
    Set<String> permissions = const {
      'view_channel',
      'send_messages',
      'connect',
    },
  }) async {
    tester.view
      ..physicalSize = const Size(1200, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api.serverList = [
      for (final it in api.serverList)
        it.withChannels([
          Channel(
            id: 'workshop',
            name: 'Workshop',
            kind: ChannelKind.voice,
            permissions: permissions,
          ),
        ]),
    ];
    final live = FakeLive();
    session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: FakeNull9Api.ann,
      connectLive: live.connect,
      connectBoard: (id) {
        expect(id, 'b1');
        return server.connect();
      },
      voice: voiceFor(FakeCallService(), test: FakeTest()),
      onEnded: (_) {},
    )..start();
    await tester.pump();
    live.ready({'s1': 100});
    await tester.pump();
    room = BoardRoom(
      session: session,
      boardId: 'b1',
      channelId: 'workshop',
      onClosed: () => closed++,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: BoardPage(room: room, picker: picker),
        ),
      ),
    );
    await tester.pump();
    server
      ..push({
        'type': 'reset',
        'board': details(
          openedBy: openedBy,
          isKept: isKept,
          background: background,
        ),
      })
      ..push({'type': 'ready'});
    await tester.pump();
    await tester.pump();
  }

  Future<void> choose(WidgetTester tester, String line) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(line));
    await tester.pumpAndSettle();
  }

  check('opens a board under its name', (tester) async {
    await open(tester);
    expect(find.text('Raid plan'), findsOneWidget);
    expect(find.byTooltip('Pen (P)'), findsOneWidget);
    server.push({'type': 'details', 'board': details(name: 'Boss')});
    await tester.pump();
    expect(find.text('Boss'), findsOneWidget);
  });

  check('someone who may not write only looks', (tester) async {
    await open(tester, permissions: {'view_channel', 'connect'});
    expect(find.byTooltip('Pen (P)'), findsNothing);
    expect(find.text('Keep'), findsNothing);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsOneWidget);
    expect(find.text('Save as a picture…'), findsOneWidget);
  });

  check('keeps a board, once', (tester) async {
    await open(tester, openedBy: benId);
    await tester.tap(find.text('Keep'));
    await tester.pump();
    expect(api.log, contains('keep board b1'));
    server.push({'type': 'details', 'board': details(isKept: true)});
    await tester.pump();
    expect(find.text('Keep'), findsNothing);
    expect(find.text('Kept'), findsOneWidget);
  });

  check('others may not manage it, unless they may delete messages', (
    tester,
  ) async {
    await open(tester, openedBy: benId);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.byType(MenuItemButton), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    server.push({'type': 'details', 'board': details()});
    await tester.pump();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Clear the board…'), findsOneWidget);
    expect(find.text('Close the board for everyone…'), findsOneWidget);
  });

  check('changes the name and the grid', (tester) async {
    await open(tester);
    await choose(tester, 'Change the name…');
    await tester.enterText(find.byType(TextField), '  Boss ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.log, contains('change board b1 Boss'));
    expect(find.byType(TextField), findsNothing);
    await choose(tester, 'Show a grid');
    expect(api.log, contains('change board b1 true'));
  });

  check('asks before it closes what nobody kept', (tester) async {
    await open(tester);
    await choose(tester, 'Close the board for everyone…');
    expect(find.text('Close the board?'), findsOneWidget);
    // Whatever stands around the board can still be used, such as the button to mute.
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.boardList, isNotEmpty);
    await choose(tester, 'Close the board for everyone…');
    await tester.tap(find.text('Close it'));
    await tester.pumpAndSettle();
    expect(api.boardList, isEmpty);
    server.push({'type': 'closed'});
    await tester.pump();
    expect(closed, 1);
  });

  check('closes a kept one without a question', (tester) async {
    await open(tester, isKept: true);
    await choose(tester, 'Close the board for everyone');
    expect(api.log, contains('close board b1'));
  });

  check('says why the server refused something', (tester) async {
    await open(tester);
    server.push({'type': 'refused', 'id': 'c', 'reason': 'too_much'});
    await tester.pump();
    expect(find.text('Slow down for a moment'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Slow down for a moment'), findsNothing);
  });

  check('says when the server did not do it', (tester) async {
    await open(tester, openedBy: benId);
    api.failure = ApiException.offline;
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    expect(find.text(ApiException.offline.message), findsOneWidget);
    api.failure = null;
  });

  check('says when its picture can not be shown, and tries again', (
    tester,
  ) async {
    api.contents['f1'] = [1, 2, 3];
    await open(tester, background: 'f1');
    await tester.pumpAndSettle();
    expect(find.text('The picture could not be loaded'), findsOneWidget);
    expect(find.byTooltip('Pen (P)'), findsOneWidget);
    final before = api.log.length;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(api.log.skip(before), contains(contains('f1')));
  });

  check('takes no picture that is something else', (tester) async {
    await open(tester);
    picker.file = (
      name: 'map.gif',
      size: 3,
      read: (_) => Stream.value([1, 2, 3]),
    );
    await choose(tester, 'Change the picture behind it…');
    expect(
      find.text('That is not a PNG, JPEG or WebP picture of up to 10 MB.'),
      findsOneWidget,
    );
    expect(api.log.where((line) => line.contains('background')), isEmpty);
  });

  check('uploads a picture without its details', (tester) async {
    await open(tester);
    final photo = File('test/files/pictures/plain.jpg').readAsBytesSync();
    picker.file = (
      name: 'IMG_20260704_home.jpg',
      size: photo.length,
      read: (_) => Stream.value(photo),
    );
    await choose(tester, 'Change the picture behind it…');
    expect(api.log.last, startsWith('board background b1 '));
    expect(api.announced.values.single.name, 'picture.jpeg');
    expect(api.contents.values.single, removePhotoDetails(photo));
    expect(api.contents.values.single.length, lessThan(photo.length));
  });
}

class _Picker implements FilePicker {
  PickedFile? file;

  @override
  Future<List<PickedFile>> pick() async => [?file];
}
