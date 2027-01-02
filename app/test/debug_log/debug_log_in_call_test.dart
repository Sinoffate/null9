import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/debug_log/debug_log_page.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/updates/updates_view.dart';

import '../permissions/open_app.dart';

void main() {
  for (final size in const [Size(320, 568), Size(1280, 800)]) {
    testWidgets('the log leaves the buttons of the call in reach at $size', (
      tester,
    ) async {
      final it = OpenApp();
      await it.open(tester, size: size);
      await it.session.joinCall(
        it.session.server!.channels.firstWhere(
          (c) => c.kind == ChannelKind.voice,
        ),
      );
      it.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        people: [
          CallPerson(
            id: 'me',
            name: 'Ann',
            isMe: true,
            isMuted: false,
            isEncrypted: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      if (size.width < 600) {
        await tapOn(tester, find.byTooltip('Null9 settings'));
      } else {
        await tapOn(tester, find.byTooltip('You'));
        await tapOn(tester, find.text('Settings'));
      }
      await tester.scrollUntilVisible(
        find.text('Updates'),
        100,
        scrollable: find
            .descendant(
              of: find.descendant(
                of: find.byType(SettingsList),
                matching: find.byType(ListView),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tapOn(tester, find.text('Updates'));
      final link = find.text('Open the debug log');
      await tester.scrollUntilVisible(
        link,
        100,
        scrollable: find
            .descendant(
              of: find.byType(UpdatesView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tapOn(tester, link);
      final page = find.byType(DebugLogPage);
      expect(page, findsOneWidget);
      expect(
        find.textContaining('Null9 writes down').hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      for (final name in ['Mute', 'Deafen', 'Leave']) {
        expect(find.text(name).hitTestable(), findsOneWidget, reason: name);
      }
      await tapOn(tester, find.text('Mute').hitTestable());
      expect(it.calls.state.value.isMuted, isTrue);
      expect(page, findsOneWidget);
      await tapOn(tester, find.byType(BackButton).hitTestable());
      expect(page, findsNothing);
      expect(find.byType(UpdatesView), findsOneWidget);
    });
  }
}
