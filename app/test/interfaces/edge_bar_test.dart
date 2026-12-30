import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/edge_bar_interface.dart';
import 'package:null9/recording/recording_parts.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/caller_menu.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/screens/trust_sign.dart' show soundBlocked;

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_edge.dart';
import 'scene_app.dart';

void main() {
  late OpenApp it;
  late FakeEdge edge;
  const bar = EdgeBarView.barWidth;
  const open = bar + EdgeBarView.panelWidth;

  setUp(() {
    edge = FakeEdge();
    it = OpenApp()
      ..watcher = FakeWatcher()
      ..settings.interface = edgeBarInterface.id;
  });

  Future<void> join(
    WidgetTester tester, [
    List<String> others = const ['tess', 'mako'],
  ]) async {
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

  Finder labelled(String start) => find.bySemanticsLabel(RegExp('^$start'));

  /// byTooltip does not find one that is left out for screen readers, as these are because they
  /// have a label of their own.
  Finder onHover(String words) => find.byWidgetPredicate(
    (widget) => widget is Tooltip && widget.message == words,
  );

  testDesktop('The window becomes a bar, and goes back', (tester) async {
    await it.open(tester);
    expect(edge.isOn, isTrue);
    expect(edge.width, bar);
    // A press on it leaves the keyboard with the game.
    expect(edge.takesKeys, isFalse);
    await tapOn(tester, button('Normal view'));
    expect(edge.isOn, isFalse);
    expect(edge.width, desktop.width);
    expect(it.settings.interface, isNull);
    expect(find.byType(ChannelList), findsOne);
    expect(tester.takeException(), isNull);
  });

  testDesktop('Channels open beside it, and a press joins a call', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, labelled('Channels').first);
    expect(edge.width, open);
    expect(edge.takesKeys, isTrue);
    await tapOn(tester, find.text('Staff room'));
    expect(it.session.callChannel!.id, 'room');
    await tapOn(tester, find.text('roadmap'));
    expect(it.session.channel!.id, 'roadmap');
    expect(find.byType(TimelineView), findsOne);
    await tapOn(tester, find.byTooltip('Close the panel'));
    expect(edge.width, bar);
    expect(find.byType(TimelineView), findsNothing);
  });

  testDesktop('Messages open beside it, and can be answered', (tester) async {
    await it.open(tester);
    await tapOn(tester, labelled('Messages'));
    await tester.enterText(find.byType(EditableText), 'on my way');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tapOn(tester, find.byTooltip('Send'));
    expect(it.api.posted.single.body, 'on my way');
    expect(edge.width, open);
  });

  testDesktop('Who talks has a sign with a shape, and a volume', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await it.open(tester);
    await join(tester);
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      people: [
        CallPerson(
          id: 'tess:1',
          name: 'Tess',
          isMe: false,
          isMuted: false,
          isEncrypted: true,
          isTalking: true,
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.graphic_eq), findsOne);
    await tapOn(tester, labelled('Tess. Talking').first);
    expect(find.byType(PersonVolume), findsOne);
    await tapOn(tester, labelled('Tess. Talking').first);
    expect(edge.width, bar);
    semantics.dispose();
  });

  testDesktop('Those who talk come first when not everyone fits', (
    tester,
  ) async {
    await it.open(tester, size: const Size(1440, 760));
    await join(tester, [for (var i = 10; i < 34; i++) 'p$i', 'zed']);
    expect(find.textContaining(RegExp(r'^\+\d+$')), findsOne);
    expect(find.byIcon(Icons.graphic_eq), findsNothing);
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      people: [
        CallPerson(
          id: 'zed:1',
          name: 'zed',
          isMe: false,
          isMuted: false,
          isEncrypted: true,
          isTalking: true,
        ),
      ],
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.byIcon(Icons.graphic_eq));
    expect(find.byType(PersonVolume), findsOne);
    expect(tester.takeException(), isNull);
  });

  testDesktop('Folded, it still has mute, deafen, leave and the sign', (
    tester,
  ) async {
    await it.open(tester);
    await join(tester);
    await tapOn(tester, find.byTooltip('Fold the bar'));
    expect(edge.width, EdgeBarView.foldedWidth);
    // Only its start is on screen, which is the icon.
    final sign = find.byType(EncryptionSign);
    expect(sign.hitTestable(at: Alignment.centerLeft), findsOne);
    // The buttons have only signs, and words on hover.
    expect(find.text('Mute'), findsNothing);
    await tapOn(tester, onHover('Mute'));
    expect(it.calls.state.value.isMuted, isTrue);
    expect(onHover('Unmute'), findsOne);
    await tapOn(tester, onHover('Deafen, to hear nothing and be muted'));
    expect(it.calls.state.value.isDeafened, isTrue);
    expect(find.byIcon(Icons.web_asset).hitTestable(), findsOne);
    await tapOn(tester, onHover('Leave call'));
    expect(it.session.callChannel, isNull);
    await tapOn(tester, find.byTooltip('Unfold the bar'));
    expect(button('Normal view').hitTestable(), findsOne);
  });

  testDesktop('A warning opens beside it, and leaves a sign when put away', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Fold the bar'));
    it.session.callNotice = 'The call broke down.';
    it.session.selectChannel('roadmap');
    await tester.pumpAndSettle();
    final warning = find.textContaining('The call broke down.');
    expect(warning.hitTestable(), findsOne);
    // Nobody asked for it, so it must not take the keyboard from the game.
    expect(edge.takesKeys, isFalse);
    // Nor cover more of it than the notice needs.
    expect(edge.panelHeight, inInclusiveRange(60, 200));
    await tapOn(tester, find.byTooltip('Close the panel'));
    expect(warning.hitTestable(), findsNothing);
    await tapOn(tester, find.byTooltip('Show the notice'));
    expect(warning.hitTestable(), findsOne);
  });

  testDesktop('The sign for encryption opens the call as always', (
    tester,
  ) async {
    await it.open(tester);
    await join(tester);
    expect(find.byType(CallBar), findsNothing);
    await tapOn(tester, find.byType(EncryptionSign));
    expect(find.byType(CallBar), findsOne);
    expect(edge.panelHeight, isNull);
    // The bar has them already.
    expect(button('Leave'), findsOne);
    expect(button('Normal view'), findsOne);
    expect(tester.takeException(), isNull);
  });

  testDesktop('It says whether others hear this person', (tester) async {
    await it.open(tester);
    await join(tester);
    await tapOn(tester, button('Mute'));
    expect(find.text('You are muted').hitTestable(), findsOne);
    await tapOn(tester, button('Unmute'));
    expect(find.text('You are muted'), findsNothing);
    expect(find.byType(MicrophoneSign), findsOne);
    expect(tester.takeException(), isNull);
  });

  testDesktop('A mute by a moderator looks different from an own one', (
    tester,
  ) async {
    it.api.serverList = [
      const ServerDetails(
        id: 's1',
        name: 'nullHybrid',
        seq: 100,
        ownerId: 'tess',
        permissions: all,
        roles: roles,
        channels: [
          Channel(
            id: 'room',
            name: 'Staff room',
            kind: ChannelKind.voice,
            permissions: all,
            isMutedHere: true,
          ),
        ],
      ),
    ];
    await it.open(tester);
    await join(tester);
    expect(find.text('Muted by a moderator').hitTestable(), findsOne);
    expect(isEnabled(tester, 'Muted'), isFalse);
    await tapOn(tester, find.byTooltip('Fold the bar'));
    // The sign above the buttons and the button itself.
    expect(onHover('Muted by a moderator'), findsNWidgets(2));
    expect(find.byIcon(Icons.mic_off_outlined).hitTestable(), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testDesktop('A question gets room, and the bar comes back', (tester) async {
    await it.open(tester);
    final context = tester.element(find.byType(EdgeBarView));
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        content: const Text('Really?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Yes'),
          ),
        ],
      ),
    ).ignore();
    await tester.pumpAndSettle();
    expect(edge.width, open);
    expect(edge.takesKeys, isTrue);
    await tapOn(tester, find.text('Yes'));
    expect(edge.width, bar);
  });

  testDesktop('It moves to the other side, and stays there', (tester) async {
    await it.open(tester);
    expect(edge.isLeft, isFalse);
    await tapOn(tester, find.byTooltip('Move the bar to the other side'));
    expect(edge.isLeft, isTrue);
    await tapOn(tester, labelled('Channels').first);
    expect(
      tester.getTopLeft(find.byType(ChannelList)).dx,
      greaterThanOrEqualTo(bar),
    );
  });

  testDesktop('Settings give the window back, and lead back to the bar', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, labelled('Messages'));
    await tapOn(tester, find.text('Settings'));
    expect(edge.isOn, isFalse);
    expect(edge.width, desktop.width);
    await tapOn(tester, find.text('Back to Edge bar'));
    expect(edge.isOn, isTrue);
    expect(edge.width, bar);
  });

  testDesktop('Where windows can not be placed, it says so', (tester) async {
    edge.isAllowed = false;
    await it.open(tester);
    expect(find.byType(EdgeBarView), findsNothing);
    expect(find.byType(ChannelList), findsOne);
    expect(find.textContaining('does not let apps place'), findsOne);
  });

  for (final isFolded in [false, true]) {
    testDesktop('Warnings about people are never out of sight, '
        '${isFolded ? 'folded' : 'open'}', (tester) async {
      final semantics = tester.ensureSemantics();
      final it = SceneApp(edgeBarInterface.id);
      if (isFolded) it.settings.setChoice('edge_bar.folded', true);
      await it.open(tester, size: const Size(1440, 760));
      await it.joinWorkshop(tester, {
        for (var n = 0; n < 30; n++) 'p$n': {if (n == 29) 'recording': true},
      });
      it.connect(
        [for (var n = 0; n < 30; n++) personOf('p$n', isEncrypted: n != 28)],
        overdue: {'p28:1'},
      );
      await tester.pumpAndSettle();
      // The notice about the recording opens by itself.
      if (find
          .byTooltip('Close the panel')
          .hitTestable()
          .evaluate()
          .isNotEmpty) {
        await tapOn(tester, find.byTooltip('Close the panel'));
      }
      final blocked = labelled('Person number 28.*$soundBlocked');
      final recording = labelled('Person number 29.*Recording');
      expect(blocked.hitTestable(), findsOne);
      expect(recording.hitTestable(), findsOne);
      await tapOn(tester, blocked);
      expect(find.text(soundBlocked).hitTestable(), findsOne);
      expect(find.text('Quiet'), findsNothing);
      await tapOn(tester, recording);
      expect(
        find
            .descendant(
              of: find.byType(Scaffold),
              matching: find.byType(RecordingMark),
            )
            .hitTestable(),
        findsOne,
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  testDesktop('A narrow window without the bar still shows the app', (
    tester,
  ) async {
    it.settings.interface = null;
    await it.open(tester, size: const Size(280, 700));
    // It is too narrow for some rows, as it was before there was a bar.
    tester.takeException();
    expect(find.text('Staff room'), findsOne);
  });

  testDesktop('A window that was narrow before the bar shows the app again', (
    tester,
  ) async {
    await it.open(tester, size: const Size(280, 700));
    expect(edge.width, bar);
    it.settings.interface = null;
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    tester.takeException();
    expect(edge.isOn, isFalse);
    expect(find.text('Staff room'), findsOne);
  });
}
