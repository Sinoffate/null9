import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/updates/update_checks.dart';

import '../test/fake_settings_store.dart';
import '../test/fake_voice.dart';

/// Uses the app against a real Null9 server. The README says how to start one.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final server = Platform.environment['NULL9_TEST_API']!;
  final password = Platform.environment['NULL9_TEST_PASSWORD']!;

  Finder field(String label) => find.descendant(
    of: find.byWidgetPredicate((w) => w is LabelledField && w.label == label),
    matching: find.byType(EditableText),
  );

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var tries = 0; tries < 100; tries++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (finder.evaluate().isNotEmpty) return;
    }
    fail('Waited 10 seconds for $finder');
  }

  testWidgets('two people sign up, chat and answer in a thread', (
    tester,
  ) async {
    final name = 'Test ${DateTime.now().millisecondsSinceEpoch}';
    final settings = Settings(FakeSettingsStore());
    AppModel make() => AppModel(
      store: SystemSessionStore(),
      voice: voiceFor(LiveKitCallService()),
      makeApi: HttpNull9Api.new,
      connectLive: connectLive,
      settings: settings,
    );
    // Already answered, so that no question covers the screen.
    final updates = UpdateChecks(settings)..isOn = false;
    var app = make();
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: updates,
        notifications: AppNotifications(app: app, device: settings),
      ),
    );
    await app.start();
    await app.signOut();

    await waitFor(tester, field('Server address'));
    await tester.enterText(field('Server address'), server);
    await tester.enterText(field('Username'), 'ann');
    await tester.enterText(field('Password'), password);
    await tester.tap(find.text('Join server'));
    await waitFor(tester, find.byTooltip('You'));
    await app.session!.createServer(name);
    await waitFor(tester, find.text('Your server is ready'));

    // The second person joins without a screen.
    final code = await app.session!.api.createInvite(
      app.session!.serverId!,
      maxUses: 1,
      expiresInHours: 1,
    );
    final ben = HttpNull9Api(ServerAddress.parse(server));
    addTearDown(ben.close);
    final username = 'ben${DateTime.now().millisecondsSinceEpoch}';
    final joined = await ben.register(
      invite: code,
      username: username,
      password: password,
      displayName: 'Ben',
    );
    ben.token = joined.token;
    await waitFor(tester, find.text('Online, 1'));
    final connection = await connectLive(
      ServerAddress.parse(server),
      joined.token,
    );
    await waitFor(tester, find.text('Online, 2'));
    connection.close();
    await waitFor(tester, find.text('Online, 1'));
    final channel = app.session!.channel!.id;
    final hello = await ben.send(
      channel,
      body: 'Hello from Ben',
      nonce: '00000000-0000-4000-8000-000000000001',
    );
    await waitFor(tester, find.text('Hello from Ben', findRichText: true));

    await tester.enterText(find.byType(EditableText), 'Hi @$username');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await waitFor(tester, find.text('Hi @Ben', findRichText: true));
    final page = await ben.messages(channel);
    expect(page.messages.last.body, 'Hi <@${joined.account.id}>');

    await ben.send(
      channel,
      body: 'A reply',
      nonce: '00000000-0000-4000-8000-000000000002',
      threadRootId: hello.id,
    );
    final replies = find.textContaining('1 reply', findRichText: true);
    await waitFor(tester, replies);
    await tester.tap(replies);
    await waitFor(tester, find.text('A reply', findRichText: true));

    // Replying makes someone follow the thread, and search finds the reply.
    await app.session!.thread!.send('An answer');
    await app.session!.createChannel('later', ChannelKind.text);
    await waitFor(tester, find.text('Nothing here yet.'));
    await tester.tap(find.text('Threads'));
    await waitFor(tester, find.text('Hello from Ben', findRichText: true));
    await tester.tap(find.byTooltip('Search'));
    await waitFor(tester, field('Words to find'));
    await tester.enterText(field('Words to find'), 'answer');
    await tester.tap(find.widgetWithText(FilledButton, 'Search'));
    final answer = find.text('An answer', findRichText: true);
    await waitFor(tester, answer);
    await tester.tap(answer);
    await waitFor(tester, find.text('Thread'));
    await waitFor(tester, answer);

    // Starting again must not ask for the password.
    app.dispose();
    app = make();
    await tester.pumpWidget(
      Null9(
        key: UniqueKey(),
        app: app,
        settings: settings,
        updates: updates,
        notifications: AppNotifications(app: app, device: settings),
      ),
    );
    await app.start();
    await waitFor(tester, find.text(name));
    expect(app.session, isNotNull);
    await app.signOut();
    await waitFor(tester, field('Server address'));
  });
}
