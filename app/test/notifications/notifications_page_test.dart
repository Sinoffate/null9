import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/notifications/level_picker.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/notifications/notifications_page.dart';
import 'package:null9/notifications/phone.dart';
import 'package:null9/notifications/phone_notifications.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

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
  Future<void> setEventReminders(bool on) =>
      _save(settings.value.copyWith(eventReminders: on));

  @override
  Future<void> setHideText(bool on) =>
      _save(settings.value.copyWith(hideText: on));

  @override
  Future<void> setServer(String serverId, NotifyLevel level) =>
      _save(settings.value.withServer(serverId, level));

  @override
  Future<void> setChannel(String channelId, NotifyLevel? level) =>
      _save(settings.value.withChannel(channelId, level));

  @override
  Future<void> muteServer(String serverId, bool on) =>
      _save(settings.value.withServerMuted(serverId, on));

  @override
  Future<void> muteChannel(String channelId, bool on) =>
      _save(settings.value.withChannelMuted(channelId, on));

  @override
  Future<void> followStreams(String userId, bool on) =>
      _save(settings.value.withStreamFollow(userId, on));
}

void main() {
  late FakeStore store;
  late ValueNotifier<bool>? working;
  setUp(() {
    store = FakeStore();
    working = ValueNotifier(true);
  });

  Future<void> open(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: Palette.of(Look.standard).theme,
      home: Scaffold(body: child),
    ),
  );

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
      ChannelLevelPicker(
        store: store,
        serverId: 'home',
        channelId: 'general',
        channelName: 'general',
      ),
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

  testWidgets('mutes one channel or all, and the levels stay', (tester) async {
    await open(
      tester,
      ChannelLevelPicker(
        store: store,
        serverId: 'home',
        channelId: 'general',
        channelName: 'general',
      ),
    );
    // A server that knows no mutes.
    final bell = find.byType(IconButton);
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(find.textContaining('Mute'), findsNothing);
    await tester.tap(find.text('All messages'));
    await tester.pumpAndSettle();

    store.settings.value = const NotificationSettings(
      channels: {'general': NotifyLevel.all},
      mutes: (servers: {}, channels: {}),
    );
    NotifyLevel level(String channel) =>
        store.settings.value.levelFor(serverId: 'home', channelId: channel);
    Future<void> choose(String text) async {
      await tester.pumpAndSettle();
      await tester.tap(bell);
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await choose('Mute notifications');
    expect(find.byTooltip('Notifications: muted'), findsOneWidget);
    expect(level('general'), NotifyLevel.nothing);
    expect(level('other'), NotifyLevel.mentions);
    await choose('Unmute notifications');
    expect(level('general'), NotifyLevel.all);

    await choose('Mute all text channels');
    expect(level('general'), NotifyLevel.nothing);
    expect(level('other'), NotifyLevel.nothing);
    expect(
      find.byTooltip('Notifications: all text channels are muted'),
      findsOneWidget,
    );
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(find.text('Mute notifications'), findsNothing);
    await tester.tap(find.text('Unmute all text channels'));
    await tester.pumpAndSettle();
    expect(level('general'), NotifyLevel.all);
    expect(level('other'), NotifyLevel.mentions);
  });

  testWidgets('the page mutes a whole server', (tester) async {
    await openPage(tester);
    const name = 'Mute all text channels in Home';
    expect(find.text(name), findsNothing);
    store.settings.value = const NotificationSettings(
      mutes: (servers: {}, channels: {}),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
    expect(store.settings.value.isServerMuted('home'), isTrue);
    expect(store.settings.value.isServerMuted('other'), isFalse);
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
      connect: (_, _, {required withStreams}) => throw UnimplementedError(),
      onNotices: (_, _) {},
      onEvents: (_) {},
      onVotes: (_) {},
      onNewcomers: (_, _) {},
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
