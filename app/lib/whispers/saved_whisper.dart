import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../call/whispers.dart';
import '../state/settings.dart';

/// Some people and voice channels of one server that the person can whisper to at once.
@immutable
class SavedWhisper {
  const SavedWhisper({
    required this.id,
    required this.serverId,
    required this.name,
    this.people = const {},
    this.channels = const {},
  });

  /// Null for anything that this app did not write.
  static SavedWhisper? fromJson(Object? json) => switch (json) {
    {
      'id': final String id,
      'server': final String serverId,
      'name': final String name,
      'people': final List<Object?> people,
      'channels': final List<Object?> channels,
    } =>
      SavedWhisper(
        id: id,
        serverId: serverId,
        name: name,
        people: people.whereType<String>().toSet(),
        channels: channels.whereType<String>().toSet(),
      ),
    _ => null,
  };

  final String id;
  final String serverId;
  final String name;

  /// User ids.
  final Set<String> people;

  /// Everyone in the calls of these.
  final Set<String> channels;

  Map<String, Object?> toJson() => {
    'id': id,
    'server': serverId,
    'name': name,
    'people': people.toList(),
    'channels': channels.toList(),
  };
}

/// The whispers of each account, on this device.
extension SavedWhispers on Settings {
  static const _prefix = 'whispers.';

  List<SavedWhisper> whispersOf(String accountId) {
    final Object? saved;
    try {
      saved = jsonDecode(choice<String>('$_prefix$accountId') ?? '[]');
    } on FormatException {
      return const [];
    }
    return saved is List
        ? [for (final one in saved) ?SavedWhisper.fromJson(one)]
        : const [];
  }

  /// Null for one that is gone, or that belongs to an account that is not signed in.
  String? nameOfWhisper(String id) => [
    for (final key in choicesWith(_prefix))
      ...whispersOf(key.substring(_prefix.length)),
  ].where((one) => one.id == id).firstOrNull?.name;

  void saveWhispers(String accountId, List<SavedWhisper> whispers) => setChoice(
    '$_prefix$accountId',
    whispers.isEmpty ? null : jsonEncode(whispers),
  );
}

/// Channels besides the person's own that they can whisper to, and whispers to one
/// channel. The server refuses more. See "Limits" in `docs/whisper-keys.md`.
const mostOtherChannels = 4, mostTargets = 10;

/// What the call needs to know to whisper to all of [whispers].
///
/// People are reached in the call that they are in now, so this changes when they move.
/// [callers] has the user ids in each voice channel that the person can see. [cut] has the
/// ids of whispers that don't reach everyone, because there are too many channels.
({List<WhisperTarget> targets, Set<String> cut}) targetsOf(
  Iterable<SavedWhisper> whispers, {
  required String me,
  required String ownChannelId,
  required Map<String, Iterable<String>> callers,
}) {
  final targets = <WhisperTarget>[];
  final cut = <String>{};
  final others = <String>{};
  for (final whisper in whispers) {
    for (final MapEntry(key: channelId, value: here) in callers.entries) {
      final isWhole = whisper.channels.contains(channelId);
      final people = isWhole
          ? null
          : whisper.people.where((id) => id != me && here.contains(id)).toSet();
      if (people != null && people.isEmpty) continue;
      final isOther = channelId != ownChannelId;
      if (targets.length == mostTargets ||
          isOther &&
              !others.contains(channelId) &&
              others.length == mostOtherChannels) {
        cut.add(whisper.id);
        continue;
      }
      if (isOther) others.add(channelId);
      targets.add(
        WhisperTarget(keyId: whisper.id, channelId: channelId, people: people),
      );
    }
  }
  return (targets: targets, cut: cut);
}
