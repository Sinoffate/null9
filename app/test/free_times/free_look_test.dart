import 'package:flutter_test/flutter_test.dart';
import 'package:null9/free_times/free_look.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

void main() {
  test('the numbers can be read on every step, in dark and in light', () {
    for (final look in [Look.standard, Look.light]) {
      final palette = Palette.of(look);
      for (var step = 0; step <= 20; step++) {
        final back = palette.countColour(step / 20);
        expect(
          contrast(palette.inkOnCount(back), back),
          greaterThanOrEqualTo(4.5),
          reason: '${look.name}, $step',
        );
      }
      expect(
        contrast(Palette.inkOn(palette.freeColour), palette.freeColour),
        greaterThanOrEqualTo(4.5),
      );
    }
  });
}
