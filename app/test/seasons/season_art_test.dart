import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/seasons/season.dart';
import 'package:null9/seasons/season_art.dart';
import 'package:null9/theme/backdrop.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

const _size = Size(500, 400);

Future<Uint8List> _pixels(void Function(Canvas canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder)..clipRect(Offset.zero & _size));
  final picture = recorder.endRecording();
  final image = await picture.toImage(_size.width.ceil(), _size.height.ceil());
  final bytes = await image.toByteData();
  picture.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Set<int> _colours(Uint8List bytes) => {
  for (var n = 0; n < bytes.length; n += 4)
    0xFF000000 | bytes[n] << 16 | bytes[n + 1] << 8 | bytes[n + 2],
};

void main() {
  for (final look in Look.readyMade) {
    testWidgets('keeps text readable on "${look.name}"', (tester) async {
      final palette = Palette.of(look, hasSeasons: true);
      final fronts = [
        palette.text,
        palette.muted,
        palette.warning,
        palette.danger,
        for (final role in const [0xFF2255CC, 0xFF22AA66, 0xFFCC3377])
          palette.roleOnMain(Color(role))!,
      ];
      await tester.runAsync(() async {
        for (final season in Season.values) {
          final time = ValueNotifier(4.2);
          addTearDown(time.dispose);
          final painter = SeasonPainter(season, palette.seasons[season]!, time);
          void ground(Canvas canvas) {
            canvas.drawColor(palette.main, BlendMode.src);
            ScenePainter(palette).paint(canvas, _size);
          }

          final without = await _pixels(ground);
          final bytes = await _pixels((canvas) {
            ground(canvas);
            painter.paint(canvas, _size);
          });
          expect(bytes, isNot(without), reason: '$season can be seen');
          for (final colour in _colours(bytes)) {
            for (final front in fronts) {
              // The pixels are rounded.
              expect(
                contrast(front, Color(colour)),
                greaterThanOrEqualTo(4.45),
                reason: '$front on ${Color(colour)} in $season',
              );
            }
          }
        }
      });
    });
  }

  test('fireworks never flash, and there are never more than two', () {
    const step = 1 / 60;
    final before = <Offset, double>{};
    var most = 0;
    for (var time = 0.0; time < 120; time += step) {
      final now = fireworksAt(time, _size);
      most = now.length > most ? now.length : most;
      for (final one in now) {
        // From nothing to all of it, or back, takes at least most of a second.
        expect(
          (one.strength - (before[one.centre] ?? 0)).abs(),
          lessThan(1.5 * step),
        );
        before[one.centre] = one.strength;
      }
      // One that is gone was faint before.
      before.removeWhere((centre, strength) {
        final isGone = now.every((one) => one.centre != centre);
        if (isGone) expect(strength, lessThan(0.03));
        return isGone;
      });
    }
    expect(most, 2);
  });

  Future<void> show(
    WidgetTester tester, {
    Season? season = Season.snow,
    bool isResting = false,
    MediaQueryData data = const MediaQueryData(size: _size),
  }) => tester.pumpWidget(
    MaterialApp(
      theme: Palette.of(Look.standard).theme,
      home: MediaQuery(
        data: data,
        child: Scaffold(
          body: SeasonLayer(
            season: season,
            isResting: isResting,
            child: const TextField(),
          ),
        ),
      ),
    ),
  );

  final art = find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter is SeasonPainter,
  );
  double timeOf(WidgetTester tester) =>
      (tester.widget<CustomPaint>(art).painter! as SeasonPainter).time.value;

  testWidgets('moves, and stands still while it rests or is behind', (
    tester,
  ) async {
    await show(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(timeOf(tester), closeTo(1, 0.1));
    await show(tester, isResting: true);
    final rested = timeOf(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(timeOf(tester), rested);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await show(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(timeOf(tester), rested);
  });

  testWidgets('is not there for less motion or more contrast', (tester) async {
    for (final data in const [
      MediaQueryData(size: _size, disableAnimations: true),
      MediaQueryData(size: _size, highContrast: true),
    ]) {
      await show(tester, data: data);
      expect(art, findsNothing);
    }
  });

  testWidgets('keeps what is in front as it was when it begins', (
    tester,
  ) async {
    await show(tester, season: null);
    await tester.enterText(find.byType(TextField), 'half a word');
    await show(tester);
    expect(art, findsOneWidget);
    expect(find.text('half a word'), findsOneWidget);
  });
}
