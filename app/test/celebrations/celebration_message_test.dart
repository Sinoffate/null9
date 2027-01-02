import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/celebrations/celebration.dart';
import 'package:null9/celebrations/celebration_card.dart';
import 'package:null9/interfaces/front_page/headline.dart';
import 'package:null9/profiles/profile_page.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/state/session.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';

const _body =
    r'Celebrating today: Vee, "The \*day\*". Ann, 3 years in nullHybrid.';
const _about = Celebration(
  month: 12,
  day: 30,
  people: [
    CelebratedPerson(
      userId: 'vee',
      name: 'Vee',
      words: 'The *day* https://example.org',
    ),
    CelebratedPerson(userId: 'tess', name: 'Tess', years: 3),
  ],
);
const _ofAnn = Celebration(
  month: 12,
  day: 30,
  people: [CelebratedPerson(userId: 'ann', name: 'Ann', words: 'My game')],
);

void main() {
  late OpenApp it;
  late Message message;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.serverList = [serverWith(hasCelebrations: true, hasPins: true)];
  });

  Future<void> open(
    WidgetTester tester, {
    Celebration about = _about,
    Size size = desktop,
  }) {
    message = it.api.post('netcode', _body, celebration: about);
    return it.open(tester, size: size);
  }

  Future<void> openMenu(WidgetTester tester) =>
      tapOn(tester, find.byTooltip('Message options'));

  testDesktop('says who is celebrated, and why', (tester) async {
    await open(tester);
    expect(find.text('nullHybrid'), findsWidgets);
    expect(find.text('Celebrating today, 30 December'), findsOne);
    expect(find.text('Vee'), findsWidgets);
    // As typed, without links or formatting.
    expect(find.text('The *day* https://example.org'), findsOne);
    expect(find.text('3 years in nullHybrid'), findsOne);
    expect(find.textContaining('Celebrating today:'), findsNothing);
  });

  testDesktop('hides an invite in the words during a stream', (tester) async {
    await open(
      tester,
      about: const Celebration(
        month: 12,
        day: 30,
        people: [
          CelebratedPerson(
            userId: 'vee',
            name: 'Vee',
            words: 'Join https://voice.example.org/#c0de',
          ),
        ],
      ),
    );
    expect(find.textContaining('c0de'), findsOne);

    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await tester.pumpAndSettle();
    expect(find.text('Join (invite hidden)'), findsOne);
    expect(find.textContaining('c0de'), findsNothing);
  });

  testDesktop('is plain text for who does not try it', (tester) async {
    it.settings.triesLater = false;
    await open(tester);
    expect(find.byType(CelebrationCard), findsNothing);
    expect(find.textContaining('Celebrating today:'), findsOne);
  });

  testDesktop('offers nothing that would keep or change the words', (
    tester,
  ) async {
    await open(tester);
    await openMenu(tester);
    for (final text in [
      'Edit', 'Pin to this channel', 'Keep', 'Report', 'Take mine out', //
      'My days…',
    ]) {
      expect(find.text(text), findsNothing, reason: text);
    }
    expect(find.text('Reply in a thread'), findsOne);
    await tapOn(tester, find.text('Delete'));
    await tapOn(tester, button('Delete'));
    expect(it.api.log, contains('delete ${message.id}'));
  });

  testDesktop('people can take themselves out', (tester) async {
    await open(tester, about: _ofAnn);
    await openMenu(tester);
    await tapOn(tester, find.text('Take mine out'));
    expect(it.api.log, contains('take out of ${message.id}'));
  });

  testDesktop('leads to one\'s own days', (tester) async {
    await open(tester, about: _ofAnn);
    await openMenu(tester);
    await tapOn(tester, find.text('My days…'));
    expect(find.byType(ProfilePage), findsOne);
  });

  testDesktop('can be copied', (tester) async {
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    await open(tester);
    await openMenu(tester);
    await tapOn(tester, find.text('Copy text'));
    expect(copied.single, {
      'text':
          'Celebrating today, 30 December\n'
          'Vee: The *day* https://example.org\n'
          'Tess: 3 years in nullHybrid',
    });
  });

  testDesktop('tells nobody that it came', (tester) async {
    await it.open(tester);
    final arrived = <ArrivedMessage>[];
    addTearDown(it.session.arrivals.listen(arrived.add).cancel);
    final next = it.api.post('roadmap', _body, celebration: _about);
    it.live.event('message_created', 1001, message: next);
    await tester.pumpAndSettle();
    expect(arrived, isEmpty);
    final usual = it.api.post('roadmap', 'Hello', by: 'vee');
    it.live.event('message_created', 1002, message: usual);
    await tester.pumpAndSettle();
    expect(arrived, hasLength(1));
  });

  testDesktop('is no headline', (tester) async {
    await open(tester);
    expect(newestIn([message]), isNull);
  });

  testWidgets('fits a phone', (tester) async {
    await open(tester, about: _ofAnn, size: phone);
    await tapOn(tester, find.textContaining('netcode').first);
    expect(tester.takeException(), isNull);
    expect(find.byType(MessageTile), findsOne);
    expect(find.text('My game'), findsOne);
  });
}
