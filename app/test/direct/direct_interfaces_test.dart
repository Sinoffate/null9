import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';

import '../interfaces/fake_edge.dart';
import 'direct_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // A font that arrives while a test ends would count as an animation left running.
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  // The big screen has none of its own, only what they have to say.
  for (final interface in interfaces.where((one) => !one.isBigScreen)) {
    testDesktop('${interface.name} leads to the conversations', (tester) async {
      if (interface.isEdgeBar) FakeEdge();
      final it = await openDirect(
        tester,
        size: const Size(1800, 1000),
        before: (it) => it.settings.interface = interface.id,
        chats: (direct) => [
          FakeChat(others: [tess], direct: direct, unread: 2),
        ],
      );
      // Its bar is in the panel.
      if (interface.isEdgeBar) await tapOn(tester, find.text('Channels').first);
      final way = find.byTooltip('Direct messages, 2 unread');
      expect(way, findsOneWidget);
      await tapOn(tester, way);
      await tapOn(tester, find.text('Tess').last);
      expect(composer('Tess'), findsOneWidget);
      it.settings.triesNext = false;
      await tester.pumpAndSettle();
      expect(composer('Tess'), findsNothing);
      expect(find.byTooltip('Direct messages'), findsNothing);
    });
  }
}
