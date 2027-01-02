import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/catch_up/catch_up.dart';
import 'package:null9/catch_up/catch_up_view.dart';
import 'package:null9/catch_up/models.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../direct/direct_app.dart';

CatchUpEntry _entry(
  CatchUpKind kind,
  int seq,
  String body, {
  String channel = 'netcode',
  String by = 'mako',
  String? root,
  int more = 0,
  int seenSeq = 0,
  Duration ago = Duration.zero,
  Poll? poll,
}) => CatchUpEntry(
  kind: kind,
  message: Message(
    id: 'e$seq',
    channelId: channel,
    seq: seq,
    authorId: by,
    authorName: people.firstWhere((one) => one.id == by).displayName,
    body: body,
    nonce: 'n$seq',
    createdAt: DateTime.now().subtract(ago + Duration(seconds: 1000 - seq)),
    threadRootId: root,
    poll: poll,
  ),
  more: more,
  seenSeq: seenSeq,
);

List<CatchUpEntry> _some() => [
  _entry(CatchUpKind.mention, 90, '<@ann> can you look at the icons?'),
  _entry(
    CatchUpKind.poll,
    80,
    'When do we raid?\n\nUpdate Null9 to vote.',
    channel: 'roadmap',
    poll: Poll(
      question: 'When do we raid?',
      several: false,
      endsAt: DateTime.now().add(const Duration(days: 3)),
      voters: 0,
      answers: const [],
    ),
  ),
  _entry(
    CatchUpKind.reply,
    70,
    'Yes, that fixes it.',
    by: 'tess',
    root: 'mine',
    more: 3,
    seenSeq: 40,
  ),
  _entry(
    CatchUpKind.thread,
    60,
    'Two ways out',
    channel: 'roadmap',
    root: 'other',
    ago: const Duration(days: 20),
  ),
];

Future<OpenApp> _open(
  WidgetTester tester, {
  List<CatchUpEntry>? missed,
  Size size = desktop,
  List<FakeChat> Function(FakeDirect direct)? chats,
  void Function(OpenApp it)? before,
}) => openDirect(
  tester,
  size: size,
  chats: chats,
  before: (it) {
    it.settings.triesLater = true;
    it.api.missed = missed;
    before?.call(it);
  },
);

final _tray = find.byTooltip('Catch up');
final _count = find.descendant(of: _tray, matching: find.byType(CountBadge));
Finder _row(String key) => find.byKey(ValueKey(key));
Finder _in(String key, Finder what) =>
    find.descendant(of: _row(key), matching: what);
Finder _says(String text) => find.textContaining(text, findRichText: true);

/// Until the app has asked the server again.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 1100));
  await tester.pumpAndSettle();
}

void _changed(OpenApp it) => it.live.push({'type': 'catch_up_changed'});

