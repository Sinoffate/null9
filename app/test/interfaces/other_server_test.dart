import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/interfaces/arcade/arcade_interface.dart';
import 'package:null9/interfaces/bridge/bridge_interface.dart';
import 'package:null9/interfaces/campfire/campfire_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/interfaces/scene_people.dart';
import 'package:null9/recording/recording_parts.dart';

import '../permissions/open_app.dart';
import 'scene_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  for (final scene in [campfireInterface, bridgeInterface, arcadeInterface]) {
    testDesktop('${scene.name} keeps the call while another server is open', (
      tester,
    ) async {
      final it = SceneApp(scene.id);
      it.api.serverList = [
        ...it.api.serverList,
        const ServerDetails(
          id: 's2',
          name: 'Another',
          seq: 100,
          ownerId: 'ann',
          permissions: all,
          channels: [
            Channel(
              id: 'Attic',
              name: 'Attic',
              kind: ChannelKind.voice,
              permissions: all,
            ),
          ],
        ),
      ];
      it.api.membersOn['s2'] = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'mako', username: 'mako', displayName: 'Mako elsewhere'),
      ];
      await it.open(tester);
      await it.joinWorkshop(tester, {
        'mako': {'recording': true},
        'tess': {'muted': true},
      });
      it.connect(
        [personOf('mako'), personOf('tess', isEncrypted: false)],
        overdue: {'tess:1'},
      );
      await tester.pumpAndSettle();

      it.session.selectServer('s2');
      await tester.pumpAndSettle();
      expect(it.session.server!.name, 'Another');
      expect(it.session.nameOf('mako'), 'Mako elsewhere');

      Finder figure(String id) => find.byWidgetPredicate(
        (widget) => widget is CallerFigure && widget.caller.id == id,
      );
      SceneCaller caller(String id) =>
          tester.widget<CallerFigure>(figure(id)).caller;
      Finder sign(String id, IconData icon) =>
          find.descendant(of: figure(id), matching: find.byIcon(icon));
      expect(caller('mako').name, 'Mako');
      expect(sign('mako', recordingIcon), findsOne);
      expect(caller('tess').name, 'Tess');
      expect(caller('tess').isMutedByModerator, isTrue);
      expect(sign('tess', Icons.warning_amber_rounded), findsOne);

      // Anything else in the menu would act on the server on screen.
      await tapOn(tester, figure('mako'));
      expect(find.text('Volume for you'), findsOne);
      expect(find.text('Mako elsewhere'), findsNothing);
      expect(find.textContaining('Remove from'), findsNothing);
      expect(find.text('Roles'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
