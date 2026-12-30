import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/role_colour.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';

final _sky = offeredColours['Sky']!;

ServerDetails _server({String? emoji, Color? color, Set<String> held = all}) =>
    ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      ownerId: held == all ? 'ann' : 'x',
      permissions: held,
      roles: roles,
      channels: [
        for (final kind in ChannelKind.values)
          Channel(
            id: kind.name,
            name: kind == ChannelKind.text ? 'games' : 'Arena',
            kind: kind,
            emoji: emoji,
            color: color,
            permissions: held,
          ),
      ],
    );

void main() {
  late OpenApp app;
  setUp(() => app = OpenApp());

  Finder row(String name) =>
      find.descendant(of: find.byType(ChannelList), matching: find.text(name));
  Finder inRow(String name, Finder what) => find.descendant(
    of: find.ancestor(of: row(name), matching: find.byType(ListButton)),
    matching: what,
  );
  Color? iconColour(WidgetTester tester, String name) =>
      tester.widget<Icon>(inRow(name, find.byType(Icon))).color;
  Iterable<String> sent() =>
      app.api.log.where((line) => line.startsWith('save'));

  testDesktop('an emoji replaces the # sign, but not the speaker', (
    tester,
  ) async {
    app.api.serverList = [_server(emoji: '🎮', color: _sky)];
    await app.open(tester);
    expect(inRow('games', find.text('🎮')), findsOne);
    expect(inRow('games', find.byType(Icon)), findsNothing);
    expect(inRow('Arena', find.text('🎮')), findsOne);
    expect(iconColour(tester, 'Arena'), _sky);

    // Whoever does not like that sees the usual signs.
    app.settings.showsChannelLooks = false;
    await tester.pumpAndSettle();
    expect(find.text('🎮'), findsNothing);
    final usual = Palette.of(Look.standard).listMuted;
    expect(iconColour(tester, 'games'), usual);
    expect(iconColour(tester, 'Arena'), usual);
  });

  test('a color can always be seen on the list', () {
    for (final look in [Look.standard, Look.light]) {
      final palette = Palette.of(look);
      for (final colour in [...offeredColours.values, palette.list]) {
        for (final back in [palette.list, palette.selection]) {
          expect(
            contrast(palette.channelIcon(colour), back),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    }
  });

  testDesktop('a look can be chosen and taken away', (tester) async {
    app.api.serverList = [_server()];
    await app.open(tester);
    app.api.log.clear();
    Future<void> change() async {
      await tester.tap(row('games'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
    }

    await change();
    await tapOn(tester, find.byTooltip('Sky'));
    await tapOn(tester, button('Add an emoji'));
    await tapOn(tester, find.byKey(const ValueKey('🎉')));
    expect(find.textContaining('the color does not show'), findsOne);
    app.api.serverList = [_server(emoji: '🎉', color: _sky)];
    await tapOn(tester, button('Save'));
    expect(sent(), ['save null text {"emoji":"🎉","color":"#7fd4ff"}']);

    await change();
    await tapOn(tester, button('Remove the emoji'));
    await tapOn(tester, find.byTooltip('No color'));
    await tapOn(tester, button('Save'));
    expect(sent().last, 'save null text {"emoji":null,"color":null}');
  });

  testDesktop('a new color leaves the emoji to others', (tester) async {
    app.api.serverList = [_server(emoji: '🎮')];
    await app.open(tester);
    await tester.tap(row('games'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Settings'));
    await tapOn(tester, find.byTooltip('Sky'));
    await tapOn(tester, button('Save'));
    expect(sent(), ['save null text {"color":"#7fd4ff"}']);
  });

  testDesktop('only who manages the channel can choose it', (tester) async {
    app.api.serverList = [
      _server(emoji: '🎮', held: {'view_channel', 'connect'}),
    ];
    await app.open(tester);
    expect(inRow('games', find.text('🎮')), findsOne);
    await tester.tap(row('Arena'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MenuItemButton, 'Settings'), findsNothing);
  });
}
