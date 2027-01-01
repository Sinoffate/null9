import 'package:flutter_test/flutter_test.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/reading.dart';

import '../fake_settings_store.dart';

/// Alone in its file, because an interface is made only once in each run.
void main() {
  test('An interface that was first seen with the font can go without it', () {
    final settings = Settings(FakeSettingsStore());
    addTearDown(() => SceneFont.standIn = null);
    List<String?> letters() => [
      for (final one in interfaces)
        if (one.pages case final pages?)
          for (final style in [
            pages(settings).lettering?.title,
            pages(settings).lettering?.label,
            pages(settings).lettering?.people?.name,
          ])
            style?.fontFamily,
    ];
    SceneFont.standIn = Reading.font;
    letters();
    SceneFont.standIn = null;
    expect(letters(), isNot(contains(Reading.font)));
  });
}
