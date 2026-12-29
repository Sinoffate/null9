import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/theme/backdrop.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/theme_picture.dart';

ThemePicture _plain(int light) => ThemePicture.check(
  writeBackdrop(
    Uint8List.fromList(List.filled(8 * 8 * 4, light)),
    8,
    8,
    bits: 0,
  ),
)!;

const _text = Color(0xFFFFFFFF);

Look _look(Scene scene) => Look(
  name: 'Drawn',
  list: const Color(0xFF101010),
  background: const Color(0xFF101010),
  text: _text,
  accent: const Color(0xFFFFFF00),
  scene: scene,
  sceneColour: const Color(0xFFFF00FF),
);

Future<Uint8List> _pixels(ScenePainter painter, Size size) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(painter.palette.main, BlendMode.src);
  painter.paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.ceil(), size.height.ceil());
  final bytes = await image.toByteData();
  picture.dispose();
  image.dispose();
  return bytes!.buffer.asUint8List();
}

void main() {
  for (final scene in Scene.values) {
    // What the palette promises holds only if no scene mixes a stronger colour.
    testWidgets('keeps text readable on every dot of ${scene.name}', (
      tester,
    ) async {
      final painter = ScenePainter(Palette.of(_look(scene)));
      await tester.runAsync(() async {
        for (final size in const [Size(640, 400), Size(300, 600)]) {
          final bytes = await _pixels(painter, size);
          final colours = <int>{
            for (var n = 0; n < bytes.length; n += 4)
              bytes[n] << 16 | bytes[n + 1] << 8 | bytes[n + 2],
          };
          expect(colours.length > 1, scene != Scene.none);
          final worst = colours
              .map((c) => contrast(_text, Color(0xFF000000 | c)))
              .reduce((a, b) => a < b ? a : b);
          expect(worst, greaterThanOrEqualTo(7));
          expect(await _pixels(painter, size), bytes, reason: 'stands still');
        }
        for (final size in const [Size.zero, Size(1, 1), Size(3000, 40)]) {
          painter.paint(Canvas(ui.PictureRecorder()), size);
        }
      });
    });
  }

  // Any picture lies between a white and a black one.
  for (final background in const [
    0xFF101010,
    0xFF122022,
    0xFFFFFFFF,
    0xFF808080,
  ]) {
    testWidgets('keeps text readable on a picture on $background', (
      tester,
    ) async {
      final palettes = <Palette>[
        for (final light in const [0, 255])
          Palette.of(
            Look.standard.copyWith(
              background: Color(background),
              text: background == 0xFFFFFFFF
                  ? const Color(0xFF10272A)
                  : const Color(0xFFEAF3F0),
              picture: _plain(light),
            ),
          ),
      ];
      final shown = <Color>{};
      for (final palette in palettes) {
        await tester.runAsync(() async {
          await tester.pumpWidget(
            MaterialApp(
              theme: palette.theme,
              home: RepaintBoundary(
                child: ColoredBox(
                  color: palette.main,
                  child: BackdropArt(palette),
                ),
              ),
            ),
          );
          await precacheImage(
            ThemePictureImage(palette.look.picture!),
            tester.element(find.byType(BackdropArt)),
          );
          await tester.pump();
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find
                .ancestor(
                  of: find.byType(BackdropArt),
                  matching: find.byType(RepaintBoundary),
                )
                .first,
          );
          final image = await boundary.toImage();
          final bytes = (await image.toByteData())!.buffer.asUint8List();
          final dot = Color.fromARGB(255, bytes[0], bytes[1], bytes[2]);
          image.dispose();
          for (final colour in [
            palette.text,
            palette.muted,
            palette.warning,
            palette.danger,
          ]) {
            expect(contrast(colour, dot), greaterThanOrEqualTo(4.4));
          }
          shown.add(dot);
        });
      }
      // Gray leaves little room for a picture, the others show one.
      if (background != 0xFF808080) expect(shown, hasLength(2));
    });
  }

  Future<void> show(
    WidgetTester tester,
    Look look, {
    bool highContrast = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(look).theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(highContrast: highContrast),
          child: child!,
        ),
        home: const Material(child: Backdrop(child: TextField())),
      ),
    );
    await tester.pumpAndSettle();
  }

  final painted = find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter is ScenePainter,
  );

  testWidgets('is left out when the system asks for more contrast', (
    tester,
  ) async {
    await show(tester, _look(Scene.city));
    expect(painted, findsOneWidget);
    await show(tester, _look(Scene.city), highContrast: true);
    expect(painted, findsNothing);
    final pictured = Look.standard.copyWith(picture: _plain(255));
    await show(tester, pictured);
    expect(find.byType(Image), findsOneWidget);
    await show(tester, pictured, highContrast: true);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('keeps what someone is typing when the theme changes', (
    tester,
  ) async {
    await show(tester, Look.standard);
    await tester.enterText(find.byType(TextField), 'half a sentence');
    await show(tester, _look(Scene.waves));
    expect(find.text('half a sentence'), findsOneWidget);
  });
}
