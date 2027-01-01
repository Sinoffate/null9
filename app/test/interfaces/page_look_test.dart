import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/page_look.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/screens/look_page.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_edge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // A font that arrives while a test ends would count as an animation left running.
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );
  late OpenApp it;
  setUp(() => it = OpenApp()..watcher = FakeWatcher());

  Palette on(WidgetTester tester, Type type) =>
      tester.element(find.byType(type).first).palette;

  for (final one in interfaces) {
    group(one.name, () {
      setUp(() {
        if (one.isEdgeBar) FakeEdge();
      });

      testDesktop('gives its look to the settings and their windows', (
        tester,
      ) async {
        it.settings.look = Look.readyMade[2];
        await it.open(tester, size: const Size(1440, 3000));
        await tapOn(tester, find.byTooltip('Null9 settings'));
        final own = on(tester, SettingsList);
        expect(own, ownPalette(it.settings));

        it.settings.interface = one.id;
        await tester.pumpAndSettle();
        final look = on(tester, SettingsList);
        expect(look, appPalette(it.settings));
        // The command line has the person's colours in the letters of a terminal.
        expect(
          look.main == own.main && look.font == own.font,
          one.pages == null,
        );
        await expectLater(tester, meetsGuideline(textContrastGuideline));

        await tapOn(tester, find.text('Look').first);
        expect(on(tester, LookPage), look);
        // Not measured on this long page, where the measure takes the lit windows of a
        // backdrop for letters. These are the brightest and darkest parts of one.
        for (final behind in [
          look.main,
          look.panel,
          look.art,
          look.artAccent,
        ]) {
          expect(contrast(look.text, behind), greaterThanOrEqualTo(4.5));
        }
        await findOnLook(tester, find.text('Background'));
        await tapOn(tester, find.text('Background'));
        expect(on(tester, Dialog), look);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await tapOn(tester, find.text('Cancel'));

        it.settings.interface = null;
        await tester.pumpAndSettle();
        expect(on(tester, LookPage), own);
      });

      test('keeps the size, spacing and side that the person chose', () {
        it.settings
          ..interface = one.id
          ..look = Look.standard.copyWith(
            side: ListSide.right,
            spacing: Spacing.compact,
            textSize: TextSize.large,
          );
        final Look(:side, :spacing, :textSize) = appPalette(it.settings).look;
        expect(
          (side, spacing, textSize),
          (ListSide.right, Spacing.compact, TextSize.large),
        );
      });
    });
  }

  test('The pages of the front page have the paper of its edition', () {
    it.settings.interface = 'front_page';
    final evening = appPalette(it.settings);
    expect(evening.brightness, Brightness.dark);
    it.settings.setChoice('front_page.day', true);
    expect(appPalette(it.settings).brightness, Brightness.light);
  });

  test('A palette is made once for the same settings', () {
    it.settings.interface = 'dive';
    expect(appPalette(it.settings), same(appPalette(it.settings)));
    final before = appPalette(it.settings);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    // Buttons are lower with a mouse, so this one needs a theme of its own.
    expect(appPalette(it.settings), isNot(same(before)));
  });
}
