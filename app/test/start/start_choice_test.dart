import 'package:flutter_test/flutter_test.dart';
import 'package:null9/start/start_choice.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';

void main() {
  const workshop = StartPlace(
    joins: true,
    serverId: 's1',
    channelId: 'workshop',
    channelName: 'Workshop',
  );
  late FakeSettingsStore store;
  late Settings settings;

  setUp(() => settings = Settings(store = FakeSettingsStore()));

  Future<Settings> startAgain() async {
    await pumpEventQueue();
    final next = Settings(store);
    await next.load();
    return next;
  }

  test('is kept on this device, for each account', () async {
    settings.setStartPlace('ann', workshop);
    final next = await startAgain();
    expect(next.startPlaceOf('ann'), workshop);
    expect(next.startPlaceOf('ben'), isNull);
    next.setStartPlace('ann', null);
    expect((await startAgain()).startPlaceOf('ann'), isNull);
  });

  test('ignores what it can not read', () {
    for (final text in ['{', '[]', '{"joins":true}', 'null']) {
      settings.setChoice('start.place.ann', text);
      expect(settings.startPlaceOf('ann'), isNull, reason: text);
    }
  });

  test('a link or a notification is not a start by the person', () {
    bool isByPerson(List<String> arguments) =>
        settings.isStartedByPerson(arguments, version: '0.6.0');
    expect(isByPerson([]), isTrue);
    expect(isByPerson(['null9://join/voice.example.org']), isFalse);
    expect(isByPerson(['----AppNotificationActivated:']), isFalse);
  });

  test('neither is the start after an update, but the next one is', () async {
    settings.restartsAs('0.6.0');
    var next = await startAgain();
    expect(next.isStartedByPerson([], version: '0.6.0'), isFalse);
    next = await startAgain();
    expect(next.isStartedByPerson([], version: '0.6.0'), isTrue);
  });

  test('an update that did not work does not count', () async {
    settings.restartsAs('0.6.0');
    final next = await startAgain();
    expect(next.isStartedByPerson([], version: '0.5.0'), isTrue);
  });
}
