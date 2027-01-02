import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/screen_part.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/screen_part/part_page.dart';

import '../permissions/open_app.dart';

const _screen = (width: 1920, height: 1080);

class _Shared implements SharedPart {
  _Shared(this._it);

  final OpenApp _it;
  final size = ValueNotifier(_screen);
  final placed = <ScreenPart>[];

  @override
  late final ScreenLook look = ScreenLook(
    size: size,
    pictures: const Stream.empty(),
    onSize: (_, _) {},
    over: Completer<void>().future,
  );

  @override
  ScreenPart part = ScreenPart.leftHalf(_screen);

  @override
  void place(ScreenPart part) {
    // Viewers would see it move.
    expect(_it.calls.state.value.covering.isOn, isTrue);
    placed.add(this.part = part);
    _it.calls.showFraming(Framing.part);
  }
}

void main() {
  late OpenApp it;
  late _Shared shared;

  Future<void> share(
    WidgetTester tester, {
    Framing framing = Framing.part,
  }) async {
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
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      framing: framing,
      shares: const [
        CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    it.calls.sharedPart = shared = _Shared(it);
    it.calls.watching.state.value = const WatchState(
      own: OwnShareState(channelId: 'room'),
    );
    await tester.pumpAndSettle();
  }

  bool isCovered() => it.calls.state.value.covering.isOn;
  final page = find.byType(PartPage);

  Future<void> press(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testDesktop('viewers see the pause card while the frame moves', (
    tester,
  ) async {
    await share(tester);
    expect(find.text('You share a part of your screen'), findsOneWidget);
    await press(tester, 'Move the frame');
    expect(page, findsOneWidget);
    expect(isCovered(), isTrue);
    // No key and no other program takes it away meanwhile.
    it.session.pauseCard.uncover();
    expect(isCovered(), isTrue);
    await press(tester, 'Right half');
    await press(tester, 'Use this part');
    expect(shared.placed, [ScreenPart.rightHalf(_screen)]);
    expect(isCovered(), isFalse);
  });

  testDesktop('"Cancel" keeps the old frame', (tester) async {
    await share(tester);
    await press(tester, 'Move the frame');
    await press(tester, 'Cancel');
    expect(shared.placed, isEmpty);
    expect(isCovered(), isFalse);
  });

  testDesktop('a pause card that was there before stays', (tester) async {
    await share(tester);
    await press(tester, 'Cover');
    await press(tester, 'Move the frame');
    await press(tester, 'Use this part');
    expect(shared.placed, hasLength(1));
    expect(isCovered(), isTrue);
    await press(tester, 'Show my screen again');
    expect(isCovered(), isFalse);
  });

  testDesktop('a changed screen stays covered until the person has looked', (
    tester,
  ) async {
    await share(tester);
    shared.size.value = (width: 1280, height: 1024);
    it.calls.showFraming(Framing.lost);
    await tester.pumpAndSettle();
    expect(isCovered(), isTrue);
    expect(find.text('Your screen has changed'), findsOneWidget);
    expect(find.text('Show my screen again'), findsNothing);
    it.session.pauseCard.uncover();
    expect(isCovered(), isTrue);

    await press(tester, 'Look at it');
    await press(tester, 'Cancel');
    expect(isCovered(), isTrue);
    expect(find.text('Your screen has changed'), findsOneWidget);

    await press(tester, 'Look at it');
    await press(tester, 'Use this part');
    expect(shared.placed.single.of, shared.size.value);
    expect(isCovered(), isFalse);
  });

  testDesktop('a share of the whole screen has no frame', (tester) async {
    await share(tester, framing: Framing.whole);
    expect(find.text('Move the frame'), findsNothing);
    expect(find.text('Cover'), findsOneWidget);
  });
}
