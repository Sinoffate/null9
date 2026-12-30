import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/pets/pet_drawing.dart';
import 'package:null9/pets/pet_picture.dart';
import 'package:null9/screens/voice_view.dart';

import '../permissions/open_app.dart';
import 'pets.dart';

void main() {
  setUpAll(loadPets);

  final pet = find.byType(PetPicture);
  PetPicture shown(WidgetTester tester) => tester.widget(pet);

  /// Past the time that a pet looks up.
  Future<void> wait(WidgetTester tester, [int seconds = 3]) =>
      tester.pump(Duration(seconds: seconds));

  CallState call(List<String> names) => CallState(
    phase: CallPhase.inCall,
    people: [
      for (final name in names)
        CallPerson(
          id: '$name:pc',
          name: name,
          isMe: name == 'ann',
          isMuted: false,
          isEncrypted: true,
        ),
    ],
  );

  testDesktop('sleeps in an empty channel, above the way in', (tester) async {
    final app = appWithPet();
    await app.open(tester);
    await app.openRoom(tester);
    expect(shown(tester).pose, PetPose.asleep);
    expect(shown(tester).kind, PetKind.pebble);
    expect(shown(tester).stage, 4);
    expect(find.text('Gravel'), findsOne);
    expect(
      tester.getBottomLeft(find.text('Gravel')).dy,
      lessThan(tester.getTopLeft(find.text('Join call')).dy),
    );
    expect(find.bySemanticsLabel('Gravel, a pet, asleep'), findsOne);
  });

  testDesktop('is not there without the switch, or if it is hidden', (
    tester,
  ) async {
    final app = appWithPet()..settings.triesLater = false;
    await app.open(tester);
    await app.openRoom(tester);
    expect(pet, findsNothing);
    app.settings.triesLater = true;
    await tester.pumpAndSettle();
    expect(pet, findsOne);
    app.settings.showsPets = false;
    await tester.pumpAndSettle();
    expect(pet, findsNothing);
    expect(find.text('Join call'), findsOne);
  });

  testDesktop('is not there while another interface is chosen', (tester) async {
    final app = appWithPet();
    await app.open(tester);
    await app.openRoom(tester);
    app.settings.interface = offeredInterfaces.first.id;
    await tester.pumpAndSettle();
    expect(pet, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testDesktop('wakes when people come, and sleeps when all have left', (
    tester,
  ) async {
    final app = appWithPet();
    await app.open(tester);
    await app.openRoom(tester);
    await app.callers(tester, ['tess']);
    expect(shown(tester).pose, PetPose.up);
    await wait(tester);
    expect(shown(tester).pose, PetPose.awake);
    expect(find.bySemanticsLabel('Gravel, a pet, awake'), findsOne);
    // Someone who leaves is no reason to look.
    await app.callers(tester, ['tess', 'mako']);
    await wait(tester);
    await app.callers(tester, ['mako']);
    expect(shown(tester).pose, PetPose.awake);
    await app.callers(tester, []);
    expect(shown(tester).pose, PetPose.asleep);
  });

  testDesktop('stands at the bottom right in a call, away from the people', (
    tester,
  ) async {
    final app = appWithPet();
    await app.open(tester);
    await app.openRoom(tester, joins: true);
    app.calls.state.value = call(['ann', 'tess']);
    await app.callers(tester, ['ann', 'tess']);
    await wait(tester);
    expect(shown(tester).pose, PetPose.awake);
    final page = tester.getRect(find.byType(VoiceView));
    final own = tester.getRect(pet);
    expect(own.right, greaterThan(page.right - 60));
    expect(own.left, greaterThan(tester.getRect(find.text('tess')).right));
  });

  testDesktop('gives way to a shared screen', (tester) async {
    final app = appWithPet();
    await app.open(tester);
    await app.openRoom(tester, joins: true);
    app.calls.state.value = call(['ann', 'tess']);
    await app.callers(tester, ['ann', 'tess']);
    await wait(tester);
    expect(pet, findsOne);
    app.calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: app.calls.state.value.people,
      shares: const [
        CallShare(
          id: 'tess:pc',
          name: 'tess',
          isMine: false,
          isEncrypted: true,
        ),
      ],
    );
    await tester.pump();
    expect(pet, findsNothing);
  });

  testDesktop('says that a game night counted, and that it has grown', (
    tester,
  ) async {
    final app = appWithPet(
      const Pet(name: 'Bubbles', kind: 'newt', gameNights: 9),
    );
    await app.open(tester);
    await app.openRoom(tester);
    await app.callers(tester, ['tess', 'mako', 'vee']);
    await wait(tester);
    await app.change(
      tester,
      const Pet(name: 'Bubbles', kind: 'newt', gameNights: 10),
    );
    expect(find.text('Game night 10. Bubbles has grown'), findsOne);
    expect(find.text('Bubbles'), findsOne);
    expect(shown(tester).pose, PetPose.up);
    expect(shown(tester).stage, 3);
    // Whoever comes does not end it.
    await wait(tester, 5);
    await app.callers(tester, ['tess', 'mako', 'vee', 'dax']);
    await wait(tester, 4);
    expect(find.textContaining('Game night 10'), findsOne);
    await wait(tester, 2);
    expect(find.textContaining('Game night'), findsNothing);
    await app.change(
      tester,
      const Pet(name: 'Bubbles', kind: 'newt', gameNights: 11),
    );
    expect(find.text('Game night 11'), findsOne);
    await wait(tester, 11);
    // Another pet has no news.
    await app.change(tester, null);
    expect(pet, findsNothing);
    await app.change(tester, gravel);
    expect(find.textContaining('Game night'), findsNothing);
  });

  testDesktop('rests while Null9 is not in front', (tester) async {
    final app = appWithPet();
    await app.open(tester);
    await app.openRoom(tester);
    void become(AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);
    addTearDown(() => become(AppLifecycleState.resumed));
    await app.callers(tester, ['tess']);
    expect(shown(tester).pose, PetPose.up);
    become(AppLifecycleState.inactive);
    await tester.pump();
    expect(shown(tester).pose, PetPose.awake);
    await app.callers(tester, ['tess', 'mako']);
    expect(shown(tester).pose, PetPose.awake);
    become(AppLifecycleState.resumed);
    await tester.pump();
    expect(shown(tester).pose, PetPose.awake);
  });

  testDesktop('a kind that only a newer version knows is drawn as Pebble', (
    tester,
  ) async {
    final app = appWithPet(
      const Pet(name: 'Zip', kind: 'comet', gameNights: 3),
    );
    await app.open(tester);
    await app.openRoom(tester);
    expect(shown(tester).kind, PetKind.pebble);
    await tapOn(tester, pet);
    expect(find.text('3 game nights'), findsOne);
    await wait(tester);
  });

  testWidgets('stands below the people on a phone, while there is room', (
    tester,
  ) async {
    final app = appWithPet();
    await app.open(tester, size: const Size(390, 1000));
    await app.openRoom(tester, joins: true);
    await tapOn(tester, find.text('Staff room').first);
    app.calls.state.value = call(['ann', 'tess']);
    await app.callers(tester, ['ann', 'tess']);
    await wait(tester);
    expect(pet, findsOne);
    final before = tester.getRect(find.text('tess').last);
    expect(tester.getRect(pet).top, greaterThan(before.bottom));
    app.calls.state.value = call([
      'ann',
      'tess',
      for (var n = 0; n < 9; n++) 'guest $n',
    ]);
    await tester.pump();
    expect(pet, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
