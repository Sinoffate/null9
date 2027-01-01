import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../notifications/notification_settings.dart';
import '../state/session.dart';
import '../state/settings.dart';

const liveIcon = Icons.podcasts;

/// Whose streams this person wants to hear about.
class LiveFollows extends ChangeNotifier {
  LiveFollows(this._store, this._device) {
    _changes.addListener(_look);
    _look();
  }

  final NotificationSettingsStore _store;
  final Settings _device;
  late final _changes = Listenable.merge([
    _store.settings,
    _store.isLoaded,
    _device,
  ]);

  Set<String>? _people;

  /// Null while nobody can be followed: before the choices are known, on an older server
  /// and without the switch for what comes later.
  Set<String>? get people => _people;

  void _look() {
    final now = _device.triesLater && _store.isLoaded.value
        ? _store.settings.value.streamFollows
        : null;
    if (setEquals(now, _people)) return;
    _people = now;
    notifyListeners();
  }

  /// Whether the person gets reminders of what they said yes to.
  bool get remindsOfEvents => _store.settings.value.eventReminders ?? true;

  Future<void> follow(String userId, {required bool isOn}) =>
      _store.followStreams(userId, isOn);

  @override
  void dispose() {
    _changes.removeListener(_look);
    super.dispose();
  }
}

/// Hands [LiveFollows] to the menus about people and the windows for sharing.
class LiveFollowsScope extends InheritedNotifier<LiveFollows> {
  const LiveFollowsScope({
    super.key,
    required LiveFollows follows,
    required super.child,
  }) : super(notifier: follows);

  static LiveFollows? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LiveFollowsScope>()?.notifier;

  /// Whether to ask someone who starts a stream if their followers should hear of it.
  static bool isOffered(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<LiveFollowsScope>()
          ?.notifier
          ?.people !=
      null;
}

/// What a person can choose about someone else for themselves alone, as an entry of a menu.
List<Widget> onlyForYou(BuildContext context, Session session, String userId) {
  final follows = LiveFollowsScope.maybeOf(context);
  final people = follows?.people;
  if (people == null ||
      userId == session.account.id ||
      (session.whisperChoices?.blocked.contains(userId) ?? false)) {
    return const [];
  }
  final isOn = people.contains(userId);
  return [
    SubmenuButton(
      leadingIcon: const Icon(Icons.visibility_off_outlined),
      menuChildren: [
        Semantics(
          checked: isOn,
          child: MenuItemButton(
            leadingIcon: const Icon(liveIcon),
            trailingIcon: isOn ? const Icon(Icons.check) : null,
            onPressed: () => unawaited(
              followStreams(
                ScaffoldMessenger.of(context),
                follows!,
                userId: userId,
                name: session.nameOf(userId),
                isOn: !isOn,
              ),
            ),
            child: const Text('Tell me when they go live'),
          ),
        ),
      ],
      child: const Text('Only for you'),
    ),
  ];
}

/// Saves the choice, and says what it means.
Future<void> followStreams(
  ScaffoldMessengerState messenger,
  LiveFollows follows, {
  required String userId,
  required String name,
  required bool isOn,
}) async {
  Future<void> change(bool isOn) =>
      followStreams(messenger, follows, userId: userId, name: name, isOn: isOn);
  void say(String title, String text, SnackBarAction action) {
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          persist: false,
          content: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$title\n',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: text),
              ],
            ),
          ),
          action: action,
        ),
      );
  }

  try {
    await follows.follow(userId, isOn: isOn);
  } catch (_) {
    return say(
      'That was not saved',
      isOn
          ? 'You will not hear when $name goes live yet.'
          : 'You will still hear when $name goes live.',
      SnackBarAction(label: 'Try again', onPressed: () => change(isOn)),
    );
  }
  if (!isOn) return;
  say(
    'You will hear when $name goes live',
    '$name is not told.',
    SnackBarAction(label: 'Undo', onPressed: () => change(false)),
  );
}

/// Asks whoever starts a stream or a share whether their followers should hear of it.
class TellFollowers extends StatelessWidget {
  const TellFollowers({
    super.key,
    required this.isOn,
    required this.about,
    required this.onChanged,
  });

  final bool isOn;
  final String about;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    secondary: const Icon(liveIcon),
    title: const Text('Tell people who follow me'),
    subtitle: Text(about),
    value: isOn,
    onChanged: onChanged,
  );
}

/// What [TellFollowers] says about a share in the call in [channel].
String aboutTellingOfShare(String channel) =>
    'Off for a share in a call, which is often meant for the people there. Turn it on to '
    'tell people who can see $channel.';
