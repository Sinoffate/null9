import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/notifications/level_picker.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/notifications/notifications_page.dart';
import 'package:null9/notifications/phone.dart';
import 'package:null9/notifications/phone_notifications.dart';
import 'package:null9/state/settings.dart';

import '../fake_settings_store.dart';
import 'fake_phone.dart';

class FakeStore implements NotificationSettingsStore {
  @override
  final ValueNotifier<NotificationSettings> settings = ValueNotifier(
    const NotificationSettings(),
  );
  @override
  final ValueNotifier<bool> isLoaded = ValueNotifier(true);
  bool broken = false;

  Future<void> _save(NotificationSettings changed) async {
    if (broken) throw StateError('offline');
    settings.value = changed;
  }

  @override
  Future<void> setDoNotDisturb(bool on) =>
      _save(settings.value.copyWith(doNotDisturb: on));

  @override
  Future<void> setAcceptsPokes(bool on) =>
      _save(settings.value.copyWith(acceptsPokes: on));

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
  late ValueNotifier<bool>? working;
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

  testWidgets('turns pokes off, on a server that knows them', (tester) async {
    await openPage(tester);
    expect(find.text('Let people poke you'), findsNothing);
    store.settings.value = store.settings.value.copyWith(acceptsPokes: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Let people poke you'));
    await tester.pumpAndSettle();
    expect(store.settings.value.acceptsPokes, isFalse);
  });

  testWidgets('a channel follows its server until it is set', (tester) async {
    await open(
      tester,
      ChannelLevelPicker(store: store, serverId: 'home', channelId: 'general'),
    );
    const follow = 'Same as the server (Mentions only)';
    await tester.tap(find.byTooltip('Notifications: $follow'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All messages'));
    await tester.pumpAndSettle();
    expect(store.settings.value.channels, {'general': NotifyLevel.all});

    await tester.tap(find.byTooltip('Notifications: All messages'));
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

  testWidgets('shows no choices before they are known', (tester) async {
    store.isLoaded.value = false;
    await openPage(tester);
    expect(find.byType(Switch), findsNothing);
    store.isLoaded.value = true;
    await tester.pump();
    expect(find.byType(Switch), findsNWidgets(2));
  });

  testWidgets('says where there are no notifications yet', (tester) async {
    working = null;
    await openPage(tester);
    expect(find.textContaining('does not show'), findsOneWidget);
    expect(find.text('Do not disturb'), findsOneWidget);
    expect(find.text('Hide message text'), findsNothing);
  });

  testWidgets('a phone has more choices, and says what holds it back', (
    tester,
  ) async {
    final phone = FakePhone()
      ..allows = const PhoneState(mayNotify: false, mayUseBattery: false);
    final choices = PhoneNotifications(
      phone: phone,
      device: Settings(FakeSettingsStore()),
      connect: (_, _) => throw UnimplementedError(),
      onNotices: (_, _) {},
      onTurnedOff: () {},
    );
    addTearDown(choices.dispose);
    await open(
      tester,
      NotificationsPage(
        store: store,
        working: working,
        servers: const {},
        phone: choices,
      ),
    );
    expect(find.textContaining('lock screen'), findsNothing);
    await tester.tap(find.text('Notifications on this phone'));
    await tester.pumpAndSettle();
    expect(choices.isOn, isTrue);
    expect(find.textContaining('does not let'), findsOneWidget);
    expect(find.textContaining('Battery saving'), findsOneWidget);
    await tester.tap(find.textContaining('lock screen'));
    expect(phone.hidesWhenLocked, isFalse);
  });

  testWidgets('says when the system shows no notifications', (tester) async {
    await openPage(tester);
    expect(find.textContaining('did not show'), findsNothing);
    working!.value = false;
    await tester.pump();
    expect(find.textContaining('did not show'), findsOneWidget);
  });
}
