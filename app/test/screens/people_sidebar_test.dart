import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';

const _red = Color(0xFFFF0000), _navy = Color(0xFF000080);

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  final sidebar = find.byType(PeopleSidebar);
  Finder edge() => find.bySemanticsLabel('Width of the people list');
  double width(WidgetTester tester) => tester.getSize(sidebar).width;
  Finder name(String name) =>
      find.descendant(of: sidebar, matching: find.text(name));
  Color? colourOf(WidgetTester tester, Finder text) =>
      tester.widget<Text>(text).style?.color;

  testDesktop('stands on the right, and says who is online', (tester) async {
    await it.open(tester);
    it.presence(['ann', 'mako']);
    await tester.pumpAndSettle();
    expect(tester.getRect(sidebar).right, desktop.width);
    expect(width(tester), 240);
    expect(name('Lead, 1'), findsOneWidget);
    expect(name('Others online, 1'), findsOneWidget);
    expect(name('Offline, 2'), findsOneWidget);
    expect(
      tester.getCenter(name('Tess')).dy,
      greaterThan(tester.getCenter(name('Offline, 2')).dy),
    );
  });

  testDesktop(
    'puts who is online under their highest role that is not hidden',
    (tester) async {
      List<Role> rolesHiding(String? id, {Color? colour}) => [
        for (final role in roles)
          Role(
            id: role.id,
            name: role.name,
            position: role.position,
            color: role.id == id ? colour : null,
            isHiddenInList: role.id == id,
          ),
      ];
      it.api.serverList = [serverWith(roles: rolesHiding(null))];
      it.api.memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(
          id: 'mako',
          username: 'mako',
          displayName: 'Mako',
          roleIds: {'builder', 'lead'},
        ),
        Member(
          id: 'tess',
          username: 'tess',
          displayName: 'Tess',
          roleIds: {'builder'},
        ),
        Member(
          id: 'vee',
          username: 'vee',
          displayName: 'Vee',
          roleIds: {'lead'},
        ),
      ];
      await it.open(tester);
      it.presence(['ann', 'mako', 'tess', 'vee']);
      await tester.pumpAndSettle();
      void expectOrder(List<String> texts) {
        final places = [
          for (final text in texts) tester.getCenter(name(text)).dy,
        ];
        expect(places, [...places]..sort());
      }

      expectOrder([
        'Lead, 2',
        'Mako',
        'Vee',
        'Builder, 1',
        'Tess',
        'Others online, 1',
        'Ann (you)',
      ]);
      expect(name('Moderator, 0'), findsNothing);

      it.api.serverList = [
        serverWith(roles: rolesHiding('lead', colour: _red)),
      ];
      it.live.event('server_updated', 1000);
      await tester.pumpAndSettle();
      expectOrder([
        'Builder, 2',
        'Mako',
        'Tess',
        'Others online, 2',
        'Ann (you)',
        'Vee',
      ]);
      // The colour stays, but nothing in the list names the role.
      expect(
        colourOf(tester, name('Mako')),
        tester.element(sidebar).palette.roleOnList(_red),
      );
      expect(name('Lead'), findsNothing);
      expect(find.byTooltip('Mako\n@mako'), findsOneWidget);

      it.presence(['ann']);
      await tester.pumpAndSettle();
      expectOrder(['Online, 1', 'Ann (you)', 'Offline, 3', 'Mako', 'Tess']);
    },
  );

  testDesktop('builds a row again only when something in it changes', (
    tester,
  ) async {
    await it.open(tester);
    it.presence(['ann', 'tess']);
    await tester.pumpAndSettle();
    Element row(String name) => tester.element(
      find.ancestor(
        of: find.descendant(of: sidebar, matching: find.text(name)),
        matching: find.byWidgetPredicate(
          (widget) => widget.key is ValueKey<String>,
        ),
      ),
    );
    final tess = row('Tess');
    final before = tess.widget;
    expect(before.key, const ValueKey('tess'));

    // Mako goes above Tess, so her row only moves.
    final low = tester.getTopLeft(name('Tess')).dy;
    it.presence(['ann', 'mako', 'tess']);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(name('Tess')).dy, greaterThan(low));
    expect(row('Tess'), same(tess));
    expect(tess.widget, same(before));

    it.presence(
      ['ann', 'mako', 'tess'],
      activities: {
        'tess': {'name': 'Hades', 'since': 1766750000},
      },
    );
    await tester.pumpAndSettle();
    expect(tess.widget, isNot(same(before)));
    expect(name('Playing Hades'), findsOneWidget);
    it.presence(['ann', 'mako', 'tess']);
    await tester.pumpAndSettle();
    expect(name('Playing Hades'), findsNothing);

    double strength() => tester
        .widget<Opacity>(
          find.descendant(
            of: find.byWidget(row('Tess').widget),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;
    expect(strength(), 1);
    it.presence(['ann', 'mako']);
    await tester.pumpAndSettle();
    expect(strength(), lessThan(1));
    it.presence(['ann', 'mako', 'tess']);
    await tester.pumpAndSettle();
    expect(strength(), 1);
  });

  testDesktop('shows a new name, a new role and who left', (tester) async {
    await it.open(tester);
    it.presence(['ann', 'tess', 'vee']);
    await tester.pumpAndSettle();
    it.api.memberList = const [
      Member(id: 'ann', username: 'ann', displayName: 'Ann'),
      Member(
        id: 'tess',
        username: 'tess',
        displayName: 'Tessa',
        roleIds: {'builder'},
      ),
      Member(id: 'mako', username: 'mako', displayName: 'Mako'),
      Member(id: 'vee', username: 'vee', displayName: 'Vee'),
    ];
    it.live.event('member_updated', 1000, user: 'tess');
    await tester.pumpAndSettle();
    expect(name('Tessa'), findsOneWidget);
    expect(name('Tess'), findsNothing);

    it.api.memberList = it.api.memberList.sublist(0, 3);
    it.live.event('member_left', 1001, user: 'vee');
    await tester.pumpAndSettle();
    expect(name('Vee'), findsNothing);

    it.api.serverList = [
      serverWith(
        roles: [
          for (final role in roles)
            role.id == 'builder'
                ? const Role(
                    id: 'builder',
                    name: 'Builder',
                    position: 1,
                    color: _red,
                  )
                : role,
        ],
      ),
    ];
    it.live.event('server_updated', 1002);
    await tester.pumpAndSettle();
    final palette = tester.element(sidebar).palette;
    expect(colourOf(tester, name('Tessa')), palette.roleOnList(_red));
  });

  testDesktop('goes to the left when the channel list is on the right', (
    tester,
  ) async {
    it.settings.look = Look.standard.copyWith(side: ListSide.right);
    await it.open(tester);
    expect(tester.getRect(sidebar).left, 0);
    await tester.dragFrom(const Offset(236, 400), const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(width(tester), 300);
  });

  testDesktop('closes and opens, and remembers it', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Close the people list'));
    expect(sidebar, findsNothing);
    expect(it.store.saved, contains('"people.open":false'));
    await tapOn(tester, find.byTooltip('People'));
    expect(sidebar, findsOneWidget);
    await tapOn(tester, find.byTooltip('People'));
    expect(sidebar, findsNothing);
  });

  testDesktop('gets as wide as its edge is dragged, within limits', (
    tester,
  ) async {
    await it.open(tester);
    final saves = it.store.saves;
    final mouse = await tester.startGesture(
      tester.getCenter(edge()),
      kind: PointerDeviceKind.mouse,
    );
    for (var n = 0; n < 8; n++) {
      await mouse.moveBy(const Offset(-10, 0));
      await tester.pump();
    }
    expect(width(tester), greaterThan(300));
    // Not one write to the disk for each step.
    expect(it.store.saves, saves);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(it.store.saved, contains('"people.width":3'));

    await tester.drag(edge(), const Offset(-900, 0));
    await tester.pumpAndSettle();
    expect(width(tester), 400);
    await tester.drag(edge(), const Offset(900, 0));
    await tester.pumpAndSettle();
    expect(width(tester), 180);

    await tester.tap(edge());
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(edge());
    await tester.pumpAndSettle();
    expect(width(tester), 240);
  });

  testDesktop('changes its width with the keyboard and a screen reader', (
    tester,
  ) async {
    await it.open(tester);
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is Focus && w.onKeyEvent != null),
          matching: find.byWidgetPredicate(
            (w) =>
                w is MouseRegion && w.cursor == SystemMouseCursors.resizeColumn,
          ),
        ),
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(width(tester), 260);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(width(tester), 220);
    expect(
      tester.getSemantics(edge()),
      matchesSemantics(
        isSlider: true,
        isFocusable: true,
        isFocused: true,
        hasFocusAction: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        label: 'Width of the people list',
        value: '220',
        increasedValue: '240',
        decreasedValue: '200',
      ),
    );
  });

  testDesktop('makes room for the messages without forgetting', (tester) async {
    await it.open(tester);
    await tester.drag(edge(), const Offset(-900, 0));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1000, 800);
    await tester.pumpAndSettle();
    expect(width(tester), 336);
    expect(
      tester.getSize(find.byType(TimelineView)).width,
      greaterThanOrEqualTo(400),
    );
    tester.view.physicalSize = const Size(830, 800);
    await tester.pumpAndSettle();
    expect(sidebar, findsNothing);
    // The same list opens over the messages instead.
    await tapOn(tester, find.byTooltip('People'));
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byTooltip('Mako\n@mako'),
      ),
      findsOneWidget,
    );
    await tapOn(tester, find.byTooltip('Close the people list'));
    tester.view.physicalSize = desktop;
    await tester.pumpAndSettle();
    expect(width(tester), 400);
  });

  testDesktop('is not beside the settings', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.text('Server settings'));
    expect(sidebar, findsNothing);
  });

  testDesktop('folds who is offline, and remembers it', (tester) async {
    await it.open(tester);
    it.presence(['ann']);
    await tester.pumpAndSettle();
    await tapOn(tester, name('Offline, 3'));
    expect(name('Tess'), findsNothing);
    expect(name('Ann (you)'), findsOneWidget);
    expect(it.store.saved, contains('"people.offline_folded":true'));
    await tapOn(tester, name('Offline, 3'));
    expect(name('Tess'), findsOneWidget);
  });

  testDesktop('lists who can see the open channel', (tester) async {
    it.api.viewerIds['roadmap'] = {'ann', 'mako'};
    await it.open(tester);
    it.presence(['ann', 'tess']);
    await tester.pumpAndSettle();
    expect(name('People who can see netcode'), findsOneWidget);
    expect(name('Builder, 1'), findsOneWidget);
    expect(name('Others online, 1'), findsOneWidget);
    expect(name('Offline, 2'), findsOneWidget);

    await tapOn(tester, find.text('roadmap'));
    expect(name('People who can see roadmap'), findsOneWidget);
    expect(name('Online, 1'), findsOneWidget);
    expect(name('Offline, 1'), findsOneWidget);
    expect(name('Mako'), findsOneWidget);
    expect(name('Tess'), findsNothing);

    // Someone gets the role that opens it.
    it.api.viewerIds['roadmap'] = {'ann', 'mako', 'tess'};
    it.live.event('access_changed', 101);
    await tester.pumpAndSettle();
    expect(name('Builder, 1'), findsOneWidget);

    await tapOn(tester, find.text('Threads'));
    expect(name('Vee'), findsOneWidget);
    expect(find.textContaining('Can see'), findsNothing);
  });

  testDesktop('never guesses who can see a channel', (tester) async {
    await it.open(tester);
    it.api.failure = ApiException.offline;
    it.live.event('access_changed', 101);
    await tester.pumpAndSettle();
    expect(name('Tess'), findsNothing);
    expect(
      name('Who can see netcode could not be loaded. Trying again soon.'),
      findsOneWidget,
    );
    it.api.failure = null;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(name('Tess'), findsOneWidget);
  });

  testWidgets('opens over an open channel on a phone', (tester) async {
    it.api.viewerIds['netcode'] = {'ann', 'mako'};
    await it.open(tester, size: phone);
    await tapOn(tester, find.text('netcode'));
    await tapOn(tester, find.byTooltip('People'));
    expect(find.text('People who can see netcode'), findsOneWidget);
    expect(find.byTooltip('Mako\n@mako'), findsOneWidget);
    expect(find.byTooltip('Tess\n@tess'), findsNothing);
  });

  group('A name', () {
    setUp(() {
      it.api
        ..serverList = [
          serverWith(
            roles: const [
              Role(id: 'lead', name: 'Lead', position: 3),
              Role(id: 'mod', name: 'Moderator', position: 2, color: _red),
              Role(id: 'builder', name: 'Builder', position: 1, color: _navy),
              Role(id: 'all', name: 'everyone', position: 0),
            ],
          ),
        ]
        ..memberList = [
          for (final person in people)
            person.id == 'mako'
                ? const Member(
                    id: 'mako',
                    username: 'mako',
                    displayName: 'Mako',
                    roleIds: {'lead', 'mod', 'builder'},
                  )
                : person,
        ]
        ..post('netcode', 'hello', by: 'mako');
    });

    testDesktop('has the color of the highest role with one', (tester) async {
      await it.open(tester);
      final palette = Palette.of(Look.standard);
      expect(colourOf(tester, name('Mako')), palette.roleOnList(_red));
      expect(colourOf(tester, name('Tess')), palette.roleOnList(_navy));
      expect(colourOf(tester, name('Vee')), palette.listText);
      expect(name('Moderator'), findsOneWidget);
      final inChat = find.descendant(
        of: find.byType(TimelineView),
        matching: find.text('Mako'),
      );
      expect(colourOf(tester, inChat), palette.roleOnMain(_red));
    });

    testDesktop('has the usual color when that is turned off', (tester) async {
      it.settings.showsRoleColours = false;
      await it.open(tester);
      expect(
        colourOf(tester, name('Mako')),
        Palette.of(Look.standard).listText,
      );
    });
  });
}
