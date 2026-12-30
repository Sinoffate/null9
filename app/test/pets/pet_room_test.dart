import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/pets/pet_room.dart';

void main() {
  const page = Key('page'), pet = Key('pet');

  Future<void> show(
    WidgetTester tester,
    Size size, {
    required Size holds,
    PetPlace place = PetPlace.corner,
    Alignment alignment = Alignment.center,
    Size wants = const Size(150, 190),
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox.fromSize(
          size: size,
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: size.height),
              child: PetRoom(
                place: place,
                alignment: alignment,
                pet: SizedBox.fromSize(key: pet, size: wants),
                child: SizedBox.fromSize(key: page, size: holds),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Rect of(WidgetTester tester, Key key) => tester.getRect(find.byKey(key));

  testWidgets('stands below the page, at the right', (tester) async {
    await show(
      tester,
      const Size(390, 600),
      holds: const Size(390, 380),
      alignment: Alignment.topLeft,
    );
    expect(of(tester, page), const Rect.fromLTWH(0, 0, 390, 380));
    expect(of(tester, pet), const Rect.fromLTWH(240, 410, 150, 190));
  });

  testWidgets('stands beside the page, which stays in the middle', (
    tester,
  ) async {
    await show(tester, const Size(800, 400), holds: const Size(400, 300));
    expect(of(tester, page), const Rect.fromLTWH(200, 50, 400, 300));
    expect(of(tester, pet), const Rect.fromLTWH(650, 210, 150, 190));
  });

  testWidgets('goes away where there is too little room, or the page scrolls', (
    tester,
  ) async {
    await show(tester, const Size(700, 400), holds: const Size(400, 300));
    expect(of(tester, page), const Rect.fromLTWH(150, 50, 400, 300));
    expect(of(tester, pet).size, Size.zero);
    await show(tester, const Size(800, 400), holds: const Size(380, 500));
    expect(of(tester, page), const Rect.fromLTWH(210, 0, 380, 500));
    expect(of(tester, pet).size, Size.zero);
  });

  testWidgets('stands above the page, and both are in the middle', (
    tester,
  ) async {
    const above = PetPlace.above;
    await show(
      tester,
      const Size(500, 500),
      holds: const Size(300, 100),
      place: above,
    );
    expect(of(tester, pet), const Rect.fromLTWH(175, 99, 150, 190));
    expect(of(tester, page), const Rect.fromLTWH(100, 301, 300, 100));
    // Alone, the page is where it always was.
    await show(
      tester,
      const Size(500, 300),
      holds: const Size(300, 100),
      place: above,
    );
    expect(of(tester, pet).size, Size.zero);
    expect(of(tester, page), const Rect.fromLTWH(100, 100, 300, 100));
  });
}
