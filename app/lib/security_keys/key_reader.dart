import 'dart:io';

import 'package:flutter/foundation.dart';

import 'android_keys.dart';
import 'key_order.dart';
import 'linux_keys.dart';
import 'windows_keys.dart';

/// Talks to a security key that is plugged into this device, or held against it.
abstract interface class KeyReader {
  /// The one of this device, or null if it has none. Then only codes work here.
  static KeyReader? here = _find();

  /// Whether the system itself shows what to do, and asks for the PIN.
  bool get hasOwnWindow;

  /// Whether a key can also be held against the device.
  bool get canTap;

  /// Waits for a key and a touch. Throws a [KeyException]. Only one at a time.
  Future<KeyAnswer> ask(KeyOrder order, {String? pin});

  /// Ends [ask] early, with [KeyProblem.cancelled].
  void cancel();

  @visibleForTesting
  static KeyReader? find() => _find();

  static KeyReader? _find() => switch (Platform.operatingSystem) {
    'windows' => WindowsKeys.find(),
    'linux' => LinuxKeys.find(),
    'android' => AndroidKeys(),
    _ => null,
  };
}

enum KeyProblem {
  cancelled,

  /// Nobody plugged a key in, or touched it, in time.
  tooLate,

  /// It has a PIN, which has to come along.
  pinNeeded,
  pinWrong,

  /// Too many wrong PINs. Some keys take one again after they were unplugged.
  pinBlocked,

  /// More than one is plugged in.
  several,

  /// The key is not one of the account.
  unknownKey,

  /// The account has this key already.
  alreadyAdded,

  /// The key can't do what is needed.
  unfit,

  /// The system does not let the app reach the key.
  noAccess,

  /// Anything else, such as a key that was unplugged halfway.
  failed,
}

class KeyException implements Exception {
  const KeyException(this.problem, {this.triesLeft});

  final KeyProblem problem;

  /// How many wrong PINs the key still takes, if it said so.
  final int? triesLeft;

  /// For the person.
  String get message => switch (problem) {
    KeyProblem.cancelled => 'Cancelled.',
    KeyProblem.tooLate => 'No key was touched in time.',
    KeyProblem.pinNeeded => 'This key has a PIN.',
    KeyProblem.pinWrong => switch (triesLeft) {
      1 => 'That PIN is not right. After 1 more wrong one, the key locks.',
      final left? =>
        'That PIN is not right. After $left more wrong ones, the key locks.',
      null => 'That PIN is not right.',
    },
    KeyProblem.pinBlocked =>
      'The key took too many wrong PINs. Unplug it, plug it in and try again. If '
          'that does not help, the key is locked and must be reset with the '
          "maker's app.",
    KeyProblem.several => 'Leave only one security key plugged in.',
    KeyProblem.unknownKey => 'That key does not belong to this account.',
    KeyProblem.alreadyAdded => 'You have added this key already.',
    KeyProblem.unfit =>
      'This key is too old or of a kind that does not work here.',
    KeyProblem.noAccess =>
      'The system does not let Null9 use the key. On Linux, that usually means '
          'that the rules for security keys are missing.',
    KeyProblem.failed =>
      'The key did not answer. Leave it in until you are done, and try again.',
  };

  @override
  String toString() => 'KeyException(${problem.name})';
}
