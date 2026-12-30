import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/interfaces/grim/grim_colours.dart';
import 'package:null9/interfaces/grim/grim_engine.dart';
import 'package:null9/interfaces/grim/grim_state.dart';
import 'package:null9/interfaces/grim/hatch.dart';
import 'package:null9/interfaces/grim/repairs.dart';
import 'package:null9/interfaces/grim/scenery.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/timeline_view.dart';

import '../../permissions/open_app.dart';
import '../../voice_input/fake_watcher.dart';
import 'repairs_test.dart' show bloodWay;

void main() {
  late OpenApp it;
  GrimState toys() => GrimState.of(it.session);
  final hatch = find.byType(Hatch);
  Finder wreck(GrimModule module) => find.text(module.trouble);

  setUpAll(() => Future.wait([for (final font in GrimFonts.all) font.load()]));

  setUp(() {
    it = OpenApp()..watcher = FakeWatcher();
    it.settings.interface = grimEngine.id;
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
        channels: [
          ...old.channels,
          const Channel(
            id: 'lounge',
            name: 'Lounge',
            kind: ChannelKind.voice,
            permissions: all,
          ),
        ],
      ),
    ];
  });

  /// Breaks all that is on screen.
  Future<void> wreckAll(WidgetTester tester) async {
    final sabotage = grimSwitches.firstWhere((one) => one.name == 'Sabotage');
    while (toys().broken.length < toys().shown.values.toSet().length) {
      toys().flick(sabotage);
    }
    await tester.pumpAndSettle();
  }

  Future<void> openHatch(WidgetTester tester, GrimModule module) async {
    await tapOn(tester, wreck(module));
    expect(hatch, findsOne);
  }

  Repair game(WidgetTester tester) => tester.state<HatchState>(hatch).game;

  Future<void> join(WidgetTester tester) async {
    await it.session.joinCall(it.session.channelHere('room')!);
    await tester.pumpAndSettle();
  }

  /// To what [label] names, with the Tab key alone.
  Future<void> press(WidgetTester tester, Pattern label) async {
    final target = find.bySemanticsLabel(label);
    for (var n = 0; n < 250; n++) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused != null &&
          find
              .ancestor(
                of: find.byElementPredicate((one) => one == focused),
                matching: target,
              )
              .evaluate()
              .isNotEmpty) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        return tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    fail('The keyboard does not get to $label');
  }

  Future<void> expectMended(WidgetTester tester, GrimModule module) async {
    await tester.pump();
    expect(find.text('Mended'), findsOne);
    expect(find.text('Let the duck fix it'), findsNothing);
    expect(toys().broken, isNot(contains(module)));
    await tester.pump(Hatch.stampTime);
    await tester.pumpAndSettle();
    expect(hatch, findsNothing);
    expect(wreck(module), findsNothing);
    expect(toys().lines.first, 'Mended with tape and spite.');
  }

  group('With the keyboard alone', () {
    testDesktop('the organ is mended', (tester) async {
      await it.open(tester);
      await wreckAll(tester);
      await openHatch(tester, GrimModule.organ);
      final organ = game(tester) as OrganTune;
      while (organ.isPlaying) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      for (final pipe in organ.tune) {
        await press(tester, 'Pipe ${OrganTune.names[pipe]}');
      }
      await expectMended(tester, GrimModule.organ);
    });

    testDesktop('the wheel is mended', (tester) async {
      await it.open(tester);
      await wreckAll(tester);
      await openHatch(tester, GrimModule.rite);
      final pipes = game(tester) as BloodPipes;
      for (final (at, turns) in bloodWay) {
        while (!pipes.isDone && pipes.turns[at] % 4 != turns) {
          await press(
            tester,
            RegExp('^Pipe, row ${at ~/ 4 + 1} column ${at % 4 + 1}'),
          );
        }
      }
      await expectMended(tester, GrimModule.rite);
    });

    testDesktop('the cannon is mended', (tester) async {
      await it.open(tester);
      await wreckAll(tester);
      await openHatch(tester, GrimModule.sending);
      for (var n = 0; !game(tester).isDone; n++) {
        expect(find.bySemanticsLabel('$n of 6 bonked'), findsOne);
        await press(tester, RegExp(r'^Hole \d, rat$'));
      }
      await expectMended(tester, GrimModule.sending);
    });

    testDesktop('the gauges are mended', (tester) async {
      await it.open(tester);
      await wreckAll(tester);
      await openHatch(tester, GrimModule.gauges);
      for (var n = 0; n < 3; n++) {
        await press(tester, 'Turn the valve');
      }
      await expectMended(tester, GrimModule.gauges);
    });

    testDesktop('the fuse box is mended', (tester) async {
      await it.open(tester);
      await wreckAll(tester);
      await openHatch(tester, GrimModule.switches);
      for (final name in ['Moon', 'Eye', 'Blade', 'Tomb']) {
        await press(tester, '$name cord');
        await press(tester, '$name socket');
      }
      await expectMended(tester, GrimModule.switches);
    });

    testDesktop('the hatch closes, and the part stays broken', (tester) async {
      await it.open(tester);
      await wreckAll(tester);
      await openHatch(tester, GrimModule.organ);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(hatch, findsNothing);
      expect(toys().broken, contains(GrimModule.organ));
    });
  });

  testDesktop('The duck mends anything', (tester) async {
    await it.open(tester);
    await wreckAll(tester);
    for (final module in {...toys().broken}) {
      await openHatch(tester, module);
      await tapOn(tester, find.text('Let the duck fix it'));
      await tester.pump(Hatch.duckTime);
      await tester.pump();
      await expectMended(tester, module);
    }
  });

  testDesktop('Nothing hangs over an open hatch', (tester) async {
    await it.open(tester, size: const Size(1440, 900));
    await wreckAll(tester);
    expect(find.byType(Oath), findsNWidgets(3));
    expect(find.byType(SwingingLantern), findsOne);
    await openHatch(tester, GrimModule.organ);
    expect(find.byType(Oath), findsNothing);
    expect(find.byType(SwingingLantern), findsNothing);
  });

  testDesktop('The needle moves, and stops where it was', (tester) async {
    await it.open(tester);
    await wreckAll(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.tap(wreck(GrimModule.gauges));
    await tester.pump();
    await tester.pump();
    final valve = game(tester) as PressureValve;
    await tester.tap(find.text('Turn the valve'));
    expect(valve.turned, 0, reason: 'it begins outside of the green');
    await tester.pump(const Duration(milliseconds: 950));
    await tester.tap(find.text('Turn the valve'));
    expect(valve.turned, 1);
    await tester.tap(find.text('Close the hatch, leave it broken'));
    await tester.pump();
    expect(hatch, findsNothing);
  });

  testDesktop('Rats hop until the hatch closes', (tester) async {
    await it.open(tester);
    await wreckAll(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures();
    await tester.tap(wreck(GrimModule.sending));
    await tester.pump();
    await tester.pump();
    final hunt = game(tester) as RatHunt;
    final before = hunt.rat;
    await tester.pump(const Duration(milliseconds: 1200));
    expect(hunt.rat, isNot(before));
    await tester.tap(find.text('Close the hatch, leave it broken'));
    await tester.pump(const Duration(seconds: 5));
    expect(hatch, findsNothing);
  });

  testDesktop('With everything broken, all that matters still works', (
    tester,
  ) async {
    await it.open(tester);
    await wreckAll(tester);
    expect(toys().broken, GrimModule.values.toSet());

    await tester.enterText(find.byType(TextField), 'as I wrote it');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect([for (final one in it.api.posted) one.body], ['as I wrote it']);
    expect(toys().lines.first, contains('The duck carries it to netcode'));

    await tapOn(tester, button('Just join Lounge'));
    expect(it.session.callChannel?.id, 'lounge');
    expect(find.byType(EncryptionSign).hitTestable(), findsOne);
    await tester.tap(find.text('Mute').hitTestable());
    expect(it.calls.state.value.isMuted, isTrue);
  });

  testDesktop('What is broken takes no clicks and no keyboard', (tester) async {
    await it.open(tester);
    final key = find.semantics.byLabel('Organ key IX, silent');
    expect(key, findsOne);
    await wreckAll(tester);
    expect(key, findsNothing);
  });

  testDesktop('Messages behind the hatch stay unread, and drafts stay', (
    tester,
  ) async {
    it.api.post('netcode', 'one', by: 'mako');
    await it.open(tester);
    await wreckAll(tester);
    await tester.enterText(find.byType(TextField), 'half a thought');
    await tester.pump();
    await openHatch(tester, GrimModule.organ);
    expect(find.byType(TimelineView), findsNothing);
    final log = [...it.api.log];
    final two = it.api.post('netcode', 'two', by: 'mako');
    it.live.event('message_created', two.seq, message: two);
    await tester.pumpAndSettle();
    expect(
      it.api.log.skip(log.length).where((one) => one.startsWith('read')),
      isEmpty,
    );
    expect(find.text('1 new in netcode, behind this hatch'), findsOne);
    await tapOn(tester, find.text('Close the hatch, leave it broken'));
    expect(find.text('half a thought'), findsOne);
    expect(
      it.api.log.skip(log.length).where((one) => one.startsWith('read')),
      isNotEmpty,
    );
  });

  group('The hatch falls shut', () {
    testDesktop('when someone begins to record', (tester) async {
      await it.open(tester);
      await join(tester);
      await wreckAll(tester);
      await openHatch(tester, GrimModule.organ);
      it.calls.state.value = CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        people: [
          for (final id in ['ann', 'tess'])
            CallPerson(
              id: '$id:1',
              name: id,
              isMe: id == 'ann',
              isMuted: false,
              isEncrypted: true,
            ),
        ],
      );
      await tester.pumpAndSettle();
      expect(hatch, findsOne);
      it.calls.showRecordings([
        const RecordingSign(id: 'r1', personId: 'tess:1'),
      ]);
      await tester.pumpAndSettle();
      expect(hatch, findsNothing);
      expect(toys().lines.first, contains('Something real needs you'));
    });

    testDesktop('when the call is not private', (tester) async {
      await it.open(tester);
      await join(tester);
      await wreckAll(tester);
      await openHatch(tester, GrimModule.organ);
      it.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        notPrivate: NotPrivate.typedKey,
      );
      await tester.pumpAndSettle();
      expect(hatch, findsNothing);
    });
  });

  testDesktop('Breaks by itself, but never behind a dialog or a hatch', (
    tester,
  ) async {
    await it.open(tester);
    Future<void> wait(Duration time) async {
      for (var n = 0; n < time.inSeconds ~/ 10; n++) {
        await tester.pump(const Duration(seconds: 10));
      }
    }

    await tapOn(tester, button('Pages'));
    await tapOn(tester, find.text('People').last);
    expect(find.byType(Dialog), findsOne);
    await wait(const Duration(minutes: 10));
    expect(toys().broken, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await wait(const Duration(minutes: 10));
    expect(toys().broken, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    await wait(GrimState.firstTrouble);
    expect(toys().broken, hasLength(1));
    await openHatch(tester, toys().broken.single);
    await wait(const Duration(minutes: 20));
    expect(toys().broken, hasLength(1));
  });

  testDesktop('No repair touches the call', (tester) async {
    await it.open(tester);
    await join(tester);
    await wreckAll(tester);
    final before = it.calls.state.value;
    for (final module in {...toys().broken}) {
      await openHatch(tester, module);
      await tapOn(tester, find.text('Let the duck fix it'));
      await tester.pump(Hatch.duckTime);
      await tester.pump(Hatch.stampTime);
      await tester.pumpAndSettle();
    }
    expect(toys().broken, isEmpty);
    expect(it.calls.state.value, same(before));
    expect(it.calls.leaveCount, 0);
  });

  for (final (size, scale) in const [
    (Size(1024, 640), 1.0),
    (Size(1024, 640), 1.5),
    (Size(1440, 900), 2.0),
    (Size(3440, 1440), 1.0),
  ]) {
    testDesktop('Every hatch fits at $size with text at $scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: size);
      await join(tester);
      await wreckAll(tester);
      expect(toys().broken, isNotEmpty);
      for (final module in {...toys().broken}) {
        await openHatch(tester, module);
        expect(tester.takeException(), isNull, reason: module.name);
        for (final what in [
          find.byType(EncryptionSign),
          find.text('Mute'),
          find.text('Leave'),
          find.text('Let the duck fix it'),
        ]) {
          expect(what.hitTestable(), findsWidgets, reason: module.name);
        }
        await tapOn(tester, find.text('Close the hatch, leave it broken'));
      }
    });
  }
}
