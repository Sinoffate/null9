import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/interfaces/grim/book.dart';
import 'package:null9/interfaces/grim/grim_colours.dart';
import 'package:null9/interfaces/grim/grim_engine.dart';
import 'package:null9/interfaces/grim/grim_state.dart';
import 'package:null9/interfaces/grim/omens.dart';
import 'package:null9/interfaces/grim/parts.dart';
import 'package:null9/interfaces/text_channels.dart';
import 'package:null9/recording/recording_parts.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/menu_parts.dart';

import '../../fake_call_service.dart';
import '../../permissions/open_app.dart';
import '../../voice_input/fake_watcher.dart';

Channel _voice(int n) => Channel(
  id: 'voice$n',
  name: 'Room $n',
  kind: ChannelKind.voice,
  permissions: all,
);
Channel _text(int n, {int unread = 0}) => Channel(
  id: 'text$n',
  name: 'text-$n',
  kind: ChannelKind.text,
  unread: unread,
  permissions: all,
);

CallPerson _person(
  String id, {
  bool isTalking = false,
  bool isMuted = false,
  bool isEncrypted = true,
}) => CallPerson(
  id: '$id:1',
  name: id,
  isMe: id == 'ann',
  isMuted: isMuted,
  isEncrypted: isEncrypted,
  isTalking: isTalking,
);

