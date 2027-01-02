import '../random_id.dart';
import 'giveaway.dart';

/// Something that a person is about to give away. Its keys are only in memory, and go into
/// the sealed file of this device before the card is sent.
class GiveawayDraft {
  String game = '';

  /// As they were typed.
  List<String> keys = const [''];

  /// Whether the person hands it over in their own way.
  bool byHand = false;
  int minutes = 24 * 60;

  /// Lets the server recognise the card when it is sent again.
  String nonce = randomId();

  List<String> get written => [
    for (final key in keys)
      if (key.trim().isNotEmpty) key.trim(),
  ];

  bool get hasTwins => written.toSet().length < written.length;
  bool get isTooLong => written.any((key) => key.length > longestKey);

  bool get isReady =>
      game.trim().isNotEmpty &&
      (byHand || written.isNotEmpty && !hasTwins && !isTooLong);

  /// What the server may know, which is never a key.
  NewGiveaway get asked =>
      (keys: byHand ? 1 : written.length, byHand: byHand, minutes: minutes);
}
