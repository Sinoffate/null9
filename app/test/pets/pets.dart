import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/ranks.dart';
import 'package:null9/pets/pet_drawing.dart';

import '../permissions/open_app.dart';

/// Loads every drawing, so that a pet is there with the first picture of a test.
Future<void> loadPets() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await Future.wait([
    for (final kind in PetKind.values)
      for (var stage = 1; stage <= 5; stage++)
        for (final pose in PetPose.values) PetDrawing.load(kind, stage, pose),
  ]);
}

const gravel = Pet(name: 'Gravel', kind: 'pebble', gameNights: 31);

/// A server whose voice channel "Staff room" has this pet.
ServerDetails serverWithPet(
  Pet? pet, {
  Set<String> held = all,
  bool knowsPets = true,
  Temporary? temporary,
  Away? away,
  int seq = 100,
}) {
  final server = serverWith(held: held, ownerId: 'x', away: away, seq: seq);
  return server.withChannels([
    for (final channel in server.channels)
      if (channel.kind == ChannelKind.voice)
        Channel(
          id: channel.id,
          name: channel.name,
          kind: channel.kind,
          groupId: channel.groupId,
          temporary: temporary,
          permissions: held,
          pet: pet,
          knowsPets: knowsPets,
        )
      else
        channel,
  ]);
}

/// The app with the switch for later features on.
OpenApp appWithPet([Pet? pet = gravel]) => OpenApp()
  ..settings.isTestVersion = true
  ..settings.triesLater = true
  ..api.serverList = [serverWithPet(pet)];

extension PetApp on OpenApp {
  Future<void> openRoom(WidgetTester tester, {bool joins = false}) async {
    final room = session.channelOf('room')!;
    session.selectChannel(room.id);
    await tester.pumpAndSettle();
    if (joins) {
      await session.joinCall(room);
      await tester.pumpAndSettle();
    }
  }

  /// The server says who is in the call in the voice channel.
  Future<void> callers(WidgetTester tester, List<String> ids) async {
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ids,
      'calls': {
        'room': {for (final id in ids) id: <String, Object?>{}},
      },
    });
    // Not until everything has settled, because a pet looks up only for a moment.
    await tester.pump();
    await tester.pump();
  }

  /// The server says that the voice channel has another pet, or none.
  Future<void> change(WidgetTester tester, Pet? pet) async {
    api.serverList = [serverWithPet(pet, seq: 101)];
    await session.reload();
    await tester.pump();
    await tester.pump();
  }
}
