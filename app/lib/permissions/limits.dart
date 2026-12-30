import 'dart:math';

import '../files/file_list.dart';
import 'names.dart';
import 'timeouts.dart';

const _hour = 60, _day = 24 * _hour;
const _megabyte = 1000 * 1000, _gigabyte = 1000 * _megabyte;

/// How much a role lets its people do of one thing.
enum RoleLimit {
  timeout(
    'timeout_minutes',
    'time_out_members',
    'Longest timeout',
    choices: [
      1, 5, 10, 30, _hour, 6 * _hour, _day, 3 * _day, 7 * _day, 28 * _day, //
    ],
    highest: 28 * _day,
    units: _times,
  ),
  ban(
    'ban_minutes',
    'ban_members',
    'Longest ban',
    choices: [
      _hour, _day, 3 * _day, 7 * _day, 30 * _day, 90 * _day, 365 * _day, //
    ],
    highest: 3650 * _day,
    units: _times,
  ),
  file(
    'file_bytes',
    'attach_files',
    'Largest file',
    choices: [
      _megabyte, 5 * _megabyte, 10 * _megabyte, 50 * _megabyte, //
      100 * _megabyte, 500 * _megabyte,
    ],
    highest: 1000 * 1000 * _gigabyte,
    units: _sizes,
  ),
  allFiles(
    'all_files_bytes',
    'attach_files',
    'All files of one person together',
    choices: [
      100 * _megabyte, 500 * _megabyte, _gigabyte, 5 * _gigabyte, //
      10 * _gigabyte,
    ],
    highest: 1000 * 1000 * _gigabyte,
    units: _sizes,
  ),
  temporaryChannels(
    'temporary_channels',
    'make_temporary_channels',
    'Most at once, for each person',
    choices: [1, 2, 3, 5, 10],
    highest: 50,
  ),
  inviteUses(
    'invite_uses',
    'create_invites',
    'Most people for one invite',
    choices: [1, 5, 25, 100],
    highest: 1000,
  ),
  inviteLife(
    'invite_hours',
    'create_invites',
    'Longest life of an invite',
    choices: [1, 24, 7 * 24, 30 * 24],
    highest: 30 * 24,
    units: [('Hours', 1), ('Days', 24)],
  ),
  pictureSize(
    'share_height',
    'share_screen',
    'Largest picture',
    choices: [480, 720, 1080, 1440, 2160],
    lowest: 360,
    highest: 8640,
  ),
  frames(
    'share_fps',
    'share_screen',
    'Most frames per second',
    choices: [15, 30, 60, 120],
    lowest: 5,
    highest: 480,
  ),
  speed(
    'share_kbps',
    'share_screen',
    'Fastest for each shared screen',
    choices: [2500, 5000, 10000, 20000, 50000],
    lowest: 250,
    highest: 500000,
    units: [('Megabits per second', 1000), ('Kilobits per second', 1)],
  );

  const RoleLimit(
    this.id,
    this.permission,
    this.title, {
    required this.choices,
    required this.highest,
    this.lowest = 1,
    this.units = const [],
  });

  static const _times = [('Minutes', 1), ('Hours', _hour), ('Days', _day)];
  static const _sizes = [('MB', _megabyte), ('GB', _gigabyte)];

  /// What the server calls it.
  final String id;

  /// The permission that it belongs to.
  final String permission;
  final String title;

  /// The values that people usually want.
  final List<int> choices;
  final int lowest;
  final int highest;

  /// What a person can type a value in, each with its size. None for plain numbers.
  final List<(String, int)> units;

  static Iterable<RoleLimit> of(String permission) =>
      values.where((limit) => limit.permission == permission);

  static RoleLimit? named(Object? name) =>
      values.where((limit) => limit.id == name).firstOrNull;

  /// Whether each app has to apply it by itself.
  bool get isForShares => permission == 'share_screen';

  String inWords(int value) => switch (this) {
    timeout || ban => minutesText(value),
    file || allFiles => _bytes(value),
    temporaryChannels => value == 1 ? '1 channel' : '$value channels',
    inviteUses => peopleText(value),
    inviteLife => minutesText(value * _hour),
    pictureSize => '${value}p',
    frames => '$value',
    speed => megabitsText(value),
  };

  /// For a row that is closed.
  String atMost(int value) => switch (this) {
    timeout || ban || inviteUses => '${inWords(value)} at most',
    file => '${inWords(value)} for each file',
    allFiles => '${inWords(value)} for all files',
    temporaryChannels => '${inWords(value)} at once',
    inviteLife => 'Ends after ${inWords(value)}',
    pictureSize => 'Up to ${inWords(value)}',
    frames => '$value frames per second',
    speed => inWords(value),
  };
}

String _bytes(int value) => switch (value) {
  _ when value % _gigabyte == 0 => '${value ~/ _gigabyte} GB',
  _ when value % _megabyte == 0 => '${value ~/ _megabyte} MB',
  _ => sizeText(value),
};

String megabitsText(int kbps) {
  final whole = kbps % 1000 == 0;
  return '${whole ? kbps ~/ 1000 : kbps / 1000} megabits per second';
}

/// Those of [usual] that someone may choose who has the limit [most], and that limit itself.
List<int> choicesUpTo(List<int> usual, int? most) => {
  for (final value in usual)
    if (most == null || value <= most) value,
  // A limit above all of them would only be an odd extra choice.
  if (most != null && most < usual.reduce(max)) most,
}.toList()..sort();

/// The largest of [choices] that is not above [wanted], or the smallest one.
int closestTo(int wanted, List<int> choices) =>
    choices.lastWhere((value) => value <= wanted, orElse: () => choices.first);

/// "Longest timeout: 1 hour" for each of [limits], in the usual order. What only a newer server
/// knows is there in the server's own words.
List<String> limitsText(Map<String, Object?> limits) => [
  for (final limit in RoleLimit.values)
    if (limits[limit.id] case final int most)
      '${limit.title}: ${limit.inWords(most)}',
  for (final MapEntry(:key, :value) in limits.entries)
    if (RoleLimit.named(key) == null) '$key: $value',
];
