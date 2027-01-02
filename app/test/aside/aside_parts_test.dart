import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/aside/aside_parts.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/whispers/saved_whisper.dart';

import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../fake_null9_api.dart';
import '../interfaces/command_line_test.dart' show run;
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp()
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
    it.api
      ..serverList = [
        serverWith(held: {...all, 'whisper'}),
      ]
      ..grant = CallGrant(
        url: 'wss://calls.example',
        token: FakeNull9Api.callToken('ann:1'),
        hasAside: true,
      );
  });

  Future<void> tell(
    WidgetTester tester, {
    Set<String>? inside,
    Set<String> waiting = const {},
    List<Json> asks = const [],
    Set<String> aside = const {},
  }) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess', 'mako'],
      'calls': {
        'room': {
          for (final id in ['ann', 'tess', 'mako'])
            id: {if (aside.contains(id)) 'aside': true},
        },
      },
    });
    it.live.push({
      'type': 'aside',
      'channel_id': 'room',
      'mine': inside == null
          ? null
          : {
              'id': 'corner',
              'inside': ['ann', ...inside],
              'waiting': [...waiting],
            },
      'asks': asks,
    });
    await tester.pumpAndSettle();
  }

  /// Goes into the call with Tess and Mako, and opens its page.
  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    final hotkeys = it.hotkeys = Hotkeys(
      voice: it.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: FakeHotkeyWatcher(),
      ),
      save: (_) {},
    );
    addTearDown(hotkeys.dispose);
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Staff room'));
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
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
    await tell(tester);
    it.api.log.clear();
  }

  /// The question of Tess, whom this person says yes to.
  final askOfTess = {
    'id': 'corner',
    'by': 'tess',
    'people': ['ann', 'mako', 'tess'],
    'seconds_left': 50,
  };
  Future<void> goWithTess(WidgetTester tester) async {
    await tell(tester, asks: [askOfTess]);
    await tapOn(tester, button('Step aside'));
    await tell(
      tester,
      inside: {'tess'},
      waiting: {'mako'},
      aside: {'ann', 'tess'},
    );
    it.calls.showAside();
    await tester.pumpAndSettle();
  }

  Finder inList(Finder what) =>
      find.descendant(of: find.byType(ChannelList), matching: what);

  testDesktop('Nothing shows where the server or the person can not do it', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await join(tester);
    await tell(tester, asks: [askOfTess], aside: {'tess'});
    expect(find.byType(AsideQuestion), findsNothing);
    expect(find.byType(AsideSign), findsNothing);
    await tapOn(tester, find.text('More'));
    expect(find.text('Step aside…'), findsNothing);
  });

  testDesktop('"More" leads to the people to ask', (tester) async {
    await join(tester);
    await tapOn(tester, find.text('More'));
    await tapOn(tester, find.text('Step aside…'));
    expect(isEnabled(tester, 'Ask them to step aside'), isFalse);
    expect(find.text('Who hears your whispers'), findsNothing);
    await tapOn(tester, find.widgetWithText(CheckboxListTile, 'Tess'));
    await tapOn(tester, button('Ask them to step aside'));
    expect(it.api.log, ['ask aside room tess']);
    expect(find.byType(CheckboxListTile), findsNothing);

    await tell(tester, inside: {}, waiting: {'tess'});
    expect(find.text('Waiting for Tess.'), findsOne);
    expect(find.text('Until then, the call hears you.'), findsOne);
    await tapOn(tester, find.text('More'));
    expect(find.text('Step aside…'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await tapOn(tester, button('Take it back'));
    expect(it.api.log.last, 'come back room');
    expect(find.byType(AsidePanel), findsNothing);
  });

  testDesktop('Whispers and stepping aside share one entry', (tester) async {
    it.settings.saveWhispers('ann', const [
      SavedWhisper(id: 'w', serverId: 's1', name: 'Healers', people: {'tess'}),
    ]);
    await join(tester);
    await tapOn(tester, find.text('More'));
    expect(find.text('Who hears your whispers'), findsNothing);
    await tapOn(tester, find.text('Talk to a few…'));
    expect(find.widgetWithText(CheckboxListTile, 'Mako'), findsOne);
    await tapOn(tester, find.text('Who hears your whispers'));
    expect(
      find.text('None of your whispers for this server has a key.'),
      findsOne,
    );
  });

  testDesktop('A question can be turned down', (tester) async {
    await join(tester);
    await tell(tester, asks: [askOfTess]);
    expect(find.text('Tess asks you to step aside'), findsOne);
    expect(find.text('Also asked: Mako.'), findsOne);
    expect(it.handSounds, 1);
    await tapOn(tester, button('Not now'));
    expect(it.api.log, ['answer aside room corner false']);
    expect(find.byType(AsideQuestion), findsNothing);
  });

  testDesktop('Aside, the panel and the names say so, until the way back', (
    tester,
  ) async {
    await join(tester);
    expect(inList(find.byType(AsideSign)), findsNothing);
    await goWithTess(tester);
    expect(find.text('Aside with Tess'), findsOne);
    expect(find.text('The call does not hear you.'), findsOne);
    expect(find.text('Waiting for Mako.'), findsOne);
    expect(find.text('Only those with you hear you'), findsOne);
    expect(find.text('Others hear you'), findsNothing);
    expect(inList(find.byType(AsideSign)), findsNWidgets(2));
    // The whole call would hear a typed line.
    await tapOn(tester, find.text('More'));
    expect(find.text('Type to talk'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tapOn(tester, button('Come back'));
    expect(it.calls.whisperLog.last, 'back true');
    await tell(tester);
    expect(find.byType(AsidePanel), findsNothing);
    expect(find.byType(AsideSign), findsNothing);
  });

  testDesktop('Nobody seems to hear until someone does', (tester) async {
    await join(tester);
    await goWithTess(tester);
    it.calls.showAside(isReady: false);
    await tester.pumpAndSettle();
    expect(find.text('Getting ready. Nobody hears you yet.'), findsOne);
    expect(find.text('Nobody hears you yet'), findsOne);
  });

  testDesktop('The last one left is muted, and can unmute', (tester) async {
    await join(tester);
    await goWithTess(tester);
    it.live.push({
      'type': 'aside_ended',
      'channel_id': 'room',
      'id': 'corner',
      'reason': 'alone',
    });
    await tell(tester);
    expect(find.text('The others went back, and so did you'), findsOne);
    expect(find.text('You are muted. The call does not hear you.'), findsOne);
    expect(it.calls.state.value.isMuted, isTrue);
    await tapOn(
      tester,
      find.descendant(of: find.byType(AsidePanel), matching: button('Unmute')),
    );
    expect(it.calls.state.value.isMuted, isFalse);
    expect(find.byType(AsidePanel), findsNothing);
  });

  testDesktop('Large text and a small window keep the way back', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await join(tester, size: const Size(1100, 640));
    await goWithTess(tester);
    await tester.ensureVisible(button('Come back'));
    await tester.pumpAndSettle();
    expect(button('Come back').hitTestable(), findsOne);
  });

  testDesktop('The command asks and comes back', (tester) async {
    it.settings.interface = commandLineInterface.id;
    await join(tester);
    await run(tester, '/aside tess');
    expect(it.api.log, ['ask aside room tess']);
    await tell(tester, inside: {'tess'}, aside: {'ann', 'tess'});
    expect(it.calls.whisperLog, ['aside tess']);
    await run(tester, '/aside');
    expect(it.calls.whisperLog.last, 'back true');
  });
}
