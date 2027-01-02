import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/finding/find_box.dart';
import 'package:null9/finding/found.dart';
import 'package:null9/finding/mark.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/page_header.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/screens/streams_page.dart';
import 'package:null9/finding/app_settings.dart';

import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';
import 'whole_app.dart';

final _box = find.descendant(
  of: find.byType(FindList),
  matching: find.byType(TextField),
);

Finder _result(String name) =>
    find.descendant(of: find.byType(FindList), matching: find.text(name));

List<String> _headings(WidgetTester tester) => [
  for (final heading in tester.widgetList<SectionHeading>(
    find.descendant(
      of: find.byType(FindList),
      matching: find.byType(SectionHeading),
    ),
  ))
    heading.text,
];

String _page(WidgetTester tester) =>
    tester.widget<PageHeader>(find.byType(PageHeader)).title;

Rect? _frame(WidgetTester tester) =>
    tester.state<MarkedPageState>(find.byType(MarkedPage)).frame;

Future<void> _type(WidgetTester tester, String words) async {
  await tester.enterText(_box, words);
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> _pressFind(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Future<void> _openOwn(WidgetTester tester) =>
    tapOn(tester, find.byTooltip('Null9 settings'));

void main() {
  testDesktop('finds a setting by another word and shows where it is', (
    tester,
  ) async {
    await openWholeApp(tester);
    await _openOwn(tester);
    await _type(tester, 'echo');
    expect(_page(tester), 'Account');
    expect(settingsPage('Account'), findsNothing);
    expect(_headings(tester), ['Settings', 'Help']);
    await tapOn(tester, _result('Background noise'));
    expect(_page(tester), 'Voice and sound');
    final page = tester.getRect(find.byType(MarkedPage));
    final title = tester.getRect(
      find.descendant(
        of: find.byType(MarkedPage),
        matching: find.text('Background noise'),
      ),
    );
    final frame = _frame(tester)!.shift(page.topLeft);
    expect(frame.expandToInclude(title), frame);
    expect(page.expandToInclude(title), page);
    // The results stay for the next one.
    expect(_result('Background noise'), findsOneWidget);
  });

  testDesktop('forgives a small mistake, and shows all pages again', (
    tester,
  ) async {
    await openWholeApp(tester);
    await _openOwn(tester);
    await _type(tester, 'micorphone');
    expect(_result('Microphone'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Show all pages'));
    expect(settingsPage('Account'), findsOneWidget);
  });

  testDesktop('takes the frame away with the next press, not with the wheel', (
    tester,
  ) async {
    await openWholeApp(tester);
    await _openOwn(tester);
    await _type(tester, 'echo');
    await tapOn(tester, _result('Background noise'));
    final page = tester.getCenter(find.byType(MarkedPage));
    final before = _frame(tester)!;
    await tester.sendEventToBinding(
      PointerScrollEvent(position: page, scrollDelta: const Offset(0, 40)),
    );
    await tester.pumpAndSettle();
    expect(_frame(tester)!.top, closeTo(before.top - 40, 1));
    await _press(tester, LogicalKeyboardKey.shiftLeft);
    expect(_frame(tester), isNull);
    // The same result marks it again.
    await tapOn(tester, _result('Background noise'));
    expect(_frame(tester), isNotNull);
    await tester.tapAt(tester.getTopLeft(find.byType(MarkedPage)));
    expect(_frame(tester), isNull);
  });

  testDesktop('works with the keyboard alone', (tester) async {
    await openWholeApp(tester);
    await _openOwn(tester);
    await _pressFind(tester);
    expect(tester.widget<TextField>(_box).focusNode!.hasFocus, isTrue);
    await _type(tester, 'typing');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(tester.widget<TextField>(_box).focusNode!.hasFocus, isFalse);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_page(tester), 'Account');
    expect(_frame(tester), isNotNull);
    // The keys are on the switch itself.
    final row = find.widgetWithText(
      SwitchListTile,
      'Show others when you are typing',
    );
    final was = tester.widget<SwitchListTile>(row).value;
    await _press(tester, LogicalKeyboardKey.space);
    expect(tester.widget<SwitchListTile>(row).value, !was);

    await _pressFind(tester);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(settingsPage('Account'), findsOneWidget);
    expect(find.byType(FindList), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(FindList), findsNothing);
  });

  testDesktop('opens the first result with Enter in the box', (tester) async {
    await openWholeApp(tester);
    await _openOwn(tester);
    await _type(tester, 'hotkeys');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(_page(tester), 'Hotkeys');
  });

  testDesktop('forgets what was typed once the settings close', (tester) async {
    await openWholeApp(tester);
    await _openOwn(tester);
    await _type(tester, 'echo');
    await tapOn(tester, find.byTooltip('Close settings'));
    await _openOwn(tester);
    expect(tester.widget<TextField>(_box).controller!.text, isEmpty);
    expect(settingsPage('Account'), findsOneWidget);
  });

  testDesktop('sends nothing and writes nothing down', (tester) async {
    final printed = <String?>[];
    final print = debugPrint;
    debugPrint = (text, {wrapWidth}) => printed.add(text);
    addTearDown(() => debugPrint = print);
    final it = await openWholeApp(tester);
    await _openOwn(tester);
    it.api.log.clear();
    printed.clear();
    final saved = '${it.store.saved}';
    await _type(tester, 'dyslexia');
    await tester.pump(const Duration(seconds: 2));
    final sent = [...it.api.log];
    final saved2 = '${it.store.saved}';
    debugPrint = print;
    expect(sent, isEmpty);
    expect(printed, isEmpty);
    expect(saved2, saved);
  });

  testDesktop('says so when nothing fits', (tester) async {
    await openWholeApp(tester);
    await _openOwn(tester);
    await _type(tester, 'printer');
    expect(find.text('Nothing found for "printer"'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(_page(tester), 'Account');
  });

  testDesktop('says how many there are once typing stops', (tester) async {
    await openWholeApp(tester);
    await _openOwn(tester);
    await _type(tester, 'deaf');
    await _type(tester, 'deafen');
    expect(tester.takeAnnouncements(), isEmpty);
    await tester.pump(const Duration(milliseconds: 700));
    final count = tester.widgetList(
      find.descendant(
        of: find.byType(FindList),
        matching: find.byType(InkWell),
      ),
    );
    expect(count, isNotEmpty);
    expect(
      tester.takeAnnouncements().single.message,
      matches(RegExp(r'^\d+ results$')),
    );
  });

  testDesktop('reads a result as one button with its page', (tester) async {
    final semantics = tester.ensureSemantics();
    await openWholeApp(tester);
    await _openOwn(tester);
    await _type(tester, 'echo');
    expect(
      tester.getSemantics(
        find.bySemanticsLabel('Background noise, Voice and sound'),
      ),
      isSemantics(isButton: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets('says why something is not on a phone', (tester) async {
    await openWholeApp(tester, size: phone);
    await _openOwnOnPhone(tester);
    await _type(tester, 'push to talk');
    expect(_headings(tester).last, 'Not on this device');
    expect(find.text('Works on a computer only.'), findsWidgets);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('keeps the results behind the page on a phone', (tester) async {
    await openWholeApp(tester, size: phone);
    await _openOwnOnPhone(tester);
    await _type(tester, 'echo');
    await tapOn(tester, _result('Background noise'));
    expect(_page(tester), 'Voice and sound');
    expect(_frame(tester), isNotNull);
    expect(find.byType(FindList), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_result('Background noise'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testDesktop('speaks of the switches only in a test version', (tester) async {
    final it = OpenApp();
    it.settings.isTestVersion = true;
    await it.open(tester);
    await _openOwn(tester);
    await _type(tester, 'dyslexia');
    expect(_headings(tester), ['Not here']);
    expect(
      find.text('Turn on "Try what comes after 0.5.0" under "Updates".'),
      findsWidgets,
    );
    // It can be read, not pressed.
    await tapOn(tester, _result('Easier reading'));
    expect(_page(tester), 'Account');
    it.settings.isTestVersion = false;
    await tester.pumpAndSettle();
    await _type(tester, 'dyslexi');
    expect(_headings(tester), isEmpty);
  });

  testDesktop('says when the server is too old', (tester) async {
    final it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    await it.open(tester);
    await _openOwn(tester);
    await _type(tester, 'who may write');
    expect(find.text('nullHybrid needs an update first.'), findsOneWidget);
  });

  testDesktop('hints at nothing in a server that someone may not change', (
    tester,
  ) async {
    final it = OpenApp();
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'limit_shares'}, hasParts: true),
    ];
    await it.open(tester);
    await tapOn(tester, find.text('Server settings'));
    final pages = {
      for (final page in tester.widgetList<ListButton>(find.byType(ListButton)))
        if (page.text != 'Help') page.text,
    };
    expect(pages, isNot(contains('Roles')));
    await _type(tester, 'server name');
    expect(_headings(tester), isEmpty);
    await _type(tester, 'banned');
    expect(_headings(tester), isEmpty);
    await _type(tester, 'fps');
    expect(_result('Most frames per second'), findsOneWidget);
    final all = tester.widget<FindList>(find.byType(FindList)).all();
    expect({
      for (final Found one in all)
        if (!one.isAnswer) one.place,
    }, pages);
  });

  // It is only there with a graphics card that can do it.
  testWidgets('finds the switch of the page "Streams"', (tester) async {
    final it = OpenApp();
    final part = appPages.firstWhere((one) => one.page == streamsPage);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: MarkedPage(
            mark: SettingMark(part.settings.single, part.settings),
            child: StreamsPage(settings: it.settings),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_frame(tester), isNotNull);
  });
}

Future<void> _openOwnOnPhone(WidgetTester tester) =>
    tapOn(tester, find.byTooltip('Null9 settings'));
