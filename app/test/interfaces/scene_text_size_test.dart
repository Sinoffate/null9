import 'package:flutter_test/flutter_test.dart';
import 'package:null9/interfaces/arcade/arcade_interface.dart';
import 'package:null9/interfaces/bridge/bridge_interface.dart';
import 'package:null9/interfaces/campfire/campfire_interface.dart';
import 'package:null9/interfaces/dive/dive_interface.dart';
import 'package:null9/interfaces/radio/radio_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/screens/encryption_sign.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  for (final scene in [
    radioInterface,
    diveInterface,
    campfireInterface,
    bridgeInterface,
    arcadeInterface,
  ]) {
    for (final (size, text) in [
      for (final size in sceneSizes)
        for (final text in [
          1.5,
          if (scene == bridgeInterface || scene == arcadeInterface) 2.0,
        ])
          (size, text),
    ]) {
      testDesktop('${scene.name} fits text $text and a warning at $size', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final it = SceneApp(scene.id);
        await it.open(tester, size: size);
        await it.joinWorkshop(tester, {'mako': {}, 'tess': {}});
        it.connect(
          [personOf('mako', isEncrypted: false), personOf('tess')],
          overdue: {'mako:1'},
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(EncryptionSign).hitTestable(), findsOne);
        expect(
          find.text("Problem with mako's sound").hitTestable(),
          findsWidgets,
        );
      });
    }
  }
}
