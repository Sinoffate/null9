import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/watching.dart';
import 'package:material_ui/material_ui.dart';

import '../permissions/open_app.dart';
import 'fake_app_finder.dart';

void main() {
  late OpenApp it;

  Future<void> share(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    await it.open(tester);
    await it.session.joinCall(
      it.session.server!.channels.firstWhere((one) => one.id == 'room'),
    );
    await tester.pumpAndSettle();
    it.calls.state.value = const CallState(
      phase: CallPhase.inCall,
      check: ScreenCheck.clean,
      shares: [
        CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    it.calls.watching.state.value = const WatchState(
      own: OwnShareState(channelId: 'room'),
    );
    await tester.pumpAndSettle();
  }

  testDesktop('the panel names the app, and says when it is gone', (
    tester,
  ) async {
    await share(tester);
    it.calls.showCheck(const ScreenCheck.open(mail));
    await tester.pumpAndSettle();
    expect(find.text('Mail is open on your screen'), findsOneWidget);
    expect(find.text('Show my screen again'), findsNothing);
    expect(
      find.bySemanticsLabel(
        RegExp('^Viewers see the pause card, because Mail is open'),
      ),
      findsOneWidget,
    );

    it.calls.showCheck(ScreenCheck.clean);
    await tester.pump();
    expect(find.text('Viewers see your screen again'), findsOneWidget);
    expect(find.text('Cover'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Viewers see your screen again'), findsNothing);
  });

  testDesktop('a failed check has a way to go on', (tester) async {
    await share(tester);
    it.calls.showCheck(ScreenCheck.failed);
    await tester.pumpAndSettle();
    expect(find.text('Your picture has stopped'), findsOneWidget);
    expect(find.text('Cover'), findsNothing);
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    expect(it.calls.checkAgainCount, 1);
  });
}
