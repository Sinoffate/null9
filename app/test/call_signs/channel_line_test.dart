import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call_signs/line_parts.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../fake_null9_api.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const _member = {'view_channel', 'send_messages', 'connect', 'speak'};

void main() {
  late OpenApp it;

  void put(Set<String> held) {
    final server = serverWith(ownerId: 'mako', held: held);
    it.api.serverList = [
      server.withChannels([
        for (final channel in server.channels)
          if (channel.kind == ChannelKind.text) channel,
        Channel(
          id: 'room',
          name: 'Workshop',
          kind: ChannelKind.voice,
          allowsVisitors: false,
          permissions: held,
        ),
      ]),
    ];
  }

  void answer({required bool hasLine}) => it.api.grant = CallGrant(
    url: 'wss://calls.example',
    token: FakeNull9Api.callToken('ann:1'),
    hasLine: hasLine,
  );

  setUp(() {
    it = OpenApp()
      ..watcher = FakeWatcher()
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
    answer(hasLine: true);
    put(_member);
  });

  Future<void> tell(
    WidgetTester tester, {
    String? line,
    String by = 'mako',
    bool isIn = false,
  }) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'mako'],
      'calls': {
        'room': {
          if (isIn) 'ann': <String, Object>{},
          'mako': <String, Object>{},
        },
      },
      if (line != null)
        'lines': {
          'room': {'text': line, 'user_id': by},
        },
    });
    await tester.pumpAndSettle();
  }

  Finder inList(Finder what) =>
      find.descendant(of: find.byType(ChannelList), matching: what);
  Finder onPage(Finder what) =>
      find.descendant(of: find.byType(CallLineRow), matching: what);

  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Workshop'));
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      people: [
        CallPerson(
          id: 'ann:1',
          name: 'Ann',
          isMe: true,
          isMuted: false,
          isEncrypted: true,
        ),
      ],
      notPrivate: null,
    );
    await tell(tester, isIn: true);
    it.api.log.clear();
  }

  /// Opens the page without joining.
  Future<void> look(WidgetTester tester) async {
    await it.open(tester);
    await tell(tester, line: 'Last round');
    await tester.tap(inList(find.text('Workshop')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Open without joining'));
    it.api.log.clear();
  }

  final write = find.text('Say what is going on');
  final change = find.byTooltip('Change what is going on');
  final remove = find.byTooltip('Remove what is going on');

  testDesktop('stands below the name of the channel, for everyone', (
    tester,
  ) async {
    await it.open(tester);
    await tell(tester);
    final row = find.widgetWithText(ListButton, 'Workshop');
    final before = tester.getSize(row).height;
    await tell(tester, line: 'Last round, then food');
    expect(inList(find.text('Last round, then food')), findsOne);
    expect(tester.getSize(row).height, greaterThan(before));
    expect(
      find.bySemanticsLabel('Workshop, voice channel, Last round, then food'),
      findsOne,
    );
    final tips = tester.widgetList<Tooltip>(inList(find.byType(Tooltip)));
    expect(
      tips.map((tip) => tip.message),
      contains('Join Workshop\nLast round, then food (Mako)'),
    );
    await tell(tester);
    expect(find.text('Last round, then food'), findsNothing);
    expect(tester.getSize(row).height, before);
  });

  testDesktop('someone in the call writes it with Enter', (tester) async {
    await join(tester);
    await tapOn(tester, write);
    expect(
      find.text(
        'Everyone who sees Workshop can read it, and whoever runs this server. '
        'It goes when the call ends.',
      ),
      findsOne,
    );
    expect(find.text('0 of 60'), findsOne);
    await tester.enterText(find.byType(TextField).last, ' Last round ');
    await tester.pump();
    expect(find.text('12 of 60'), findsOne);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(it.api.log, ['line room Last round']);
    expect(find.text('Save'), findsNothing);
    expect(onPage(find.text('Last round')), findsOne);
    expect(onPage(find.text('Ann')), findsOne);
    expect(write, findsNothing);
  });

  testDesktop('anyone in the call changes what someone else wrote', (
    tester,
  ) async {
    await join(tester);
    await tell(tester, line: 'Last round', isIn: true);
    expect(onPage(find.text('Mako')), findsOne);
    expect(remove, findsNothing);
    await tapOn(tester, change);
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.controller!.text, 'Last round');
    await tester.enterText(find.byType(TextField).last, '');
    await tapOn(tester, button('Save'));
    expect(it.api.log, ['line room ']);
    expect(find.text('Last round'), findsNothing);
    expect(write, findsOne);
  });

  testDesktop('Escape leaves it as it was', (tester) async {
    await join(tester);
    await tell(tester, line: 'Last round', isIn: true);
    await tapOn(tester, change);
    await tester.enterText(find.byType(TextField).last, 'Other');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(it.api.log, isEmpty);
    expect(onPage(find.text('Last round')), findsOne);
  });

  testDesktop('what was typed stays when it is not saved', (tester) async {
    await join(tester);
    await tapOn(tester, write);
    await tester.enterText(find.byType(TextField).last, 'Last round');
    it.api.lineFailure = const ApiException(
      ApiProblem.offline,
      'No connection.',
    );
    await tapOn(tester, button('Save'));
    expect(find.text('That was not saved. Try again.'), findsOne);
    expect(find.text('Last round'), findsOne);
    it.api.lineFailure = null;
    await tapOn(tester, button('Save'));
    expect(find.text('That was not saved. Try again.'), findsNothing);
    expect(find.text('Save'), findsNothing);
  });

  testDesktop('someone who only looks has nothing to press', (tester) async {
    await look(tester);
    expect(onPage(find.text('Last round')), findsOne);
    expect(change, findsNothing);
    expect(remove, findsNothing);
    await tell(tester);
    expect(write, findsNothing);
  });

  testDesktop('whoever manages channels removes it, also from outside', (
    tester,
  ) async {
    put({..._member, 'manage_channels'});
    await look(tester);
    expect(change, findsNothing);
    await tapOn(tester, remove);
    expect(it.api.log, ['remove line room']);
    expect(find.text('Last round'), findsNothing);
  });

  testDesktop('says when it was not removed', (tester) async {
    put({..._member, 'manage_channels'});
    await look(tester);
    it.api.lineFailure = const ApiException(
      ApiProblem.offline,
      'No connection.',
    );
    await tapOn(tester, remove);
    expect(onPage(find.text('Last round')), findsOne);
    expect(find.text('That was not removed. Try again.'), findsOne);
  });

  testDesktop('only who may speak is asked to write it', (tester) async {
    put({..._member}..remove('speak'));
    await join(tester);
    expect(write, findsNothing);
    await tell(tester, line: 'Last round', isIn: true);
    expect(change, findsNothing);
  });

  testDesktop('an older server is not asked', (tester) async {
    answer(hasLine: false);
    await join(tester);
    expect(write, findsNothing);
  });

  testDesktop('nothing shows without the switch for what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await join(tester);
    await tell(tester, line: 'Last round', isIn: true);
    expect(write, findsNothing);
    expect(find.text('Last round'), findsNothing);
  });

  testDesktop('streamer mode does not hide it', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await join(tester);
    await tell(tester, line: 'Last round', isIn: true);
    expect(onPage(find.text('Last round')), findsOne);
  });

  testDesktop('an invite in it is hidden in streamer mode', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await join(tester);
    const line = 'Join play.example.org/#Ab3dEf9h now';
    const hidden = 'Join (invite hidden) now';
    await tell(tester, line: line, isIn: true);
    expect(inList(find.text(hidden)), findsOne);
    expect(onPage(find.text(hidden)), findsOne);
    expect(find.textContaining('play.example.org'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('Workshop, .*${RegExp.escape(hidden)}')),
      findsOne,
    );
    expect(find.bySemanticsLabel(RegExp('play.example.org')), findsNothing);
    final tips = [
      for (final tip in tester.widgetList<Tooltip>(find.byType(Tooltip)))
        ?tip.message,
    ];
    expect(tips, contains(endsWith('\n$hidden (Mako)')));
    expect(tips, isNot(contains(contains('play.example.org'))));

    // Without it, the real words are there.
    StreamerMode.setUse(it.settings, StreamerModeUse.never);
    await tester.pumpAndSettle();
    expect(inList(find.text(line)), findsOne);
    expect(onPage(find.text(line)), findsOne);
  });

  testWidgets('there is room to write on a phone, above the keyboard', (
    tester,
  ) async {
    await join(tester, size: phone);
    await tapOn(tester, write);
    expect(tester.takeException(), null);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), null);
    expect(button('Save'), findsOne);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
