import 'package:camera_background/camera_background.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/cameras/camera_choices.dart';
import 'package:null9/cameras/camera_room.dart';
import 'package:null9/cameras/camera_tile.dart';
import 'package:null9/interfaces/command_line_interface.dart';

import '../fake_cameras.dart';
import '../permissions/open_app.dart';

const _held = {...all, 'use_camera', 'limit_shares'};

/// A tooltip that a screen reader does not say, because the words are there already.
Finder _tip(String message) =>
    find.byWidgetPredicate((w) => w is Tooltip && w.message == message);

void main() {
  late OpenApp it;
  FakeCameras cameras() => it.calls.cameras;

  Channel den({Set<String> may = _held, bool isCameraStoppedHere = false}) =>
      Channel(
        id: 'den',
        name: 'den',
        kind: ChannelKind.voice,
        permissions: may,
        isCameraStoppedHere: isCameraStoppedHere,
      );

  void serve(
    Channel channel, {
    CameraLimits? limits = const CameraLimits(maxCameras: 10),
  }) => it.api.serverList = [
    ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      ownerId: 'ann',
      permissions: _held,
      roles: roles,
      channels: [channel],
      cameraLimits: limits,
    ),
  ];

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    serve(den());
  });

  CallPerson person(
    String id, {
    bool isTalking = false,
    bool isMuted = false,
  }) => CallPerson(
    id: id == 'ann' ? 'me' : '$id:pc',
    name: '${id[0].toUpperCase()}${id.substring(1)}',
    isMe: id == 'ann',
    isMuted: isMuted,
    isEncrypted: true,
    isTalking: isTalking,
  );

  void people(List<CallPerson> people, {List<CallShare> shares = const []}) =>
      it.calls.state.value = CallState(
        phase: CallPhase.inCall,
        people: people,
        shares: shares,
      );

  void presence({bool isOn = false, bool isStopped = false}) => it.live.push({
    'type': 'presence',
    'server_id': 's1',
    'online': <String>['ann', 'tess'],
    'calls': {
      'den': {
        'ann': <String, Object>{'sharing_screen': false},
        'tess': {
          'sharing_screen': false,
          'has_camera_on': isOn,
          'camera_stopped': isStopped,
        },
      },
    },
  });

  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.text('den').first);
    await it.session.joinCall(it.session.server!.channels.first);
    await tester.pumpAndSettle();
    people([person('ann'), person('tess'), person('mako')]);
    presence();
    await tester.pumpAndSettle();
    cameras().done.clear();
  }

  CallCamera tess([CameraSign sign = CameraSign.shown]) =>
      CallCamera(personId: 'tess:pc', isMine: false, sign: sign);
  final tiles = find.byType(CameraTile);
  Finder pictureOf(String id) => find.byKey(ValueKey('camera of $id'));
  Finder tileOf(String id) => find.ancestor(of: pictureOf(id), matching: tiles);
  final window = find.text('Your camera');
  final close = find.byTooltip('Close');

  group('The own camera', () {
    testDesktop('is on only after the person saw it and said so', (
      tester,
    ) async {
      await join(tester);
      await tapOn(tester, button('Camera'));
      expect(window, findsOneWidget);
      expect(find.text('Only you see this'), findsOneWidget);
      expect(cameras().done, ['open one normal']);
      expect(cameras().isOn, isFalse);
      // Enter opens the choice of cameras, and sends nothing.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(cameras().isOn, isFalse);
      await tapOn(tester, find.text('Other camera').last);
      expect(cameras().done, ['open one normal', 'close', 'open two normal']);
      expect(it.settings.cameraId, 'two');

      await tapOn(tester, button('Turn on camera'));
      expect(window, findsNothing);
      expect(cameras().isOn, isTrue);
      expect(find.text('Others see you'), findsOneWidget);
      expect(button('Camera'), findsNothing);

      await tapOn(tester, button('Stop camera'));
      expect(cameras().done.last, 'off');
      expect(find.text('Others see you'), findsNothing);
      expect(button('Camera'), findsOneWidget);
    });

    testDesktop('goes off when the window closes without it', (tester) async {
      await join(tester);
      for (final leave in [
        () => tapOn(tester, button('Cancel')),
        () => tapOn(tester, close),
        () async {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        },
      ]) {
        cameras().done.clear();
        await tapOn(tester, button('Camera'));
        await leave();
        expect(window, findsNothing);
        expect(cameras().done, ['open one normal', 'close']);
        expect(cameras().isOn, isFalse);
      }
    });

    testDesktop('goes off again when the window closes before it is on', (
      tester,
    ) async {
      await join(tester);
      cameras().sending = const Duration(seconds: 3);
      for (final leave in [
        () => tester.tap(button('Cancel')),
        () => tester.tap(find.byTooltip('Close').last),
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.tapAt(const Offset(5, 5)),
      ]) {
        cameras().done.clear();
        await tapOn(tester, button('Camera'));
        await tester.tap(button('Turn on camera'));
        await tester.pump();
        expect(cameras().isOn, isTrue);
        await leave();
        await tester.pump();
        // At once, not after the window has faded.
        expect(cameras().isOn, isFalse);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(window, findsNothing);
        expect(cameras().done, ['open one normal', 'on', 'off']);
      }
      // Whoever waits keeps it on.
      cameras().done.clear();
      await tapOn(tester, button('Camera'));
      await tester.tap(button('Turn on camera'));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(window, findsNothing);
      expect(cameras().done, ['open one normal', 'on']);
      expect(cameras().isOn, isTrue);
    });

    testDesktop('is not turned on for another call', (tester) async {
      await join(tester);
      await tapOn(tester, button('Camera'));
      await it.session.leaveCall();
      await tester.pumpAndSettle();
      expect(window, findsNothing);
      expect(cameras().done, ['open one normal', 'close']);
    });

    testDesktop('is changed in the same window, while the old one goes on', (
      tester,
    ) async {
      await join(tester);
      cameras().all = [
        const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
      ];
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Options for your camera'));
      await tapOn(tester, find.text('Change camera'));
      expect(cameras().isOn, isTrue);
      // The first one is in use already.
      expect(cameras().done, ['open two normal']);
      await tapOn(tester, button('Use this camera'));
      expect(cameras().done, ['open two normal', 'on']);
      await tapOn(tester, find.byTooltip('Options for your camera'));
      await tapOn(tester, find.text('Stop camera').last);
      expect(cameras().isOn, isFalse);
    });

    testDesktop('says what is wrong, and tries again by itself', (
      tester,
    ) async {
      await join(tester);
      for (final (problem, title) in [
        (CameraProblem.noPicture, 'No picture from this camera'),
        (CameraProblem.blocked, 'Windows blocks the camera'),
      ]) {
        cameras().problem = CameraException('No.', problem);
        await tapOn(tester, button('Camera'));
        expect(find.text(title), findsOneWidget);
        expect(isEnabled(tester, 'Turn on camera'), isFalse);
        cameras().problem = null;
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text(title), findsNothing);
        expect(isEnabled(tester, 'Turn on camera'), isTrue);
        await tapOn(tester, button('Cancel'));
      }

      final found = cameras().found;
      cameras().found = const [];
      cameras().problem = const CameraException('No.', CameraProblem.missing);
      await tapOn(tester, button('Camera'));
      expect(find.text('No camera found'), findsOneWidget);
      cameras()
        ..found = found
        ..problem = null;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Turn on camera'), isTrue);
    });

    testDesktop('may take its time, also after a first failure', (
      tester,
    ) async {
      await join(tester);
      cameras()
        ..problem = const CameraException('No.', CameraProblem.noPicture)
        ..isBlank = false;
      await tapOn(tester, button('Camera'));
      expect(find.text('No picture from this camera'), findsOneWidget);
      // Longer than the time between two looks at the devices.
      cameras()
        ..problem = null
        ..delay = const Duration(seconds: 3);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(cameras().done, ['open one normal']);
      expect(isEnabled(tester, 'Turn on camera'), isTrue);
      await tester.pump(const Duration(seconds: 10));
      expect(cameras().done, ['open one normal']);
    });

    testDesktop('is kept when its picture comes late', (tester) async {
      await join(tester);
      cameras().isBlank = true;
      await tester.tap(button('Camera'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 4900));
      expect(find.text('Starting your camera'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('No picture from this camera'), findsOneWidget);
      cameras().last!.hasPicture.value = true;
      await tester.pump();
      expect(find.text('No picture from this camera'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      expect(cameras().done, ['open one normal']);
      expect(isEnabled(tester, 'Turn on camera'), isTrue);
    });

    testDesktop('has no place in a call with enough of them', (tester) async {
      serve(den(), limits: const CameraLimits(maxCameras: 1));
      await join(tester);
      cameras().all = [tess()];
      await tester.pumpAndSettle();
      await tapOn(tester, button('Camera'));
      expect(find.text('This call already has 1 camera'), findsOneWidget);
      expect(button('Turn on camera'), findsNothing);
      cameras().all = [];
      await tester.pumpAndSettle();
      expect(button('Turn on camera'), findsOneWidget);
    });

    for (final (why, channel) in [
      (
        'You may not use a camera here',
        den(may: {..._held}..remove('use_camera')),
      ),
      ('A moderator stopped your camera', den(isCameraStoppedHere: true)),
    ]) {
      testDesktop('is refused with a reason: $why', (tester) async {
        final semantics = tester.ensureSemantics();
        serve(channel);
        await join(tester);
        expect(isEnabled(tester, 'Camera'), isFalse);
        expect(_tip(why), findsOneWidget);
        expect(find.bySemanticsLabel(why), findsWidgets);
        semantics.dispose();
      });
    }

    testDesktop('goes off when a moderator stops it, and stays off', (
      tester,
    ) async {
      await join(tester);
      cameras().all = [
        const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
      ];
      await tester.pumpAndSettle();
      serve(den(isCameraStoppedHere: true));
      it.live.push({
        'type': 'call_camera_stopped',
        'channel_id': 'den',
        'by': 'mako',
      });
      await tester.pumpAndSettle();
      expect(cameras().isOn, isFalse);
      expect(find.text('Mako stopped your camera in den.'), findsOneWidget);
      expect(isEnabled(tester, 'Camera'), isFalse);

      serve(den());
      it.live.push({
        'type': 'call_camera_allowed',
        'channel_id': 'den',
        'by': 'mako',
      });
      await tester.pumpAndSettle();
      expect(cameras().isOn, isFalse);
      expect(isEnabled(tester, 'Camera'), isTrue);
    });

    testDesktop('says why it went off, and offers to look again', (
      tester,
    ) async {
      await join(tester);
      cameras().ended = CameraEnd.stopped;
      await tester.pumpAndSettle();
      expect(find.textContaining('Your camera stopped.'), findsOneWidget);
      await tapOn(tester, button('Turn on again'));
      expect(window, findsOneWidget);
      expect(cameras().isOn, isFalse);
      await tapOn(tester, button('Cancel'));
      await tapOn(tester, close);
      expect(find.textContaining('Your camera stopped.'), findsNothing);
    });
  });

  group('What is behind the person', () {
    setUp(() {
      it.settings.triesLater = true;
      cameras().hasBackgrounds = true;
    });
    Finder chip(String words) => find.widgetWithText(ChoiceChip, words);
    bool isChosen(WidgetTester tester, String words) =>
        tester.widget<ChoiceChip>(chip(words)).selected;

    testDesktop('is for those who try what comes after 0.5.0', (tester) async {
      it.settings.triesLater = false;
      await join(tester);
      await tapOn(tester, button('Camera'));
      expect(chip('Blurred'), findsNothing);
      expect(cameras().last!.behind, Behind.asItIs);
    });

    testDesktop('stays hidden for those who stopped trying that', (
      tester,
    ) async {
      it.settings
        ..behindMe = BehindMe.blurred
        ..triesLater = false;
      await join(tester);
      await tapOn(tester, button('Camera'));
      expect(isChosen(tester, 'Blurred'), isTrue);
      expect(cameras().last!.behind, Behind.blurred);
    });

    testDesktop('is their room until they choose something else', (
      tester,
    ) async {
      await join(tester);
      await tapOn(tester, button('Camera'));
      expect(isChosen(tester, 'As it is'), isTrue);
      expect(find.text('Everyone in the call sees your room.'), findsOneWidget);
      expect(cameras().last!.behind, Behind.asItIs);

      // What it can't do stands there before anyone sees them.
      await tapOn(tester, chip('Blurred'));
      expect(find.textContaining('can still show clearly'), findsOneWidget);
      expect(find.textContaining('parts of your room'), findsOneWidget);
      expect(cameras().last!.behind, Behind.blurred);

      await tapOn(tester, chip('One color'));
      expect(find.textContaining('Hides the most.'), findsOneWidget);
      expect(find.textContaining('parts of your room'), findsOneWidget);
      expect(cameras().last!.behind, const Behind.color(0x1F5A5E));
      await tapOn(tester, _tip('Plum'));
      expect(cameras().last!.behind, const Behind.color(0x6A3D5C));
      // All in the same camera.
      expect(cameras().done, ['open one normal']);

      await tapOn(tester, button('Turn on camera'));
      expect(cameras().behind, const Behind.color(0x6A3D5C));
      await tapOn(tester, button('Stop camera'));

      // It is remembered, the color too.
      await tapOn(tester, button('Camera'));
      expect(isChosen(tester, 'One color'), isTrue);
      expect(cameras().last!.behind, const Behind.color(0x6A3D5C));
      await tapOn(tester, chip('Blurred'));
      await tapOn(tester, chip('One color'));
      expect(cameras().last!.behind, const Behind.color(0x6A3D5C));
    });

    testDesktop('keeps them unseen until it runs', (tester) async {
      await join(tester);
      it.settings.behindMe = BehindMe.blurred;
      cameras().opening = BackgroundState.starting;
      await tester.tap(button('Camera'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final state = cameras().last!.background!;
      expect(find.text('Starting the blur'), findsOneWidget);
      expect(find.text('Nobody sees you yet.'), findsOneWidget);
      expect(isEnabled(tester, 'Turn on camera'), isFalse);

      state.value = BackgroundState.tooSlow;
      await tester.pumpAndSettle();
      expect(find.text('This computer is too slow for it'), findsOneWidget);
      expect(isEnabled(tester, 'Turn on camera'), isFalse);
      // The camera itself works.
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('No picture from this camera'), findsNothing);
      await tester.tap(button('Try again'));
      await tester.pump();
      expect(cameras().done.last, 'preview again');

      state.value = BackgroundState.stopped;
      await tester.pumpAndSettle();
      expect(find.text('The blur has stopped'), findsOneWidget);
      expect(isEnabled(tester, 'Turn on camera'), isFalse);

      state.value = BackgroundState.runs;
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Turn on camera'), isTrue);
    });

    testDesktop('changes during the call once they say so', (tester) async {
      await join(tester);
      it.settings.behindMe = BehindMe.blurred;
      await tapOn(tester, button('Camera'));
      await tapOn(tester, button('Turn on camera'));
      cameras().done.clear();

      Future<void> change() async {
        await tapOn(tester, find.byTooltip('Options for your camera'));
        await tapOn(tester, find.text('Change camera'));
      }

      await change();
      expect(cameras().done, ['look at one normal']);
      await tapOn(tester, chip('As it is'));
      expect(cameras().behind, Behind.blurred);
      await tapOn(tester, button('Cancel'));
      // Nobody saw it, so it isn't what the next camera begins with.
      expect(it.settings.behindMe, BehindMe.blurred);

      await change();
      expect(isChosen(tester, 'Blurred'), isTrue);
      await tapOn(tester, chip('One color'));
      await tapOn(tester, button('Use it'));
      expect(cameras().behind, const Behind.color(0x1F5A5E));
      expect(it.settings.behindMe, BehindMe.oneColour);
    });

    testDesktop('opens the camera anew when a look at it ends with the call', (
      tester,
    ) async {
      await join(tester);
      await tapOn(tester, button('Camera'));
      await tapOn(tester, button('Turn on camera'));
      await tapOn(tester, find.byTooltip('Options for your camera'));
      await tapOn(tester, find.text('Change camera'));
      cameras().done.clear();
      await cameras().turnOff();
      await tester.pumpAndSettle();
      expect(cameras().done, ['off', 'close', 'open one normal']);
      expect(button('Turn on camera'), findsOneWidget);
    });

    testDesktop('is said in the call when nobody sees them', (tester) async {
      await join(tester);
      it.settings.behindMe = BehindMe.blurred;
      await tapOn(tester, button('Camera'));
      await tapOn(tester, button('Turn on camera'));
      expect(find.text('Others see you'), findsOneWidget);

      cameras().background = BackgroundState.tooSlow;
      await tester.pumpAndSettle();
      expect(find.text('Others see you'), findsNothing);
      // In the panel and on their own tile.
      expect(find.text('Nobody sees you right now'), findsNWidgets(2));
      expect(find.text("The blur can't keep up"), findsOneWidget);
      expect(button('Stop camera'), findsOneWidget);
      await tapOn(tester, button('Change it'));
      expect(window, findsOneWidget);
      await tapOn(tester, button('Cancel'));

      cameras().background = BackgroundState.stopped;
      await tester.pumpAndSettle();
      expect(find.text('The blur has stopped'), findsOneWidget);
      expect(button('Change it'), findsOneWidget);
      await tester.tap(button('Try again'));
      await tester.pump();
      expect(cameras().done.last, 'again');
      expect(find.text('The blur has stopped'), findsNothing);
      expect(find.text('Others see you'), findsNothing);

      cameras().background = BackgroundState.runs;
      await tester.pumpAndSettle();
      expect(find.text('Others see you'), findsOneWidget);
      expect(find.text('Nobody sees you right now'), findsNothing);
    });
  });

  testWidgets('A phone has no choice of what is behind the person', (
    tester,
  ) async {
    await join(tester, size: const Size(390, 844));
    await tapOn(tester, button('Camera'));
    expect(window, findsOneWidget);
    expect(find.text('Behind you'), findsNothing);
  });

  group('The cameras of others', () {
    testDesktop('stand in tiles of one size, and nobody moves', (tester) async {
      final semantics = tester.ensureSemantics();
      await join(tester);
      expect(tiles, findsNothing);
      cameras().all = [tess()];
      await tester.pumpAndSettle();
      expect(tiles, findsNWidgets(3));
      expect(pictureOf('tess:pc'), findsOneWidget);
      final places = [for (var n = 0; n < 3; n++) tester.getRect(tiles.at(n))];
      expect(places.map((one) => one.size).toSet(), hasLength(1));

      people([
        person('ann'),
        person('tess', isTalking: true),
        person('mako', isMuted: true),
      ]);
      await tester.pumpAndSettle();
      expect([for (var n = 0; n < 3; n++) tester.getRect(tiles.at(n))], places);
      expect(
        find.semantics.byLabel(RegExp('^Tess, camera on, talking')),
        findsOne,
      );
      expect(find.semantics.byLabel(RegExp('^Mako, muted')), findsOne);
      semantics.dispose();
    });

    testDesktop('get large with a click, and small again', (tester) async {
      await join(tester);
      cameras().all = [tess()];
      await tester.pumpAndSettle();
      final before = tester.getSize(pictureOf('tess:pc'));
      await tapOn(tester, tileOf('tess:pc'));
      expect(
        tester.getSize(pictureOf('tess:pc')).width,
        greaterThan(before.width),
      );
      expect(tiles, findsNWidgets(3));
      await tapOn(tester, find.byTooltip('Show all'));
      expect(tester.getSize(pictureOf('tess:pc')), before);
      // It goes back by itself once there is nothing to see.
      await tapOn(tester, tileOf('tess:pc'));
      cameras().all = [];
      await tester.pumpAndSettle();
      expect(tiles, findsNothing);
    });

    testDesktop('stand small beside a shared screen', (tester) async {
      await join(tester);
      cameras().all = [tess()];
      people(
        [person('ann'), person('tess'), person('mako')],
        shares: const [
          CallShare(id: 's', name: 'Mako', isMine: false, isEncrypted: true),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text("Mako's screen"), findsOneWidget);
      expect(tester.getSize(pictureOf('tess:pc')).width, lessThan(200));
    });

    for (final (sign, words) in [
      (CameraSign.checking, 'Checking encryption'),
      (CameraSign.problem, "Problem with Tess's camera"),
      (CameraSign.paused, 'So that your call stays clear'),
      (CameraSign.notLoaded, 'Not loaded on mobile data'),
      (CameraSign.reconnecting, null),
    ]) {
      testDesktop('say so when there is no picture: ${sign.name}', (
        tester,
      ) async {
        await join(tester);
        cameras().all = [tess(sign)];
        await tester.pumpAndSettle();
        expect(pictureOf('tess:pc'), findsNothing);
        if (words != null) {
          expect(
            find.descendant(of: tiles, matching: find.text(words)),
            findsOneWidget,
          );
        }
        // The panel of the call says a problem too.
        expect(
          find.text("Problem with Tess's camera"),
          sign == CameraSign.problem ? findsNWidgets(2) : findsNothing,
        );
      });
    }

    testDesktop('are hidden one by one, and all at once', (tester) async {
      await join(tester);
      cameras().all = [tess()];
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Options for Tess'));
      await tapOn(tester, find.text('Hide this camera'));
      expect(cameras().done, ['hide tess:pc']);
      cameras().all = [tess(CameraSign.hidden)];
      await tester.pumpAndSettle();
      expect(find.text('You hid this camera'), findsOneWidget);
      await tapOn(tester, button('Show'));
      expect(cameras().done.last, 'show tess:pc');

      await tapOn(tester, button('Hide cameras'));
      expect(cameras().areHidden, isTrue);
      expect(tiles, findsNothing);
      await tapOn(tester, button('Show cameras'));
      expect(cameras().areHidden, isFalse);
      expect(tiles, findsNWidgets(3));
    });

    testDesktop('are not received while they are out of sight', (tester) async {
      await join(tester, size: const Size(900, 500));
      people([person('ann'), for (var n = 0; n < 14; n++) person('friend$n')]);
      cameras().all = [
        for (var n = 0; n < 14; n++)
          CallCamera(
            personId: 'friend$n:pc',
            isMine: false,
            sign: CameraSign.shown,
          ),
      ];
      await tester.pumpAndSettle();
      expect(pictureOf('friend0:pc'), findsOneWidget);
      expect(pictureOf('friend13:pc'), findsNothing);
      await tester.drag(tiles.first, const Offset(0, -5000));
      await tester.pumpAndSettle();
      expect(pictureOf('friend0:pc'), findsNothing);
      expect(pictureOf('friend13:pc'), findsOneWidget);
    });

    testDesktop('are stopped and allowed by a moderator', (tester) async {
      await join(tester);
      final menu = find.byTooltip('Options for Tess');
      presence(isOn: true);
      cameras().all = [tess()];
      await tester.pumpAndSettle();
      expect(_tip('Camera on'), findsOneWidget);
      await tapOn(tester, menu);
      await tapOn(tester, find.text('Stop their camera'));
      expect(it.api.log, contains('stop camera den tess'));
      presence(isStopped: true);
      cameras().all = [];
      await tester.pumpAndSettle();
      expect(_tip('Camera on'), findsNothing);
      await tapOn(tester, menu);
      await tapOn(tester, find.text('Allow their camera'));
      expect(it.api.log, contains('allow camera den tess'));
    });
  });

  testDesktop('Every interface shows that the camera is on, and stops it', (
    tester,
  ) async {
    await join(tester);
    it.settings.interface = commandLineInterface.id;
    await tester.pumpAndSettle();
    cameras().all = [
      const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
    ];
    await tester.pumpAndSettle();
    expect(find.text('Others see you'), findsOneWidget);
    await tapOn(tester, find.text('/camera off'));
    expect(cameras().isOn, isFalse);
  });

  for (final (what, prepare) in <(String, void Function())>[
    ('the switch is off', () => it.settings.triesNext = false),
    ('the server is older', () => serve(den(), limits: null)),
  ]) {
    testDesktop('Nothing about cameras shows while $what', (tester) async {
      prepare();
      await join(tester);
      presence(isOn: true);
      cameras().all = [tess()];
      cameras().ended = CameraEnd.stopped;
      await tester.pumpAndSettle();
      expect(button('Camera'), findsNothing);
      expect(tiles, findsNothing);
      expect(button('Hide cameras'), findsNothing);
      expect(_tip('Camera on'), findsNothing);
      expect(find.textContaining('camera'), findsNothing);
      // So that none of them is received, or taken for a shared screen.
      expect(cameras().areHidden, isTrue);
      expect(find.textContaining("'s screen"), findsNothing);
    });
  }

  testDesktop('The switch going off turns the camera off', (tester) async {
    await join(tester);
    cameras().all = [
      const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
    ];
    it.settings.triesNext = false;
    await tester.pumpAndSettle();
    expect(cameras().isOn, isFalse);
  });

  group('On a phone', () {
    testWidgets('the camera turns around, and is stopped on every page', (
      tester,
    ) async {
      await join(tester, size: phone);
      await tapOn(tester, button('Camera'));
      expect(cameras().done, ['open null normal']);
      expect(find.byType(DropdownButton<CameraDevice>), findsNothing);
      await tapOn(tester, button('Turn around'));
      expect(cameras().done.last, 'preview around');
      await tapOn(tester, button('Turn on camera'));
      expect(cameras().isOn, isTrue);
      await tapOn(tester, button('Turn around'));
      expect(cameras().done.last, 'around');
      expect(find.text('Others see you'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Back'));
      expect(find.text('Others see you'), findsOneWidget);
      await tapOn(tester, button('Stop camera'));
      expect(cameras().isOn, isFalse);
      // Away from the call, it is behind "More".
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Camera'));
      expect(window, findsOneWidget);
    });

    testWidgets('no second look at the camera turns around what others see', (
      tester,
    ) async {
      await join(tester, size: phone);
      cameras().all = [
        const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
      ];
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Options for your camera'));
      expect(find.text('Change camera'), findsNothing);
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Turn around'));
      expect(cameras().done, ['around']);
    });

    testWidgets('nothing opens the camera while Null9 is away', (tester) async {
      await join(tester, size: phone);
      cameras().delay = const Duration(seconds: 3);
      await tester.tap(button('Camera'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(seconds: 20));
      // The one that was late is closed again, and no other opens.
      expect(cameras().done, ['open null normal', 'close']);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(seconds: 4));
      expect(cameras().done, ['open null normal', 'close', 'open null normal']);
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Turn on camera'), isTrue);
    });

    testWidgets('the window leaves the buttons of the call in reach', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await join(tester, size: phone);
      await tapOn(tester, button('Camera'));
      expect(window, findsOneWidget);
      for (final name in ['Mute', 'Deafen', 'Leave']) {
        expect(find.text(name).hitTestable(), findsOneWidget, reason: name);
        expect(find.bySemanticsLabel(RegExp('^$name')), findsWidgets);
      }
      expect(button('Turn on camera').hitTestable(), findsOneWidget);
      await tapOn(tester, find.text('Mute'));
      expect(it.calls.state.value.isMuted, isTrue);
      expect(window, findsOneWidget);
      // "Back" closes the window, not the page behind it.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(window, findsNothing);
      expect(cameras().done.last, 'close');
      expect(find.byTooltip('Back'), findsOneWidget);
      await tapOn(tester, button('Camera'));
      await tester.tapAt(const Offset(195, 20));
      await tester.pumpAndSettle();
      expect(window, findsNothing);
      await tapOn(tester, button('Camera'));
      await tapOn(tester, find.text('Leave'));
      expect(window, findsNothing);
      expect(cameras().done.last, 'close');
      semantics.dispose();
    });

    testWidgets('going back stops a camera that is being turned on', (
      tester,
    ) async {
      await join(tester, size: phone);
      cameras().sending = const Duration(seconds: 3);
      for (final leave in [
        () => tester.binding.handlePopRoute(),
        () => tester.tapAt(const Offset(195, 20)),
        () => tester.tap(button('Cancel')),
      ]) {
        cameras().done.clear();
        await tapOn(tester, button('Camera'));
        await tester.tap(button('Turn on camera'));
        await tester.pump();
        expect(cameras().isOn, isTrue);
        await leave();
        await tester.pump();
        expect(window, findsNothing);
        expect(cameras().isOn, isFalse);
        await tester.pump(const Duration(seconds: 4));
        expect(cameras().done, ['open null normal', 'on', 'off']);
      }
    });

    testWidgets('tiles stand in two columns', (tester) async {
      await join(tester, size: phone);
      cameras().all = [tess()];
      await tester.pumpAndSettle();
      final rows = {
        for (var n = 0; n < 3; n++) tester.getTopLeft(tiles.at(n)).dy,
      };
      expect(rows, hasLength(2));
      await tapOn(tester, find.byTooltip('Hide cameras'));
      expect(tiles, findsNothing);
    });
  });

  test('Tiles get as large as they can, and no smaller than they may', () {
    expect(fitCameras(1, const Size(1600, 900), least: 220).width, 1600);
    final five = fitCameras(5, const Size(960, 400), least: 220);
    expect(five.columns, 3);
    final many = fitCameras(25, const Size(960, 300), least: 220);
    expect(many.columns, 4);
    expect(many.width, greaterThanOrEqualTo(220));
    // A narrow window has room for one, however wide.
    expect(fitCameras(3, const Size(200, 900), least: 220).columns, 1);
  });
}
