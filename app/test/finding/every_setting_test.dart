import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/finding/app_settings.dart';
import 'package:null9/finding/mark.dart';
import 'package:null9/finding/server_settings_words.dart';
import 'package:null9/finding/setting.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/permissions/navigation.dart';
import 'package:null9/screens/page_header.dart';
import 'package:null9/theme/reading.dart';

import '../permissions/open_app.dart';
import 'whole_app.dart';

/// The names of controls on a page that are no settings, such as one for each game.
const _noSettings = {
  'Activity': {'All games', 'Hollow Hills', 'Tiny Trains'},
  'Notifications': {'#netcode', '#roadmap'},
  'Reports': {'Open'},
  'Log': {'Everything', 'Where', 'When'},
};

String? _textOf(Widget widget) => switch (widget) {
  Text(:final data, :final textSpan) => data ?? textSpan?.toPlainText(),
  InputDecorator(:final decoration) => decoration.labelText,
  _ => null,
};

/// The words below [element], from the top.
List<String> _wordsIn(Element element) {
  final words = <String>[];
  void look(Element child) {
    if (_textOf(child.widget) case final text?) words.add(text);
    child.visitChildren(look);
  }

  look(element);
  return words;
}

/// The words in the smallest part of the page that holds [control] and any words.
List<String> _wordsBeside(Element control) {
  var words = <String>[];
  control.visitAncestorElements((around) {
    words = _wordsIn(around);
    return words.isEmpty;
  });
  return words;
}

bool _isSwitch(Widget widget) => widget is Switch || widget is Checkbox;
bool _isOther(Widget widget) =>
    widget is Slider ||
    widget is RadioGroup ||
    widget is SegmentedButton ||
    widget is DropdownMenu ||
    widget is DropdownButton ||
    widget is TextField;

/// What the open page lets someone change, each with the words that can be its name.
List<List<String>> _controls(WidgetTester tester) {
  final controls = <List<String>>[];
  var before = <String>[];
  void look(Element element) {
    final widget = element.widget;
    if (widget is PageHeader || widget is Offstage && widget.offstage) return;
    if (_textOf(widget) case final text?) before.add(text);
    if (_isSwitch(widget)) {
      controls.add([_wordsBeside(element).first]);
      before = [];
    } else if (_isOther(widget)) {
      controls.add([...before, ..._wordsIn(element)]);
      before = [];
    } else {
      element.visitChildren(look);
    }
  }

  look(tester.element(find.byType(MarkedPage)));
  return controls;
}

/// The controls on the open [page] that the search does not know.
List<String> _unknown(
  WidgetTester tester,
  String page,
  List<Setting> settings,
) => [
  for (final names in _controls(tester))
    if (!names.any(
      (name) =>
          settings.any((one) => one.isAt(name)) ||
          (_noSettings[page]?.contains(name) ?? false),
    ))
      '$page: ${names.take(6).join(' | ')}',
];

void _expectNone(List<String> unknown, String file) => expect(
  unknown,
  isEmpty,
  reason:
      'The search of the settings does not know these. Add each to $file with '
      'other words that people use for it.',
);

bool _isHere(On on) => switch (on) {
  On.everything => true,
  On.computers => defaultTargetPlatform != TargetPlatform.android,
  On.windows => false,
  On.phones => defaultTargetPlatform == TargetPlatform.android,
};

/// The words on the open page that say where a setting is.
bool _isOnPage(WidgetTester tester, Setting setting) =>
    _wordsIn(tester.element(find.byType(MarkedPage))).any(setting.isAt);

List<String> _pages(WidgetTester tester) => [
  for (final button in tester.widgetList<ListButton>(find.byType(ListButton)))
    button.text,
];

void main() {
  // The page "Look" would load it in the middle of a test.
  setUpAll(Reading.loadFont);

  const both = TargetPlatformVariant({
    TargetPlatform.linux,
    TargetPlatform.android,
  });

  testWidgets('the search knows every setting of Null9', (tester) async {
    await openWholeApp(tester, size: tall);
    final isPhone = defaultTargetPlatform == TargetPlatform.android;
    await tapOn(tester, find.byTooltip('Null9 settings'));
    final pages = _pages(tester);
    final unknown = <String>[];
    final hidden = <String>{};
    for (final title in pages) {
      await tapOn(tester, settingsPage(title));
      final known = appPages.where((one) => one.page.title == title);
      expect(known, isNotEmpty, reason: 'The search knows no page "$title".');
      unknown.addAll(_unknown(tester, title, known.first.settings));
      hidden.addAll(
        known.first.settings
            .where((one) => _isHere(one.on) && !_isOnPage(tester, one))
            .map((one) => one.name),
      );
    }
    _expectNone(unknown, 'lib/finding/app_settings.dart');
    // Only with the choice to hold a button.
    expect(hidden, {if (isPhone) 'Press once to talk, again to stop'});
    expect(
      {
        for (final part in appPages)
          if (part.on == On.everything ||
              part.on == (isPhone ? On.phones : On.computers))
            part.page.title,
      }.difference(pages.toSet()),
      {
        if (isPhone) ...{
          'Start and window',
          'Window',
        } else ...{
          'Start',
          'Window',
        },
      },
      reason: 'This test must see every page that is there.',
    );
  }, variant: both);

  testWidgets('the search knows every setting of a server', (tester) async {
    final it = await openWholeApp(tester, size: tall);
    await tapOn(tester, find.text('Server settings'));
    final pages = _pages(tester);
    final unknown = <String>[];
    final hidden = <String>{};
    for (final title in pages) {
      await tapOn(tester, settingsPage(title));
      final known = serverParts.where(
        (one) => it.session.titleOf(one.place) == title,
      );
      expect(known, isNotEmpty, reason: 'The search knows no page "$title".');
      unknown.addAll(_unknown(tester, title, known.first.settings));
      hidden.addAll(
        known.first.settings
            .where((one) => _isHere(one.on) && !_isOnPage(tester, one))
            .map((one) => one.name),
      );
    }
    _expectNone(unknown, 'lib/finding/server_settings_words.dart');
    expect(hidden, isEmpty);
    expect(pages, hasLength(serverParts.length));
  }, variant: both);
}
