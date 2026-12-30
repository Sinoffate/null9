import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/ranks.dart';
import 'package:null9/pets/add_pet.dart';
import 'package:null9/pets/pet_card.dart';
import 'package:null9/pets/pet_picture.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';
import 'pets.dart';

void main() {
  setUpAll(loadPets);

  final pet = find.byType(PetPicture);
  const member = {'view_channel', 'connect', 'speak'};

  Iterable<String> sent(OpenApp app) =>
      app.api.log.where((line) => line.contains(' pet '));

  Future<void> openCard(WidgetTester tester, OpenApp app) async {
    await app.open(tester);
    await app.openRoom(tester);
    await tapOn(tester, pet);
    // It looks up for a moment.
    await tester.pump(const Duration(seconds: 3));
  }

  Future<void> openSettings(WidgetTester tester, OpenApp app) async {
    await app.open(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(ChannelList),
        matching: find.text('Staff room'),
      ),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
  }

  test('says how many game nights there were', () {
    String words(int nights, [String kind = 'moth']) =>
        petWords(Pet(name: 'Lamp', kind: kind, gameNights: nights));
    expect(words(0), 'Moth. No game nights yet');
    expect(words(1), 'Moth. 1 game night');
    expect(words(31), 'Moth. 31 game nights');
    expect(words(31, 'comet'), '31 game nights');
  });

  testDesktop('is renamed by someone who may change the channel', (
    tester,
  ) async {
    final app = appWithPet();
    await openCard(tester, app);
    expect(find.text('Pebble. 31 game nights'), findsOne);
    await tapOn(tester, button('Rename'));
    await tester.enterText(field('Name'), 'x' * 31);
    await tapOn(tester, button('Rename').last);
    expect(find.text('A name can have at most 30 characters.'), findsOne);
    expect(sent(app), isEmpty);
    await tester.enterText(field('Name'), ' Rocky ');
    await tapOn(tester, button('Rename').last);
    expect(sent(app), ['set pet room pebble Rocky']);
    // The kind stays, and so does the card.
    expect(find.text('Pebble. 31 game nights'), findsOne);
  });

  testDesktop('is taken away after a question', (tester) async {
    final app = appWithPet();
    await openCard(tester, app);
    await tapOn(tester, button('Take it away'));
    expect(find.text('Take Gravel away?'), findsOne);
    expect(
      find.text('Its 31 game nights are gone too. A new pet starts small.'),
      findsOne,
    );
    await tapOn(tester, button('Keep it'));
    expect(sent(app), isEmpty);
    await tapOn(tester, button('Take it away'));
    app.api.serverList = [serverWithPet(null, seq: 101)];
    await tapOn(tester, button('Take it away').last);
    expect(sent(app), ['remove pet room']);
    expect(find.byType(Dialog), findsNothing);
    expect(pet, findsNothing);
  });

  testDesktop('everyone else can only hide it, and undo that', (tester) async {
    final app = appWithPet()
      ..api.serverList = [serverWithPet(gravel, held: member)];
    await openCard(tester, app);
    expect(button('Rename'), findsNothing);
    expect(button('Take it away'), findsNothing);
    await tapOn(tester, button('Hide pets for me'));
    expect(app.settings.showsPets, isFalse);
    expect(pet, findsNothing);
    expect(find.textContaining('Pets are hidden for you.'), findsOne);
    await tapOn(tester, find.text('Undo'));
    expect(app.settings.showsPets, isTrue);
    expect(pet, findsOne);
  });

  testDesktop('the card says so when someone else took the pet away', (
    tester,
  ) async {
    final app = appWithPet();
    await openCard(tester, app);
    await app.change(tester, null);
    expect(find.text('This pet is gone.'), findsOne);
  });

  testWidgets('the card on a phone ends above the call panel', (tester) async {
    final app = appWithPet();
    await app.open(tester, size: const Size(390, 1000));
    await app.openRoom(tester, joins: true);
    await tapOn(tester, find.text('Staff room').first);
    await app.callers(tester, ['ann']);
    await tapOn(tester, pet);
    await tester.pump(const Duration(seconds: 3));
    final last = tester.getRect(find.text('Take it away'));
    expect(last.bottom, lessThan(tester.getRect(find.text('Leave')).top));
    await tapOn(tester, find.text('Hide pets for me'));
    expect(pet, findsNothing);
    expect(app.settings.showsPets, isFalse);
  });

  testDesktop('someone who may change the channel adds one', (tester) async {
    final app = appWithPet(null);
    await openSettings(tester, app);
    await tapOn(tester, button('Add a pet'));
    expect(find.text('Add a pet to Staff room'), findsOne);
    expect(isEnabled(tester, 'Add it'), isFalse);
    await tester.enterText(field('Name'), 'Lamp');
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Moth'));
    app.api.serverList = [
      serverWithPet(const Pet(name: 'Lamp', kind: 'moth'), seq: 101),
    ];
    await tapOn(tester, button('Add it'));
    expect(sent(app), ['set pet room moth Lamp']);
    expect(find.text('Lamp. Moth. No game nights yet'), findsOne);
    await tapOn(tester, button('Open'));
    expect(button('Rename'), findsOne);
  });

  final without = {
    'on an older server': serverWithPet(null, knowsPets: false),
    'in the away channel': serverWithPet(
      null,
      away: const Away(channelId: 'room', minutes: 10),
    ),
    'for someone who may not change the channel': serverWithPet(
      null,
      held: {...member, 'change_channel_sound'},
    ),
  };
  for (final MapEntry(key: where, value: server) in without.entries) {
    testDesktop('there is nothing to add $where', (tester) async {
      final app = appWithPet()..api.serverList = [server];
      await openSettings(tester, app);
      expect(find.byType(AlertDialog), findsOne);
      expect(find.text('Add a pet'), findsNothing);
    });
  }

  testDesktop('a temporary channel can have none', (tester) async {
    final app = appWithPet(null);
    await app.open(tester);
    final room = app.session.channelOf('room')!;
    expect(canHavePet(app.session, room), isTrue);
    app.api.serverList = [
      serverWithPet(null, temporary: const Temporary(), seq: 101),
    ];
    await app.session.reload();
    final temporary = app.session.channelOf('room')!;
    expect(canHavePet(app.session, temporary), isFalse);
  });

  testDesktop('there is nothing to add without the switch', (tester) async {
    final app = appWithPet(null)..settings.triesLater = false;
    await openSettings(tester, app);
    expect(find.text('Add a pet'), findsNothing);
  });
}
