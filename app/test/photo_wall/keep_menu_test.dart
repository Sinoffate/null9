import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/photo_wall/models.dart';
import 'package:null9/photo_wall/wall_viewer.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp it;
  final picture = File('test/files/pictures/notes.png').readAsBytesSync();
  const member = {'view_channel', 'send_messages'};

  setUp(() {
    imageCache
      ..clear()
      ..clearLiveImages();
    it = OpenApp()
      ..settings.isTestVersion = true
      ..settings.triesLater = true
      ..api.serverList = [serverWith(hasWall: true)];
  });

  Message post({
    String by = 'tess',
    List<String> files = const ['camp.png'],
    List<WallMark> wall = const [],
  }) {
    for (final name in files) {
      it.api.contents[name] = picture;
    }
    return it.api.post(
      'netcode',
      'We made it out',
      by: by,
      files: [
        for (final name in files) SharedFile(id: name, name: name, size: 1200),
      ],
      wall: wall,
    );
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Message options').last);
    await tester.pumpAndSettle();
  }

  Future<void> openKeep(WidgetTester tester) async {
    await openMenu(tester);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
  }

  const up = WallMark(fileId: 'camp.png', putBy: 'mako', putByName: 'Mako');

  group('putting one up', () {
    testDesktop('works from the menu, and can be undone', (tester) async {
      final message = post();
      await it.open(tester);
      await openKeep(tester);
      await tapOn(tester, find.text('Put on the wall'));
      expect(it.api.log.last, 'put up ${message.id} camp.png');
      expect(find.text('It is on the wall now. Tess is told.'), findsOneWidget);
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log.last, 'take off ${message.id} camp.png');
      await openKeep(tester);
      expect(find.text('Put on the wall'), findsOneWidget);
    });

    testDesktop('takes all pictures of the message', (tester) async {
      final message = post(files: ['a.png', 'notes.txt', 'b.webm']);
      await it.open(tester);
      await openKeep(tester);
      await tapOn(tester, find.text('Put on the wall'));
      expect(it.api.log.last, 'put up ${message.id} a.png b.webm');
      expect(
        find.text('They are on the wall now. Tess is told.'),
        findsOneWidget,
      );
    });

    testDesktop('tells nobody about their own picture', (tester) async {
      post(by: 'ann');
      await it.open(tester);
      await openKeep(tester);
      await tapOn(tester, find.text('Put on the wall'));
      expect(find.text('It is on the wall now.'), findsOneWidget);
    });

    testDesktop('takes one of several from the opened picture', (tester) async {
      final message = post(files: ['a.png', 'b.png']);
      await it.open(tester);
      // Pictures only load in real time.
      final picture = find.bySemanticsLabel(RegExp('Picture b.png'));
      for (var i = 0; i < 20 && picture.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.tap(picture);
      await tester.pumpAndSettle();
      await tapOn(tester, button('Put on the wall'));
      expect(it.api.log.last, 'put up ${message.id} b.png');
      await tapOn(tester, button('Take off the wall'));
      expect(it.api.log.last, 'take off ${message.id} b.png');
      expect(button('Put on the wall'), findsOneWidget);
    });
  });

  group('is not offered', () {
    testDesktop('for a message without a picture', (tester) async {
      post(files: ['notes.txt']);
      await it.open(tester);
      await openMenu(tester);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Keep'), findsNothing);
    });

    testDesktop('without the switch', (tester) async {
      it.settings.triesLater = false;
      post();
      await it.open(tester);
      await openMenu(tester);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Keep'), findsNothing);
    });

    testDesktop('to someone who may not write there', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'zed', held: {'view_channel'}, hasWall: true),
      ];
      post();
      await it.open(tester);
      await openMenu(tester);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Keep'), findsNothing);
    });

    testDesktop('in a timeout', (tester) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'zed',
          held: member,
          hasWall: true,
          timedOutUntil: DateTime.now().add(const Duration(hours: 1)),
        ),
      ];
      post();
      await it.open(tester);
      await openMenu(tester);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Keep'), findsNothing);
    });

    testDesktop('once its poster took it off', (tester) async {
      post(wall: const [WallMark(fileId: 'camp.png', isUp: false)]);
      await it.open(tester);
      await openMenu(tester);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Keep'), findsNothing);
    });

    testDesktop('to anyone once someone in it took it off', (tester) async {
      post(
        by: 'ann',
        wall: const [
          WallMark(fileId: 'camp.png', isUp: false, isForGood: true),
        ],
      );
      await it.open(tester);
      await openKeep(tester);
      expect(find.text('Save as a short command'), findsOneWidget);
      expect(find.text('Put on the wall'), findsNothing);
    });

    testDesktop('but its poster can put it back', (tester) async {
      post(
        by: 'ann',
        wall: const [WallMark(fileId: 'camp.png', isUp: false)],
      );
      await it.open(tester);
      await openKeep(tester);
      expect(find.text('Put on the wall'), findsOneWidget);
    });
  });

  group('one that is up', () {
    testDesktop('shows on the wall from the menu', (tester) async {
      post(wall: const [up]);
      await it.open(tester);
      await openKeep(tester);
      expect(find.text('Put on the wall'), findsNothing);
      await tapOn(tester, find.text('Show on the wall'));
      expect(find.byType(WallViewer), findsOneWidget);
      await tester.tap(find.byTooltip('Close picture'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close memories'), findsOneWidget);
    });

    testDesktop('comes off from the menu', (tester) async {
      final message = post(wall: const [up]);
      await it.open(tester);
      await openKeep(tester);
      await tapOn(tester, find.text('Take off the wall'));
      expect(it.api.log.last, 'take off ${message.id} camp.png');
    });

    testDesktop('comes off only by who may do that', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'zed', held: member, hasWall: true),
      ];
      post(wall: const [up]);
      await it.open(tester);
      await openKeep(tester);
      expect(find.text('Show on the wall'), findsOneWidget);
      expect(find.text('Take off the wall'), findsNothing);
    });

    testDesktop('comes off by who put it up', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'zed', held: member, hasWall: true),
      ];
      post(
        wall: const [
          WallMark(fileId: 'camp.png', putBy: 'ann', putByName: 'Ann'),
        ],
      );
      await it.open(tester);
      await openKeep(tester);
      expect(find.text('Take off the wall'), findsOneWidget);
    });
  });

  group('being told', () {
    late Message message;
    setUp(() => message = post(by: 'ann', wall: const [up]));

    PutUpPicture news({String file = 'camp.png'}) => PutUpPicture(
      serverId: 's1',
      channelId: 'netcode',
      messageId: message.id,
      file: SharedFile(id: file, name: file, size: 1200),
      putBy: 'mako',
      putByName: 'Mako',
    );

    Future<void> hear(WidgetTester tester, List<PutUpPicture> news) async {
      it.api.wallNewsList = news;
      it.live.push({'type': 'wall_news'});
      await tester.pumpAndSettle();
    }

    final told = find.textContaining('Mako put your picture on the wall.');

    testDesktop('happens in the app, once', (tester) async {
      await it.open(tester);
      await hear(tester, [news()]);
      expect(told, findsOneWidget);
      expect(
        find.textContaining('Everyone who can see netcode'),
        findsOneWidget,
      );
      await tapOn(tester, button('Fine'));
      expect(it.api.log.last, 'saw camp.png');
      expect(told, findsNothing);
    });

    testDesktop('also happens at the next start', (tester) async {
      it.api.wallNewsList = [news()];
      await it.open(tester);
      expect(told, findsOneWidget);
    });

    testDesktop('lets them take it off', (tester) async {
      await it.open(tester);
      await hear(tester, [news()]);
      await tapOn(tester, button('Take it off'));
      expect(it.api.log.last, 'take off ${message.id} camp.png');
      expect(told, findsNothing);
      expect(it.api.posted.last.wall.single.isUp, isFalse);
    });

    testDesktop('counts the pictures of one message', (tester) async {
      await it.open(tester);
      await hear(tester, [news(), news(file: 'b.png')]);
      expect(
        find.textContaining('Mako put 2 of your pictures on the wall.'),
        findsOneWidget,
      );
    });

    testDesktop('waits while streamer mode holds things back', (tester) async {
      await it.open(tester);
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      await hear(tester, [news()]);
      expect(told, findsNothing);
      StreamerMode.setUse(it.settings, StreamerModeUse.never);
      await tester.pumpAndSettle();
      expect(told, findsOneWidget);
    });

    testWidgets('fits on a phone', (tester) async {
      await it.open(tester, size: phone);
      await hear(tester, [news()]);
      expect(told, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testDesktop('comes as a notification to who looks elsewhere', (
      tester,
    ) async {
      await it.open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await hear(tester, [news()]);
      expect(
        it.notices.visible.values.single.title,
        'Mako put your picture on the wall of nullHybrid',
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await tapOn(tester, button('Fine'));
      expect(it.notices.visible, isEmpty);
    });

    testDesktop('sends no notification to who looks at Null9', (tester) async {
      await it.open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await hear(tester, [news()]);
      expect(it.notices.visible, isEmpty);
    });
  });
}
