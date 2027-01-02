import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/message_body/message_body.dart';
import 'package:null9/message_body/spoiler_covers.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

Finder _says(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == tooltip,
);
final _covered = _says('Spoiler. Press to show');
final _shown = _says('Press to cover it again');

void main() {
  final cover = find.byType(SpoilerCover);
  late List<Uri> opened;
  setUp(() => opened = []);

  Future<void> show(WidgetTester tester, String text, {double width = 600}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: SelectionArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: MessageBody(
                    text: text,
                    mentionName: (id) => 'Ana',
                    hasSpoilers: true,
                    openLink: (address) async {
                      opened.add(address);
                      return true;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  /// What a screen reader gets, in one line.
  String heard(WidgetTester tester) {
    final words = <String>[];
    void visit(SemanticsNode node) {
      words.add(node.label);
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(
      tester.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode ??
          tester.getSemantics(find.byType(MessageBody)),
    );
    return words.join(' ');
  }

  Future<String?> copy(WidgetTester tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pump();
    return copied;
  }

  testWidgets('a press shows it, and another covers it', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester, 'The end: ||he burns it|| wow');
    final size = tester.getSize(find.byType(MessageBody));
    expect(heard(tester), contains('Spoiler, hidden'));
    expect(heard(tester), isNot(contains('burns')));
    expect(_covered, findsOneWidget);

    await tester.tap(cover);
    await tester.pumpAndSettle();
    expect(heard(tester), contains('burns'));
    expect(heard(tester), isNot(contains('Spoiler, hidden')));
    // Nothing jumps.
    expect(tester.getSize(find.byType(MessageBody)), size);

    await tester.tap(cover);
    await tester.pumpAndSettle();
    expect(heard(tester), isNot(contains('burns')));
    handle.dispose();
  });

  testWidgets('its text is not even drawn', (tester) async {
    await show(tester, 'a ||**b** `c` [d](https://e.example)|| f');
    final colors = <String, Color?>{};
    tester.widget<RichText>(find.byType(RichText).first).text.visitChildren((
      span,
    ) {
      if (span case TextSpan(:final text?, :final style)) {
        colors[text] = style?.color;
      }
      return true;
    });
    for (final hidden in ['b', 'c', 'd']) {
      expect(colors[hidden], Colors.transparent, reason: hidden);
    }
    expect(colors['a '], isNot(Colors.transparent));
  });

  testWidgets('one that goes over several lines can be pressed on each', (
    tester,
  ) async {
    await show(tester, 'So: ||${'he burns the map ' * 8}|| yes', width: 300);
    final area = tester.getRect(cover);
    expect(area.height, greaterThan(60));
    // Beside the first line, which starts with other words, there is nothing.
    await tester.tapAt(area.topLeft + const Offset(4, 8));
    await tester.pumpAndSettle();
    expect(_covered, findsOneWidget);
    await tester.tapAt(area.centerLeft + const Offset(4, 0));
    await tester.pumpAndSettle();
    expect(_shown, findsOneWidget);
  });

  testWidgets('a link opens with the second press', (tester) async {
    await show(tester, '||https://a.example/x||');
    final middle = tester.getCenter(cover);
    await tester.tapAt(middle);
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await tester.tapAt(middle);
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://a.example/x')]);
    // And it stays open.
    expect(_shown, findsOneWidget);
  });

  testWidgets('works by keyboard, and leads to no link before', (tester) async {
    await show(tester, '||https://a.example/x||');
    // The selection area around the message takes the first tab.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(_shown, findsOneWidget);
  });

  testWidgets('covers code, over all its blocks at once', (tester) async {
    await show(tester, '||look\n\n```\nsecret()\n```\nend||');
    expect(cover, findsNWidgets(3));
    await tester.tap(cover.at(1));
    await tester.pumpAndSettle();
    expect(_shown, findsNWidgets(3));
  });

  testWidgets('a part copies as [Spoiler], and the whole as typed', (
    tester,
  ) async {
    const text = 'The end: ||he **burns** it|| wow';
    await show(tester, text);
    final box = tester.getRect(find.byType(MessageBody));
    Future<void> drag(double from, double to) async {
      final gesture = await tester.startGesture(
        Offset(from, box.top + 12),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(Offset(to, box.top + 12));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    final hidden = tester.getRect(cover);
    // From the middle of what is hidden.
    await drag(hidden.center.dx, hidden.right + 200);
    expect(await copy(tester), '[Spoiler] wow');
    await drag(box.left + 1, hidden.center.dx);
    expect(await copy(tester), 'The end: [Spoiler]');
    await drag(hidden.left + 5, hidden.right - 5);
    expect(await copy(tester), '[Spoiler]');
    await drag(box.left, hidden.right + 200);
    expect(await copy(tester), text);

    await tester.tap(cover);
    await tester.pumpAndSettle();
    await drag(hidden.left + 1, hidden.right + 200);
    expect(await copy(tester), 'he burns it wow');
  });
}
