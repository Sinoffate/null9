import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/notifications/level_picker.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/notifications/notifications_page.dart';

class FakeStore implements NotificationSettingsStore {
  @override
  final ValueNotifier<NotificationSettings> settings = ValueNotifier(
    const NotificationSettings(),
  );
  bool broken = false;

  Future<void> _save(NotificationSettings changed) async {
    if (broken) throw StateError('offline');
    settings.value = changed;
  }

  @override
  Future<void> setDoNotDisturb(bool on) =>
      _save(settings.value.copyWith(doNotDisturb: on));

  @override
  Future<void> setHideText(bool on) =>
      _save(settings.value.copyWith(hideText: on));

  @override
  Future<void> setServer(String serverId, NotifyLevel level) =>
      _save(settings.value.withServer(serverId, level));

  @override
  Future<void> setChannel(String channelId, NotifyLevel? level) =>
      _save(settings.value.withChannel(channelId, level));
}

void main() {
  late FakeStore store;
  late ValueNotifier<bool> working;
  setUp(() {
    store = FakeStore();
    working = ValueNotifier(true);
  });

  Future<void> open(WidgetTester tester, Widget child) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));

  Future<void> openPage(WidgetTester tester) => open(
    tester,
    NotificationsPage(
      store: store,
      working: working,
      servers: const {'home': 'Home'},
    ),
  );

  testWidgets('changes the switches and a server', (tester) async {
    await openPage(tester);
    await tester.tap(find.text('Do not disturb'));
    await tester.tap(find.text('Hide message text'));
    await tester.tap(find.text('Mentions only'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nothing'));
    await tester.pumpAndSettle();
    expect(store.settings.value.doNotDisturb, isTrue);
    expect(store.settings.value.hideText, isTrue);
    expect(store.settings.value.serverLevel('home'), NotifyLevel.nothing);
  });

  testWidgets('a channel follows its server until it is set', (tester) async {
    await open(
      tester,
      ChannelLevelPicker(store: store, serverId: 'home', channelId: 'general'),
    );
    const follow = 'Same as the server (Mentions only)';
    await tester.tap(find.text(follow));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All messages'));
    await tester.pumpAndSettle();
    expect(store.settings.value.channels, {'general': NotifyLevel.all});

    await tester.tap(find.text('All messages'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(follow));
    await tester.pumpAndSettle();
    expect(store.settings.value.channels, isEmpty);
  });

  testWidgets('says when a change was not saved', (tester) async {
    store.broken = true;
    await openPage(tester);
    await tester.tap(find.text('Do not disturb'));
    await tester.pump();
    expect(find.textContaining('Could not save'), findsOneWidget);
    expect(store.settings.value.doNotDisturb, isFalse);
  });

  testWidgets('says when the system shows no notifications', (tester) async {
    await openPage(tester);
    expect(find.textContaining('did not show'), findsNothing);
    working.value = false;
    await tester.pump();
    expect(find.textContaining('did not show'), findsOneWidget);
  });
}
