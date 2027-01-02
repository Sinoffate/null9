import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/permissions/ranks.dart';

import '../permissions/open_app.dart';
import 'incident_server.dart';

void main() {
  late OpenApp opened;

  setUp(() => opened = openedWithIncidents());

  Future<void> openWindow(WidgetTester tester, {Size size = desktop}) async {
    await opened.open(tester, size: size);
    if (size == phone) await tapOn(tester, find.text('netcode').first);
    await tapOn(tester, find.byTooltip('Add something'));
    await tapOn(tester, find.text('Something broke…'));
  }

  Finder line() => find.descendant(
    of: find.byType(Dialog),
    matching: find.byType(TextField),
  );

  testDesktop('the entry is last, and only for people who may', (tester) async {
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Add something'));
    final entries = tester
        .widgetList<MenuItemButton>(find.byType(MenuItemButton))
        .toList();
    expect(
      find.descendant(
        of: find.byWidget(entries.last),
        matching: find.text('Something broke…'),
      ),
      findsOneWidget,
    );
  });

  for (final (why, change) in [
    (
      'without the permission',
      (OpenApp it) {
        it.api.serverList = [incidentServer(held: all)];
      },
    ),
    (
      'on an older server',
      (OpenApp it) {
        it.api.serverList = [incidentServer(hasIncidents: false)];
      },
    ),
    ('without the switch', (OpenApp it) => it.settings.triesLater = false),
  ]) {
    testDesktop('nothing of it shows $why', (tester) async {
      change(opened);
      await opened.open(tester);
      final plus = find.byTooltip('Add something');
      if (plus.evaluate().isNotEmpty) await tapOn(tester, plus);
      expect(find.text('Something broke…'), findsNothing);
      expect(find.text('Broken now'), findsNothing);
    });
  }

  testDesktop('one line is all there is to type', (tester) async {
    await openWindow(tester);
    expect(find.text('Ann, you'), findsOneWidget);
    expect(find.textContaining('is told once'), findsOneWidget);
    // Nobody is told by accident the first time.
    await tester.enterText(line(), 'Minecraft is down');
    await tester.pump();
    expect(isEnabled(tester, 'Open the channels'), isFalse);
    await tapOn(tester, find.text('Pick a role'));
    await tapOn(tester, find.text('Builder, 1 person'));
    await tapOn(tester, find.text('Ann, you'));
    expect(find.text('Nobody'), findsNothing);
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Mako'));
    await tapOn(tester, find.text('Open the channels'));

    expect(
      opened.api.log,
      contains('open incident Minecraft is down for builder, mako leads'),
    );
    expect(find.byType(Dialog), findsNothing);
    expect(opened.session.channel!.id, 'text-i1');

    // The next one knows the role.
    await tapOn(tester, find.byTooltip('Add something').first);
    await tapOn(tester, find.text('Something broke…'));
    await tapOn(tester, find.text('This is something else'));
    expect(find.text('Builder, 1 person'), findsOneWidget);
  });

  testDesktop('what was typed stays when it fails', (tester) async {
    opened.settings.setChoice('incidents.role.s1', 'builder');
    await openWindow(tester);
    await tester.enterText(line(), 'Minecraft is down');
    await tester.pump();
    opened.api.incidents.failure = const ApiException(
      ApiProblem.conflict,
      'This server has 500 channels, and that is the most.',
    );
    await tapOn(tester, find.text('Open the channels'));
    expect(find.text('The channels were not made'), findsOneWidget);
    expect(find.textContaining('has 500 channels'), findsOneWidget);
    expect(find.text('Minecraft is down'), findsOneWidget);

    // The answer gets lost, and the next try opens nothing twice.
    opened.api.incidents
      ..failure = null
      ..losesNextAnswer = true;
    await tapOn(tester, find.text('Try again'));
    expect(find.text('The channels were not made'), findsOneWidget);
    await tapOn(tester, find.text('Try again'));
    expect(find.byType(Dialog), findsNothing);
    expect(opened.api.incidents.all, hasLength(1));
  });

  testDesktop('the line holds as much as the server takes', (tester) async {
    await openWindow(tester);
    await tester.enterText(line(), 'x' * 200);
    await tester.enterText(line(), 'x' * 201);
    expect(tester.widget<TextField>(line()).controller!.text, hasLength(200));
  });

  testDesktop('nobody opens a second one by accident', (tester) async {
    opened.api.incidents.add(
      'Minecraft is down',
      ago: const Duration(minutes: 4, seconds: 5),
    );
    await openWindow(tester);
    expect(find.text('Minecraft is down is open already'), findsOneWidget);
    expect(find.text('Mako opened it 4 minutes ago.'), findsOneWidget);
    expect(line(), findsNothing);
    await tapOn(tester, find.text('Go there'));
    expect(find.byType(Dialog), findsNothing);
    expect(opened.session.channel!.id, 'text-i1');
  });

  testDesktop('what is broken stands above the other channels', (tester) async {
    final broken = opened.api.incidents.add('Minecraft is down');
    await opened.open(tester);
    double top(Finder finder) => tester.getTopLeft(finder.first).dy;
    expect(find.text('Broken now'), findsOneWidget);
    expect(top(find.text('Broken now')), lessThan(top(find.text('Text'))));
    expect(find.text('Minecraft is down'), findsNWidgets(2));
    expect(
      top(find.text('Minecraft is down').last),
      lessThan(top(find.text('Text'))),
    );

    // Afterwards it stands with the others.
    broken.endedAt = DateTime.now();
    opened.api.incidents.tellChannels();
    opened.live.event('channels_changed', 2000);
    await tester.pumpAndSettle();
    expect(find.text('Broken now'), findsNothing);
    expect(
      top(find.text('Minecraft is down').last),
      greaterThan(top(find.text('Text'))),
    );
  });

  testDesktop('someone who can not see the call sees the text channel', (
    tester,
  ) async {
    opened.api.incidents.add('Minecraft is down', hasVoice: false);
    await opened.open(tester);
    expect(find.text('Broken now'), findsOneWidget);
    expect(find.text('Minecraft is down'), findsOneWidget);
  });

  testDesktop('the window works with keys', (tester) async {
    opened.settings.setChoice('incidents.role.s1', 'builder');
    await openWindow(tester);
    await tester.enterText(line(), 'Minecraft is down');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(opened.api.incidents.all, hasLength(1));
  });

  testWidgets('fills the screen of a phone', (tester) async {
    opened.settings.setChoice('incidents.role.s1', 'builder');
    await openWindow(tester, size: phone);
    await tester.enterText(line(), 'Minecraft is down');
    await tester.pump();
    await tapOn(tester, find.text('Open them'));
    expect(opened.api.incidents.all, hasLength(1));
    expect(opened.session.channel!.id, 'text-i1');
  });

  testDesktop('the permission is there only for those who try it', (
    tester,
  ) async {
    await opened.open(tester);
    Set<String> shown() => {
      for (final part in opened.session.permissionRows.each) part.name,
    };
    expect(shown(), contains('open_incidents'));
    opened.settings.triesLater = false;
    expect(shown(), isNot(contains('open_incidents')));
  });
}
