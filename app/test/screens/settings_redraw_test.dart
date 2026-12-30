import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/home_screen.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../activity/fake_games.dart';
import '../permissions/open_app.dart';

/// The app keeps its colours until the look changes. So whatever shows another setting has
/// to listen to that by itself.
void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  Palette palette(WidgetTester tester) =>
      tester.element(find.byType(HomeScreen)).palette;

  testDesktop('only a change of the look gives the app other colours', (
    tester,
  ) async {
    await it.open(tester);
    final before = palette(tester);
    it.settings.setChoice('anything', 0.5);
    await tester.pumpAndSettle();
    expect(palette(tester), same(before));

    for (final change in [
      () => it.settings.look = Look.readyMade[1],
      () => it.settings.showsRoleColours = false,
      () => it.settings.showsChannelLooks = false,
    ]) {
      final before = palette(tester);
      change();
      await tester.pumpAndSettle();
      expect(palette(tester), isNot(same(before)));
    }
    expect(palette(tester).main, Look.readyMade[1].background);
  });

  testDesktop(
    'every switch and slider in the settings shows what it is set to',
    (tester) async {
      it.games = FakeGames().sharing(it.settings);
      await it.open(tester);
      await tapOn(tester, find.text('Settings'));
      var switches = 0, sliders = 0;
      for (final page in settingsPages) {
        final link = find.descendant(
          of: find.byType(SettingsList),
          matching: find.text(page.title),
        );
        if (link.evaluate().isEmpty) continue;
        await tapOn(tester, link);

        Finder all<T extends Widget>(bool Function(T) isOn) =>
            find.byWidgetPredicate((widget) => widget is T && isOn(widget));
        final toggles = all<SwitchListTile>((one) => one.onChanged != null);
        for (var n = 0; n < toggles.evaluate().length; n++) {
          SwitchListTile toggle() => tester.widget(toggles.at(n));
          final title = (toggle().title! as Text).data!;
          final before = toggle().value;
          toggle().onChanged!(!before);
          await tester.pumpAndSettle();
          // Test versions come after a yes.
          final yes = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(FilledButton),
          );
          if (yes.evaluate().isNotEmpty) await tapOn(tester, yes);
          final now = find.widgetWithText(SwitchListTile, title);
          expect(
            tester.widget<SwitchListTile>(now).value,
            !before,
            reason: '${page.title}: $title',
          );
          switches++;
        }
        final sliderBars = all<Slider>((one) => one.onChanged != null);
        for (var n = 0; n < sliderBars.evaluate().length; n++) {
          Slider slider() => tester.widget(sliderBars.at(n));
          final value = slider().value == slider().min
              ? slider().max
              : slider().min;
          slider().onChanged!(value);
          await tester.pumpAndSettle();
          expect(slider().value, value, reason: '${page.title}: slider $n');
          sliders++;
        }
      }
      // So that this does not end up looking at nothing.
      expect(switches, greaterThan(9));
      expect(sliders, greaterThan(3));
    },
  );
}
