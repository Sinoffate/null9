import 'package:flutter_test/flutter_test.dart';
import 'package:null9/interfaces/power/power_look.dart';
import 'package:null9/interfaces/power/power_people.dart';
import 'package:null9/interfaces/power/power_street.dart';

void main() {
  test('Someone always gets the same look', () {
    expect(CharacterLook.of('mako'), CharacterLook.of('mako'));
  });

  test('People rarely look like someone else', () {
    final looks = {for (var n = 0; n < 200; n++) CharacterLook.of('person-$n')};
    expect(looks.length, greaterThan(180));
    expect({for (final look in looks) look.hair}, Hair.values.toSet());
    expect({for (final look in looks) look.clothes}, Clothes.values.toSet());
  });

  test('Every look and both streets can be drawn', () {
    for (final hair in Hair.values) {
      for (final clothes in Clothes.values) {
        final look = CharacterLook(
          hair: hair,
          clothes: clothes,
          hairColours: (ink, ink, ink),
          eye: ink,
          skin: white,
          skinShade: white,
          cloth: ink,
          clothShade: ink,
          hasGlasses: true,
        );
        final room = (Offset.zero & figureBox).inflate(12);
        for (final part in [...characterParts(look), ...lidParts(look)]) {
          final bounds = part.path.getBounds();
          expect(
            room.contains(bounds.topLeft) && room.contains(bounds.bottomRight),
            isTrue,
            reason: '$hair $clothes $bounds',
          );
        }
        expect(shadowOf(look).getBounds().isEmpty, isFalse);
      }
    }
    for (final street in [StreetLook.night, StreetLook.day]) {
      expect(streetParts(street), isNotEmpty);
    }
  });
}
