import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/two_factor/qr_picture.dart';

import '../permissions/open_app.dart';

const _link = 'https://voice.example.org/invite#c0de';

void main() {
  late OpenApp it;
  late List<String> copied;

  Invite invite({
    int uses = 0,
    int maxUses = 1,
    Duration left = const Duration(hours: 24),
  }) => Invite(
    id: 'i1',
    code: 'c0de',
    expiresAt: DateTime.now().add(left),
    maxUses: maxUses,
    uses: uses,
  );

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.permissions.open = [invite()];
    copied = [];
  });

  Future<void> make(WidgetTester tester, {Size size = desktop}) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    await it.openSettings(tester, 'Invites', size: size);
    await tapOn(tester, find.text('Make invite'));
  }

  /// Someone joined.
  Future<void> news(WidgetTester tester, int seq) async {
    final id = 'new$seq';
    it.api.memberList = [
      ...it.api.memberList,
      Member(id: id, username: id, displayName: id),
    ];
    it.live.event('member_joined', seq, user: id);
    await tester.pumpAndSettle();
  }

  testDesktop('an invite is a picture and a link, for one person and a day', (
    tester,
  ) async {
    await make(tester);
    expect(it.api.log, contains('invite to s1 for 1, 24 hours'));
    expect(find.byType(QrPicture), findsOneWidget);
    expect(find.text(_link), findsOneWidget);
    expect(find.textContaining('It works for 1 person'), findsOneWidget);
    await tapOn(tester, find.text('Copy link'));
    expect(copied, [_link]);
    await tapOn(tester, find.text('Make another'));
    expect(find.byType(QrPicture), findsNothing);
    expect(find.text('Make invite'), findsOneWidget);
  });

  testDesktop('it goes away once it is used up', (tester) async {
    it.permissions.open = [invite(maxUses: 5)];
    await make(tester);
    it.permissions.open = [invite(maxUses: 5, uses: 4)];
    await news(tester, 101);
    expect(find.byType(QrPicture), findsOneWidget);
    expect(find.textContaining('It works for 1 person'), findsOneWidget);
    it.permissions.open = [invite(maxUses: 5, uses: 5)];
    await news(tester, 102);
    expect(find.byType(QrPicture), findsNothing);
    expect(find.text(_link), findsNothing);
    expect(find.text('This invite is used up'), findsOneWidget);
  });

  testDesktop('it goes away once it has ended', (tester) async {
    it.permissions.open = [invite(left: const Duration(minutes: 5))];
    await make(tester);
    expect(find.byType(QrPicture), findsOneWidget);
    await tester.pump(const Duration(minutes: 5, seconds: 1));
    expect(find.byType(QrPicture), findsNothing);
    expect(find.text('This invite no longer works'), findsOneWidget);
  });

  testDesktop('streamer mode covers it', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await make(tester);
    expect(find.byType(QrPicture), findsNothing);
    expect(find.text(_link), findsNothing);
    await tapOn(tester, find.text('Show anyway'));
    expect(find.byType(QrPicture), findsOneWidget);
  });

  testDesktop('a server without the page gets no dead link', (tester) async {
    it.api.invitePage = false;
    await make(tester);
    expect(find.byType(QrPicture), findsNothing);
    expect(find.text('voice.example.org#c0de'), findsOneWidget);
    await tapOn(tester, find.text('Copy invite'));
    expect(copied, ['voice.example.org#c0de']);
  });

  testDesktop('an older invite shows its code, if the person has it', (
    tester,
  ) async {
    it.permissions.open = [
      invite(),
      Invite(
        id: 'i2',
        code: null,
        expiresAt: DateTime.now().add(const Duration(days: 1)),
        maxUses: 1,
      ),
    ];
    await it.openSettings(tester, 'Invites');
    await tapOn(tester, find.text('Show a code'));
    expect(find.byType(QrPicture), findsOneWidget);
    expect(find.text('Make another'), findsNothing);
    await tapOn(tester, find.text('Done'));
    expect(find.byType(QrPicture), findsNothing);
  });

  testDesktop('nothing changes without the switch', (tester) async {
    it.settings.triesLater = false;
    await make(tester);
    expect(it.api.log, contains('invite to s1 for 1, 168 hours'));
    expect(find.byType(QrPicture), findsNothing);
    expect(find.text('Show a code'), findsNothing);
    expect(find.text('voice.example.org#c0de'), findsOneWidget);
  });
}
