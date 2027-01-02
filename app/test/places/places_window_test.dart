import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/places/half_circle.dart';

import '../fake_call_service.dart';
import '../permissions/open_app.dart';

CallPerson _person(String id, String name) => CallPerson(
  id: '$id:1',
  name: name,
  isMe: false,
  isMuted: false,
  isEncrypted: true,
);

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  void come(List<String> names) => it.calls.state.value = CallState(
    phase: CallPhase.inCall,
    notPrivate: null,
    people: [
      FakeCallService.me,
      for (final name in names) _person(name.toLowerCase(), name),
    ],
  );

  Future<void> join(
    WidgetTester tester,
    List<String> names, {
    Size size = desktop,
  }) async {
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Staff room').first);
    if (find.text('Join call').evaluate().isNotEmpty) {
      await tapOn(tester, find.text('Join call').first);
    }
    come(names);
    await tester.pumpAndSettle();
  }

  Future<void> openWindow(
    WidgetTester tester,
    List<String> names, {
    Size size = desktop,
  }) async {
    await join(tester, names, size: size);
    await tapOn(tester, button('Speaker'));
    await tapOn(tester, find.text('Place people around you'));
  }

  Finder inCircle(String name) => find.descendant(
    of: find.byType(HalfCircle),
    matching: find.bySemanticsLabel(name),
  );

  testDesktop('turning it on spreads everyone, and dragging moves one', (
    tester,
  ) async {
    await openWindow(tester, ['Mako', 'Tess', 'Vee']);
    expect(it.calls.places, isNull);
    expect(isEnabled(tester, 'Spread evenly'), isFalse);
    await tapOn(tester, find.byType(Switch).last);
    expect(it.calls.places, {'mako': -85, 'tess': 0, 'vee': 85});
    expect(find.text('Far left'), findsOneWidget);
    final box = tester.getRect(find.byType(HalfCircle));
    final drag = await tester.startGesture(tester.getCenter(inCircle('Tess')));
    await drag.moveBy(const Offset(40, 0));
    await drag.moveTo(Offset(box.right - 30, box.top + 40));
    await tester.pump();
    expect(it.calls.places!['tess'], inInclusiveRange(35, 60));
    expect(it.settings.choice<num>('place.s1.tess'), 0);
    await drag.up();
    await tester.pumpAndSettle();
    expect(it.settings.choice<num>('place.s1.tess'), inInclusiveRange(35, 60));
    await tapOn(tester, button('All in the middle'));
    expect(it.calls.places!.values, everyElement(0));
    await tapOn(tester, button('Spread evenly'));
    expect(it.calls.places!.values.toSet(), {-85, 0, 85});
  });

  testDesktop('mute stays in reach beside the window', (tester) async {
    await openWindow(tester, ['Mako']);
    await tester.tap(button('Mute'));
    await tester.pumpAndSettle();
    expect(it.calls.state.value.isMuted, isTrue);
    expect(find.byType(HalfCircle), findsOneWidget);
  });

  testDesktop('the arrows in the list and on the keyboard do the same', (
    tester,
  ) async {
    await openWindow(tester, ['Mako']);
    await tapOn(tester, find.byType(Switch).last);
    await tapOn(tester, find.byTooltip('Move Mako to the left'));
    expect(it.calls.places, {'mako': -15});
    expect(find.text('A little left'), findsOneWidget);
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byType(HalfCircle),
          matching: find.text('Mako'),
        ),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(it.calls.places, {'mako': 15});
  });

  testDesktop('a screen reader can move someone as with a slider', (
    tester,
  ) async {
    final reader = tester.ensureSemantics();
    await openWindow(tester, ['Mako']);
    await tapOn(tester, find.byType(Switch).last);
    final slider = tester.getSemantics(inCircle('Mako'));
    expect(slider.value, 'In the middle');
    tester.semantics.increase(
      find.semantics.byPredicate(
        (node) => node.label == 'Mako' && node.value == 'In the middle',
      ),
    );
    await tester.pumpAndSettle();
    expect(it.calls.places, {'mako': 15});
    reader.dispose();
  });

  testDesktop('says where someone new is', (tester) async {
    await openWindow(tester, ['Mako', 'Tess']);
    await tapOn(tester, find.byType(Switch).last);
    come(['Mako', 'Tess', 'Vee']);
    await tester.pumpAndSettle();
    expect(find.text('Vee is new. You hear them from the middle.'), findsOne);
  });

  testDesktop('with one channel the switch is off and says why', (
    tester,
  ) async {
    await openWindow(tester, ['Mako', 'Tess']);
    await tapOn(tester, find.byType(Switch).last);
    it.calls.placingProblem.value = PlacingProblem.oneChannel;
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
    expect(tester.widget<Switch>(find.byType(Switch).last).onChanged, isNull);
    expect(find.textContaining('there are no sides'), findsOneWidget);
    it.calls.placingProblem.value = null;
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch).last).value, isTrue);
  });

  testWidgets('a phone says what would have sides', (tester) async {
    await openWindow(tester, ['Mako']);
    it.calls.placingProblem.value = PlacingProblem.oneChannel;
    await tester.pumpAndSettle();
    expect(find.textContaining('Headphones with a cable'), findsOneWidget);
  });

  testDesktop('when it did not start, it can be tried again', (tester) async {
    await openWindow(tester, ['Mako']);
    it.calls.placingProblem.value = PlacingProblem.failed;
    await tester.pumpAndSettle();
    final before = it.calls.placeLooks;
    await tapOn(tester, find.text('Try again'));
    expect(it.calls.placeLooks, greaterThan(before));
  });

  testDesktop('alone, many people, and a narrow window', (tester) async {
    await openWindow(tester, []);
    expect(find.textContaining('You are the only one in'), findsOneWidget);
    await tapOn(tester, find.byType(Switch).last);
    come([for (var i = 0; i < 11; i++) 'Person $i']);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(620, 700);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testDesktop('is not in the menu without the switch', (tester) async {
    await join(tester, ['Mako']);
    await tapOn(tester, button('Speaker'));
    expect(find.text('Place people around you'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    it.settings.triesLater = false;
    await tester.pumpAndSettle();
    if (button('Speaker').evaluate().isNotEmpty) {
      await tapOn(tester, button('Speaker'));
    }
    expect(find.text('Place people around you'), findsNothing);
  });
}
