import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/shown_picture.dart';

void main() {
  late Map<int, Size?> shown;
  setUp(() => shown = {});

  Widget picture(int id) => SizedBox(
    key: ValueKey(id),
    width: 160,
    height: 90,
    child: ShownPicture(
      onShown: (_, size) => shown[id] = size,
      child: const SizedBox.expand(),
    ),
  );

  Widget page(Widget child, {double height = 200}) => MediaQuery(
    data: const MediaQueryData(devicePixelRatio: 2),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 160, height: height, child: child),
      ),
    ),
  );

  Widget list(List<int> ids, {double height = 200}) => page(
    SingleChildScrollView(child: Column(children: [...ids.map(picture)])),
    height: height,
  );

  const whole = Size(320, 180);

  testWidgets('says its size in the pixels of the screen, and when it goes', (
    tester,
  ) async {
    await tester.pumpWidget(page(Center(child: picture(1))));
    expect(shown, {1: whole});
    await tester.pumpWidget(page(const SizedBox()));
    expect(shown, {1: null});
  });

  testWidgets('one that is scrolled out of sight is not shown', (tester) async {
    await tester.pumpWidget(list([1, 2, 3, 4]));
    // Part of the third one can be seen.
    expect(shown, {1: whole, 2: whole, 3: whole});
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -160),
    );
    await tester.pump();
    expect(shown, {1: null, 2: whole, 3: whole, 4: whole});
  });

  testWidgets('notices when others make room, or the window grows', (
    tester,
  ) async {
    await tester.pumpWidget(list([1, 2, 3, 4]));
    await tester.pumpWidget(list([1, 3, 4]));
    expect(shown[4], whole);
    await tester.pumpWidget(list([1, 3, 4], height: 90));
    await tester.pump();
    expect((shown[1], shown[4]), (whole, null));
    await tester.pumpWidget(list([1, 3, 4], height: 300));
    expect(shown[4], whole);
  });
}
