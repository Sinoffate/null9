import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/channel_copy/save_copy_dialog.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/permissions/parts.dart' show ActionDialog;
import 'package:null9/permissions/ranks.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';
import 'fake_copy_places.dart';
import 'samples.dart';

ServerDetails _server({
  Set<String> held = const {...all, 'save_copies'},
  bool hasCopies = true,
}) => ServerDetails(
  id: 's1',
  name: 'nullHybrid',
  seq: 100,
  ownerId: 'ann',
  permissions: held,
  hasCopies: hasCopies,
  hasPermissionParts: true,
  roles: roles,
  channels: [
    Channel(
      id: 'netcode',
      name: 'netcode',
      kind: ChannelKind.text,
      permissions: held,
    ),
    Channel(
      id: 'room',
      name: 'Staff room',
      kind: ChannelKind.voice,
      permissions: held,
    ),
  ],
);

void main() {
  late OpenApp app;
  late Directory root;
  late FakeCopyPlaces places;
  setUp(() {
    root = Directory.systemTemp.createTempSync('copy-window');
    app = OpenApp();
    app.copyPlaces = places = FakeCopyPlaces(root);
    app.settings
      ..isTestVersion = true
      ..triesLater = true;
    app.api
      ..serverList = [_server()]
      ..contents.addAll({'a': png, 'b': png})
      ..posted.addAll([
        messageAt(10, DateTime(2024, 3), body: 'Old'),
        messageAt(
          11,
          DateTime.now(),
          files: [SharedFile(id: 'a', name: 'map.png', size: png.length)],
        ),
        messageAt(
          12,
          DateTime.now(),
          files: const [SharedFile(id: 'z', name: 'film.mkv', size: 300000000)],
        ),
      ]);
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// Lets files and other work of the system go on until [found] is there.
  Future<void> until(WidgetTester tester, Finder found) async {
    for (var tries = 0; tries < 200 && found.evaluate().isEmpty; tries++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(found, findsOneWidget);
    await tester.pumpAndSettle();
  }

  Future<void> openMenu(WidgetTester tester, String name) async {
    await tester.tap(
      find.descendant(of: find.byType(ChannelList), matching: find.text(name)),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
  }

  Future<void> openRow(WidgetTester tester) async {
    await openMenu(tester, 'netcode');
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
  }

  Future<void> openWindow(WidgetTester tester) async {
    await app.open(tester);
    await openRow(tester);
    await tapOn(tester, find.widgetWithText(OutlinedButton, 'Save a copy…'));
    await until(tester, find.textContaining('Documents'));
  }

  /// A button of the question whether to throw it away.
  /// The settings of the channel are open behind it.
  Finder asked(String label) => find.descendant(
    of: find.byType(ActionDialog).last,
    matching: find.text(label),
  );

  final save = button('Tell the channel and save');

  testDesktop('says what it is, tells the channel, and saves', (tester) async {
    await openWindow(tester);
    expect(find.text('3 messages, 1 picture'), findsOneWidget);
    expect(
      find.textContaining('100 MB. Leaves out 1 file, 300 MB'),
      findsOneWidget,
    );
    expect(
      find.text('The channel is told first: Ann saved a copy of this channel.'),
      findsOneWidget,
    );
    expect(
      find.text('What someone deletes later stays in your copy.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Anyone who can open the folder can read it. It is not locked.',
      ),
      findsOneWidget,
    );
    expect(app.api.log, isNot(contains('announce copy netcode')));

    await tester.tap(save);
    await until(tester, find.text('Open the folder'));
    expect(app.api.log, contains('announce copy netcode'));
    expect(find.textContaining('1 larger file was left out'), findsOneWidget);
    // The window says it already.
    expect(app.notices.visible, isEmpty);
    await tapOn(tester, button('Open the folder'));
    expect(places.opened.single, contains('netcode, '));
    expect(File('${places.opened.single}/index.html').existsSync(), isTrue);
  });

  testDesktop('goes on without its window, and tells when it is ready', (
    tester,
  ) async {
    app.api.holdFiles = Completer();
    await openWindow(tester);
    await tester.tap(save);
    await until(tester, find.textContaining('3 of 3 messages, 0 of 1 picture'));
    // In the window, and in the settings behind it.
    expect(find.textContaining(RegExp(r'^Saving, \d+%$')), findsNWidgets(2));
    await tapOn(tester, button('Close the window'));
    // It is in the settings of the channel, which are still open.
    expect(find.textContaining(RegExp(r'^Saving, \d+%$')), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Show'), findsOneWidget);
    await tapOn(tester, button('Cancel'));

    app.api.holdFiles!.complete();
    for (var tries = 0; tries < 200 && app.notices.visible.isEmpty; tries++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
    final notice = app.notices.visible.entries.single;
    expect(notice.value.title, 'The copy is ready');
    expect(notice.value.body, 'netcode');
    app.notices.click(notice.key);
    await until(tester, find.text('Open the folder'));
  });

  testDesktop('can be stopped, and thrown away', (tester) async {
    app.api.holdFiles = Completer();
    await openWindow(tester);
    await tester.tap(save);
    await until(tester, find.textContaining('0 of 1 picture'));
    await tester.tap(button('Stop'));
    app.api.holdFiles!.complete();
    await until(tester, find.textContaining(RegExp(r'^Stopped at \d+%$')));
    expect(button('Go on'), findsOneWidget);
    await tapOn(tester, find.text('Throw away'));
    await tapOn(tester, asked('Cancel'));
    expect(places.documents.listSync(), isNotEmpty);
    await tapOn(tester, find.text('Throw away'));
    await tester.tap(asked('Throw away'));
    await until(tester, find.widgetWithText(OutlinedButton, 'Save a copy…'));
    expect(places.documents.listSync(), isEmpty);
  });

  testDesktop('closes its window when a channel is gone and so is the copy', (
    tester,
  ) async {
    app.api.holdFiles = Completer();
    await openWindow(tester);
    await tester.tap(save);
    await until(tester, find.textContaining('0 of 1 picture'));
    app.api
      ..failure = const ApiException(ApiProblem.notFound, 'Not found.')
      ..contents.clear();
    app.api.holdFiles!.complete();
    await until(tester, button('Throw it away'));
    await tapOn(tester, button('Throw it away'));
    await tester.tap(asked('Throw away'));
    await until(tester, find.widgetWithText(OutlinedButton, 'Save a copy…'));
    expect(find.text('Save a copy of netcode'), findsNothing);
    expect(places.documents.listSync(), isEmpty);
  });

  testDesktop('a stopped one fits into a narrow window with large text', (
    tester,
  ) async {
    app.api.holdFiles = Completer();
    await openWindow(tester);
    await tester.tap(save);
    await until(tester, find.textContaining('0 of 1 picture'));
    await tester.tap(button('Stop'));
    app.api.holdFiles!.complete();
    await until(tester, find.textContaining(RegExp(r'^Stopped at \d+%$')));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: Theme.of(tester.element(find.byType(SaveCopyRow))).copyWith(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 260,
              child: tester.widget<SaveCopyRow>(find.byType(SaveCopyRow)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Go on'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testDesktop('asks for days in a small window', (tester) async {
    await openWindow(tester);
    await tapOn(tester, find.text('From a day to a day…'));
    // One over the whole window would cover the call.
    expect(
      tester
          .getSize(
            find
                .descendant(
                  of: find.byType(DateRangePickerDialog),
                  matching: find.byType(Material),
                )
                .first,
          )
          .height,
      lessThan(450),
    );
    final fields = find.descendant(
      of: find.byType(DateRangePickerDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, '03/01/2024');
    await tester.enterText(fields.last, '03/02/2024');
    await tapOn(tester, find.text('OK'));
    await until(tester, find.text('1 message, 0 pictures'));
    expect(find.text('1 March 2024 to 2 March 2024'), findsOneWidget);
  });

  testDesktop('asks before it tells the channel if there is too little room', (
    tester,
  ) async {
    places.free = 20;
    await openWindow(tester);
    expect(find.textContaining('Not enough room there'), findsOneWidget);
    expect(isEnabled(tester, 'Tell the channel and save'), isFalse);
    // It always takes a little for the pages, so this is as much as there can be here.
    places.free = 1 << 30;
    await tapOn(tester, find.text('Without files'));
    await until(tester, find.textContaining('Leaves out 2 files'));
    expect(find.textContaining('Not enough room there'), findsNothing);
    expect(isEnabled(tester, 'Tell the channel and save'), isTrue);
  });

  testDesktop('takes another folder', (tester) async {
    places.picked = Directory('${root.path}/Elsewhere');
    await openWindow(tester);
    await tapOn(tester, find.widgetWithText(OutlinedButton, 'Change'));
    await until(tester, find.textContaining('Elsewhere'));
    await tester.tap(save);
    await until(tester, find.text('Open the folder'));
    expect(places.picked!.listSync(), hasLength(1));
  });

  testDesktop('says that nothing was saved if the channel can not be told', (
    tester,
  ) async {
    app.api.copyFailure = ApiException.offline;
    await openWindow(tester);
    await tester.tap(save);
    await until(tester, find.textContaining('Nothing was saved'));
    app.api.copyFailure = null;
    await tester.tap(button('Try again'));
    await until(tester, find.text('Open the folder'));
  });

  testDesktop('the last year, and a time without messages', (tester) async {
    await openWindow(tester);
    await tester.tap(find.text('The last year'));
    await until(tester, find.text('2 messages, 1 picture'));
    app.api.posted.removeRange(1, 3);
    await tester.tap(find.text('Everything'));
    await until(tester, find.text('1 message, 0 pictures'));
    await tester.tap(find.text('The last year'));
    await until(tester, find.textContaining('No messages from then'));
    expect(isEnabled(tester, 'Tell the channel and save'), isFalse);
  });

  group('is not there', () {
    Future<void> expectNone(WidgetTester tester) async {
      await app.open(tester);
      await openRow(tester);
      expect(find.text('Save a copy'), findsNothing);
    }

    testDesktop('without the permission', (tester) async {
      app.api.serverList = [_server(held: all)];
      await expectNone(tester);
    });
    testDesktop('on an older server', (tester) async {
      app.api.serverList = [_server(hasCopies: false)];
      await expectNone(tester);
    });
    testDesktop('unless the person tries what comes later', (tester) async {
      app.settings.triesLater = false;
      await expectNone(tester);
    });
    testDesktop('for a voice channel', (tester) async {
      await app.open(tester);
      await openMenu(tester, 'Staff room');
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
      expect(find.text('Save a copy'), findsNothing);
    });
  });

  testDesktop('someone who may do nothing else to the channel finds it too', (
    tester,
  ) async {
    app.api.serverList = [
      _server(held: const {'view_channel', 'send_messages', 'save_copies'}),
    ];
    await app.open(tester);
    await openRow(tester);
    expect(find.widgetWithText(OutlinedButton, 'Save a copy…'), findsOneWidget);
    expect(button('Save'), findsNothing);
  });

  testDesktop('the permission is there only for those who try it', (
    tester,
  ) async {
    await app.open(tester);
    Set<String> shown() => {
      for (final part in app.session.permissionRows.each) part.name,
    };
    expect(shown(), contains('save_copies'));
    app.settings.triesLater = false;
    expect(shown(), isNot(contains('save_copies')));
  });

  group('the line in the channel', () {
    setUp(() {
      app.api.posted
        ..clear()
        ..addAll([
          messageAt(20, DateTime(2026, 12, 30, 14), body: 'Hello'),
          messageAt(
            21,
            DateTime(2026, 12, 30, 14, 31),
            body: 'Saved a copy of this channel',
            author: 'Tess',
            isSavedCopy: true,
          ),
        ]);
    });

    testDesktop('is no message', (tester) async {
      await app.open(tester);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(ChannelList),
          matching: find.text('netcode'),
        ),
      );
      expect(find.text('Tess saved a copy of this channel'), findsOneWidget);
      expect(find.byTooltip('Message options'), findsOneWidget);
    });

    testDesktop('is a message without the switch, but nobody can delete it', (
      tester,
    ) async {
      app.settings.triesLater = false;
      await app.open(tester);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(ChannelList),
          matching: find.text('netcode'),
        ),
      );
      expect(find.text('Saved a copy of this channel'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Message options').first);
      expect(find.text('Delete'), findsNothing);
      expect(find.text('Copy text'), findsOneWidget);
    });
  });
}