void main() {
  testDesktop('nothing shows or loads while the switch is off', (tester) async {
    final it = await openDirect(
      tester,
      before: (it) => it.api.missed = _some(),
    );
    expect(_tray, findsNothing);
    _changed(it);
    await _settle(tester);
    expect(it.api.log, isNot(contains('catch up')));
  });

  testDesktop('nothing shows on a server that does not know it', (
    tester,
  ) async {
    final it = await _open(tester);
    expect(it.api.log, contains('catch up'));
    expect(_tray, findsNothing);
  });

  testDesktop('the channel with the newest entry comes first', (tester) async {
    await _open(tester, missed: _some());
    expect(find.descendant(of: _count, matching: find.text('4')), findsOne);
    expect(find.bySemanticsLabel('Catch up, 4 new'), findsOne);
    await tapOn(tester, _tray);

    double top(String key) => tester.getTopLeft(_row(key)).dy;
    final order = ['e90', 'thread mine', 'e80', 'thread other'];
    expect([...order]..sort((a, b) => top(a).compareTo(top(b))), order);
    expect(_in('e90', _says('Mentioned you')), findsOne);
    expect(_in('e90', _says('can you look at the icons?')), findsOne);
    expect(_in('thread mine', _says('Replied to you, and 3 more')), findsOne);
    expect(_in('e80', _says('Open poll, ends on ')), findsOne);
    expect(_in('e80', _says('When do we raid?')), findsOne);
    expect(_in('e80', _says('Update Null9')), findsNothing);
    expect(_in('thread other', _says('In a thread you follow')), findsOne);
    expect(find.text('This page goes back 30 days.'), findsOne);
  });

  testDesktop('one entry is ticked off, and can come back', (tester) async {
    final it = await _open(tester, missed: _some());
    await tapOn(tester, _tray);
    await tapOn(tester, _in('thread mine', find.byTooltip('Seen')));
    expect(it.api.log, contains('see thread mine 70 null'));
    expect(find.text('Seen: Tess in netcode'), findsOne);
    expect(find.descendant(of: _count, matching: find.text('3')), findsOne);

    // The server says so to every device, also to this one.
    _changed(it);
    await _settle(tester);
    await tapOn(tester, find.text('Undo'));
    expect(it.api.log, contains('see thread mine 40 70'));
    expect(_in('thread mine', _says('Yes, that fixes it.')), findsOne);
    _changed(it);
    await _settle(tester);
    expect(_in('thread mine', _says('Yes, that fixes it.')), findsOne);
    expect(_says(' new'), findsNothing);

    await tapOn(tester, _in('e90', find.byTooltip('Seen')));
    await tapOn(tester, _in('e80', find.byTooltip('Seen')));
    expect(
      it.api.log,
      containsAll(['see mention e90 true', 'see poll e80 true']),
    );
    // Only the last one can come back, and not for long.
    expect(find.text('Undo'), findsOne);
    await tester.pump(CatchUp.undoTime);
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    expect(_row('e80'), findsNothing);
  });

  testDesktop('a tick that fails brings the entry back', (tester) async {
    final it = await _open(tester, missed: _some());
    await tapOn(tester, _tray);
    it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
    await tapOn(tester, _in('e90', find.byTooltip('Seen')));
    expect(find.text('No answer.'), findsOne);
    expect(_in('e90', find.byTooltip('Seen')), findsOne);
    expect(find.descendant(of: _count, matching: find.text('4')), findsOne);

    await _settle(tester);
    expect(_says('Something may be missing here.'), findsOne);
    it.api.failure = null;
    await tapOn(tester, find.text('Try again'));
    expect(_says('Something may be missing here.'), findsNothing);
  });

  testDesktop('what comes in waits until the person asks for it', (
    tester,
  ) async {
    final it = await _open(tester, missed: _some());
    await tapOn(tester, _tray);
    final before = tester.getTopLeft(_row('e90'));
    final fresh = _entry(CatchUpKind.mention, 101, '<@ann> and this?');
    it.api.missed!
      ..insert(0, fresh)
      ..removeWhere((one) => one.key == 'thread mine')
      ..insert(
        1,
        _entry(CatchUpKind.reply, 99, 'Or not.', by: 'tess', root: 'mine'),
      );
    it.live.event('message_created', 101, message: fresh.message);
    await _settle(tester);
    expect(find.text('2 new'), findsOne);
    expect(tester.getTopLeft(_row('e90')), before);
    expect(find.descendant(of: _count, matching: find.text('5')), findsOne);
    expect(_row('e101'), findsNothing);
    expect(_in('thread mine', _says('Yes, that fixes it.')), findsOne);

    // "All seen" goes no further than what was on screen.
    it.api.missedMarks = const {'s1': (seq: 101, seenSeq: 0)};
    _changed(it);
    await _settle(tester);
    await tapOn(tester, find.text('All seen'));
    expect(
      it.api.log.where((line) => line.startsWith('see servers')).single,
      contains('seq: 100'),
    );
    expect(find.text('4 entries were ticked off.'), findsOne);
    await tapOn(tester, find.text('Undo'));
    expect(_row('e90'), findsOne);

    await tapOn(tester, find.text('2 new'));
    expect(_row('e101'), findsOne);
    expect(_in('thread mine', _says('Or not.')), findsOne);
    expect(find.text('2 new'), findsNothing);
  });

  testDesktop('all at once, and back', (tester) async {
    final it = await _open(tester, missed: _some());
    await tapOn(tester, _tray);
    await tapOn(tester, find.text('All seen'));
    _changed(it);
    await _settle(tester);
    expect(it.api.missed, isEmpty);
    expect(_count, findsNothing);
    expect(find.text('You are all caught up'), findsOne);
    expect(find.text('All seen'), findsNothing);
    await tapOn(tester, find.text('Undo'));
    expect(it.api.missed, hasLength(4));
    _changed(it);
    await _settle(tester);
    expect(_row('e90'), findsOne);
    expect(find.descendant(of: _count, matching: find.text('4')), findsOne);
  });

  testDesktop('reading and deleting elsewhere take entries out', (
    tester,
  ) async {
    final it = await _open(tester, missed: _some());
    await tapOn(tester, _tray);
    it.api.missed!.removeWhere((one) => one.key == 'e90');
    it.live.push({'type': 'channel_read', 'channel_id': 'netcode', 'seq': 95});
    await _settle(tester);
    expect(_row('e90'), findsNothing);
    expect(_row('thread mine'), findsOne);

    // Nothing of a deleted message stays on screen, also before the server answers.
    final gone = it.api.missed!.firstWhere((one) => one.key == 'thread other');
    it.live.event(
      'message_updated',
      101,
      message: Message(
        id: gone.message.id,
        channelId: 'roadmap',
        seq: 60,
        authorId: 'mako',
        authorName: 'Mako',
        body: '',
        nonce: 'n60',
        createdAt: gone.message.createdAt,
        threadRootId: 'other',
        isDeleted: true,
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(_says('Two ways out'), findsNothing);
    await _settle(tester);
  });

  testDesktop('a press opens the message and ticks it off, but no poll', (
    tester,
  ) async {
    final it = await _open(tester, missed: _some());
    it.api.posted.addAll([
      for (final one in it.api.missed!)
        if (one.message.threadRootId == null) one.message,
    ]);
    await tapOn(tester, _tray);
    await tapOn(tester, _in('e80', _says('When do we raid?')));
    expect(it.session.channel!.id, 'roadmap');
    expect(find.byType(CatchUpView), findsNothing);
    expect(it.api.log, isNot(contains('see poll e80 true')));

    await tapOn(tester, _tray);
    await tapOn(tester, _in('e90', _says('Mentioned you')));
    expect(it.session.channel!.id, 'netcode');
    expect(it.api.log, contains('see mention e90 true'));
    await tapOn(tester, _tray);
    expect(_row('e90'), findsNothing);
    expect(_row('e80'), findsOne);
    expect(find.text('Undo'), findsNothing);
  });

  testDesktop('the keyboard moves, ticks and goes on', (tester) async {
    final it = await _open(tester, missed: _some());
    await tapOn(tester, _tray);
    Focus.of(tester.element(_in('e90', _says('Mentioned you')))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(it.api.log, contains('see thread mine 70 null'));
    // The next one has the focus now.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(it.api.log, contains('see poll e80 true'));
  });

  testDesktop('older ones load, and the place on the page stays', (
    tester,
  ) async {
    final it = await _open(
      tester,
      missed: [
        for (var seq = 90; seq > 50; seq--)
          _entry(CatchUpKind.mention, seq, '<@ann> number $seq'),
      ],
      before: (it) => it.api.missedPage = 15,
    );
    expect(it.api.log.where((line) => line.startsWith('catch up ')), isEmpty);
    await tapOn(tester, _tray);
    for (var times = 0; times < 4; times++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -6000));
      await tester.pumpAndSettle();
    }
    expect(
      it.api.log,
      containsAll(['catch up before e76', 'catch up before e61']),
    );
    expect(find.text('This page goes back 30 days.'), findsOne);
    expect(_row('e51'), findsOne);

    await tapOn(tester, find.byTooltip('Close catch up'));
    _changed(it);
    await _settle(tester);
    await tapOn(tester, _tray);
    expect(_row('e51'), findsOne);
  });

  testDesktop('private messages are one line, without names in streamer mode', (
    tester,
  ) async {
    final it = await _open(
      tester,
      missed: [],
      chats: (direct) => [
        for (final person in [vee, tess])
          FakeChat(direct: direct, others: [person], unread: 2),
      ],
    );
    expect(_count, findsNothing);
    await tapOn(tester, _tray);
    expect(_says('4 unread private messages from Vee and Tess'), findsOne);
    expect(_says('Mentions, replies and open polls'), findsOne);
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await tester.pumpAndSettle();
    expect(_says('from Vee'), findsNothing);
    await tapOn(tester, _says('4 unread private messages'));
    expect(find.text('All conversations'), findsWidgets);
  });

  testWidgets('it fits a phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(tester, missed: _some(), size: const Size(360, 740));
    await tapOn(tester, _tray);
    await tapOn(tester, _in('e90', find.byTooltip('Seen')));
    expect(find.text('Undo'), findsOne);
  });
}
