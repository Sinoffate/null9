import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/stream_details.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/stream_log/summary_page.dart';

import '../permissions/open_app.dart';

const _fine = StreamDetails(isMine: true, frameRate: 30);
const _slowLine = StreamDetails(isMine: true, limit: SendLimit.connection);

ShareDevice _device(String user) => ShareDevice(
  identity: '$user:1',
  deviceKey: 'key of $user',
  name: user == 'mako' ? 'Mako' : 'Tess',
  trust: DeviceTrust.notVerified,
);

void main() {
  late OpenApp it;
  late FakeStreamingSetUp stream;

  setUp(() => it = OpenApp());

  Future<void> open(
    WidgetTester tester, {
    Size size = desktop,
    bool triesLater = true,
  }) async {
    it
      ..now = tester.binding.clock.now
      ..settings.isTestVersion = true
      ..settings.triesLater = triesLater
      ..api.posted.addAll([
        for (final (n, title) in ['Racing', ''].indexed)
          Message(
            id: 'stream$n',
            channelId: 'room',
            seq: 90 + n,
            authorId: 'ann',
            authorName: 'Ann',
            body: title,
            nonce: 'n$n',
            createdAt: DateTime(2027, 1, 1, 21),
            isStream: true,
            streamEndedAt: DateTime(2027, 1, 1, 22),
          ),
      ]);
    await it.open(tester, size: size);
    stream = FakeStreamingSetUp(it, tester);
  }

  final line = find.text('See how it went');
  final title = find.text('How your stream went');

  testDesktop('nothing opens by itself, and a line leads to the page', (
    tester,
  ) async {
    await open(tester);
    await stream.run();
    expect(find.text('Your stream ended.'), findsOneWidget);
    expect(title, findsNothing);

    await tapOn(tester, line);
    expect(title, findsOneWidget);
    expect(find.text('Racing'), findsWidgets);
    expect(find.text('In Staff room, 1 January'), findsOneWidget);
    expect(find.text('10 minutes'), findsOneWidget);
    expect(find.text('watched at once, at most'), findsOneWidget);
    expect(find.text('2'), findsNWidgets(2));
    expect(find.text('Smooth for 8 of 10 minutes'), findsOneWidget);
    expect(
      find.textContaining('your connection was too slow for 2 minutes.'),
      findsOneWidget,
    );
    expect(find.textContaining("Viewers are not listed"), findsOneWidget);
    expect(
      find.textContaining("can't know how the picture looked"),
      findsOneWidget,
    );
    final page = find.byType(SummaryPage);
    for (final name in ['Mako', 'Tess']) {
      expect(
        find.descendant(of: page, matching: find.textContaining(name)),
        findsNothing,
      );
    }
    expect(line, findsNothing);
    await tapOn(tester, find.byTooltip('Back'));
    expect(page, findsNothing);
    expect(find.text('Ended streams'), findsOneWidget);
  });

  testDesktop('the line can be put away', (tester) async {
    await open(tester);
    await stream.run();
    await tapOn(tester, find.byTooltip('Put this away'));
    expect(line, findsNothing);
    expect(it.app.streamLog.summaries, hasLength(1));
  });

  testDesktop('the line is there during a call too', (tester) async {
    await open(tester);
    await it.session.joinCall(it.session.loadedChannel('room')!);
    await tester.pumpAndSettle();
    await stream.run();
    expect(line, findsOneWidget);
  });

  testDesktop('the streams page has it later', (tester) async {
    await open(tester);
    await stream.run();
    await tapOn(tester, find.byTooltip('Put this away'));
    await tapOn(tester, find.text('Streams').first);
    // Only the one that this device knows something about.
    await tapOn(tester, button('See how it went'));
    expect(title, findsOneWidget);
  });

  testDesktop('leads to the others, and deletes them', (tester) async {
    await open(tester);
    await stream.run();
    await stream.run(id: 'stream1');
    await tapOn(tester, line);
    expect(find.text('Your stream'), findsOneWidget);
    expect(find.text('Your streams before that'), findsOneWidget);
    await tapOn(tester, find.text('Racing'));
    expect(find.text('Your other streams'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Delete this'));
    expect(title, findsNothing);
    expect(it.app.streamLog.summaries, hasLength(1));
    await tapOn(tester, find.text('Undo'));
    expect(title, findsOneWidget);
    expect(it.app.streamLog.summaries, hasLength(2));
    await tapOn(tester, find.byTooltip('Delete Your stream'));
    expect(title, findsOneWidget);
    expect(find.text('Your other streams'), findsNothing);
    await tapOn(tester, find.text('Undo'));
    await tapOn(tester, button('Delete all'));
    expect(title, findsNothing);
    expect(find.textContaining('Your 2 streams are deleted'), findsOneWidget);
    expect(it.app.streamLog.summaries, isEmpty);
    // The undo goes by itself.
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
  });

  testDesktop('a stream from OBS says what Null9 does not know', (
    tester,
  ) async {
    await open(tester);
    await it.session.joinCall(it.session.loadedChannel('room')!);
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      isStreaming: true,
    );
    await tester.pump(const Duration(minutes: 3));
    it.calls.state.value = const CallState(phase: CallPhase.inCall);
    await tester.pumpAndSettle();
    await tapOn(tester, line);
    expect(find.text('Your stream from OBS'), findsOneWidget);
    expect(find.text('3 minutes'), findsOneWidget);
    expect(find.textContaining('The picture came from OBS'), findsOneWidget);
    expect(find.textContaining('Smooth'), findsNothing);
  });

  testDesktop('signing out takes all of it along', (tester) async {
    await open(tester);
    await stream.run();
    expect(it.store.saved, contains('streams.log'));
    await it.app.signOut();
    await tester.pumpAndSettle();
    expect(it.store.saved, isNot(contains('streams.log')));
  });

  testDesktop('signing out during a stream leaves nothing of it', (
    tester,
  ) async {
    await open(tester);
    await stream.begin();
    await tester.pump(const Duration(minutes: 1));
    await it.app.signOut();
    await tester.pumpAndSettle();
    expect(it.app.streamLog.summaries, isEmpty);
    expect(it.store.saved, isNot(contains('streams.log')));
  });

  // What goes to the server with it and without it.
  final sent = <bool, List<String>>{};
  for (final counts in [true, false]) {
    testDesktop('tells the server nothing, ${counts ? 'on' : 'off'}', (
      tester,
    ) async {
      final printed = <String>[];
      final print = debugPrint;
      debugPrint = (text, {wrapWidth}) => printed.add('$text');
      addTearDown(() => debugPrint = print);
      await open(tester, triesLater: counts);
      it.api.log.clear();
      it.live.socket.sent.clear();
      await stream.run();
      if (counts) {
        await tapOn(tester, line);
        await tapOn(tester, find.byTooltip('Delete this'));
      } else {
        expect(line, findsNothing);
      }
      debugPrint = print;
      sent[counts] = [
        // Tasks need the same switch, and are asked about after each new connection.
        ...it.api.log.where((call) => call != 'my tasks'),
        for (final message in it.live.socket.sent) '$message',
      ];
      expect(printed, isEmpty);
      if (!counts) expect(sent[true], sent[false]);
    });
  }

  for (final size in const [phone, Size(360, 640), desktop]) {
    testWidgets('fits at $size with large text', (tester) async {
      await open(tester, size: size);
      await stream.run();
      await stream.run(id: 'stream1');
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tapOn(tester, line);
      expect(title, findsOneWidget);
      await tester.scrollUntilVisible(
        button('Delete all'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(SummaryPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tapOn(tester, button('Delete all'));
      expect(title, findsNothing);
    });
  }
}

/// Streams for ten minutes, two of them over a slow connection.
class FakeStreamingSetUp {
  FakeStreamingSetUp(this.it, this.tester);

  final OpenApp it;
  final WidgetTester tester;

  Future<void> begin({String id = 'stream0'}) async {
    it.calls.streaming.details = _fine;
    it.calls.streaming.state.value = StreamState(
      phase: StreamPhase.live,
      channelId: 'room',
      streamId: id,
      isEncrypted: true,
    );
    it.calls.watching.state.value = WatchState(
      own: OwnShareState(
        channelId: 'room',
        streamId: id,
        viewers: [_device('mako'), _device('tess')],
      ),
    );
  }

  Future<void> run({String id = 'stream0'}) async {
    await begin(id: id);
    await tester.pump(const Duration(minutes: 4));
    it.calls.streaming.details = _slowLine;
    await tester.pump(const Duration(minutes: 2));
    it.calls.streaming.details = _fine;
    await tester.pump(const Duration(minutes: 4));
    it.calls.watching.state.value = const WatchState();
    it.calls.streaming.state.value = const StreamState();
    await tester.pumpAndSettle();
  }
}
