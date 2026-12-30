import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/whispers/saved_whisper.dart';
import 'package:null9/whispers/whisper_parts.dart';

import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const _raid = SavedWhisper(
  id: 'raid',
  serverId: 's1',
  name: 'Raid leads',
  people: {'tess', 'vee'},
);
const _tess = WhisperDevice('tess:1', 'tess key', isKnown: true);
const _vee = WhisperDevice('vee:1', 'vee key', isKnown: false);

WhisperTo _to({
  bool isReady = true,
  bool isOpen = false,
  bool isPaused = false,
  List<WhisperDevice> listeners = const [_tess],
  List<WhisperDevice> asking = const [],
  WhisperProblem? problem,
}) => WhisperTo(
  target: const WhisperTarget(keyId: 'raid', channelId: 'room'),
  isReady: isReady,
  isOpen: isOpen,
  isPaused: isPaused,
  listeners: listeners,
  asking: asking,
  problem: problem,
  code: '11111 22222 33333 44444 55555 66666',
);

WhisperToMe _from(String speaker, {bool isTalking = true}) => WhisperToMe(
  speaker: speaker,
  isKnown: true,
  isTalking: isTalking,
  others: const [_tess],
  code: '12345 67890 12345 67890 12345 67890',
);

void main() {
  late OpenApp it;
  late FakeHeldKeysWatcher keys;

  setUp(() => it = OpenApp());

  Future<void> open(
    WidgetTester tester, {
    List<SavedWhisper> saved = const [_raid],
    bool isMuted = false,
  }) async {
    if (saved.isNotEmpty) it.settings.saveWhispers('ann', saved);
    final hotkeys = it.hotkeys = Hotkeys(
      voice: it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: keys = FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
      choices: const HotkeyChoices().having(
        const WhisperHotkey('raid'),
        const Hotkey(HoldKey.f9),
      ),
    );
    addTearDown(hotkeys.dispose);
    await it.open(tester);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': const <String>[],
      'calls': {
        'room': {
          for (final id in ['ann', 'tess', 'mako']) id: <String, Object>{},
        },
      },
    });
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Staff room'));
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      isMuted: isMuted,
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
            isEncrypted: true,
          ),
      ],
      notPrivate: null,
    );
    await tester.pumpAndSettle();
  }

  Future<void> say(WidgetTester tester, HeldSign sign, [String id = 'raid']) {
    keys.say('whisper.$id', sign);
    return tester.pump();
  }

  Future<void> show(WidgetTester tester, CallWhispers whispers) async {
    it.calls.showWhispers(whispers);
    await tester.pump();
    await tester.pump();
  }

  /// Presses the key of the whisper, and opens it for Tess unless [sent] says otherwise.
  Future<void> whisper(WidgetTester tester, [WhisperTo? sent]) async {
    await say(tester, HeldSign.down);
    await show(
      tester,
      CallWhispers(heldKey: 'raid', sent: [sent ?? _to(isOpen: true)]),
    );
  }

  Finder said(String text) => find.textContaining(text, findRichText: true);

  Future<void> openPage(WidgetTester tester) async {
    await tester.tap(find.byTooltip('You'));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Settings'));
    await tapOn(tester, find.text('Whispers').first);
  }

  group('before the key is pressed', () {
    testDesktop('asks the call for those who can be reached', (tester) async {
      await open(tester);
      final target = it.calls.whisperTargets.single;
      expect(target.keyId, 'raid');
      expect(target.channelId, 'room');
      expect(target.people, {'tess'});
      expect(it.session.showsWhispers, isTrue);
    });

    testDesktop('a whisper without a key takes up nothing', (tester) async {
      await open(tester);
      await it.hotkeys!.change(const HotkeyChoices());
      await tester.pumpAndSettle();
      expect(it.calls.whisperTargets, isEmpty);
      expect(said('whisper ready'), findsNothing);
    });

    testDesktop('says whether it would work, and for whom', (tester) async {
      await open(tester);
      expect(find.text('Nobody to whisper to now'), findsOneWidget);
      await show(tester, CallWhispers(sent: [_to(isReady: false)]));
      expect(find.text('Getting whispers ready'), findsOneWidget);
      await show(
        tester,
        CallWhispers(
          sent: [_to(isReady: false, problem: WhisperProblem.notAllowed)],
        ),
      );
      expect(find.text('Whispers not ready'), findsOneWidget);
      await show(tester, CallWhispers(sent: [_to()]));
      await tapOn(tester, find.text('1 whisper ready'));
      expect(find.text('Who hears your whispers'), findsOneWidget);
      expect(find.text('Verified'), findsOneWidget);
      expect(find.text('Not available: Vee'), findsOneWidget);
    });
  });

  group('while the key is held', () {
    testDesktop('counts and names the devices that hear it', (tester) async {
      await open(tester);
      await whisper(tester, _to(isOpen: true, listeners: const [_tess, _vee]));
      expect(it.calls.whisperLog, ['start raid']);
      expect(find.text('Whispering to 2 devices'), findsOneWidget);
      final (first, second) = (
        tester.getTopLeft(find.text('Vee, not verified')).dy,
        tester
            .getTopLeft(
              find.descendant(
                of: find.byType(WhisperPanel),
                matching: find.text('Tess'),
              ),
            )
            .dy,
      );
      expect(first, lessThan(second));
      expect(find.text('Hears you'), findsOneWidget);
      expect(said('Let go of F9 to stop'), findsOneWidget);

      await show(
        tester,
        CallWhispers(
          heldKey: 'raid',
          sent: [
            _to(isOpen: true, listeners: const [_vee]),
          ],
        ),
      );
      expect(find.text('Tess stopped hearing you'), findsOneWidget);
      await say(tester, HeldSign.up);
      expect(it.calls.whisperLog, ['start raid', 'stop']);
    });

    testDesktop('says that nobody hears it, and why', (tester) async {
      await open(tester);
      await whisper(tester, _to(isReady: false));
      expect(find.text('Nobody hears you'), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Nobody hears you'), findsOneWidget);
      expect(find.text("Raid leads isn't ready."), findsOneWidget);
      expect(said('to talk in Staff room again'), findsOneWidget);
      await whisper(tester);
      expect(find.text('Nobody hears you'), findsNothing);
      await say(tester, HeldSign.up);
    });

    testDesktop('a second key changes nothing', (tester) async {
      await open(
        tester,
        saved: [
          _raid,
          const SavedWhisper(
            id: 'other',
            serverId: 's1',
            name: 'Other',
            people: {'mako'},
          ),
        ],
      );
      await whisper(tester);
      await say(tester, HeldSign.down, 'other');
      await say(tester, HeldSign.up, 'other');
      expect(it.calls.whisperLog, ['start raid']);
      await say(tester, HeldSign.up);
    });
  });

  group('when the app no longer sees the key', () {
    testDesktop('the microphone stays closed until the person opens it', (
      tester,
    ) async {
      await open(tester);
      await whisper(tester);
      await say(tester, HeldSign.unsure);
      expect(it.calls.whisperLog, ['start raid', 'lose']);
      await show(
        tester,
        CallWhispers(heldKey: 'raid', isLost: true, sent: [_to()]),
      );
      expect(find.text('Nobody hears you'), findsOneWidget);
      await tapOn(tester, find.text('Open my microphone'));
      expect(it.calls.whisperLog.last, 'stop');
    });

    testDesktop('also after the whisper was deleted', (tester) async {
      await open(tester);
      await whisper(tester);
      final deleted = it.settings.whispersOf('ann').single;
      await openPage(tester);
      await tapOn(tester, find.text('Edit'));
      await tapOn(tester, find.text('Delete whisper'));
      expect(it.settings.whispersOf('ann'), isNot(contains(deleted)));
      await say(tester, HeldSign.unsure);
      await show(tester, const CallWhispers(heldKey: 'raid', isLost: true));
      await tapOn(tester, find.text('Open my microphone'));
      expect(it.calls.whisperLog.last, 'stop');
    });

    testDesktop('it is over at once when the microphone would stay closed', (
      tester,
    ) async {
      await open(tester, isMuted: true);
      await whisper(tester);
      await say(tester, HeldSign.unsure);
      expect(it.calls.whisperLog, ['start raid', 'stop']);
    });
  });

  group('a device that is not verified', () {
    testDesktop('is asked about, and its code can be compared after', (
      tester,
    ) async {
      await open(tester);
      await show(
        tester,
        CallWhispers(
          sent: [
            _to(asking: const [_vee]),
          ],
        ),
      );
      expect(said('says it is Vee wants to hear'), findsOneWidget);
      await tapOn(tester, find.text('Check'));
      expect(find.text('Let this device hear your whispers?'), findsOneWidget);
      await tapOn(tester, find.text('Add it'));
      expect(it.calls.whisperLog, contains('answer vee:1 true'));
      await show(
        tester,
        CallWhispers(
          sent: [
            _to(listeners: const [_tess, _vee]),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Compare the whisper code'), findsOneWidget);
      await tapOn(tester, find.text('Not verified'));
      expect(find.text('Codes match'), findsOneWidget);
    });

    testDesktop('can be left out', (tester) async {
      await open(tester);
      await show(
        tester,
        CallWhispers(
          sent: [
            _to(asking: const [_vee]),
          ],
        ),
      );
      await tapOn(tester, find.text('Check'));
      await tapOn(tester, find.text('Leave it out'));
      expect(it.calls.whisperLog, contains('answer vee:1 false'));
    });
  });

  group('a whisper to this person', () {
    testDesktop('shows who whispers, and for a moment who did', (tester) async {
      await open(tester);
      await show(tester, CallWhispers(toMe: [_from('mako:1')]));
      expect(said('Mako is whispering to you.'), findsOneWidget);
      expect(find.text('Whispering to you'), findsOneWidget);
      expect(said('Tess can hear it too'), findsOneWidget);
      await show(
        tester,
        CallWhispers(toMe: [_from('mako:1', isTalking: false)]),
      );
      expect(said('Mako whispered to you.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(said('Mako whispered to you.'), findsNothing);
    });

    testDesktop('can be blocked, which the settings undo', (tester) async {
      await open(tester);
      await show(tester, CallWhispers(toMe: [_from('mako:1')]));
      await tapOn(tester, find.text('Options'));
      await tapOn(tester, find.text('Block whispers and pokes from Mako'));
      expect(it.session.whisperChoices!.blocked, {'mako'});
      await show(tester, const CallWhispers());
      await tester.pump(const Duration(seconds: 5));
      await openPage(tester);
      await tapOn(tester, find.text('Unblock'));
      expect(it.session.whisperChoices!.blocked, isEmpty);
      await tapOn(tester, find.text('Let people whisper to you'));
      expect(it.session.whisperChoices!.areOn, isFalse);
    });

    testDesktop('is blocked here also when the server can not save it', (
      tester,
    ) async {
      await open(tester);
      it.api.failure = const ApiException(ApiProblem.notFound, 'Down.');
      await show(tester, CallWhispers(toMe: [_from('mako:1')]));
      await tapOn(tester, find.text('Options'));
      await tapOn(tester, find.text('Block whispers and pokes from Mako'));
      expect(it.session.whisperChoices!.accepts('mako'), isFalse);
      expect(said('Only this device keeps to that'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  group('the settings', () {
    testDesktop('add a whisper with a key', (tester) async {
      await open(tester, saved: const []);
      await openPage(tester);
      await tapOn(tester, find.text('Add a whisper'));
      await tester.enterText(find.byType(TextField).last, 'Healers');
      await tester.pump();
      await tapOn(tester, find.widgetWithText(CheckboxListTile, 'Tess'));
      await tapOn(tester, find.text('Set'));
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Save'));
      final saved = it.settings.whispersOf('ann').single;
      expect(saved.name, 'Healers');
      expect(saved.people, {'tess'});
      expect(it.calls.whisperTargets.single.keyId, saved.id);
      expect(find.text('F10'), findsOneWidget);
    });

    testDesktop('forget the key of one that was not saved', (tester) async {
      await open(tester, saved: const []);
      await openPage(tester);
      await tapOn(tester, find.text('Add a whisper'));
      await tapOn(tester, find.text('Set'));
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Cancel'));
      expect(it.hotkeys!.choices.held.values, isNot(contains(HoldKey.f10)));
    });

    testDesktop('delete one together with its key', (tester) async {
      await open(tester);
      await openPage(tester);
      expect(find.text('Tess and Vee'), findsOneWidget);
      await tapOn(tester, find.text('Edit'));
      await tapOn(tester, find.text('Delete whisper'));
      expect(it.settings.whispersOf('ann'), isEmpty);
      expect(it.hotkeys!.choices.held, isEmpty);
      expect(it.calls.whisperTargets, isEmpty);
    });
  });

  testWidgets('a phone has no whispers, and accepts none', (tester) async {
    await it.open(tester);
    expect(it.session.showsWhispers, isFalse);
  });
}
