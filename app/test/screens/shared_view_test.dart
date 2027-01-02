import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/screens/pins_view.dart';
import 'package:null9/screens/shared_view.dart';

import '../permissions/open_app.dart';

ServerDetails _server({bool hasPins = true, bool hasSharedList = true}) {
  final server = serverWith(held: const {...all, 'pin_messages'});
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: 'mako',
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    channels: server.channels,
    hasPins: hasPins,
    hasSharedList: hasSharedList,
  );
}

void main() {
  late OpenApp opened;
  var live = 1000;

  setUp(() {
    opened = OpenApp();
    opened.api.serverList = [_server()];
    opened.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  Message post(
    String body, {
    String by = 'tess',
    List<String> files = const [],
    String? root,
  }) => opened.api.post(
    'netcode',
    body,
    by: by,
    root: root,
    files: [
      for (final name in files)
        SharedFile(id: 'f-$name', name: name, size: 212000),
    ],
  );

  /// Everyone hears of [message].
  Future<void> tell(
    WidgetTester tester,
    Message message, {
    String kind = 'message_created',
  }) {
    opened.live.event(kind, ++live, message: message);
    return tester.pumpAndSettle();
  }

  /// What the list asked the server for last.
  String lastAsked() =>
      opened.api.log.lastWhere((line) => line.startsWith('shared netcode'));

  final list = find.byType(SharedView);
  Finder inList(String text) =>
      find.descendant(of: list, matching: find.text(text));
  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    await opened.open(tester, size: size);
    if (size == phone) await tapOn(tester, find.text('netcode'));
    await tapOn(tester, find.byTooltip('Kept here'));
    if (find.text('Files').evaluate().isNotEmpty) {
      await tapOn(tester, find.text('Files'));
    }
  }

  Future<void> pick(WidgetTester tester, String label, String choice) async {
    await tapOn(
      tester,
      find.descendant(
        of: list,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is InputDecorator && widget.decoration.labelText == label,
        ),
      ),
    );
    await tapOn(tester, find.text(choice).last);
  }

  Future<void> typeName(WidgetTester tester, String name) async {
    await tester.enterText(
      find.descendant(of: list, matching: find.byType(TextField)),
      name,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  testDesktop('lists files and links, and leads to their messages', (
    tester,
  ) async {
    post('nothing to see');
    post('[the plan](https://b.example/x) `https://code.example`');
    final notes = post('', by: 'mako', files: ['notes.pdf']);
    await open(tester);
    expect(inList('notes.pdf'), findsOneWidget);
    expect(find.textContaining('File, 212 KB. Mako, '), findsOneWidget);
    expect(inList('the plan'), findsOneWidget);
    expect(find.textContaining('b.example. Tess, '), findsOneWidget);
    expect(inList('https://code.example'), findsNothing);
    expect(
      tester.getTopLeft(inList('notes.pdf')).dy,
      lessThan(tester.getTopLeft(inList('the plan')).dy),
    );

    // Its words don't say where it leads.
    await tapOn(tester, inList('the plan'));
    expect(find.text('Open b.example?'), findsOneWidget);
    await tapOn(tester, find.text('Cancel'));

    await tapOn(tester, find.byTooltip('Options for notes.pdf'));
    expect(find.text('Save'), findsOneWidget);
    await tapOn(tester, find.text('Show in chat'));
    expect(list, findsOneWidget);
    expect(opened.session.channel!.id, notes.channelId);

    await tapOn(tester, find.byTooltip('Options for the plan'));
    expect(find.text('Copy address'), findsOneWidget);
  });

  testDesktop('keeps covered what is a spoiler', (tester) async {
    opened.api.post(
      'netcode',
      'see ||https://a.example/he-dies|| and [this||one||](https://b.example/x) '
          'or https://c.example/open',
      by: 'tess',
      files: const [
        SharedFile(
          id: 'f-end',
          name: 'ending.png',
          size: 212000,
          spoiler: (width: 40, height: 30),
        ),
      ],
    );
    await open(tester);

    void expectCovered() {
      for (final word in ['he-dies', 'a.example', 'b.example', 'ending']) {
        expect(
          find.descendant(of: list, matching: find.textContaining(word)),
          findsNothing,
        );
        expect(find.bySemanticsLabel(RegExp(word)), findsNothing);
      }
      expect(opened.api.log, isNot(contains(contains('f-end'))));
    }

    expectCovered();
    expect(inList('[Spoiler]'), findsNWidgets(3));
    expect(inList('https://c.example/open'), findsOneWidget);
    expect(
      find.textContaining('Picture, 212 KB. Tess, ', findRichText: true),
      findsOneWidget,
    );

    // Nothing in the menu tells more, and a press leads to where it can be opened.
    await tapOn(tester, find.byTooltip('Options for [Spoiler]').first);
    expect(find.text('Show in chat'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(find.text('Copy address'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tapOn(tester, inList('[Spoiler]').first);
    expect(find.byType(Dialog), findsNothing);

    await pick(tester, 'Kind', 'Pictures');
    expectCovered();
    expect(find.byTooltip('Options for [Spoiler]'), findsOneWidget);
    await tapOn(tester, inList('[Spoiler]'));
    expect(find.byType(Dialog), findsNothing);
    expectCovered();
  });

  testDesktop('a kind that is picked while typing keeps the name', (
    tester,
  ) async {
    post('', files: ['notes.pdf', 'map.pdf']);
    await open(tester);
    await tester.enterText(
      find.descendant(of: list, matching: find.byType(TextField)),
      'notes',
    );
    await pick(tester, 'Kind', 'Other files');
    expect(lastAsked(), 'shared netcode files notes');
  });

  testDesktop('looks for a kind, a person and a name', (tester) async {
    post('https://a.example/route', files: ['route.pdf']);
    post('', by: 'mako', files: ['route.png', 'other.zip']);
    await open(tester);
    await pick(tester, 'Kind', 'Other files');
    expect(lastAsked(), 'shared netcode files');
    expect(inList('route.pdf'), findsOneWidget);
    expect(inList('other.zip'), findsOneWidget);
    expect(inList('https://a.example/route'), findsNothing);
    await pick(tester, 'From', 'Tess');
    expect(lastAsked(), 'shared netcode files tess');
    expect(inList('other.zip'), findsNothing);

    await typeName(tester, 'zebra');
    expect(lastAsked(), 'shared netcode files tess zebra');
    expect(find.text('Nothing with this name'), findsOneWidget);
    await tapOn(tester, find.text('Show everything'));
    expect(lastAsked(), 'shared netcode');
    expect(inList('other.zip'), findsOneWidget);
    expect(inList('zebra'), findsNothing);

    await typeName(tester, 'route');
    expect(inList('route.pdf'), findsOneWidget);
    expect(inList('route.png'), findsOneWidget);
    expect(inList('https://a.example/route'), findsOneWidget);
    expect(inList('other.zip'), findsNothing);
  });

  testDesktop('a message with one fitting link does not show the others', (
    tester,
  ) async {
    post('https://a.example/one https://a.example/two');
    await open(tester);
    await typeName(tester, 'TWO');
    expect(inList('https://a.example/two'), findsOneWidget);
    expect(inList('https://a.example/one'), findsNothing);
  });

  testDesktop('follows what is sent, edited and deleted', (tester) async {
    final first = post('', files: ['first.txt']);
    await open(tester);
    await tell(tester, post('', files: ['second.txt']));
    expect(
      tester.getTopLeft(inList('second.txt')).dy,
      lessThan(tester.getTopLeft(inList('first.txt')).dy),
    );
    await tell(tester, post('only text'));
    await opened.api.delete(first.id);
    final gone = opened.api.posted.firstWhere((m) => m.id == first.id);
    await tell(tester, gone, kind: 'message_updated');
    expect(inList('first.txt'), findsNothing);
    expect(inList('second.txt'), findsOneWidget);
  });

  testDesktop('new ones wait while someone is further down', (tester) async {
    for (var n = 0; n < 40; n++) {
      post('', files: ['file $n.txt']);
    }
    await open(tester);
    await tester.drag(inList('file 38.txt'), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tell(tester, post('', files: ['new.txt']));
    expect(inList('new.txt'), findsNothing);
    await tapOn(tester, find.text('1 new'));
    expect(inList('new.txt'), findsOneWidget);
    expect(find.text('1 new'), findsNothing);
  });

  testDesktop('loads more at the end', (tester) async {
    opened.api.sharedPageSize = 15;
    for (var n = 0; n < 40; n++) {
      post('', files: ['file $n.txt']);
    }
    await open(tester);
    int asked() =>
        opened.api.log.where((line) => line == 'shared netcode').length;
    expect(asked(), 1);
    await tester.scrollUntilVisible(
      inList('file 0.txt'),
      400,
      scrollable: find
          .descendant(
            of: find.descendant(of: list, matching: find.byType(ListView)),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(asked(), 3);
  });

  testDesktop('goes on when a page has only links in code', (tester) async {
    opened.api.sharedPageSize = 2;
    post('', files: ['old.txt']);
    for (var n = 0; n < 5; n++) {
      post('`https://a.example`');
    }
    await open(tester);
    expect(inList('old.txt'), findsOneWidget);
  });

  testDesktop('says when it is empty, and when it could not load', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('No files or links yet'), findsOneWidget);
    await tapOn(tester, find.text('Pins'));
    expect(find.byType(PinsView), findsOneWidget);

    post('', files: ['notes.pdf']);
    opened.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
    await tapOn(tester, find.text('Files'));
    expect(
      find.textContaining('The files could not be loaded.', findRichText: true),
      findsOneWidget,
    );
    opened.api.failure = null;
    await tapOn(tester, find.text('Try again'));
    expect(inList('notes.pdf'), findsOneWidget);
  });

  testDesktop('remembers the tab of each channel, and can be wider', (
    tester,
  ) async {
    post('Hello', files: ['notes.pdf']);
    await open(tester);
    await tapOn(tester, find.byTooltip('Make wider'));
    expect(find.byType(MessageTile), findsNothing);
    expect(find.byType(ChoiceChip), findsNWidgets(5));
    expect(tester.getSize(list).width, greaterThan(700));
    await tapOn(tester, find.byTooltip('Make narrower'));
    expect(find.byType(MessageTile), findsOneWidget);
    await tapOn(tester, find.byTooltip('Make wider'));
    await tapOn(tester, find.widgetWithText(TextButton, 'Show in chat'));
    expect(list, findsNothing);
    expect(find.byType(MessageTile), findsOneWidget);

    await tapOn(tester, find.byTooltip('Kept here'));
    expect(list, findsOneWidget);
    expect(tester.getSize(list).width, lessThan(400));
    await tapOn(tester, find.text('roadmap'));
    expect(list, findsNothing);
    await tapOn(tester, find.byTooltip('Kept here'));
    expect(find.byType(PinsView), findsOneWidget);
  });

  testDesktop('closes when the person can no longer see the channel', (
    tester,
  ) async {
    post('', files: ['notes.pdf']);
    await open(tester);
    final server = opened.api.serverList.first;
    opened.api.serverList = [
      server.withChannels([
        ...server.channels.where((channel) => channel.id != 'netcode'),
      ]),
    ];
    opened.live.event('server_updated', ++live);
    await tester.pumpAndSettle();
    expect(list, findsNothing);
    expect(find.text('notes.pdf'), findsNothing);
  });

  testWidgets('on a phone it is a page of its own', (tester) async {
    opened.api.contents['f-a.png'] = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9'
      'awAAAABJRU5ErkJggg==',
    );
    post('', files: ['notes.pdf', 'a.png']);
    await open(tester, size: phone);
    expect(inList('notes.pdf'), findsOneWidget);
    expect(find.byTooltip('Make wider'), findsNothing);
    await pick(tester, 'Kind', 'Pictures');
    expect(find.bySemanticsLabel(RegExp('Picture a.png from Tess')), findsOne);
    await tapOn(tester, find.byTooltip('Back'));
    expect(list, findsNothing);
  });

  testDesktop('the keyboard opens a row and its menu', (tester) async {
    post('[the plan](https://b.example/x)');
    await open(tester);
    Focus.of(tester.element(inList('the plan'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Open b.example?'), findsOneWidget);
  });

  group('has only what is turned on:', () {
    testDesktop('no files without the switch for later', (tester) async {
      opened.settings.triesLater = false;
      await open(tester);
      expect(find.byType(PinsView), findsOneWidget);
      expect(find.text('Files'), findsNothing);
    });

    testDesktop('no files on an older server', (tester) async {
      opened.api.serverList = [_server(hasSharedList: false)];
      await open(tester);
      expect(find.text('Files'), findsNothing);
    });

    testDesktop('files without the pins', (tester) async {
      opened.settings.triesNext = false;
      await open(tester);
      expect(list, findsOneWidget);
      expect(find.text('Pins'), findsNothing);
    });

    testDesktop('nothing at all', (tester) async {
      opened.settings
        ..triesNext = false
        ..triesLater = false;
      await opened.open(tester);
      expect(find.byTooltip('Kept here'), findsNothing);
    });
  });
}
