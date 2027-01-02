import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/files/file_picker.dart';
import 'package:null9/files/file_saver.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/files/photo_details.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/whiteboard/board_picture.dart';
import 'package:null9/whiteboard/kept_boards.dart';
import 'package:null9/whiteboard/open_board.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';
import '../voice_input/fake_microphone.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late Session session;
  late _Picker picker;
  late List<BoardDetails> opened;

  setUp(() {
    api = FakeNull9Api();
    live = FakeLive();
    picker = _Picker();
    opened = [];
    session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: FakeNull9Api.ann,
      connectLive: live.connect,
      voice: voiceFor(FakeCallService(), test: FakeTest()),
      onEnded: (_) {},
    );
  });

  void check(String what, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(what, (tester) async {
        tester.view
          ..physicalSize = const Size(1200, 1400)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        session.start();
        await tester.pump();
        live.ready({'s1': 100});
        await tester.pump();
        await body(tester);
        await tester.pumpWidget(const SizedBox());
        session.dispose();
        await tester.pump(const Duration(seconds: 10));
      });

  Channel workshop([Set<String> permissions = FakeNull9Api.everything]) =>
      Channel(
        id: 'workshop',
        name: 'Workshop',
        kind: ChannelKind.voice,
        permissions: permissions,
      );

  void keep(String id, String name, {String openedBy = 'ann'}) =>
      api.boardList[id] = (
        BoardDetails(
          id: id,
          channelId: 'workshop',
          name: name,
          openedBy: openedBy,
          hasGrid: false,
          isKept: true,
          isOpen: false,
          background: null,
          createdAt: DateTime(2026, 12, 12, 18),
        ),
        [
          {
            'id': 't$id',
            'user_id': openedBy,
            'kind': 'text',
            'color': 'red',
            'width': 'thin',
            'points': [100, 100],
            'words': 'Nest',
          },
        ],
      );

  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: child is KeptBoards
              ? child
              : SingleChildScrollView(child: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('opening', () {
    Future<void> open(WidgetTester tester) async {
      await show(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => OpenBoardWindow(
                session: session,
                channel: workshop(),
                onOpened: opened.add,
                picker: picker,
              ),
            ),
            child: const Text('Whiteboard'),
          ),
        ),
      );
      await tester.tap(find.text('Whiteboard'));
      await tester.pumpAndSettle();
    }

    PickedFile photo([String name = 'cave-map.jpg']) {
      final bytes = File('test/files/pictures/plain.jpg').readAsBytesSync();
      return (name: name, size: bytes.length, read: (_) => Stream.value(bytes));
    }

    check('an empty board is one press away', (tester) async {
      await open(tester);
      expect(
        find.textContaining('Whoever runs this server can read this board'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pumpAndSettle();
      expect(api.log.last, 'make board workshop Board');
      expect(opened.single.name, 'Board');
      expect(find.byType(OpenBoardWindow), findsNothing);
    });

    check('starts with a picture, named after it, and a grid', (tester) async {
      await open(tester);
      picker.file = photo();
      await tester.tap(find.text('A picture…'));
      await tester.pumpAndSettle();
      expect(find.text('cave-map'), findsOneWidget);
      await tester.tap(find.byType(SwitchListTile));
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pumpAndSettle();
      expect(api.log, contains('make board workshop cave-map'));
      final (board, _) = api.boardList.values.single;
      expect(board.hasGrid, isTrue);
      expect(
        api.contents[board.background],
        removePhotoDetails(
          File('test/files/pictures/plain.jpg').readAsBytesSync(),
        ),
      );
    });

    check('does not tell when a picture was taken', (tester) async {
      await open(tester);
      picker.file = photo('IMG_20270102_153012.jpg');
      await tester.tap(find.text('A picture…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pumpAndSettle();
      expect(opened.single.name, 'Board');
    });

    check('keeps a name that was typed', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'Raid plan');
      picker.file = photo();
      await tester.tap(find.text('A picture…'));
      await tester.pumpAndSettle();
      expect(find.text('Raid plan'), findsOneWidget);
    });

    Future<void> cancelWhileItOpens(WidgetTester tester) async {
      await open(tester);
      api.holdBoard = Completer();
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pump();
      expect(api.boardList, isNotEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(OpenBoardWindow), findsNothing);
    }

    check('takes it back after "Cancel" while it opens', (tester) async {
      await cancelWhileItOpens(tester);
      api.holdBoard!.complete();
      await tester.pumpAndSettle();
      expect(api.boardList, isEmpty);
      expect(opened, isEmpty);
    });

    check('says so when "Cancel" came too late', (tester) async {
      await cancelWhileItOpens(tester);
      api
        ..failure = const ApiException(ApiProblem.offline, 'No connection.')
        ..holdBoard!.complete();
      await tester.pumpAndSettle();
      api.failure = null;
      expect(
        find.text("The whiteboard couldn't be closed again. No connection."),
        findsOneWidget,
      );
    });

    check('stays open with the reason when it does not work', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), '  ');
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pumpAndSettle();
      expect(find.text('Give it a name.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Raid plan');
      api.failure = const ApiException(ApiProblem.conflict, 'Another is open.');
      await tester.tap(find.widgetWithText(FilledButton, 'Open'));
      await tester.pumpAndSettle();
      api.failure = null;
      expect(find.text('Another is open.'), findsOneWidget);
      expect(opened, isEmpty);
    });
  });

  group('kept', () {
    late int deleted;
    setUp(() => deleted = 0);

    Future<void> list(WidgetTester tester, [Channel? channel]) async => show(
      tester,
      KeptBoards(
        session: session,
        channel: channel ?? workshop(),
        boards: await api.boards('workshop'),
        onDeleted: () async => deleted++,
        onOpened: opened.add,
        saver: _Saver(),
      ),
    );

    check('boards show what is on them', (tester) async {
      keep('k1', 'Raid plan');
      keep('k2', 'Base layout', openedBy: benId);
      await list(tester);
      expect(find.byType(BoardPreview), findsNWidgets(2));
      expect(
        find.bySemanticsLabel('Whiteboard Raid plan, Nest'),
        findsOneWidget,
      );
      expect(find.textContaining('Opened by Ben'), findsOneWidget);
      // Nobody is in the call.
      expect(find.text('Open'), findsNothing);
      await tester.tap(find.byType(BoardPreview).first);
      await tester.pumpAndSettle();
      expect(find.byType(BoardPreview), findsNWidgets(3));
    });

    check('boards open again for people in the call', (tester) async {
      keep('k1', 'Raid plan');
      await session.joinCall(workshop());
      await list(tester);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(opened.single.id, 'k1');
      expect(api.log, contains('open board k1'));
    });

    check('boards wait while another is open', (tester) async {
      keep('k1', 'Raid plan');
      await session.joinCall(workshop());
      live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': ['ann'],
        'calls': <String, Object>{},
        'boards': {
          'workshop': {'id': 'b', 'name': 'Now'},
        },
      });
      await tester.pump();
      await list(tester);
      await tester.tap(find.text('Open'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
    });

    check('boards go only after a question', (tester) async {
      keep('k1', 'Raid plan');
      await list(tester);
      Future<void> ask() async {
        await tester.tap(find.byTooltip('More about Raid plan'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete…'));
        await tester.pumpAndSettle();
      }

      await ask();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.boardList, isNotEmpty);
      expect(deleted, 0);
      await ask();
      await tester.tap(find.text('Delete it'));
      await tester.pumpAndSettle();
      expect(api.boardList, isEmpty);
      expect(deleted, 1);
    });

    check('boards of others can only be saved', (tester) async {
      keep('k1', 'Raid plan', openedBy: benId);
      await list(
        tester,
        workshop({'view_channel', 'send_messages', 'connect'}),
      );
      await tester.tap(find.byTooltip('More about Raid plan'));
      await tester.pumpAndSettle();
      expect(find.text('Save as a picture…'), findsOneWidget);
      expect(find.text('Delete…'), findsNothing);
    });
  });
}

class _Picker implements FilePicker {
  PickedFile? file;

  @override
  Future<List<PickedFile>> pick() async => [?file];
}

class _Saver implements FileSaver {
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
