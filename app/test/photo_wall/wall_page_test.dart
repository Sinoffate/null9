import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/shared_picture.dart';
import 'package:null9/photo_wall/models.dart';
import 'package:null9/photo_wall/wall_viewer.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/timeline_view.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp it;
  final picture = File('test/files/pictures/notes.png').readAsBytesSync();

  setUp(() {
    imageCache
      ..clear()
      ..clearLiveImages();
    it = OpenApp()
      ..settings.isTestVersion = true
      ..settings.triesLater = true
      ..api.serverList = [serverWith(hasWall: true)];
  });

  /// A message with files, all of them on the wall unless [isUp] is false.
  Message post(
    String body, {
    String by = 'tess',
    String putBy = 'mako',
    List<String> files = const ['camp.png'],
    DateTime? at,
    bool isUp = true,
    String channel = 'netcode',
  }) {
    for (final name in files) {
      it.api.contents['$body $name'] = picture;
    }
    return it.api.post(
      channel,
      body,
      by: by,
      at: at ?? DateTime.now(),
      files: [
        for (final name in files)
          SharedFile(id: '$body $name', name: name, size: 9000000),
      ],
      wall: [
        if (isUp)
          for (final name in files)
            WallMark(
              fileId: '$body $name',
              putBy: putBy,
              putByName: people
                  .firstWhere((one) => one.id == putBy)
                  .displayName,
            ),
      ],
    );
  }

  Future<void> openWall(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Memories'));
    it.api.log.clear();
  }

  Future<void> change(
    WidgetTester tester,
    Message message, {
    List<WallMark> wall = const [],
  }) async {
    it.live.event(
      'message_updated',
      it.api.seq + 1,
      message: it.api.markWall(message.id, wall),
    );
    await tester.pumpAndSettle();
  }

  Finder tile(String label) => find.bySemanticsLabel(RegExp(label));

  Finder tiles() =>
      find.byWidgetPredicate((w) => w is Image && w.image is SharedPicture);

  String day(DateTime time) => const [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', //
    'August', 'September', 'October', 'November', 'December',
  ][time.month - 1];

  group('the line above the channels', () {
    testDesktop('is the only one that looks open', (tester) async {
      await openWall(tester);
      final open = tester
          .widgetList<ListButton>(find.byType(ListButton))
          .where((line) => line.isSelected);
      expect(open.map((line) => line.text), ['Memories']);
    });

    testDesktop('is only there with the switch, on a server with a wall', (
      tester,
    ) async {
      await it.open(tester);
      expect(find.text('Memories'), findsOneWidget);
      it.settings.triesLater = false;
      await tester.pumpAndSettle();
      expect(find.text('Memories'), findsNothing);
    });

    testDesktop(
      'is not there for who can only read, until there is a picture',
      (tester) async {
        it.api.serverList = [
          serverWith(ownerId: 'zed', held: {'view_channel'}, hasWall: true),
        ];
        final message = post('camp', isUp: false);
        await it.open(tester);
        expect(find.text('Memories'), findsNothing);
        final wall = [
          WallMark(
            fileId: message.files.single.id,
            putBy: 'mako',
            putByName: 'Mako',
          ),
        ];
        await change(tester, message, wall: wall);
        expect(find.text('Memories'), findsOneWidget);
        await change(tester, message);
        expect(find.text('Memories'), findsNothing);
      },
    );

    testDesktop('is there for who can only read, if there are pictures', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(ownerId: 'zed', held: {'view_channel'}, hasWall: true),
      ];
      post('camp');
      await it.open(tester);
      expect(find.text('Memories'), findsOneWidget);
    });

    testDesktop('is not there in a timeout while the wall is empty', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'zed',
          hasWall: true,
          timedOutUntil: DateTime.now().add(const Duration(hours: 1)),
        ),
      ];
      await it.open(tester);
      expect(find.text('Memories'), findsNothing);
    });

    testDesktop('loads no wall early for who can fill it', (tester) async {
      await it.open(tester);
      expect(it.api.log.where((one) => one.startsWith('wall ')), isEmpty);
    });

    testDesktop('is not there on an older server', (tester) async {
      it.api.serverList = [serverWith()];
      await it.open(tester);
      expect(find.text('Memories'), findsNothing);
    });
  });

  group('the wall', () {
    testDesktop('groups pictures by month', (tester) async {
      final now = DateTime.now();
      final before = DateTime(now.year, now.month - 1, 3, 12);
      post('old', at: before);
      post('new');
      await openWall(tester);
      expect(find.text('${day(now)} ${now.year}'), findsOneWidget);
      expect(find.text('${day(before)} ${before.year}'), findsOneWidget);
      expect(tiles(), findsNWidgets(2));
    });

    testDesktop('says what a picture is to a screen reader', (tester) async {
      final now = DateTime.now();
      post('We made it out');
      await openWall(tester);
      expect(
        tile(
          'Picture by Tess, ${now.day} ${day(now)}, in netcode. We made it out',
        ),
        findsOneWidget,
      );
    });

    testDesktop('has four columns, and two on a phone', (tester) async {
      for (var i = 0; i < 6; i++) {
        post('p$i');
      }
      await openWall(tester);
      double at(int index) => tester.getTopLeft(tiles().at(index)).dy;
      expect(at(3), at(0));
      expect(at(4), greaterThan(at(0)));
    });

    testWidgets('has two columns on a phone', (tester) async {
      for (var i = 0; i < 3; i++) {
        post('p$i');
      }
      await openWall(tester, size: phone);
      double at(int index) => tester.getTopLeft(tiles().at(index)).dy;
      expect(at(1), at(0));
      expect(at(2), greaterThan(at(0)));
    });

    testDesktop('shows a clip as a file', (tester) async {
      post('run', files: ['dax-finds-the-exit.webm']);
      await openWall(tester);
      expect(find.text('dax-finds-the-exit.webm'), findsOneWidget);
      expect(find.text('A clip, 9.0 MB'), findsOneWidget);
      expect(button('Download'), findsOneWidget);
      expect(tiles(), findsNothing);
    });

    testWidgets('never cuts a line of a clip\'s name in half', (tester) async {
      post('run', files: ['dax-finds-the-exit-after-an-hour.webm']);
      await openWall(tester, size: phone);
      final name = tester.renderObject<RenderParagraph>(
        find.text('dax-finds-the-exit-after-an-hour.webm'),
      );
      expect(name.size.height, name.getMaxIntrinsicHeight(name.size.width));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testDesktop('shows the first picture of this day a year ago', (
      tester,
    ) async {
      final now = DateTime.now();
      // There may be no such day.
      if (now.month == 2 && now.day == 29) return;
      final then = DateTime(now.year - 1, now.month, now.day, 12);
      post('cabin', at: then);
      await openWall(tester);
      expect(find.text('A year ago today'), findsOneWidget);
      expect(
        find.text('${then.day} ${day(then)} ${then.year}'),
        findsOneWidget,
      );
      expect(find.text('Tess, in netcode'), findsOneWidget);
    });

    testDesktop('loads older ones while scrolling', (tester) async {
      it.api.wallPage = 24;
      for (var i = 0; i < 60; i++) {
        post('p$i');
      }
      await openWall(tester);
      expect(it.api.log, isEmpty);
      await tester.drag(tiles().first, const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(it.api.log.where((line) => line.startsWith('wall')), isNotEmpty);
    });

    testDesktop('fills the page when a part of it is too short', (
      tester,
    ) async {
      it.api.wallPage = 1;
      for (var i = 0; i < 5; i++) {
        post('p$i');
      }
      await openWall(tester);
      expect(tiles(), findsNWidgets(5));
    });

    testDesktop('changes while it is open', (tester) async {
      final message = post('camp');
      await openWall(tester);
      expect(tiles(), findsOneWidget);
      await change(tester, message);
      expect(tiles(), findsNothing);
      expect(find.text('No pictures here yet'), findsOneWidget);
    });

    testDesktop('hides pictures of a channel that is gone at once', (
      tester,
    ) async {
      post('plan', channel: 'roadmap');
      post('camp');
      await openWall(tester);
      expect(tiles(), findsNWidgets(2));
      final server = it.api.serverList.single;
      it.api.serverList = [
        server.withChannels([
          for (final one in server.channels)
            if (one.id != 'roadmap') one,
        ]),
      ];
      it.live.event('access_changed', it.api.seq + 1);
      await tester.pumpAndSettle();
      expect(tiles(), findsOneWidget);
    });

    testDesktop('explains itself when it is empty', (tester) async {
      await openWall(tester);
      expect(find.text('No pictures here yet'), findsOneWidget);
      expect(find.textContaining('Put on the wall'), findsOneWidget);
    });

    testDesktop('can be loaded again after a problem', (tester) async {
      post('camp');
      await it.open(tester);
      it.api.failure = ApiException.offline;
      await tapOn(tester, find.text('Memories'));
      expect(find.text('The wall could not be loaded'), findsOneWidget);
      it.api.failure = null;
      await tapOn(tester, button('Try again'));
      expect(tiles(), findsOneWidget);
    });

    testDesktop('can load one picture again', (tester) async {
      post('camp');
      post('cave');
      final content = it.api.contents.remove('cave camp.png')!;
      await openWall(tester);
      expect(find.text('Not loaded'), findsOneWidget);
      it.api.contents['cave camp.png'] = content;
      await tapOn(tester, button('Try again'));
      expect(find.text('Not loaded'), findsNothing);
    });
  });

  group('an opened picture', () {
    Future<void> open(WidgetTester tester, String label) async {
      await openWall(tester);
      await tester.tap(tile(label));
      await tester.pumpAndSettle();
    }

    testDesktop('says who posted it, where, when and who put it up', (
      tester,
    ) async {
      post('camp', at: DateTime(2026, 3, 4, 22, 14));
      await open(tester, 'camp');
      final viewer = find.byType(WallViewer);
      expect(
        find.descendant(of: viewer, matching: find.text('Tess')),
        findsOneWidget,
      );
      expect(
        find.textContaining(RegExp('^In netcode, .*Mako put it on the wall')),
        findsOneWidget,
      );
    });

    testDesktop('goes on with the arrow keys, and closes with Escape', (
      tester,
    ) async {
      post('older', by: 'vee');
      post('newer');
      await open(tester, 'newer');
      final viewer = find.byType(WallViewer);
      Finder name(String text) =>
          find.descendant(of: viewer, matching: find.text(text));
      expect(name('Tess'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(name('Vee'), findsOneWidget);
      // The last one.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(name('Vee'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(name('Tess'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
    });

    testWidgets('goes on with a swipe on a phone', (tester) async {
      post('older', by: 'vee');
      post('newer');
      await openWall(tester, size: phone);
      await tester.tap(tile('newer'));
      await tester.pumpAndSettle();
      await tester.fling(
        find.byType(InteractiveViewer),
        const Offset(-200, 0),
        900,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(WallViewer),
          matching: find.text('Vee'),
        ),
        findsOneWidget,
      );
    });

    testDesktop('leads to its message', (tester) async {
      post('camp');
      await open(tester, 'camp');
      await tapOn(tester, button('Show message'));
      expect(find.byType(WallViewer), findsNothing);
      expect(find.byType(TimelineView), findsOneWidget);
    });

    testDesktop('can be taken off, and put back', (tester) async {
      final message = post('camp');
      await open(tester, 'camp');
      await tapOn(tester, button('Take off the wall'));
      expect(it.api.log.last, 'take off ${message.id} camp camp.png');
      expect(find.byType(WallViewer), findsNothing);
      expect(find.text('It is off the wall.'), findsOneWidget);
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log.last, 'put up ${message.id} camp camp.png');
      expect(tiles(), findsOneWidget);
    });

    testDesktop('can be taken off by anyone who is in it', (tester) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'zed',
          held: {'view_channel', 'send_messages'},
          hasWall: true,
        ),
      ];
      final message = post('camp');
      await open(tester, 'camp');
      expect(find.text('Take off the wall'), findsNothing);
      await tapOn(tester, button('It shows me. Take it off'));
      expect(it.api.log.last, 'take off ${message.id} camp camp.png shows me');
      expect(
        find.text('It is off the wall. Nobody can put it back.'),
        findsOneWidget,
      );
      // For a moment, only this person can.
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log.last, 'put up ${message.id} camp camp.png');
    });

    testDesktop('says when someone has done that too often', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'zed', held: {'view_channel'}, hasWall: true),
      ];
      post('camp');
      await open(tester, 'camp');
      it.api.failure = const ApiException(ApiProblem.tooFast, 'Too fast.');
      await tapOn(tester, button('It shows me. Take it off'));
      expect(
        find.textContaining('You can do this again tomorrow.'),
        findsOneWidget,
      );
      expect(find.byType(WallViewer), findsOneWidget);
    });

    testDesktop('leaves the buttons of the call in reach', (tester) async {
      post('camp');
      await open(tester, 'camp');
      expect(find.text('netcode').hitTestable(), findsWidgets);
      expect(find.text('Settings').hitTestable(), findsOneWidget);
    });

    testDesktop('stays with the problem when that does not work', (
      tester,
    ) async {
      post('camp');
      await open(tester, 'camp');
      it.api.failure = ApiException.offline;
      await tapOn(tester, button('Take off the wall'));
      expect(find.byType(WallViewer), findsOneWidget);
      expect(find.text(ApiException.offline.message), findsOneWidget);
    });

    testDesktop('closes when it is taken off by someone else', (tester) async {
      final message = post('camp');
      await open(tester, 'camp');
      await change(tester, message);
      expect(find.byType(WallViewer), findsNothing);
      expect(
        find.text('This picture is no longer on the wall.'),
        findsOneWidget,
      );
    });
  });
}
