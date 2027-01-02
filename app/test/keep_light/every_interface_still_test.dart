import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';

import '../interfaces/fake_edge.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import 'light_binding.dart';

/// Lets everything arrive, without waiting for what never ends. Scenes swap their shapes for
/// one picture of them, once, 0.3 seconds after they last changed.
Future<void> settle(WidgetTester tester) async {
  for (var half = 0; half < 2; half++) {
    for (var n = 0; n < 25; n++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Making that picture takes real time.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  for (var n = 0; n < 5; n++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// How often the app wants to draw a new picture in half a minute in which nobody touches it
/// and nothing happens.
Future<int> picturesAtRest(WidgetTester tester) async {
  await settle(tester);
  var pictures = 0;
  for (var n = 0; n < 300; n++) {
    // Only the time goes on. This draws nothing by itself, as [WidgetTester.pump] does.
    await tester.binding.delayed(const Duration(milliseconds: 100));
    if (!tester.binding.hasScheduledFrame) continue;
    pictures++;
    await tester.pump();
  }
  return pictures;
}

void main() {
  LightTestBinding();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  late OpenApp it;
  setUp(() {
    it = OpenApp()
      ..watcher = FakeWatcher()
      ..movesLess = false;
    it.settings
      ..isTestVersion = true
      ..triesLater = true
      ..triesNext = true
      ..keepsLight = true;
  });

  /// A call in which people talk, and someone who types.
  Future<void> makeLively(WidgetTester tester) async {
    await it.session.joinCall(it.session.channelHere('room')!);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess', 'mako'],
      'calls': {
        'room': {
          for (final id in ['ann', 'tess', 'mako']) id: <String, Object>{},
        },
      },
    });
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      isMicrophoneOpen: true,
      notPrivate: null,
      people: [
        for (final (id, name) in [
          ('ann', 'Ann'),
          ('tess', 'Tess'),
          ('mako', 'Mako'),
        ])
          CallPerson(
            id: '$id:1',
            name: name,
            isMe: id == 'ann',
            isMuted: false,
            isTalking: true,
            isEncrypted: true,
          ),
      ],
    );
  }

  for (final (id, name, isEdgeBar) in [
    (null, 'The normal view', false),
    for (final one in interfaces) (one.id, one.name, one.isEdgeBar),
  ]) {
    testDesktop('$name draws nothing new at rest', (tester) async {
      if (isEdgeBar) FakeEdge();
      it.settings.interface = id;
      await it.open(tester);
      expect(await picturesAtRest(tester), 0, reason: 'alone');
      await makeLively(tester);
      expect(await picturesAtRest(tester), 0, reason: 'in a call');
    });
  }

  for (final (id, name) in [
    (null, 'The normal view'),
    for (final one in interfaces)
      if (one.phone != null) (one.id, one.name),
  ]) {
    testWidgets('$name draws nothing new at rest on a phone', (tester) async {
      it
        ..watcher = null
        ..settings.interface = id;
      await it.open(tester, size: phone);
      expect(await picturesAtRest(tester), 0, reason: 'alone');
      await makeLively(tester);
      expect(await picturesAtRest(tester), 0, reason: 'in a call');
    });
  }

  testDesktop('Without it, this test sees what moves', (tester) async {
    it.movesLess = true;
    final lively = <String>{};
    for (final one in interfaces) {
      if (one.isEdgeBar) continue;
      it = OpenApp()
        ..watcher = FakeWatcher()
        ..movesLess = true;
      it.settings.interface = one.id;
      await it.open(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      await makeLively(tester);
      if (await picturesAtRest(tester) > 0) lively.add(one.name);
      await tester.pumpWidget(const SizedBox());
    }
    expect(lively, hasLength(greaterThan(3)));
  });
}
