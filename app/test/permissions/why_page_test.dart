import 'dart:ui';

import 'package:flutter_test/flutter_test.dart' hide Timeout;
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/parts.dart';

import 'open_app.dart';

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.permissions
      ..whyAnswer = const Reasons([
        Reason(
          permission: 'view_channel',
          isAllowed: true,
          decidedBy: 'override_for_person',
        ),
        Reason(permission: 'send_messages', isAllowed: false, decidedBy: 'odd'),
        Reason(
          permission: 'manage_messages',
          isAllowed: false,
          decidedBy: 'roles',
        ),
        Reason(permission: 'speak', isAllowed: true, decidedBy: 'owner'),
      ])
      ..seen = const Preview(
        permissions: {'create_invites'},
        channels: {
          'netcode': {'view_channel', 'send_messages'},
          'room': {'view_channel'},
        },
      );
  });

  Future<void> askAboutTess(WidgetTester tester) async {
    await it.openSettings(tester, 'Channel permissions');
    await tapOn(tester, button('Why can they do this?'));
    await tapOn(tester, find.text('Choose a person'));
    await tapOn(tester, find.widgetWithText(PickRow, 'Tess'));
  }

  testDesktop('names the setting behind each answer, and opens it', (
    tester,
  ) async {
    await askAboutTess(tester);
    expect(it.api.log, contains('why netcode tess'));
    expect(find.text('Allowed for Tess in this channel'), findsOneWidget);
    expect(find.text("None of Tess's roles allow it"), findsOneWidget);
    // A reason from a newer server.
    expect(find.text('The server decided this'), findsOneWidget);
    // Talking does not suit a text channel.
    expect(find.text('Talk in calls'), findsNothing);
    expect(find.textContaining('Builder and Everyone'), findsOneWidget);
    expect(button('Open'), findsOneWidget);
    await tapOn(tester, button('Open'));
    expect(find.text('Tess in netcode'), findsOneWidget);
  });

  testDesktop('previews the channel list as someone else', (tester) async {
    await askAboutTess(tester);
    await tapOn(tester, button('See the channel list as Tess'));
    expect(find.text('Preview as Tess'), findsOneWidget);
    expect(find.textContaining('Hidden from them: roadmap.'), findsOneWidget);
    expect(find.text('Can only see it'), findsOneWidget);
    expect(find.text("Channels you can't see are not listed."), findsOneWidget);
    expect(find.text('Invite people'), findsWidgets);
  });

  testDesktop('loads again when access changes', (tester) async {
    await askAboutTess(tester);
    it.api.log.clear();
    it.api.serverList = [serverWith(seq: 101)];
    it.live.event('access_changed', 101);
    await tester.pumpAndSettle();
    expect(it.api.log, contains('why netcode tess'));
  });

  testDesktop('closes to someone who loses the permission', (tester) async {
    await askAboutTess(tester);
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'view_channel'}, seq: 101),
    ];
    it.live.event('access_changed', 101);
    await tester.pumpAndSettle();
    expect(find.textContaining('You may no longer open this'), findsOneWidget);
  });

  // Tall enough that no button is cut off at the edge.
  for (final size in const [Size(1440, 3000), Size(390, 3000)]) {
    testWidgets('every page has readable text and named buttons at $size', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        expect(tester.takeException(), isNull);
      }

      await it.openSettings(tester, 'Roles', size: size);
      await check();
      await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
      await check();
      if (size.width < 760) await tapOn(tester, find.byTooltip('Back'));
      await tapOn(tester, find.text('Channel permissions'));
      await check();
      await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
      await check();
      await tapOn(tester, button('Why can they do this?'));
      await tapOn(tester, find.text('Choose a person'));
      await tapOn(tester, find.widgetWithText(PickRow, 'Tess'));
      await check();
      await tapOn(tester, button('See the channel list as Tess'));
      await check();
      semantics.dispose();
    });

    testWidgets('the moderation pages are as clear at $size', (tester) async {
      final semantics = tester.ensureSemantics();
      final time = DateTime(2026, 1, 2);
      final later = DateTime.now().add(const Duration(days: 9));
      it.permissions
        ..timedOut = [Timeout(userId: 'tess', until: later)]
        ..banned = [Ban(userId: 'x', username: 'x', createdAt: time)]
        ..open = [Invite(id: 'i', code: 'c', expiresAt: later, maxUses: 3)]
        ..entries = [
          LogEntry(
            id: 'e',
            createdAt: time,
            action: 'member_kicked',
            actorId: 'mako',
            userId: 'tess',
            details: const {},
          ),
        ];
      await it.openSettings(tester, 'People', size: size);
      for (final part in ['People', 'Invites', 'Log']) {
        if (part != 'People') {
          if (size.width < 760) await tapOn(tester, find.byTooltip('Back'));
          await tapOn(tester, find.text(part).first);
        }
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        expect(tester.takeException(), isNull);
      }
      semantics.dispose();
    });
  }
}
