import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/counters/counter_on_stream.dart';

import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';

const _deaths = Counter(id: 'd', name: 'Deaths', number: 47);

Message _stream({
  String by = 'mako',
  CounterCorner? corner = CounterCorner.topRight,
  DateTime? ended,
}) => Message(
  id: 'hills',
  channelId: 'room',
  seq: 102,
  authorId: by,
  authorName: by == 'ann' ? 'Ann' : 'Mako',
  body: 'Racing in the hills',
  nonce: 'nonce hills',
  createdAt: DateTime.now(),
  isStream: true,
  streamEndedAt: ended,
  streamCounter: corner == null ? null : StreamCounter('d', corner),
);

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
    it.api
      ..serverList = [serverWith(hasCounters: true, hasPins: true)]
      ..counterLists['room'] = const [_deaths];
  });

  /// Opens the stream that Mako runs, and watches it.
  Future<void> watch(WidgetTester tester, {Size size = desktop}) async {
    it.api.posted.add(_stream());
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Streams').first);
    await tapOn(tester, button('Chat'));
    it.calls.watching.state.value = const WatchState(
      watched: [
        WatchedShare(
          id: 1,
          channelId: 'room',
          userId: 'mako',
          streamId: 'hills',
          name: 'Mako',
          phase: WatchPhase.watching,
          sharer: ShareDevice(
            identity: 'mako:1',
            deviceKey: 'key of mako:1',
            name: 'Mako',
            trust: DeviceTrust.notVerified,
            isMe: false,
            isInCall: true,
          ),
          hasPicture: true,
        ),
      ],
    );
    await tester.pumpAndSettle();
  }

  final chip = find.byType(CounterChip);

  testDesktop('everyone who watches sees it, and can hide it', (tester) async {
    await watch(tester);
    expect(
      find.descendant(of: chip, matching: find.text('47')),
      findsOneWidget,
    );
    it.live.push({
      'type': 'counters',
      'server_id': 's1',
      'channel_id': 'room',
      'counters': [
        {
          'id': 'd',
          'name': 'Deaths',
          'number': 48,
          'changed_by': 'mako',
          'changed_by_name': 'Mako',
          'can_undo': true,
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: chip, matching: find.text('48')),
      findsOneWidget,
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('picture 1')));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    await tapOn(tester, find.byTooltip('Hide the counter'));
    expect(chip, findsNothing);
    await tapOn(tester, find.byTooltip('Show the counter'));
    expect(chip, findsOneWidget);
  });

  testDesktop('it is gone once the picture is covered', (tester) async {
    await watch(tester);
    expect(chip, findsOneWidget);
    final share = it.calls.watching.state.value.watched.single;
    it.calls.watching.state.value = WatchState(
      watched: [
        WatchedShare(
          id: share.id,
          channelId: share.channelId,
          userId: share.userId,
          streamId: share.streamId,
          name: share.name,
          phase: WatchPhase.reconnecting,
          sharer: share.sharer,
          hasPicture: true,
        ),
      ],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(chip, findsNothing);
  });

  testDesktop('it is gone once the counter is removed', (tester) async {
    await watch(tester);
    expect(chip, findsOneWidget);
    it.live.push({
      'type': 'counters',
      'server_id': 's1',
      'channel_id': 'room',
      'counters': <Object>[],
    });
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
    expect(find.byTooltip('Show the counter'), findsNothing);
  });

  testDesktop('nothing shows without the switch', (tester) async {
    it.settings.triesLater = false;
    await watch(tester);
    expect(chip, findsNothing);
  });

  testWidgets('on a phone a switch hides it', (tester) async {
    await watch(tester, size: phone);
    expect(chip, findsOneWidget);
    expect(find.text('Only you decide this for yourself'), findsOneWidget);
    await tapOn(tester, find.text('Show the counter on this stream'));
    expect(chip, findsNothing);
    await tapOn(tester, find.text('Show the counter on this stream'));
    expect(chip, findsOneWidget);
  });

  group('the person who streams', () {
    Future<void> openMenu(WidgetTester tester, Message stream) async {
      it.api.posted.add(stream);
      await it.open(tester);
      await tapOn(tester, find.text('Staff room').first);
      await tapOn(tester, find.byTooltip('Kept here'));
      await tapOn(tester, find.byTooltip('Options of Deaths'));
    }

    testDesktop('picks a corner', (tester) async {
      await openMenu(tester, _stream(by: 'ann', corner: null));
      await tapOn(tester, find.text('Show on my stream…'));
      expect(find.text('Show Deaths on my stream'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Bottom left'));
      await tapOn(tester, button('Show it'));
      expect(it.api.log, contains('show d on hills bottomLeft'));
      expect(find.text('Show Deaths on my stream'), findsNothing);
    });

    testDesktop('can bring it back into their own preview', (tester) async {
      it.api.posted.add(_stream(by: 'ann'));
      it.calls.streaming
        ..preview = const Text('what I stream')
        ..state.value = const StreamState(
          phase: StreamPhase.live,
          channelId: 'room',
          streamId: 'hills',
        );
      it.calls.watching.state.value = const WatchState(
        own: OwnShareState(channelId: 'room', streamId: 'hills'),
      );
      await it.open(tester);
      await tapOn(tester, button('Show preview').first);
      expect(find.byTooltip('Show the counter'), findsNothing);
      it.session.counters.setHiddenOn('hills', isHidden: true);
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Show the counter'));
      expect(it.session.counters.isHiddenOn('hills'), isFalse);
      expect(find.byTooltip('Show the counter'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testDesktop('takes it off', (tester) async {
      await openMenu(tester, _stream(by: 'ann'));
      await tapOn(tester, find.text('Take it off my stream'));
      expect(it.api.log, contains('hide the counter on hills'));
    });

    testDesktop('has nothing to choose once the stream is over', (
      tester,
    ) async {
      await openMenu(tester, _stream(by: 'ann', ended: DateTime.now()));
      expect(find.textContaining('my stream'), findsNothing);
    });
  });

  group('the sign', () {
    Future<Size> sizeIn(WidgetTester tester, Size picture) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Center(
            child: SizedBox.fromSize(
              size: picture,
              child: CounterOver(
                counter: _deaths,
                corner: CounterCorner.bottomLeft,
                onHide: () {},
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      return chip.evaluate().isEmpty ? Size.zero : tester.getSize(chip);
    }

    testDesktop('gets smaller with the picture', (tester) async {
      final large = await sizeIn(tester, const Size(780, 440));
      final small = await sizeIn(tester, const Size(330, 186));
      expect(small.height, lessThan(large.height));
      final name = tester.widget<Text>(find.text('Deaths'));
      expect(name.style!.fontSize, greaterThanOrEqualTo(14));
      expect(await sizeIn(tester, const Size(319, 180)), Size.zero);
    });

    testDesktop('a long name leaves room', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Center(
            child: SizedBox(
              width: 330,
              height: 186,
              child: CounterOver(
                counter: Counter(id: 'd', name: 'W' * 40, number: 999999),
                corner: CounterCorner.topLeft,
                onHide: () {},
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('999999'), findsOneWidget);
    });
  });
}
