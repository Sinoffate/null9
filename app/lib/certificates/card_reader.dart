import 'dart:io';

import 'package:flutter/foundation.dart';

import 'android_cards.dart';
import 'card_order.dart';
import 'linux_cards.dart';
import 'windows_cards.dart';

/// Talks to a smart card, or to the smart card part of a YubiKey.
abstract interface class CardReader {
  /// The one of this device, or null if it has none. Then only other ways work here.
  static CardReader? here = _find();

  /// Whether the system itself asks for the PIN.
  bool get hasOwnWindow;

  /// Whether a YubiKey can also be held against the device. Then each question takes
  /// another tap, so the PIN has to be there before the first.
  bool get canTap;

  /// Waits for a card, and lets it sign. [chosen] is one of the public keys that a
  /// [CardException] offered. Only one at a time.
  Future<CardAnswer> ask(CardOrder order, {String? pin, Uint8List? chosen});

  /// Ends [ask] early, with [CardProblem.cancelled].
  void cancel();

  @visibleForTesting
  static CardReader? find() => _find();

  static CardReader? _find() => switch (Platform.operatingSystem) {
    'windows' => WindowsCards(),
    'linux' => LinuxCards.find(),
    'android' => AndroidCards(),
    _ => null,
  };
}