void main() {
  late OpenApp it;
  GrimState toys() => GrimState.of(it.session);
  GrimSwitch named(String name) =>
      grimSwitches.firstWhere((one) => one.name == name);
  Finder said(String label) => find.bySemanticsLabel(label);
  Finder omen(String text) =>
      find.descendant(of: find.byType(Omens), matching: find.text(text));

  void addChannels(List<Channel> more) {
    final old = it.api.serverList.single;
    it.api.serverList = [
      ServerDetails(
        id: old.id,
        name: old.name,
        seq: old.seq,
        ownerId: old.ownerId,
        permissions: old.permissions,
        roles: old.roles,
        groups: old.groups,
        channels: [...old.channels, ...more],
      ),
    ];
  }

  // Fonts that arrive in the middle of a test start a frame after its end.
  setUpAll(() => Future.wait([for (final font in GrimFonts.all) font.load()]));

  setUp(() {
    it = OpenApp()..watcher = FakeWatcher();
    it.settings.interface = grimEngine.id;
  });

  Future<void> join(
    WidgetTester tester, {
    List<String> others = const ['tess', 'mako'],
  }) async {
    await it.session.joinCall(it.session.channelHere('room')!);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', ...others],
      'calls': {
        'room': {
          for (final id in ['ann', ...others]) id: <String, Object>{},
        },
      },
    });
    await tester.pumpAndSettle();
  }

  void show(
    List<CallPerson> people, {
    bool isOpen = false,
    Set<String> overdue = const {},
  }) => it.calls.state.value = CallState(
    phase: CallPhase.inCall,
    isMicrophoneOpen: isOpen,
    notPrivate: null,
    overdue: overdue,
    people: people,
  );

  testDesktop('The first omens tell the truth', (tester) async {
    await it.open(tester);
    expect(omen('Nobody is talking'), findsOne);
    expect(omen('No call'), findsOne);
    await join(tester);
    show([_person('ann'), _person('Tess', isTalking: true)], isOpen: true);
    await tester.pumpAndSettle();
    expect(omen('Tess is talking'), findsOne);
    expect(omen('Your mic is live'), findsOne);
    expect(omen('Encrypted'), findsOne);
    show([_person('ann'), _person('Tess', isTalking: true, isMuted: true)]);
    await tester.pumpAndSettle();
    expect(omen('Nobody is talking'), findsOne);
    expect(omen('Your mic is shut'), findsOne);
    show(
      [_person('ann'), _person('Tess', isEncrypted: false)],
      overdue: {'Tess:1'},
    );
    await tester.pumpAndSettle();
    // A problem is lit, or it would look like a lamp that is off.
    final problem = omen("Problem with Tess's sound");
    expect(problem, findsOne);
    expect(tester.widget<Text>(problem).style!.color, GrimColours.black);
  });

  testDesktop('Only the last step of the rite moves anyone', (tester) async {
    addChannels([_voice(1), _voice(2)]);
    await it.open(tester);
    await tapOn(
      tester,
      said('One. Turn the wheel of fates, now at Room 1, 0 inside'),
    );
    await tapOn(tester, said('Two. Sign Writ IX, leave to walk to Room 2'));
    await tapOn(tester, said('Four. Pull the femur to join Room 2'));
    await tapOn(tester, said('Three. Press the seal of mild regret'));
    expect(it.session.callChannel, isNull);
    expect(it.calls.joined, isNull);
    await tapOn(tester, said('Four. Pull the femur to join Room 2'));
    expect(it.session.callChannel?.name, 'Room 2');
  });

  testDesktop('One plain button skips the rite', (tester) async {
    addChannels([_voice(1)]);
    await it.open(tester);
    await tapOn(tester, button('Just join Room 1'));
    expect(it.session.callChannel?.name, 'Room 1');
  });

  testDesktop('Says before joining that a room is being recorded', (
    tester,
  ) async {
    addChannels([_voice(1)]);
    await it.open(tester);
    expect(find.byType(RecordingMark), findsNothing);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess'],
      'calls': {
        'voice1': {
          'tess': {'recording': true},
        },
      },
    });
    await tester.pumpAndSettle();
    expect(find.byType(RecordingMark), findsOne);
    expect(find.text('Recording').hitTestable(), findsOne);
    expect(
      said(
        'One. Turn the wheel of fates, now at Room 1, 1 inside, being recorded',
      ),
      findsOne,
    );
  });

  for (final size in const [
    Size(1024, 640),
    Size(1024, 700),
    Size(1440, 900),
  ]) {
    testDesktop('Shows whole rows of switches, and the way to more, at $size', (
      tester,
    ) async {
      await it.open(tester, size: size);
      await join(tester);
      final grid = tester.getRect(find.byType(GridView));
      final cells = [
        for (final one in tester.widgetList(
          find.descendant(
            of: find.byType(GridView),
            matching: find.byType(GrimTap),
          ),
        ))
          tester.getRect(find.byWidget(one)),
      ].where((cell) => cell.top < grid.bottom - 1).toList();
      expect(cells, isNotEmpty);
      for (final cell in cells) {
        expect(cell.bottom, lessThanOrEqualTo(grid.bottom + 1));
      }
      final more = find.textContaining('more below');
      final hidden = grimSwitches.length - cells.length;
      expect(tester.widget<Text>(more).data, 'And $hidden more below');
      while (more.evaluate().isNotEmpty) {
        await tapOn(tester, more);
      }
      expect(find.text('???').hitTestable(), findsOne);
      await tapOn(tester, find.text('Back to the top'));
      expect(find.text('Crows').hitTestable(), findsWidgets);
    });
  }

  testDesktop('Fits with text at twice the size', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addChannels([_voice(1)]);
    await it.open(tester, size: const Size(1440, 900));
    await join(tester);
    expect(tester.takeException(), isNull);
  });

  testDesktop('Has the gauges at the usual size of a window', (tester) async {
    await it.open(tester, size: const Size(1440, 900));
    expect(find.text('Dread'), findsOne);
  });

  testDesktop('No toy touches the call', (tester) async {
    addChannels([_voice(1)]);
    await it.open(tester);
    await join(tester);
    final before = it.calls.state.value;
    for (final one in grimSwitches) {
      toys().flick(one);
    }
    for (final label in ['Candle 1', 'Organ key IX, silent']) {
      await tapOn(tester, said(label));
    }
    await tapOn(tester, omen('Doom'));
    await tapOn(
      tester,
      said('One. Turn the wheel of fates, now at Room 1, 0 inside'),
    );
    await tapOn(tester, said('Two. Sign Writ IX, leave to walk to Room 1'));
    expect(it.calls.state.value, same(before));
    expect(it.calls.leaveCount, 0);
    expect(it.session.callChannel?.id, 'room');
  });

  testDesktop('Every storm at once leaves the plain buttons alone', (
    tester,
  ) async {
    await it.open(tester);
    await join(tester);
    final mute = find.text('Mute').hitTestable();
    final place = tester.getRect(mute);
    for (final one in grimSwitches) {
      toys().flick(one);
    }
    for (var n = 0; n < 40; n++) {
      toys().snuffOrLight(n);
    }
    await tester.pumpAndSettle();
    expect(tester.getRect(mute), place);
    await tester.tap(mute);
    await tester.pump();
    expect(it.calls.state.value.isMuted, isTrue);
  });

  for (final size in const [
    Size(1024, 700),
    Size(1440, 900),
    Size(3440, 1440),
  ]) {
    testDesktop('Warnings and the encryption sign can be reached at $size', (
      tester,
    ) async {
      addChannels([
        for (var n = 0; n < 30; n++) _voice(n),
        for (var n = 0; n < 60; n++) _text(n),
      ]);
      await it.open(tester, size: size);
      await join(tester);
      show(
        [
          _person('ann'),
          for (var n = 0; n < 24; n++) _person('person$n', isTalking: n == 20),
        ],
        overdue: {'person3:1'},
      );
      it.calls.showRecordings([
        const RecordingSign(id: 'r1', personId: 'person1:1'),
      ]);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(EncryptionSign).hitTestable(), findsOne);
      for (final text in ['Mute', 'Deafen', 'Leave']) {
        expect(find.text(text).hitTestable(), findsWidgets, reason: text);
      }
    });
  }

  for (final scale in [1.0, 1.5]) {
    testDesktop('Has the encryption sign and a warning about someone in '
        'reach in the smallest window, with text at $scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: grimEngine.leastSize);
      await it.session.knownDevices.verify(
        userId: 'tess',
        deviceKey: 'an older key',
        name: 'Tess',
        username: 'tess',
      );
      await join(tester);
      it.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        code: '1',
        notPrivate: null,
        people: [
          FakeCallService.me,
          CallPerson(
            id: 'tess:1',
            name: 'Tess',
            isMe: false,
            isMuted: false,
            isEncrypted: true,
            deviceKey: 'a new key',
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Encrypted').hitTestable(), findsWidgets);
      await tapOn(tester, find.text('Check who is here').hitTestable());
      expect(find.byType(Dialog), findsOne);
    });
  }

  testDesktop('Says why a moderator muted someone', (tester) async {
    final old = it.api.serverList.single;
    it.api.serverList = [
      ServerDetails(
        id: old.id,
        name: old.name,
        seq: old.seq,
        ownerId: 'mako',
        permissions: old.permissions,
        roles: old.roles,
        groups: old.groups,
        channels: [
          for (final one in old.channels)
            if (one.id == 'room')
              Channel(
                id: 'room',
                name: one.name,
                kind: one.kind,
                isMutedHere: true,
                permissions: one.permissions,
              )
            else
              one,
        ],
      ),
    ];
    await it.open(tester);
    await join(tester);
    final reason = it.session.muteReason(it.session.callChannel!);
    expect(find.text(reason).hitTestable(), findsOne);
  });

  testDesktop('The ping is the real one', (tester) async {
    await it.open(tester, size: const Size(1920, 1080));
    await join(tester);
    it.calls.connection.value = const CallDetails(
      ping: Duration(milliseconds: 37),
    );
    await tester.pumpAndSettle();
    expect(find.text('37 ms'), findsNWidgets(2));
  });

  testDesktop('The crank is the volume of that person', (tester) async {
    await it.open(tester);
    await join(tester);
    show([_person('ann'), _person('tess')]);
    await tester.pumpAndSettle();
    await tester.tapAt(
      tester.getRect(find.byType(Slider)).centerRight - const Offset(12, 0),
    );
    await tester.pumpAndSettle();
    expect(it.calls.volumes['tess:1'], 2);
  });

  testDesktop('Bat text turns the messages, never the field to write in', (
    tester,
  ) async {
    it.api.post('netcode', 'hello there', by: 'mako');
    await it.open(tester);
    final words = find.textContaining('hello there', findRichText: true).first;
    bool isUpsideDown(Finder what) {
      final box = tester.renderObject<RenderBox>(what);
      return box.localToGlobal(Offset.zero).dy >
          box.localToGlobal(box.size.bottomLeft(Offset.zero)).dy;
    }

    expect(isUpsideDown(words), isFalse);
    toys().flick(named('Bat text'));
    await tester.pumpAndSettle();
    expect(isUpsideDown(words), isTrue);
    expect(isUpsideDown(find.byType(TextField)), isFalse);
  });

  /// From here on with movement, which the app turns off for tests.
  Future<void> openMoving(WidgetTester tester) async {
    await it.open(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.pump();
  }

  testDesktop('A message leaves at once, and the show comes after', (
    tester,
  ) async {
    await openMoving(tester);
    List<String> bodies() => [for (final one in it.api.posted) one.body];
    await tester.enterText(find.byType(TextField), 'as I wrote it');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect(bodies(), ['as I wrote it']);
    expect(find.text(SendingMachine.steps.first), findsOne);
    await tester.pump(SendingMachine.stepTime);
    expect(find.text(SendingMachine.steps[1]), findsOne);
    for (var n = 0; n < 5; n++) {
      await tester.pump(SendingMachine.stepTime);
    }
    for (final step in SendingMachine.steps) {
      expect(find.text(step), findsNothing);
    }
    expect(bodies(), ['as I wrote it']);
  });

  testDesktop('Stands still without company, and in the background', (
    tester,
  ) async {
    await openMoving(tester);
    final engine = tester.state<GrimEngineState>(find.byType(GrimEngine));
    expect(engine.clock.isRunning, isFalse);
    toys().flick(named('Woe'));
    expect(engine.clock.isRunning, isTrue);
    await tester.pump(const Duration(seconds: 21));
    expect(engine.clock.isRunning, isFalse);

    await it.session.joinCall(it.session.channelHere('room')!);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess'],
      'calls': {
        'room': {'ann': <String, Object>{}, 'tess': <String, Object>{}},
      },
    });
    await tester.pump();
    await tester.pump();
    expect(engine.clock.isRunning, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(engine.clock.isRunning, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(engine.clock.isRunning, isTrue);
  });

  group('Unmaking', () {
    Future<void> press(WidgetTester tester) async {
      for (final word in [
        'Lift the grate',
        'Break the chain',
        'Unmake the engine',
      ]) {
        await tester.tap(find.text(word));
        await tester.pump();
      }
    }

    testDesktop('leads to the normal view and keeps the call', (tester) async {
      await it.open(tester);
      await join(tester);
      await press(tester);
      expect(said('Normal view in 5'), findsOne);
      await tester.tap(find.text('Mute'));
      expect(it.calls.state.value.isMuted, isTrue);
      for (var n = 0; n < 5; n++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
      expect(it.settings.interface, isNull);
      expect(it.session.callChannel?.id, 'room');
      expect(it.calls.leaveCount, 0);
    });

    testDesktop('can be cancelled', (tester) async {
      await it.open(tester);
      await press(tester);
      await tester.tap(find.text('Cancel, I like the darkness'));
      await tester.pump(const Duration(seconds: 10));
      expect(it.settings.interface, grimEngine.id);
      expect(find.text('Lift the grate'), findsOne);
    });
  });

  testDesktop('Leads to the pages that it does not draw itself', (
    tester,
  ) async {
    await it.open(tester);
    for (final page in ['Search', 'Threads', 'Streams']) {
      await tapOn(tester, button('Pages'));
      await tapOn(tester, find.widgetWithText(MenuRow, page));
      expect(find.byType(GrimEngine), findsNothing, reason: page);
      await tapOn(tester, find.text('Back to The Grim Engine'));
      expect(find.byType(GrimEngine), findsOne, reason: page);
    }
    await tapOn(tester, button('Pages'));
    await tapOn(tester, find.widgetWithText(MenuRow, 'People'));
    expect(find.byType(Dialog), findsOne);
  });

  testDesktop('Remembers the switches while a page is open', (tester) async {
    await it.open(tester);
    toys().flick(named('Crows'));
    await tapOn(tester, find.text('Settings'));
    expect(find.byType(GrimEngine), findsNothing);
    await tapOn(tester, find.text('Back to The Grim Engine'));
    expect(toys().isOn('Crows'), isTrue);
  });

  test('Tabs go to the open channel and to news first, in their order', () {
    final channels = [
      for (var n = 0; n < 9; n++) _text(n, unread: n == 7 ? 2 : 0),
    ];
    expect(
      [for (final one in firstChannels(channels, 4, 'text5')) one.id],
      ['text0', 'text1', 'text5', 'text7'],
    );
  });
}
