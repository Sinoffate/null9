import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';

import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../voice_input/fake_watcher.dart';

import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/big_screen/big_notices.dart';
import 'package:null9/big_screen/pads.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/whispers/saved_whisper.dart';

import '../permissions/open_app.dart';
import 'couch.dart';

const _whisper = WhisperTarget(keyId: 'raid', channelId: 'room');
const _gone = 'The microphone is gone.';
const _vee = WhisperDevice('vee:1', 'vee key', isKnown: false);

/// Every message that the app can show above a call, and what brings it up. A new one in
/// `_noticeList` of the main screen belongs in here.
final _messages =
    <String, ({String words, String first, void Function(Couch couch) show})>{
      'someone records': (
        words: 'Vee started recording this call.',
        first: 'Close',
        show: (couch) => couch.setPeople(
          [Couch.person('ann', 'Ann'), Couch.person('vee', 'Vee')],
          recordings: const [RecordingSign(id: 'r', personId: 'vee:1')],
        ),
      ),
      'a device wants to hear whispers': (
        words: 'says it is Vee wants to hear',
        first: 'Close',
        show: (couch) => couch.it.calls.showWhispers(
          const CallWhispers(
            sent: [
              WhisperTo(
                target: _whisper,
                isReady: true,
                isOpen: false,
                isPaused: false,
                asking: [_vee],
              ),
            ],
          ),
        ),
      ),
      'the voice settings have news': (
        words: 'The microphone is gone.',
        first: 'OK',
        show: (couch) => couch.it.voice.useForGame(null, notice: _gone),
      ),
      'the call ended': (
        words: 'Null9 took you out of the call',
        first: 'Close',
        show: (couch) => couch.it.calls.state.value = const CallState(
          notice: 'Encryption failed.',
          trouble: CallTrouble.encryption,
        ),
      ),
      'the camera stopped': (
        words: 'camera',
        first: 'Close',
        show: (couch) => couch.it.calls.cameras.ended = CameraEnd.stopped,
      ),
      'someone wants to watch the screen': (
        words: 'Let Dax watch your screen?',
        first: 'Keep out',
        show: (couch) => couch.it.calls.watching.state.value = const WatchState(
          own: OwnShareState(
            channelId: 'workshop',
            viewers: [],
            questions: [
              ShareDevice(
                identity: 'dax:1',
                deviceKey: 'key of dax',
                name: 'Dax',
                trust: DeviceTrust.wrongPerson,
              ),
            ],
          ),
        ),
      ),
      'the encryption check of someone fails': (
        words: 'did not pass the encryption check',
        first: 'Close',
        show: (couch) => couch.setPeople(
          [
            Couch.person('ann', 'Ann'),
            Couch.person('dax', 'Dax', isEncrypted: false),
          ],
          overdue: const {'dax:1'},
        ),
      ),
      'a priority speaker is there': (
        words: 'is a priority speaker',
        first: 'OK',
        show: (couch) => couch.it.live.push({
          'type': 'presence',
          'server_id': 's1',
          'online': ['ann', 'tess'],
          'calls': {
            'workshop': {
              'ann': <String, Object>{},
              'tess': {'priority': true},
            },
          },
        }),
      ),
      'the gamepad is gone': (
        words: 'The gamepad is gone.',
        first: 'Close',
        show: (couch) => couch.pads.plugIn(null),
      ),
    };

void main() {
  late Couch couch;
  setUp(() {
    couch = Couch();
    couch.it.settings.saveWhispers('ann', const [
      SavedWhisper(
        id: 'raid',
        serverId: 's1',
        name: 'Raid leads',
        people: {'tess', 'vee'},
      ),
    ]);
  });

  Future<void> start(WidgetTester tester) async {
    // Without them there are no whispers.
    final hotkeys = couch.it.hotkeys = Hotkeys(
      voice: couch.it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
      choices: const HotkeyChoices(),
    );
    addTearDown(hotkeys.dispose);
    await couch.open(tester);
    await couch.join(tester, 'Workshop');
  }

  for (final MapEntry(key: name, value: message) in _messages.entries) {
    testDesktop('someone can read and close it when $name', (tester) async {
      await start(tester);
      message.show(couch);
      for (var n = 0; n < 6; n++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final words = find.textContaining(message.words, findRichText: true);
      expect(words.hitTestable(), findsOne);
      expect(Couch.selected, message.first);
      // It appeared by itself, so a press that was meant for something else is no answer.
      await couch.press(tester, PadButton.select);
      expect(words.hitTestable(), findsOne);
      await Couch.settle(tester);

      if (name == 'the gamepad is gone') couch.pads.plugIn(PadSigns.letters);
      await tester.pumpAndSettle();
      if (name != 'the gamepad is gone') {
        // Everything on it can be reached, and what is wide enough for a TV is not cut off.
        final all = {
          for (final one
              in find
                  .descendant(
                    of: find.byType(BigNotices),
                    matching: find.bySubtype<ButtonStyleButton>(),
                  )
                  .hitTestable()
                  .evaluate())
            _textOf(one),
        };
        expect(await _reachable(tester, couch), containsAll(all));
        await couch.press(tester, PadButton.back);
      }
      final watching = couch.it.calls.watching;
      if (watching.asked.lastOrNull == 'answer dax:1 false') {
        watching.state.value = const WatchState();
        await tester.pumpAndSettle();
      }
      expect(words.hitTestable(), findsNothing);
      // The page has the selection again.
      expect(Couch.selected, isNotNull);
      expect(tester.takeException(), isNull);
    });
  }

  testDesktop('says how many more there are, one after the other', (
    tester,
  ) async {
    await start(tester);
    couch.it.voice.useForGame(null, notice: _gone);
    await Couch.settle(tester);
    _messages['someone records']!.show(couch);
    await Couch.settle(tester);
    // The one that matters most comes first.
    expect(find.textContaining('started recording').hitTestable(), findsOne);
    expect(find.text('and 1 more'), findsOne);
    await couch.press(tester, PadButton.back);
    await Couch.settle(tester);
    expect(find.text('The microphone is gone.').hitTestable(), findsOne);
  });

  testDesktop('keeps a message that has no close button within reach', (
    tester,
  ) async {
    await start(tester);
    _messages['a device wants to hear whispers']!.show(couch);
    await Couch.settle(tester);
    await couch.press(tester, PadButton.back);
    await couch.go(tester, PadButton.up, '1 message');
    await couch.press(tester, PadButton.select);
    expect(
      find.textContaining('wants to hear', findRichText: true).hitTestable(),
      findsOne,
    );
  });
}

String? _textOf(Element element) {
  String? text;
  void look(Element one) {
    if (one.widget case Text(:final data?)) text ??= data;
    one.visitChildren(look);
  }

  look(element);
  return text;
}

/// Everything that the four directions lead to from what is selected now, and then selects
/// that again.
Future<Set<String?>> _reachable(WidgetTester tester, Couch couch) async {
  final seen = <FocusNode, String?>{};
  final start = FocusManager.instance.primaryFocus!;
  final open = [start];
  while (open.isNotEmpty) {
    final from = open.removeLast();
    for (final way in PadButton.values.where((one) => one.isDirection)) {
      from.requestFocus();
      await tester.pump();
      seen[from] ??= Couch.selected;
      await couch.press(tester, way);
      final now = FocusManager.instance.primaryFocus!;
      if (seen.containsKey(now) || open.contains(now)) continue;
      open.add(now);
    }
  }
  start.requestFocus();
  await tester.pumpAndSettle();
  return seen.values.toSet();
}
