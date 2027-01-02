import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/quotes/models.dart';
import 'package:null9/big_screen/big_screen.dart';
import 'package:null9/big_screen/pads.dart';
import 'package:null9/big_screen/pick.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_pads.dart';

/// The app on a TV, with someone who has nothing but a gamepad, or nothing but the few keys
/// of a remote.
class Couch {
  Couch({bool hasPad = true}) {
    it
      ..watcher = FakeWatcher()
      ..pads = pads;
    if (!hasPad) pads.printed = null;
    prepare(it.settings);
    it.api.serverList = [
      serverWithRooms(),
      const ServerDetails(
        id: 's2',
        name: 'Garden',
        seq: 1,
        ownerId: 'tess',
        permissions: {},
        roles: [],
        groups: [],
        channels: [],
      ),
    ];
  }

  final it = OpenApp();
  final pads = FakePads();

  static void prepare(Settings settings) => settings
    ..isTestVersion = true
    ..triesNext = true
    ..triesLater = true
    ..interface = BigScreen.id;

  static ServerDetails serverWithRooms() => ServerDetails(
    id: 's1',
    name: 'nullHybrid',
    seq: 100,
    ownerId: 'ann',
    permissions: all,
    roles: roles,
    groups: const [Group(id: 'staff', name: 'Staff', permissions: all)],
    cameraLimits: const CameraLimits(maxCameras: 10),
    quotes: const QuoteSummary(hasAny: true, newOnes: 1, questions: 1),
    channels: [
      for (final (id, name) in [
        ('workshop', 'Workshop'),
        ('lounge', 'Lounge'),
        ('locked', 'Raid night'),
      ])
        Channel(
          id: id,
          name: name,
          kind: ChannelKind.voice,
          permissions: id == 'locked' ? const {'view_channel'} : all,
        ),
      const Channel(
        id: 'netcode',
        name: 'netcode',
        kind: ChannelKind.text,
        permissions: all,
      ),
      const Channel(
        id: 'room',
        name: 'Staff room',
        kind: ChannelKind.voice,
        groupId: 'staff',
        permissions: all,
      ),
    ],
  );

  static void inFront(WidgetTester tester, {bool isIt = true}) =>
      tester.binding.handleAppLifecycleStateChanged(
        isIt ? AppLifecycleState.resumed : AppLifecycleState.inactive,
      );

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1280, 720),
  }) async {
    inFront(tester);
    await it.open(tester, size: size);
    await settle(tester);
  }

  /// Until something that appeared by itself takes presses.
  static Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpAndSettle();
  }

  static const _keys = {
    PadButton.up: LogicalKeyboardKey.arrowUp,
    PadButton.down: LogicalKeyboardKey.arrowDown,
    PadButton.left: LogicalKeyboardKey.arrowLeft,
    PadButton.right: LogicalKeyboardKey.arrowRight,
    PadButton.select: LogicalKeyboardKey.select,
    PadButton.back: LogicalKeyboardKey.goBack,
  };

  /// Presses a button of whatever the person has.
  Future<void> press(WidgetTester tester, PadButton button) async {
    if (pads.printed != null) {
      pads
        ..hold(button)
        ..release(button);
    } else {
      await tester.sendKeyEvent(
        _keys[button]!,
        platform: 'android',
        physicalKey: button == PadButton.back
            ? PhysicalKeyboardKey.escape
            : null,
      );
    }
    await tester.pumpAndSettle();
  }

  /// What is selected, as a screen reader says it.
  static String? get selected {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return null;
    if (Pick.at(context) case final pick?) {
      final Pick(:label, :value) = pick.widget;
      return [label, ?value].join(', ');
    }
    String? text;
    void look(Element element) {
      if (element.widget case Text(:final data?)) text ??= data;
      element.visitChildren(look);
    }

    (context as Element).visitChildren(look);
    return text;
  }

  /// Presses [button] until something that starts with [label] is selected.
  Future<void> go(WidgetTester tester, PadButton button, String label) async {
    final seen = <String?>[selected];
    for (var n = 0; n < 12; n++) {
      if (selected?.startsWith(label) ?? false) return;
      await press(tester, button);
      seen.add(selected);
    }
    fail('"$label" is not that way. Selected were: $seen');
  }

  Future<void> join(WidgetTester tester, String channel) async {
    await go(tester, PadButton.down, channel);
    await press(tester, PadButton.select);
    await settle(tester);
  }

  void setPeople(
    List<CallPerson> people, {
    Set<String> overdue = const {},
    List<RecordingSign> recordings = const [],
    CallPhase phase = CallPhase.inCall,
  }) {
    final old = it.calls.state.value;
    it.calls.state.value = CallState(
      phase: phase,
      code: '1',
      isMuted: old.isMuted,
      isDeafened: old.isDeafened,
      isMicrophoneOpen: old.isMicrophoneOpen,
      notPrivate: null,
      people: people,
      overdue: overdue,
      recordings: recordings,
    );
  }

  static CallPerson person(
    String id,
    String name, {
    bool isTalking = false,
    bool isEncrypted = true,
    bool isMuted = false,
    String? deviceKey,
  }) => CallPerson(
    id: '$id:1',
    name: name,
    isMe: id == 'ann',
    isMuted: isMuted,
    isTalking: isTalking,
    isEncrypted: isEncrypted,
    deviceKey: deviceKey ?? 'key of $id',
  );

  /// Has the person hold something to talk.
  Future<void> holdToTalk(WidgetTester tester) async {
    await it.voice.change(const VoiceSettings(mode: VoiceMode.pushToTalk));
    await tester.pumpAndSettle();
  }
}
