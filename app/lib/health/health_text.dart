import '../files/file_list.dart';
import 'machine_health.dart';

/// Disks are sold with units of 1000, as `df -H` counts them.
String diskText(int bytes) => sizeText(bytes).replaceFirst('.0 ', ' ');

/// Memory is sold with units of 1024.
String memoryText(int bytes) {
  const mb = 1 << 20, gb = 1 << 30;
  return bytes < gb
      ? '${(bytes / mb).round()} MB'
      : '${numberText(bytes / gb)} GB';
}

/// Lines are sold in bits a second.
String rateText(int bytes) => '${numberText(bytes * 8 / 1e6)} Mbit/s';

/// With one decimal place for small numbers that need it.
String numberText(double number) {
  final short = number.toStringAsFixed(number < 9.95 ? 1 : 0);
  return short.endsWith('.0') ? short.substring(0, short.length - 2) : short;
}

String spanText(Duration span) {
  final days = span.inHours / 24;
  String about(double count, String unit) {
    final whole = count.round();
    return 'about ${whole == 1 ? 'a' : whole} $unit${whole == 1 ? '' : 's'}';
  }

  return days < 1
      ? 'less than a day'
      : days < 14
      ? about(days, 'day')
      : days < 60
      ? about(days / 7, 'week')
      : about(days / 30, 'month');
}

/// A headline and what to do about it.
typedef Advice = ({String title, String text});

/// What the page says about [warning], with the numbers of now.
Advice adviceOn(
  HealthWarning warning,
  MachineHealth health, {
  Duration? tilFull,
}) {
  final isUrgent = warning.level == HealthState.act;
  switch (warning.about) {
    case HealthPart.files || HealthPart.database:
      final isFiles = warning.about == HealthPart.files;
      final disk = diskName(health, isFiles: isFiles);
      final left = switch (isFiles ? health.files : health.database) {
        final space? => '${leftText(space)} left',
        null => null,
      };
      if (isUrgent) {
        return (
          title: '$disk is almost full.',
          text: [
            if (left != null) '$left.',
            isFiles && !health.isSameDisk
                ? 'Soon nobody can send files.'
                : 'Soon nobody can send messages.',
          ].join(' '),
        );
      }
      return (
        title: left == null
            ? '$disk runs short of space.'
            : '$disk has ${left.replaceFirst(' is', '')}.',
        text: [
          if (tilFull != null)
            'At this pace it is full in ${spanText(tilFull)}.',
          isFiles || health.isSameDisk
              ? 'Clearing old large files helps, and so does a larger disk.'
              : 'A larger disk helps.',
        ].join(' '),
      );
    case HealthPart.memory:
      return (
        title: 'Memory is short.',
        text: [
          if (health.memory case final memory?)
            '${memoryText(memory.free)} of ${memoryText(memory.total)} are '
                'free.',
          'Close other programs on that machine, or give it more memory. On ZFS '
              'this can be its cache, which is no problem.',
        ].join(' '),
      );
    case HealthPart.upload:
      return (
        title: 'Your line is almost full.',
        text: [
          if (health.network case (
            :final sent,
            received: _,
            :final most?,
            state: _,
          ))
            'It sends ${numberText(sent * 8 / 1e6)} of ${rateText(most)}.',
          'With fewer or smaller streams, voices stay clear.',
        ].join(' '),
      );
    case HealthPart.backup:
      final reason = _reason(health.backups?.problem);
      return (
        title: isUrgent
            ? 'There was no good backup for 3 days.'
            : 'The last backup failed.',
        text: [
          ?reason,
          if (reason == null) 'Look at it with ./backups.sh status.',
          if (reason != null) 'The server tries again every hour.',
        ].join(' '),
      );
    case HealthPart.backupTest:
      return (
        title: isUrgent
            ? 'The newest backup did not pass its test.'
            : 'The newest backup could not be tested.',
        text: [
          ?_reason(health.backups?.testProblem),
          'The next one is tested again. To do it now, run ./backups.sh now and '
              'then ./backups.sh test.',
        ].join(' '),
      );
    case HealthPart.backupCopy:
      return (
        title: isUrgent
            ? 'The second folder got no backup for 3 days.'
            : 'The backup in the second folder failed.',
        text: [
          ?_reason(health.backups?.copy?.problem),
          'Until it works, a broken disk can take the backups with it.',
        ].join(' '),
      );
  }
}

/// What the server's word for a problem with a backup means. Null without a problem.
String? _reason(String? problem) => switch (problem) {
  null => null,
  'space' => 'There is not enough space on the disk.',
  'database' => 'The database did not answer.',
  'write' => 'It could not be written.',
  'missing' => 'Its disk is not there.',
  'open' => 'Other people on that machine could read it.',
  'none' => 'There is no backup yet.',
  'damaged' => 'It is damaged.',
  'file_damaged' => 'A shared file in it is damaged.',
  'file_missing' => 'A shared file is missing in it.',
  'start' => 'The database for the test did not start.',
  'restore' => 'It could not be restored.',
  'counts' => 'It has fewer or more entries than the server had.',
  'server' => 'The Null9 server does not run on it.',
  'no_answer' => 'The check by the Null9 server did not answer.',
  // From a newer server.
  _ => 'For the reason, run ./backups.sh status.',
};

String diskName(MachineHealth health, {required bool isFiles}) =>
    health.isSameDisk
    ? 'The disk for files and the database'
    : isFiles
    ? 'The disk for files'
    : 'The disk for the database';

/// Such as "14% is".
String leftText(Space space) {
  final left = ((1 - space.part) * 100).round();
  return '${left < 1 ? 'Less than 1' : left}% is';
}

/// What a notification says about [warning]. It has no numbers of now, because those could
/// be old by the time that someone reads it.
Advice noticeOf(HealthWarning warning) {
  final isUrgent = warning.level == HealthState.act;
  return switch (warning.about) {
    HealthPart.files when isUrgent => (
      title: 'The disk for files is almost full',
      text: '5% or less is left. Soon nobody can send files.',
    ),
    HealthPart.database when isUrgent => (
      title: 'The disk with the database is almost full',
      text: '5% or less is left. Soon nobody can send messages.',
    ),
    HealthPart.files => (
      title: 'Your Null9 server runs short of space',
      text: 'The disk for files has 15% or less left.',
    ),
    HealthPart.database => (
      title: 'Your Null9 server runs short of space',
      text: 'The disk with the database has 15% or less left.',
    ),
    HealthPart.memory => (
      title: 'Memory is short',
      text:
          'The machine of your Null9 server had ${isUrgent ? 5 : 10}% or less '
          'free for 10 minutes.',
    ),
    HealthPart.upload => (
      title: 'Your line is almost full',
      text:
          'It sent ${isUrgent ? 95 : 85}% or more of what it can for 10 '
          'minutes. With fewer or smaller streams, voices stay clear.',
    ),
    HealthPart.backup => (
      title: isUrgent ? 'No good backup for 3 days' : 'The last backup failed',
      text: isUrgent
          ? 'If its disk breaks now, your Null9 server loses what came since.'
          : 'Your Null9 server tries again every hour.',
    ),
    HealthPart.backupTest => (
      title: isUrgent
          ? 'A backup did not pass its test'
          : 'A backup could not be tested',
      text: isUrgent
          ? 'The newest backup of your Null9 server may not work.'
          : 'Nobody knows yet if the newest backup of your Null9 server works.',
    ),
    HealthPart.backupCopy => (
      title: isUrgent
          ? 'No backup in the second folder for 3 days'
          : 'The second folder got no backup',
      text: 'A broken disk can take the backups of your Null9 server with it.',
    ),
  };
}
