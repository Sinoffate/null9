import '../api/models.dart';
import 'names.dart';

/// What a role can keep others from doing to its people.
enum Act {
  remove(
    'remove',
    'Remove or ban',
    ['removing', 'banning'],
    {'kick_members', 'ban_members'},
  ),
  timeOut('time_out', 'Time out', ['timeouts'], {'time_out_members'}),

  /// Also stopping a camera.
  mute('mute', 'Mute in a call', ['muting'], {'mute_members'}),

  /// Also taking someone out of a call, and letting them back in.
  move(
    'move',
    'Move or take out',
    ['moving'],
    {'move_members', 'take_out_members'},
  ),
  whisper('whisper', 'Whisper to them', ['whispers'], {'whisper'});

  const Act(this.id, this.title, this.nouns, this.permissions);

  /// The server's name for it.
  final String id;
  final String title;

  /// For the middle of a sentence.
  final List<String> nouns;

  /// Each of these lets someone do it. Choosing who may takes all of them.
  final Set<String> permissions;

  /// Whether only people who rank above can do it.
  bool get goesByRank => this != whisper;

  static Act? named(String id) =>
      values.where((act) => act.id == id).firstOrNull;
}

/// With one of these, someone can give others what they have. So a role that others are named to
/// give can't hold any.
const givingPermissions = {
  'administrator',
  'manage_roles',
  'give_roles',
  'change_channel_permissions',
};

/// "Time out: only Lead and Moderator", for acts in the log, which has the names of roles.
List<String> protectionTexts(Json acts) => [
  for (final MapEntry(:key, :value) in acts.entries)
    '${Act.named(key)?.title ?? key}: ${switch (value) {
      [] => 'nobody',
      final List<Object?> names => 'only ${listed([for (final name in names) '${name ?? 'a deleted role'}'])}',
      _ => '$value',
    }}',
];

/// The acts that [json] limits, each with the ids of the roles whose people may do it.
Map<Act, Set<String>> protectionIn(Json json) => {
  for (final act in Act.values)
    if (json[act.id] case final List<Object?> by)
      act: {for (final id in by) id! as String},
};
