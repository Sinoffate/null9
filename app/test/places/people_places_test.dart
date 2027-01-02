import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/places/people_places.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';

CallPerson _person(String id) => CallPerson(
  id: id,
  name: id,
  isMe: false,
  isMuted: false,
  isEncrypted: true,
);

void main() {
  late FakeCallService calls;
  late Settings settings;
  late PeoplePlaces places;
  String? server = 's1';

  void come(List<String> ids) => calls.state.value = CallState(
    phase: CallPhase.inCall,
    people: [FakeCallService.me, for (final id in ids) _person(id)],
  );

  setUp(() {
    server = 's1';
    calls = FakeCallService();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    places = PeoplePlaces(calls, settings, server: () => server);
    addTearDown(places.dispose);
  });

  test('is off at first, and turning it on spreads everyone evenly', () {
    come(['ben:1', 'cleo:1', 'dax:1']);
    expect(places.isOn, isFalse);
    expect(calls.places, isNull);
    expect(places.of('ben'), -85);
    expect(settings.choicesWith('place.'), isEmpty);
    places.isOn = true;
    expect(calls.places, {'ben': -85, 'cleo': 0, 'dax': 85});
    places.isOn = false;
    expect(calls.places, isNull);
  });

  test('someone new takes the largest gap, and nobody else moves', () {
    come(['ben:1', 'cleo:1']);
    places.isOn = true;
    expect(places.newest, isNull);
    come(['ben:1', 'cleo:1', 'dax:1']);
    expect(calls.places, {'ben': -85, 'cleo': 85, 'dax': 0});
    expect(places.newest?.userId, 'dax');
  });

  test('someone who comes back gets their old place', () {
    come(['ben:1', 'cleo:1']);
    places
      ..isOn = true
      ..move('ben', 30)
      ..keep('ben');
    come(['cleo:1']);
    come(['cleo:1', 'ben:2']);
    expect(calls.places, {'cleo': 85, 'ben': 30});
  });

  test('each server has its own places', () {
    come(['ben:1']);
    places.isOn = true;
    places.nudge('ben', toTheLeft: true);
    expect(places.of('ben'), -15);
    server = 's2';
    come(['ben:1']);
    expect(places.of('ben'), 0);
    server = 's1';
    come(['ben:1']);
    expect(places.of('ben'), -15);
  });

  test('someone with two devices has one place', () {
    come(['ben:1', 'ben:2', 'cleo:1']);
    places.isOn = true;
    expect(places.people, hasLength(2));
    expect(calls.places, {'ben': -85, 'cleo': 85});
  });

  test('moving is heard at once, ends at the side, and is kept later', () {
    come(['ben:1']);
    places
      ..isOn = true
      ..move('ben', 170);
    expect(calls.places, {'ben': 85});
    expect(settings.choice<num>('place.s1.ben'), 0);
    places.keep('ben');
    expect(settings.choice<num>('place.s1.ben'), 85);
    places.nudge('ben', toTheLeft: false);
    expect(places.of('ben'), 85);
  });

  test('all in the middle, and spread again in the same order', () {
    come(['ben:1', 'cleo:1', 'dax:1']);
    places
      ..isOn = true
      ..move('ben', 80)
      ..keep('ben')
      ..move('dax', -20)
      ..keep('dax')
      ..spreadEvenly();
    expect(calls.places, {'dax': -85, 'cleo': 0, 'ben': 85});
    places.putAllInTheMiddle();
    expect(calls.places!.values, everyElement(0));
  });

  test('is not there without the switch or on a phone', () {
    come(['ben:1']);
    places.isOn = true;
    expect(calls.preparesPlaces, isTrue);
    settings.triesLater = false;
    expect((calls.preparesPlaces, calls.places), (false, null));
    settings.triesLater = true;
    calls.canPlacePeople = false;
    come(['ben:1']);
    expect((places.isOffered, calls.places), (false, null));
  });

  test('the place of a guest lasts for the call, and nothing is kept', () {
    calls = FakeCallService();
    places = PeoplePlaces(
      calls,
      settings,
      server: () => server,
      canKeep: (userId) => userId != 'guest',
    );
    addTearDown(places.dispose);
    come(['ben:1', 'guest:1']);
    places
      ..isOn = true
      ..move('guest', 30)
      ..keep('guest')
      ..nudge('guest', toTheLeft: true);
    expect(calls.places, {'ben': -85, 'guest': 15});
    expect(
      settings.choicesWith('place.'),
      unorderedEquals(['place.on', 'place.s1.ben']),
    );
    calls.state.value = const CallState();
    come(['ben:1', 'guest:1']);
    expect(calls.places, {'ben': -85, 'guest': 85});
  });

  test('forgetting removes all of it', () {
    come(['ben:1']);
    places.isOn = true;
    PeoplePlaces.forget(settings);
    expect(settings.choicesWith('place.'), isEmpty);
    expect(calls.places, isNull);
  });

  test('the largest gap can be at an end', () {
    expect(PeoplePlaces.largestGap([]), 0);
    expect(PeoplePlaces.largestGap([0]), -85);
    expect(PeoplePlaces.largestGap([-85, 0]), 85);
    expect(PeoplePlaces.largestGap([-85, 0, 85]), -42.5);
  });

  test('has words for each place', () {
    expect(
      [-85, -42, -15, 0, 15, 42, 85].map((d) => PeoplePlaces.inWords(d * 1.0)),
      [
        'Far left',
        'Left',
        'A little left',
        'In the middle',
        'A little right',
        'Right',
        'Far right',
      ],
    );
  });
}
